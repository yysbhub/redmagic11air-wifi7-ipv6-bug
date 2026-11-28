#!/system/bin/sh
# 安装时检查机型路径
ui_print "- RedMagic WCN7861 IPv6 NS Offload Fix"
if [ ! -f /vendor/etc/wifi/peach_v2/WCNSS_qcom_cfg.ini ] || [ ! -f /vendor_dlkm/lib/modules/qca_cld3_peach_v2.ko ]; then
    ui_print "! 未找到 peach_v2 INI 或驱动，本设备可能不适用"
    ui_print "! 如确认适用，请修改模块内 common.sh 中的路径"
    abort "! 安装已取消"
fi
set_perm "$MODPATH/common.sh" 0 0 0755
set_perm "$MODPATH/post-fs-data.sh" 0 0 0755
set_perm "$MODPATH/service.sh" 0 0 0755
set_perm "$MODPATH/uninstall.sh" 0 0 0755

ui_print "- 路径检查通过；重启后生效"
ui_print "- 日志：/data/adb/modules/hmwifi_nsoffload_fix/run/last_boot.log"
