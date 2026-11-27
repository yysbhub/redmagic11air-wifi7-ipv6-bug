# KernelSU / Magisk 模块（实验性）

> [!WARNING]
> 修复原理（`hostNSOffload=0`）已在实机上验证；但**这个模块本身尚未经过多次重启与长期验证**。请先用 [临时脚本](../temporary/) 确认效果，并保证你有不依赖 Wi-Fi 的恢复手段（例如 ADB over USB、或在 KernelSU 管理器中禁用模块后重启）。

## 工作方式

| 阶段 | 脚本 | 动作 |
| --- | --- | --- |
| 安装 | `customize.sh` | 检查 `peach_v2` INI 与驱动路径是否存在，不存在则拒绝安装 |
| 开机早期 | `post-fs-data.sh` | 读取**当前系统**的 INI，插入 `hostNSOffload=0` 生成到 `run/`，设置 SELinux 上下文后 bind mount；若此时驱动已加载，标记需要重载 |
| 开机完成 | `service.sh` | 若有标记：关闭 Wi-Fi → `rmmod` → `insmod` → 打开 Wi-Fi；然后检查驱动日志是否出现生效标记 |
| 卸载 | `uninstall.sh` | 删除 `run/`；重启后挂载自然消失 |

不打包 INI 副本：系统 OTA 修改 INI 后，模块会基于新版 INI 生成，不会把旧参数盖回去。

## 安装

1. 把本目录内容打包为 zip（文件位于 zip 根目录），或直接下载 Release 中的 zip；
2. KernelSU / Magisk 管理器中安装，重启；
3. 查看日志：
   ```sh
   su -c cat /data/adb/modules/hmwifi_nsoffload_fix/run/last_boot.log
   ```
   期望看到 `service: VERIFIED ARP offload 1 NS offload 0 ns_count 0`。

## 验证

```sh
grep -E "statically disable|NS offload [01] ns_count" /data/vendor/wifi/wlan_logs/host_driver_logs_current.txt | tail
```

## 已知限制

- 如果驱动在 `post-fs-data` 之前就已加载，开机后会有一次约十几秒的 Wi-Fi 断开（用于重载驱动）。
- 只针对 `peach_v2` 路径；其他机型请修改 `common.sh` 中的 `INI` 与 `KO`，并先用 `strings <ko> | grep -x hostNSOffload` 确认驱动支持该键。
