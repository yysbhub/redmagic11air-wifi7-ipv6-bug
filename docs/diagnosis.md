# 自查：我是不是遇到了同一个 bug？

需要 root shell（`adb shell su`）。以下命令均为只读。

## 1. 症状确认

```sh
# IPv4 正常？
ping -I wlan0 -c 3 223.5.5.5
# IPv6 不通？
ping6 -I wlan0 -c 3 2400:3200::1
# 地址和默认路由都还在？
ip -6 addr show dev wlan0 scope global
ip -6 route show table wlan0 | grep default
```

IPv4 通、IPv6 不通，且全局地址与 `default via fe80::…` 都存在 → 符合本问题（"类型 B"）。

如果是**没有 `default` 路由**，那是另一类问题（例如运营商快速轮换前缀后默认路由丢失），本修复不适用。

## 2. 驱动日志特征

```sh
LOG=/data/vendor/wifi/wlan_logs/host_driver_logs_current.txt
grep -E "ARP offload 1 NS offload|ns offload dynamically disable|Failed to enable ns offload|Failed to disable NS Offload" "$LOG" | tail -n 20
```

中招特征：

```
pmo_tgt_enable_arp_offload_req: vdev_id: 0: ARP offload 1 NS offload 1 ns_count 1
hdd_enable_ns_offload: ns offload dynamically disable
Failed to enable ns offload; status:4
```

即：**`NS offload 1` 且 `ns_count` 很小（通常 1）**，同时存在"动态禁用"导致的 `status:4`。

## 3. APF 计数器

```sh
dumpsys network_stack | grep -A 30 "APF packet counters"
```

故障时让另一台设备（或路由器）去 ping 手机的全局 IPv6 地址，前后对比：如果 `TOTAL_PACKETS` 完全不变，说明连 NS 都没到达 APF。

## 4. 路由器侧（OpenWrt）

```sh
ip -6 neigh show dev br-lan | grep -i <手机MAC>
```

全局地址显示 `FAILED` / `INCOMPLETE`，而 `fe80::` 正常 → 符合。

决定性测试（路由器上）：

```sh
# 删除手机临时地址的邻居项，强制路由器发组播 NS 重新解析
ip -6 neigh del <手机全局地址> dev br-lan
ping6 -c 3 -I br-lan <手机全局地址>
```

中招时 100% 丢包；修复后立即恢复。

## 5. 驱动 INI 路径

本机：

```
/vendor/etc/wifi/peach_v2/WCNSS_qcom_cfg.ini
(/vendor/firmware/wlan/qca_cld/peach_v2/WCNSS_qcom_cfg.ini 指向它)
驱动模块：/vendor_dlkm/lib/modules/qca_cld3_peach_v2.ko
```

其他机型路径可能不同，可以这样找：

```sh
lsmod | grep -i cld
find /vendor /odm -name "WCNSS_qcom_cfg.ini" 2>/dev/null
strings /vendor_dlkm/lib/modules/qca_cld3_*.ko | grep -x hostNSOffload
```

最后一条有输出说明该驱动支持这个 INI 键。
