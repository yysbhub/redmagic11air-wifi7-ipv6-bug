# KernelSU / Magisk 模块

> [!NOTE]
> 开机首次自动连网生效已实机验证（`post-fs-data` 挂载早于 WLAN 子系统拉起，日志直接输出 `ARP offload 1 NS offload 0 ns_count 0`，不再需要在开机后 `rmmod`/`insmod` 重载驱动）。**多日长期稳定性仍在观察中**；建议保留不依赖 Wi-Fi 的备用连接方式（例如 USB ADB）。

## 工作方式

| 阶段 | 脚本 | 动作 |
| --- | --- | --- |
| 安装 | `customize.sh` | 检查 `peach_v2` INI 与驱动路径是否存在并设置脚本权限 |
| 开机早期 | `post-fs-data.sh` | 读取**当前系统**的 INI，插入 `hostNSOffload=0` 生成到 `run/`，设置 SELinux 上下文后 bind mount（早于 WLAN 启用读取 INI） |
| 开机完成 | `service.sh` | 仅做只读校验并记录到 `run/last_boot.log`，不再操作 Wi-Fi 开关或 `rmmod` |
| 卸载 | `uninstall.sh` | 删除 `run/`；重启后挂载自然消失 |

不打包 INI 副本：系统 OTA 修改 INI 后，模块会基于新版 INI 生成，不会把旧参数盖回去。

## 安装

1. 下载 Release 中的 zip（或把本目录内容打包为 zip，文件位于 zip 根目录）；
2. KernelSU / Magisk 管理器中安装，重启；
3. 查看日志：
   ```sh
   su -c cat /data/adb/modules/hmwifi_nsoffload_fix/run/last_boot.log
   ```
   期望看到 `service: VERIFIED ... ARP offload 1 NS offload 0 ns_count 0`。

## 验证

```sh
grep -E "statically disable|NS offload [01] ns_count" /data/vendor/wifi/wlan_logs/host_driver_logs_current.txt | tail
```

## 已知限制

- 仅针对 `peach_v2` 路径；其他机型请修改 `common.sh` 中的 `INI` 与 `KO`，并先用 `strings <ko> | grep -x hostNSOffload` 确认驱动支持该键。
- 如你的机型在 `post-fs-data` 之前就已经启用 WLAN 并完成首次 INI 读取，模块日志里不会看到当日生效标记，需回退使用临时脚本的 `rmmod`/`insmod` 流程。
