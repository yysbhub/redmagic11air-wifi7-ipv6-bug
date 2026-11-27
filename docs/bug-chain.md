# 完整 bug 链

本文按时间顺序还原一次 Wi-Fi 连接从"正常"到"IPv6 假死"的全过程，每一步都给出对应的日志/抓包证据。

> 地址均已脱敏：全局前缀用 `2001:db8:1:2::/64`，手机 MAC 用 `02:00:00:aa:bb:cc`，链路本地地址 `fe80::0:ff:feaa:bbcc` 只作示意。

## 0. 背景：Android 16 的 IPv6 邻居发现由谁负责？

一台手机休眠时，收到"who has 我的 IPv6？"（Neighbor Solicitation，NS）需要回 NA。有三层都可能处理：

| 层 | 组件 | 本机情况 |
| --- | --- | --- |
| 固件原生 NS Offload | WCN7861 固件，由驱动通过 `WMI_SET_ARP_NS_OFFLOAD_CMDID (0x17001)` 下发一张"本机地址表" | 驱动编译默认 `hostNSOffload=1`、`gActiveModeOffload=1`（亮屏也生效） |
| APF（Android Packet Filter）v6 | 网络栈下发到芯片的字节码程序，可在芯片内代答 NA / 丢弃无关包 | `apfVersionSupported: 6000`，`maximumApfProgramSize: 2048`，`offloads: [ARP, ND, IGMP, Ping4]` |
| Linux 内核 | 正常 IPv6 协议栈 | 只在包被放行时才看得到 |

Android 16 的设计是：**APFv6 支持 ND 代答时，IpClient 主动让驱动关闭固件原生 NS Offload**，由 APF 统一处理。问题就出在这个"关闭"没关干净。

关键点：固件原生 NS Offload 的优先级**高于** APF。它启用时，凡是目标地址不在它那张表里的 NS 都会被丢弃，APF 和内核根本看不到。

## 1. 连接建立（T = 0）

Wi-Fi 关联、四次握手完成，`wlan0` 起来。

## 2. IpClient 启用 APFv6 并动态禁用 NS Offload（T ≈ +5 ms）

IpClient 安装 APF 程序，随即调用 `enableNdOffload(false)` → 驱动收到 `CMD_CONFIG_ND_OFFLOAD 0`。

驱动侧效果：`is_ns_offload_dynamic_disable = true`。之后所有尝试"启用 NS Offload"的调用都会在 sanity 检查处被拒：

```
hdd_enable_ns_offload: ns offload dynamically disable
```

到这里为止，设计是正确的。

## 3. bug ①：链路本地地址仍被写入 NS 缓存（T ≈ +5.5 ms）

约 0.5 ms 后链路本地地址 `fe80::…` 完成配置，inet6addr 通知链触发驱动缓存地址。

在 qcacld-3.0 的逻辑中，`pmo_core_cache_ns_in_vdev_priv()` **只负责缓存、不检查动态禁用标志**，真正的检查放在后续 `pmo_core_enable_ns_offload_in_fwr()` 的 sanity 里。所以 `fe80::` 仍被写进了 vdev 私有的 NS 请求缓存（`ns_count = 1`）。

单独看这一步无害——只要它永远不被下发。

## 4. bug ②：DHCPv4 完成，借 ARP Offload "夹带"下发了 NS 表（T ≈ +550 ms）

DHCPv4 拿到地址，驱动启用 ARP Offload：`pmo_core_enable_arp_offload_in_fwr()`。

ARP 与 NS 共用同一条 WMI 命令 `WMI_SET_ARP_NS_OFFLOAD_CMDID (0x17001)`。打包这条命令时，驱动把 vdev 缓存里的 NS 表**一起**带上了，而且这条路径**不经过** NS 的动态禁用检查（只看静态 INI 配置 `hostNSOffload`，默认为 1）：

```
pmo_tgt_enable_arp_offload_req: vdev_id: 0: ARP offload 1 NS offload 1 ns_count 1
```

此时固件里的 NS Offload 表：

```
Index 0 = fe80::…:bbcc      ← 只有链路本地地址
```

