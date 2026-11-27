#!/system/bin/sh
# 公共变量。其他机型可修改这里的两条路径。

INI=/vendor/etc/wifi/peach_v2/WCNSS_qcom_cfg.ini
KO=/vendor_dlkm/lib/modules/qca_cld3_peach_v2.ko

MOD=$(basename "$KO" .ko)
RUNDIR=$MODDIR/run
PATCHED=$RUNDIR/WCNSS_qcom_cfg.ini
RUNLOG=$RUNDIR/last_boot.log
DRVLOG=/data/vendor/wifi/wlan_logs/host_driver_logs_current.txt

log() { echo "$(date '+%F %T') $*" >> "$RUNLOG"; }
