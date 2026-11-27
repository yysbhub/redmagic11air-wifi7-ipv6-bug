# 临时修复脚本

重启即失效，适合先验证效果。

```sh
adb push apply.sh revert.sh /data/local/tmp/
adb shell
su -M -c "sh /data/local/tmp/apply.sh"     # KernelSU
# su -mm -c "sh /data/local/tmp/apply.sh"  # Magisk
```

脚本流程：

1. 备份当前 INI 到 `/data/local/tmp/hmwifi/`；
2. 生成补丁版：删除已有 `hostNSOffload` 行，在 `END` 之前插入 `hostNSOffload=0`；
3. 设置 SELinux 上下文 `u:object_r:vendor_configs_file:s0`，bind mount 覆盖原路径；
4. 关闭 Wi-Fi 与"随时扫描"，等驱动空闲后 `rmmod` → `insmod`，再打开 Wi-Fi；
5. 检查驱动日志中的生效标记。

> [!WARNING]
> - 必须在**全局挂载命名空间**中运行（KernelSU `su -M`、Magisk `su -mm`），否则 bind mount 对 Wi-Fi HAL / 驱动不可见。
> - 执行期间 Wi-Fi 会断开十几秒。
> - 若 `insmod` 失败，Wi-Fi 会不可用直到重启。脚本在 `rmmod` 失败时会自动撤销。

还原：

```sh
su -M -c "sh /data/local/tmp/revert.sh"
```

或直接重启。

其他机型可用环境变量覆盖路径：

```sh
su -M -c "INI=/vendor/etc/wifi/xxx/WCNSS_qcom_cfg.ini KO=/vendor_dlkm/lib/modules/qca_cld3_xxx.ko sh /data/local/tmp/apply.sh"
```
