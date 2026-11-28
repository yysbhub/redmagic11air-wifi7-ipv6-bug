#!/system/bin/sh
# 临时修复：以 hostNSOffload=0 覆盖 WCNSS_qcom_cfg.ini 并重载 Wi-Fi 驱动。
# 不修改任何分区，重启即失效；还原请运行 revert.sh。
#
# 用法（必须在全局挂载命名空间中以 root 运行）：
#   KernelSU : su -M -c "sh /data/local/tmp/apply.sh"
#   Magisk   : su -mm -c "sh /data/local/tmp/apply.sh"
#
# 可用环境变量覆盖路径：INI=... KO=...

INI=${INI:-/vendor/etc/wifi/peach_v2/WCNSS_qcom_cfg.ini}
KO=${KO:-/vendor_dlkm/lib/modules/qca_cld3_peach_v2.ko}
MOD=$(basename "$KO" .ko)
WORK=/data/local/tmp/hmwifi
PATCHED=$WORK/WCNSS_qcom_cfg.ini.nsoff0
LOG=/data/vendor/wifi/wlan_logs/host_driver_logs_current.txt

die() { echo "[ERROR] $*" >&2; exit 1; }
info() { echo "[*] $*"; }

[ "$(id -u)" = "0" ] || die "需要 root"
[ -f "$INI" ] || die "找不到 INI：$INI"
[ -f "$KO" ] || die "找不到驱动：$KO"
grep -q " $INI " /proc/mounts && die "$INI 已被挂载覆盖，请先运行 revert.sh"
strings "$KO" 2>/dev/null | grep -qx hostNSOffload || \
    info "警告：未能在驱动中确认 hostNSOffload 键（可能只是缺少 strings 工具），继续执行"

mkdir -p "$WORK" || die "无法创建 $WORK"
cp -f "$INI" "$WORK/WCNSS_qcom_cfg.ini.orig"

# 在 END 之前插入 hostNSOffload=0（解析器遇到 END 即停止），并去掉已有的同名键
awk '
    BEGIN { done = 0 }
    /^[[:space:]]*hostNSOffload[[:space:]]*=/ { next }
    !done && /^[[:space:]]*END[[:space:]]*$/ { print "hostNSOffload=0"; done = 1 }
    { print }
    END { if (!done) print "hostNSOffload=0" }
' "$INI" > "$PATCHED" || die "生成补丁 INI 失败"

grep -q '^hostNSOffload=0' "$PATCHED" || die "补丁 INI 校验失败"
chown root:root "$PATCHED"
chmod 0644 "$PATCHED"
chcon u:object_r:vendor_configs_file:s0 "$PATCHED" || die "chcon 失败"

info "bind mount $PATCHED -> $INI"
mount -o bind "$PATCHED" "$INI" || die "mount 失败"
grep -q '^hostNSOffload=0' "$INI" || { umount "$INI"; die "挂载后读取校验失败（是否不在全局命名空间？请用 su -M / su -mm）"; }

# ---- 重载驱动：只关 Wi-Fi 不会重新解析 INI，必须 rmmod/insmod ----
SCAN=$(settings get global wifi_scan_always_enabled 2>/dev/null)
info "关闭 Wi-Fi 与后台扫描"
settings put global wifi_scan_always_enabled 0
svc wifi disable

i=0
while [ $i -lt 20 ]; do
    st=$(getprop wlan.driver.status)
    [ "$st" != "ok" ] && break
    sleep 1; i=$((i + 1))
done
info "wlan.driver.status=$(getprop wlan.driver.status)"

restore_scan() {
    [ -n "$SCAN" ] && [ "$SCAN" != "null" ] && settings put global wifi_scan_always_enabled "$SCAN"
}

info "rmmod $MOD"
if ! rmmod "$MOD"; then
    umount "$INI"
    svc wifi enable; restore_scan
    die "rmmod 失败，已撤销挂载并恢复 Wi-Fi"
fi

info "insmod $KO"
if ! insmod "$KO"; then
    restore_scan
    die "insmod 失败！Wi-Fi 将不可用，请运行 revert.sh 或直接重启手机"
fi

svc wifi enable
restore_scan

info "等待 Wi-Fi 重连并检查驱动日志..."
sleep 15
if [ -f "$LOG" ] && tail -c 3000000 "$LOG" | grep -qE "ns offload statically disable|NS offload 0 ns_count 0"; then
    info "生效：$(tail -c 3000000 "$LOG" | grep -oE 'ARP offload [0-9]+ NS offload [0-9]+ ns_count [0-9]+' | tail -n 1)"
else
    info "尚未在驱动日志中看到生效标记；Wi-Fi 连上后可执行："
    info "  grep -E 'statically disable|NS offload 0' $LOG | tail"
fi
