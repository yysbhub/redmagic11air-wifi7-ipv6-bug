#!/system/bin/sh
# 开机早期：从当前系统原版 INI 动态生成 hostNSOffload=0 版本并 bind mount。
# 不打包任何 INI 副本，系统 OTA 更新 INI 后会自动基于新版生成。

MODDIR=${0%/*}
. "$MODDIR/common.sh"

mkdir -p "$RUNDIR"
: > "$RUNLOG"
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
    MOD_STATE=absent
    [ -d "/sys/module/$MOD" ] && MOD_STATE=present
    log "mounted $PATCHED -> $INI (sys_module=$MOD_STATE)"
else
    log "mount failed"
    exit 0
fi
