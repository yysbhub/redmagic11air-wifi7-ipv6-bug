# 实验证据

> 地址已脱敏：前缀 `2001:db8:1:2::/64`；手机 MAC `02:00:00:aa:bb:cc`；路由器 LAN 链路本地 `fe80::1`；Windows 对照机 `2001:db8:1:2::w`（示意）。

## 1. 环境

| 角色 | 设备 | 备注 |
| --- | --- | --- |
| 受测手机 | 红魔 11 Air NX799J，Android 16，RedMagicOS 11.0.15MR1 | WCN7861，`qca_cld3_peach_v2.ko`，KernelSU root |
| 路由器 | 小米 BE3600（RD15，1.0.87，OpenWrt 18.06 / IPQ5312 / Linux 5.4） | 5 GHz：ch36，11be EHT160，MLO 关闭，`multicast_flood=1`，IGMP/MLD snooping 关闭，DTIM 1 |
| 对照 1 | Windows，Intel Wi-Fi 6 AX201 | 同 SSID，IPv6 正常 |
| 对照 2 | 魅族 20 | 同 SSID，IPv6 正常 |

所有手机侧测试用 root 直接绑定 `wlan0`（`ping6 -I wlan0`、`curl --interface wlan0`），绕开代理/VPN；抓包一律 `tcpdump -p`（不开混杂模式）。

## 2. 故障现场的"分组手术"（修复前）

故障期间路由器上手机临时地址邻居项为 `FAILED`。在**同一时刻、同一目标 MAC** 上对比不同 ICMPv6 类型：

| # | 发送方 → 目标 | 包类型 | 手机 `wlan0` 抓包 | APF 计数 | 结论 |
| --- | --- | --- | --- | --- | --- |
| 1 | 路由器 → Windows | 组播 NS | — | Windows `Neighbor Solicitations Rx` 60→63 | 路由器空口发送正常 |
| 2 | 路由器 → `33:33:ff:xx:xx:xx`（手机临时地址 solicited-node） | ICMPv6 Echo（Type 128） | 收到 | `PASSED_IPV6_ICMP +N` | 空口、DTIM、芯片组播 MAC 过滤正常 |
| 3 | 路由器 → `33:33:ff:aa:bb:cc`（EUI-64 solicited-node） | ICMPv6 Echo | 收到 | `PASSED_IPV6_ICMP +N` | 同上，合计 4/4 |
| 4 | 路由器 / Windows → 同上两个组播 MAC | **NS（Type 135）**，目标为临时地址 / EUI-64 地址 / 同组播段非本机地址 | **0/N** | **`TOTAL_PACKETS +0`** | NS 在 APF 之前被丢弃 |
| 5 | Windows（无邻居缓存）→ `fe80::…:bbcc` | 组播 NS（经 `ping -6 fe80::…%if`） | **看不到 NS** | 无变化 | 但 Windows **立刻收到 NA** 并学到手机 MAC，ping 2/2 成功 → 固件原生 NS Offload 直接代答 |

第 2/3 行与第 4 行唯一的区别是 ICMPv6 类型，排除了空口、组播过滤、路由器转发等所有下层原因；第 5 行证明固件里确实有一张只含 `fe80::` 的 NS Offload 表在工作。

## 3. 驱动日志对照

修复前（每次连接都出现）：

```
hdd_enable_ns_offload: ns offload dynamically disable
pmo_tgt_enable_arp_offload_req: vdev_id: 0: ARP offload 1 NS offload 1 ns_count 1
Failed to enable ns offload; status:4
Failed to disable NS Offload
```

修复后（`hostNSOffload=0`，重载驱动）：

```
pmo_configure_wow_sta: NS offload is disabled in INI enable WoW for NS
pmo_core_ns_offload_sanity: ns offload statically disable
pmo_tgt_enable_arp_offload_req: vdev_id: 0: ARP offload 1 NS offload 0 ns_count 0
```

## 4. 修复后验证

测试时手机状态：`mWakefulness=Dozing`，驱动日志中持续出现 `WOW Suspend`。

### 4.1 Windows → 手机（Windows 无邻居缓存，必然先发组播 NS）

| 目标 | 结果 | Windows 邻居表 |
| --- | --- | --- |
| 手机临时地址 | 3/3，98–459 ms | `Reachable` |
| 手机 EUI-64 地址 | 3/3，94–299 ms | `Reachable` |
| 同 solicited-node 组播的**非本机**地址 | 超时（预期） | `Unreachable` |

路由器无线口抓包可见手机回复的 NA。

### 4.2 路由器删除邻居后重新解析

```sh
ip -6 neigh del <手机临时地址> dev br-lan
ping6 -c 3 -W 1 -I br-lan <手机临时地址>
```

- 3/3 成功（76–130 ms），重复一次 2/2 成功；
- 路由器无线口：组播 NS 发出后约 **65 ms** 收到手机 NA；
- 邻居项恢复 `REACHABLE`。

### 4.3 APF 计数精确闭合

单次触发：路由器 1 个真实 NS + 2 个 Echo，Windows 1 个他机 NS：

```
DROPPED_IPV6_NS_REPLIED_NON_DAD : 14 -> 15 (+1)   # APF 在芯片内代答
DROPPED_IPV6_NS_OTHER_HOST      :  1 ->  2 (+1)   # 非本机目标，APF 丢弃
PASSED_IPV6_ICMP                : 27 -> 29 (+2)   # Echo 放行给内核
TOTAL_PACKETS                   : 336 -> 340 (+4) # 1 + 1 + 2 = 4
```

值得注意：路由器收到了手机 NA，但手机 `wlan0` 抓包里**看不到**这个 NS——NA 是 APFv6 在芯片内直接发出的，没有唤醒主 CPU。

### 4.4 出站与业务

```
ping6 -I wlan0 -c 3 2400:3200::1          → 3/3，49–87 ms
curl -6 --interface wlan0 https://api.io.mi.com/ → HTTP 404，0.077 s（服务器已响应）
```

### 4.5 唤醒计数

内核日志中 WoW 唤醒原因统计：`ns:0 na:0`，即 NS/NA 未导致主 CPU 唤醒。

### 4.6 长时间观察

修复后监控脚本（约 5 秒一次采样）连续约 42 分钟 `ipv4=ok ipv6=ok`；修复前同一环境通常 3–8 分钟内必然复发。期间唯一一次中断经查是路由器 5 GHz 全局信标中断（多台设备同时掉线，与本 bug 无关），重连后修复仍然有效。

> [!NOTE]
> 42 分钟只能说明"因果确认 + 初步验证通过"，不能当作长期稳定的结论。欢迎提交多日观察数据。

## 5. 无效的尝试（均已还原）

| 尝试 | 方法 | 结果 |
| --- | --- | --- |
| 关闭运行时 PM | `wlan0` `power/control` 从 `auto` 改 `on` | 仍失败 |
| `gHwFilterMode=0` | bind mount INI + 重载驱动 | 约 11 分钟后仍失败 |
| `gMCAddrListEnable=0` | bind mount INI + 重载驱动 | 仍复发 |
| 只关开 Wi-Fi 让 INI 生效 | `svc wifi disable/enable` | INI **不会**重新解析，必须 `rmmod`/`insmod` |
