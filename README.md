# 红魔 11 Air Wi-Fi 下 IPv6 间歇性"假死"：WCN7861 NS Offload 脏缓存 bug

> **一句话**：Android 16 的 APFv6 接管 IPv6 邻居发现后，`qca_cld3_peach_v2` 驱动仍把**只含链路本地地址**的 NS Offload 表借 ARP Offload 下发给 WCN7861 固件，之后又无法更新/关闭它；固件于是在 APF 之前**静默丢弃所有询问本机全局 IPv6 地址的 NS**，路由器解析不到手机 → IPv6 下行全断，IPv4 完全正常。
>
> **修复（已实测）**：在 `WCNSS_qcom_cfg.ini` 中静态设置 `hostNSOffload=0`（root、可逆、不改分区）。

| 项目 | 内容 |
| --- | --- |
| 受影响设备 | 红魔 11 Air（NX799J），RedMagicOS 11.0.15MR1，Android 16 |
| 无线芯片 / 驱动 | Qualcomm WCN7861，`qca_cld3_peach_v2.ko`（qcacld-3.0 系） |
| 复现环境 | 小米 BE3600（RD15，固件 1.0.87），5 GHz Wi-Fi 7（11be / EHT160，未启用 MLO） |
| 对照设备 | Windows + Intel AX201、魅族 20：同 SSID 下 IPv6 全部正常 |
| 状态 | 根因已用双端抓包 + 驱动日志 + APF 计数器闭环验证；修复方案短期实测通过，**长期稳定性仍在观察** |

---

## 1. 症状

- 连 Wi-Fi 后约 **3–8 分钟**，IPv6 完全不通，IPv4 一切正常（米家等优先走 IPv6 的 App 最明显：转圈/加载失败）。
- 故障时 IPv6 **地址、前缀、默认路由都还在**，临时地址也会正常轮换。
- 切到移动数据再切回 / 关开 Wi-Fi → **暂时恢复**，几分钟后再次复发。
- 路由器侧：手机的全局 IPv6 邻居项变成 `INCOMPLETE` → `FAILED`；链路本地地址 `fe80::` 却始终可达。
- 同一 AP 下其他设备（Windows、魅族）完全正常。

## 2. 根因（简版）

```mermaid
sequenceDiagram
    participant IC as Android IpClient (APFv6)
    participant DRV as qca_cld3_peach_v2 驱动
    participant FW as WCN7861 固件
    participant AP as 路由器

    IC->>DRV: 安装 APFv6 程序（含 ND 代答）
    IC->>DRV: CMD_CONFIG_ND_OFFLOAD 0（动态禁用 NS Offload）
    Note over DRV: is_ns_offload_dynamic_disable = true
    DRV->>DRV: fe80:: 上线，仍被写入 vdev NS 缓存（bug①）
    IC->>DRV: DHCPv4 完成 → 启用 ARP Offload
    DRV->>FW: WMI_SET_ARP_NS_OFFLOAD：ARP 1 / NS 1 / ns_count 1（仅 fe80::）（bug②）
    Note over DRV: RA 到达，全局 IPv6 地址上线
    DRV--xFW: enable_ns_offload → status:4 中止，从不更新（bug③）
    DRV--xFW: 唤醒时 disable_ns_offload → 失败，从不关闭
    AP->>FW: 组播 NS：who has <全局 IPv6>?
    FW--xAP: 目标不在表里 → 静默丢弃，APF / 内核都看不到
    Note over AP: 邻居 INCOMPLETE → FAILED，IPv6 下行中断
```

为什么是"几分钟后"才坏、为什么重连能暂时恢复：刚连上时路由器通过手机**主动发出**的流量（手机发出的 NS / RA 交互）学习到手机地址，邻居项可用；等该项老化、路由器需要**自己发组播 NS 重新解析**时，NS 被固件吞掉，于是失败。重连会重置这一过程，所以只能撑几分钟。

完整逐毫秒的 bug 链、驱动日志、开源代码路径见 **[docs/bug-chain.md](docs/bug-chain.md)**。

## 3. 关键证据（简版）

故障现场，同一目标 MAC、同一组播地址：

| 路由器/电脑 → 手机 | 是否到达手机 `wlan0` / APF | 说明 |
| --- | --- | --- |
| ICMPv6 Echo → solicited-node 组播 MAC | **4/4 到达**（APF `PASSED_IPV6_ICMP +4`） | 空口、DTIM、芯片组播过滤都正常 |
| ICMPv6 **NS** → 同一组播 MAC，问全局地址 | **0/N 到达**（APF `TOTAL_PACKETS +0`） | **只有 NS 被固件吞掉** |
| Windows 问 `fe80::`（组播 NS） | 手机抓包看不到 NS，Windows 却**立刻收到 NA** | 固件原生 NS Offload 在 APF 之前直接代答了 `fe80::` |
| 路由器 → Windows 组播 NS | 正常（Windows NS Rx +3） | 路由器发包正常 |

修复后（`hostNSOffload=0`），手机处于 `Dozing` + WoW 挂起状态：

