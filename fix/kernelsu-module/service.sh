#!/system/bin/sh
# 开机完成后：确认补丁是否生效；如驱动先于挂载加载，则按安全顺序重载一次。

MODDIR=${0%/*}
. "$MODDIR/common.sh"
mkdir -p "$RUNDIR"

until [ "$(getprop sys.boot_completed)" = "1" ]; do sleep 2; done
sleep 20

if ! grep -q " $INI " /proc/mounts; then
    log "service: INI not mounted, nothing to do"
    exit 0
fi

if [ -f "$RUNDIR/reload_needed" ]; then
    log "service: reloading driver"
    WIFI_ON=$(settings get global wifi_on 2>/dev/null)
    SCAN=$(settings get global wifi_scan_always_enabled 2>/dev/null)
    settings put global wifi_scan_always_enabled 0
    svc wifi disable
    i=0
    while [ $i -lt 20 ]; do
        [ "$(getprop wlan.driver.status)" != "ok" ] && break
        sleep 1; i=$((i + 1))
    done
    sleep 1
    if rmmod "$MOD" || { sleep 2; rmmod "$MOD"; }; then
        insmod "$KO" && log "service: driver reloaded" || log "service: insmod FAILED (reboot to recover)"
    else
        log "service: rmmod failed, driver keeps original config"
    fi
    if [ "$WIFI_ON" != "0" ]; then
        svc wifi enable
    fi
    [ -n "$SCAN" ] && [ "$SCAN" != "null" ] && settings put global wifi_scan_always_enabled "$SCAN"
    rm -f "$RUNDIR/reload_needed"
    sleep 20
fi

if [ -f "$DRVLOG" ] && tail -c 5000000 "$DRVLOG" | grep -qE "ns offload statically disable|NS offload 0 ns_count 0"; then
    log "service: VERIFIED $(tail -c 5000000 "$DRVLOG" | grep -oE 'ARP offload [0-9]+ NS offload [0-9]+ ns_count [0-9]+' | tail -n 1)"
else
    log "service: effect marker not found yet (Wi-Fi may be disconnected); check $DRVLOG later"
fi
