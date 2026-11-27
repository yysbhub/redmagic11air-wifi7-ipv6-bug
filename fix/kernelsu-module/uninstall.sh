#!/system/bin/sh
# 卸载模块时清理运行目录（bind mount 在下次重启后自然消失）
MODDIR=${0%/*}
rm -rf "$MODDIR/run"