全局 IPv6 地址此时还没生成（要等 RA）。

## 5. bug ③：全局地址到来后，NS 表再也无法更新（T ≈ +800 ms）

约 250 ms 后路由器 RA 到达，SLAAC 生成 EUI-64 全局地址和临时地址。驱动尝试把新地址同步给固件：

```
pmo_core_enable_ns_offload_in_fwr: ... ns offload dynamically disable
Failed to enable ns offload; status:4
```

`status:4`（`QDF_STATUS_E_NOSUPPORT` 一类返回）在这里**不代表固件错误**，而是驱动因"动态禁用"主动放弃了下发。结果：固件里那张"只有 `fe80::`"的旧表从此被冻结。

## 6. 休眠/唤醒时也关不掉

亮灭屏、WoW 挂起/恢复时，驱动会尝试关闭 NS Offload，同样因状态不一致而失败：

```
Failed to disable NS Offload
```

而 `gActiveModeOffload=1` 意味着即使亮屏，固件原生 NS Offload 也一直生效。

## 7. 结果：所有问"全局 IPv6"的 NS 在固件内被丢弃

现在固件的行为是：

| 收到的 NS 目标 | 固件处理 | APF / 内核能否看到 |
| --- | --- | --- |
| `fe80::…:bbcc` | 固件**直接代答 NA** | 看不到（但对方能收到 NA） |
| 全局 EUI-64 地址 | 不在表中 → **丢弃** | 看不到 |
| 全局临时地址 | 不在表中 → **丢弃** | 看不到 |
| 别人的地址（恰好同一 solicited-node 组播） | 丢弃 | 看不到 |

## 8. 为什么表现为"几分钟后才坏"

1. 刚连上时，手机会主动发出流量（向路由器发 NS 解析网关、出站连接等），路由器能从这些包里学习到手机全局地址对应的 MAC，邻居项处于 `REACHABLE` / `STALE`，IPv6 正常。
2. 随着邻居项老化（BE3600：`base_reachable_time` + `gc_stale_time=60s`），路由器需要**自己发 NS** 重新确认/解析手机的全局地址。
3. 这些 NS 被固件吞掉 → 路由器邻居项 `INCOMPLETE` → `FAILED` → 发往手机全局地址的下行包全部丢弃。
4. 手机侧地址、路由都正常，所以系统不认为断网，IPv4 也完全正常。
5. 关开 Wi-Fi 会重来一遍第 1 步，于是"暂时恢复"。

锁屏后进入 WoW 时，固件路径是唯一的收包路径，这也解释了为什么故障常出现在亮灭屏、休眠优化切换之后（但不是"一锁屏立刻断"——取决于路由器邻居项何时老化）。

## 9. 修复原理：`hostNSOffload=0`

在 INI 中静态关闭 NS Offload 后：

```
pmo_core_ns_offload_sanity: ns offload statically disable
pmo_configure_wow_sta: NS offload is disabled in INI enable WoW for NS
pmo_tgt_enable_arp_offload_req: vdev_id: 0: ARP offload 1 NS offload 0 ns_count 0
```

- 缓存阶段直接被静态开关拦住，不再缓存 `fe80::`；
- ARP Offload 下发时 NS 部分为 `0 / ns_count 0`，固件原生 NS Offload 不再启用；
- 所有 NS 交给 APFv6：本机地址由 APF 在芯片内代答（不唤醒 CPU），无关地址由 APF 丢弃。

这正是 Android 16 原本期望的状态，只是用"静态关闭"绕开了驱动"动态关闭"路径上的三个缺陷。

## 10. 对驱动/厂商的修复建议

任选其一即可根治：

1. `pmo_core_cache_ns_in_vdev_priv()` 在 `is_ns_offload_dynamic_disable` 为真时不缓存；
2. ARP Offload 下发路径（`pmo_tgt_enable_arp_offload_req` 打包 NS 部分时）同时检查动态禁用标志；
3. 动态禁用时主动向固件下发一次 `NS offload 0`，清除可能已存在的旧表；
4. 或者在 APF 支持 ND 代答的平台上，默认 `hostNSOffload=0`。
