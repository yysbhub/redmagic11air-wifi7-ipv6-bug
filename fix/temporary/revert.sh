#!/system/bin/sh
# 还原 apply.sh 的修改：卸载 bind mount 并重载 Wi-Fi 驱动。
# 用法：KernelSU: su -M -c "sh revert.sh"   Magisk: su -mm -c "sh revert.sh"
# （直接重启手机效果相同）

INI=${INI:-/vendor/etc/wifi/peach_v2/WCNSS_qcom_cfg.ini}
KO=${KO:-/vendor_dlkm/lib/modules/qca_cld3_peach_v2.ko}
MOD=$(basename "$KO" .ko)
WORK=/data/local/tmp/hmwifi

[ "$(id -u)" = "0" ] || { echo "需要 root" >&2; exit 1; }

SCAN=$(settings get global wifi_scan_always_enabled 2>/dev/null)
settings put global wifi_scan_always_enabled 0
svc wifi disable

i=0
while [ $i -lt 20 ]; do
    [ "$(getprop wlan.driver.status)" != "ok" ] && break
    sleep 1; i=$((i + 1))
done

while grep -q " $INI " /proc/mounts; do
    umount "$INI" || { echo "umount 失败" >&2; break; }
done

if grep -q " $INI " /proc/mounts; then
    echo "[!] 仍处于挂载状态，跳过驱动重载；请重启手机" >&2
else
    ([ -d "/sys/module/$MOD" ] || lsmod | grep -q "^$MOD ") && rmmod "$MOD"
    insmod "$KO" || echo "[!] insmod 失败，请重启手机" >&2
fi

svc wifi enable
[ -n "$SCAN" ] && [ "$SCAN" != "null" ] && settings put global wifi_scan_always_enabled "$SCAN"
rm -rf "$WORK"
echo "[*] 已还原。INI 中 hostNSOffload 行数：$(grep -c '^hostNSOffload' "$INI")（原版应为 0）"
