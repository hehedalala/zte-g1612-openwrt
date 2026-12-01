# ZTE ZXHN G1612 OpenWrt 6.18.55 (v5-acp-idm) 最终成品备份

## 1. 硬件与性能实测
- **平台**：ZX279128S (双核 Cortex-A9 @ 1GHz, 256MB RAM) + MT7916AN (Wi-Fi 6 DBDC HE160)
- **核心特性**：
  - Cortex-A9 ACP 窗口 (`0x00a20000`) 开启，PCIe0 与 IDM 全链路硬件缓存一致性 (`dma-coherent`)
  - NPP IDM 硬件中断卸载 (`IRQ 29`, `GIC-0 70`) + PPE 硬件流卸载
  - 上游 `e2631-netune` 双核隔离（CPU0: `mt76-tx` + `IRQ 30` + `rps_cpus`；CPU1: `GMAC IRQ 28` + `IDM IRQ 29`）
  - 完整只读 `/rom`（修复所有 0600 配置文件并永久固化流卸载与双核调度，断电不丢）
- **千兆宽带 5G HE160 实测**：
  - 协商速率：2401.9 Mbps (2x2 HE160, MCS11)
  - 下载峰值：**1,127 Mbps**（持续 1,050–1,127 Mbps，完全吃满千兆 WAN 口）
  - 下行硬件卸载命中率：**98.61%**（零丢包、零 `rx_nomem`、零中断风暴）

## 2. 分区布局（Slot 1 双系统，保留原厂 Slot 0）
- `mtd5 (slot0, 0x2300000)`：原厂中兴固件（未改动）
- `mtd6 (owrt_kernel, 0x3980000, 4 MiB)`：`firmware/g1612-slot1-flash-v5-acp-idm.bin`
- `mtd7 (owrt_ubi, 0x3d80000, 18 MiB)`：UBI `ubi0_0` = `firmware/g1612-root-v5-acp-idm.squashfs`，`ubi0_1` = `rootfs_data` (UBIFS)

## 3. U-Boot 冷启动命令（亦为 STC15 单片机自动注入命令）
```
mw.l 0x00800628 0
watchdog disable
nand read 0x42000000 0x3980000 0x400000
bootz 0x42000000
```

## 4. STC15W408AS-35I-SOP20 焊接接线提醒
- `VCC` → G1612 主板 3.3V（与路由器同电源上电）
- `GND` → G1612 主板 GND
- `P3.0 (RXD, 脚 18)` → G1612 UART0 **TX**
- `P3.1 (TXD, 脚 19)` → G1612 UART0 **RX**
- 烧录设置：内部 IRC **11.0592 MHz**，115200 8N1
- 建议：焊接前先用杜邦线/飞线试通电冷启动一次，确认能自动进入 OpenWrt 后再固定热缩管。
