#!/system/bin/sh
# 开机完成后：仅做只读校验并记录结果到 last_boot.log，不再卸载或重载 Wi-Fi 驱动。
# 实机重启已验证：post-fs-data.sh 的 bind mount 早于 WLAN 子系统启动，驱动首次连网即会读取新 INI。

MODDIR=${0%/*}
. "$MODDIR/common.sh"
mkdir -p "$RUNDIR"

until [ "$(getprop sys.boot_completed)" = "1" ]; do sleep 2; done
sleep 25

if ! grep -q " $INI " /proc/mounts; then
    log "service: INI not mounted, nothing to do"
    exit 0
fi

if [ -f "$DRVLOG" ]; then
    TODAY=$(date '+%F')
    HIT=$(tail -c 5000000 "$DRVLOG" | grep -E "^$TODAY .*ARP offload [0-9]+ NS offload 0 ns_count 0" | tail -n 1)
    [ -n "$HIT" ] || HIT=$(tail -c 5000000 "$DRVLOG" | grep -E "^$TODAY .*ns offload statically disable" | tail -n 1)
    [ -n "$HIT" ] || HIT=$(tail -c 5000000 "$DRVLOG" | grep -E "ns offload statically disable|ARP offload [0-9]+ NS offload 0 ns_count 0" | tail -n 1)
    if [ -n "$HIT" ]; then
        SUMMARY=$(printf '%s' "$HIT" | grep -oE '^[0-9-]+ [0-9:.]+|ns offload statically disable|ARP offload [0-9]+ NS offload 0 ns_count 0' | tr '\n' ' ')
        log "service: VERIFIED $SUMMARY"
    else
        log "service: INI mounted; effect marker not found yet (Wi-Fi may still be idle); check $DRVLOG later"
    fi
else
    log "service: INI mounted; driver log not found at $DRVLOG"
fi
