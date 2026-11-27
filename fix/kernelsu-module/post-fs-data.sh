#!/system/bin/sh
# 开机早期：从当前系统原版 INI 动态生成 hostNSOffload=0 版本并 bind mount。
# 不打包任何 INI 副本，系统 OTA 更新 INI 后会自动基于新版生成。

MODDIR=${0%/*}
. "$MODDIR/common.sh"

mkdir -p "$RUNDIR"
: > "$RUNLOG"
rm -f "$RUNDIR/reload_needed"
log "post-fs-data start"

[ -f "$INI" ] || { log "INI not found: $INI, skip"; exit 0; }
[ -f "$KO" ] || { log "driver not found: $KO, skip"; exit 0; }

if grep -q " $INI " /proc/mounts; then
    log "INI already mounted by something else, skip"
    exit 0
fi

awk '
    BEGIN { done = 0 }
    /^[[:space:]]*hostNSOffload[[:space:]]*=/ { next }
    !done && /^[[:space:]]*END[[:space:]]*$/ { print "hostNSOffload=0"; done = 1 }
    { print }
    END { if (!done) print "hostNSOffload=0" }
' "$INI" > "$PATCHED"

if ! grep -q '^hostNSOffload=0' "$PATCHED"; then
    log "patch generation failed, skip"
    exit 0
fi

chown root:root "$PATCHED"
chmod 0644 "$PATCHED"
chcon u:object_r:vendor_configs_file:s0 "$PATCHED"

if mount -o bind "$PATCHED" "$INI"; then
    log "mounted $PATCHED -> $INI"
else
    log "mount failed"
    exit 0
fi

# 如果驱动在挂载之前就已加载（INI 已按原版解析），交给 service.sh 在开机完成后重载一次
if [ -d "/sys/module/$MOD" ]; then
    log "driver $MOD already loaded before mount -> reload scheduled"
    touch "$RUNDIR/reload_needed"
else
    log "driver not loaded yet, will read patched INI on load"
fi