| 测试 | 修复前 | 修复后 |
| --- | --- | --- |
| 驱动下发 | `ARP offload 1 NS offload 1 ns_count 1` | `ARP offload 1 NS offload 0 ns_count 0` |
| Windows 无缓存 ping 手机临时/EUI-64 IPv6 | 100% 丢包 | **3/3、3/3** |
| 路由器删邻居后 `ping6`（强制组播 NS） | 100% 丢包，`FAILED` | **全部成功**，约 65 ms 内收到 NA，`REACHABLE` |
| APF 计数（1 个真实 NS + 1 个他机 NS + 2 个 Echo） | 全 0 | `NS_REPLIED_NON_DAD +1`、`NS_OTHER_HOST +1`、`PASSED_IPV6_ICMP +2`、`TOTAL +4`，精确闭合 |
| 手机出站 IPv6 / 米家 IPv6 HTTPS | 超时 | 正常（`HTTP 404` 即服务器已响应） |

详细数据见 **[docs/evidence.md](docs/evidence.md)**。

## 4. 修复方案

> [!IMPORTANT]
> 需要 root（本项目在 KernelSU 上验证）。所有方案都**不修改 `/vendor` 分区**，只用单文件 bind mount 覆盖配置。

| 方案 | 说明 | 状态 |
| --- | --- | --- |
| [临时验证脚本](fix/temporary/) | `apply.sh` 生成带 `hostNSOffload=0` 的 INI → bind mount → **卸载并重载 Wi-Fi 驱动**；`revert.sh` 一键还原。重启即失效 | ✅ 已实测 |
| [KernelSU / Magisk 模块](fix/kernelsu-module/) | `post-fs-data` 时从**当前系统原版 INI** 动态生成补丁版并挂载（不打包旧 INI，避免 OTA 后被覆盖）；早于 WLAN 子系统初始化读取 INI，无需开机重载驱动 | ✅ 开机首次生效已实测（v0.1.2 移除了多余的开机重载；长期稳定性观察中） |

关键点：

1. **热更新配置时仅靠关开 Wi-Fi 不够**：驱动只在初始化/加载时解析 INI，系统已开启后单纯 `svc wifi disable/enable` 会复用内存旧配置，因此临时脚本需要 `rmmod` + `insmod`。而在开机阶段，`post-fs-data` 早于 WLAN 拉起（`wpss_boot`），挂载后首连即可直接读到新 INI。
2. **`hostNSOffload=0` 必须写在 `END` 行之前**，INI 解析器遇到 `END` 即停止。
3. 生效判据（`/data/vendor/wifi/wlan_logs/host_driver_logs_current.txt`）：
   ```
   pmo_core_ns_offload_sanity: ns offload statically disable
   pmo_tgt_enable_arp_offload_req: vdev_id: 0: ARP offload 1 NS offload 0 ns_count 0
   pmo_configure_wow_sta: NS offload is disabled in INI enable WoW for NS
   ```

自查是否中招、如何复现，见 **[docs/diagnosis.md](docs/diagnosis.md)**。

## 5. 副作用评估

- **IPv4 / ARP Offload**：不受影响（仍是 `ARP offload 1`）。
- **续航**：IPv6 NS 改由芯片内 APFv6 代答 / 丢弃，实测 WoW 唤醒计数 `ns:0 na:0`，不唤醒主 CPU。极少数 APF 放行给内核的 NS（如 DAD）可能唤醒一次，正常家庭网络几乎无感。
- **一个被暴露出来的系统小瑕疵**：系统原版 APFv6 代答的 NA 带 `R`（Router）标志（`Flags [router, solicited, override]`）。这不是本修复引入的，修复前只是被固件吞掉没机会发出来。路由器/Windows 都正常接受，NA 的 `R` 位也不会让别人把手机当网关；只有在严格 RA-Guard / ND 检查的企业网络里可能触发告警。
- **能力边界**：不能解决另一类偶发问题——运营商 PPPoE 短时间内多次轮换前缀后 `::/0` 默认路由丢失（与本 bug 无关，单独记录）。

## 6. 排除过的方向

| 怀疑方向 | 结论 |
| --- | --- |
| 米家 / DNS / AdGuard Home / 代理（v2rayTun、ProxyPin） | 排除：root 绑定 `wlan0` 直接测试同样失败，IPv4 同时正常 |
| 临时地址未刷新 | 排除：故障期间临时地址正常轮换 |
| 信号弱 / 速率 | 排除：RSSI 约 -27～-50 dBm |
| 路由器不发 NS / 不发 RA | 排除：路由器无线口抓到正确组播 NS；RA 周期正常 |
| 芯片组播过滤（`gMCAddrListEnable`）、硬件过滤（`gHwFilterMode`）、运行时 PM | 分别临时关闭后仍复发，排除 |
| 路由器组播 / IGMP / MLD snooping | 同一组播 MAC 的 Echo 能到达手机，只有 NS 不行，排除 |

## 7. 免责声明

- 这是个人排查记录，非厂商确认。驱动为闭源二进制，文中引用的 qcacld-3.0 开源代码路径用于**解释**观察到的日志，厂商版本可能有差异；结论以实际日志和抓包为准。
- root、bind mount、重载驱动均有风险，请自行承担。文中 SSID、MAC、IPv6 前缀已脱敏（使用 `2001:db8::/32` 文档前缀）。
- 欢迎同型号 / 同平台（WCN7861、`peach_v2`、其他骁龙 8 Elite 机型）用户提交 Issue 反馈是否复现。

## License

文档采用 [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)，脚本采用 MIT，见 [LICENSE](LICENSE)。
