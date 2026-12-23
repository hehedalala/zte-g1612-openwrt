# ZTE ZXHN G1612 / G1660 OpenWrt 6.18.55（免单片机原生冷启动）

面向 **中兴 ZXHN G1612（128 MB 闪存）** 与 **中兴 ZXHN G1660（256 MB 闪存）** 的 OpenWrt 6.18.55 完整固件与内核补丁：

- **免单片机原生冷启动**：G1612 仅钳掉主板正面 2 颗 Board ID 上拉电阻（`vid=54 → 34`）并刷入 G1660 同签名 `U-Boot 2021.01` 即可用原生 `saveenv` 永久直进 OpenWrt；G1660 **免拆机改电阻**，零侵入装入高 128 MB 空闲区并保留原厂双系统。
- **超大容量 `/overlay`**：G1612 可用 **82.2 MB**，G1660 可用 **82.7 MB**；G1612 同步修复 3 颗物理 LED（`GPIO 8/41/60`）与精简双物理网口（`lan1` + `wan`）。
- **千兆满血无线**：集成 Cortex-A9 **ACP 缓存一致性 DMA** + **NPP IDM 硬件中断卸载** + **PPE 硬件流卸载** + 双核中断隔离，5G HE160 实测峰值 **1,127 Mbps**，下行硬件卸载命中率 **98.61%**。
- **SPI-NAND 闪存写入修复**：内核已合入 [spi-zx.c](kernel-patches/spi-zx.c) PIO 关中断保护与欠载/过载错误检测，以及 [skyhigh.c](kernel-patches/skyhigh.c) `update_cache_variants` 修复。

---

## 一、硬件规格与实测性能

| 项目 | G1612（128 MB） | G1660（256 MB） |
|---|---|---|
| SoC / 内存 | ZX279128S（双核 Cortex-A9 @ 1 GHz，无 VFP）/ 256 MB RAM | 同左 |
| 无线芯片 | MediaTek MT7916AN（Wi-Fi 6 DBDC，2.4G HE40 + 5G HE160） | 同左 |
| 闪存芯片 | SkyHigh 128 MB SPI-NAND | Winbond 256 MB SPI-NAND |
| 硬件改动 | 钳掉 2 颗上拉电阻（`GPIO 62` + `GPIO 43`） | **免拆机、零侵入** |
| `/overlay` 可用空间 | **82.2 MB**（UBIFS） | **82.7 MB**（UBIFS，保留原厂双系统） |
| 5G HE160 实测下载 | 握手 2401.9 Mbps，持续 **1,050–1,127 Mbps**（硬件卸载命中率 **98.61%**） | 同左 |

---

## 二、仓库目录

```text
├── firmware/
│   ├── g1612-max-v6-led.uImage           # G1612 满血内核（ACP+IDM+LED+2网口+SPI闪存修复）
│   ├── g1612-max-v6-led.dts / .dtb       # G1612 设备树源码与编译产物
│   ├── g1660-flash-v6.uImage             # G1660 满血内核（高128MB零侵入版+SPI闪存修复）
│   ├── g1660-flash-v6.dts / .dtb         # G1660 设备树源码与编译产物
│   ├── g1660_full_boot.bin               # G1660 原厂签名 secondboot + U-Boot 2021.01
│   ├── g1612-root-v5-acp-idm.ubi         # G1612 专用 UBI 根文件系统镜像（含 rootfs + rootfs_data 卷，直接刷入 owrt_ubi）
│   └── g1612-root-v5-acp-idm.squashfs    # 通用只读 SquashFS rootfs（G1612 / G1660 共用）
├── docs/
│   └── g1612_vid34_resistor_mod.jpg      # G1612 改 vid=34 电阻位置实拍标注图
├── kernel-patches/
│   ├── skyhigh.c                         # SkyHigh SPI-NAND update_cache_variants reset 修复（PR #16）
│   ├── spi-zx.c                          # ZX279128S QSPI PIO 关中断保护与 TX_UNDERRUN/RX_OVERRUN 错误检测修复
│   ├── zx279128s.c                       # Cortex-A9 ACP 窗口初始化
│   └── zte-eth/                          # 以太网 + PPE + 中断式一致 DMA IDM 驱动
└── SHA256SUMS.txt                        # 所有固件与补丁的 SHA-256 校验值
```

---

## 三、G1612（128 MB）一步到位刷机教程

> **风险提示**：刷机前建议在原厂 U-Boot 下备份 `bootloader`、`tag`、`wifi` 分区；操作前请核对 `SHA256SUMS.txt`。

### 第 1 步：钳掉 2 颗 Board ID 上拉电阻（`vid=54 → 34`）
拆开屏蔽罩，找到主芯片（ZXIC）左侧红框标出的两颗贴片电阻（`GPIO 62` 与 `GPIO 43` 的 3.3V 上拉电阻），用斜口钳/镊子直接夹掉即可（**无需补焊接地，背面已有原厂下拉电阻**）：

![G1612 改 vid=34 电阻位置](docs/g1612_vid34_resistor_mod.jpg)

### 第 2 步：刷入 `U-Boot 2021.01` + `rootfs` + `kernel`
电脑设静态 IP `192.168.1.2/24`，网线直连 G1612 任意网口，在 `firmware/` 目录开启 TFTP 服务（UDP 69），接好 3.3V TTL 串口（`115200 8N1`，仅接 `GND/TX/RX`，不接电源）。

1. 上电在原厂 U-Boot 倒计时按回车进入 `=>`，刷入 G1660 `U-Boot 2021.01` 并清旧环境变量：
```text
setenv ipaddr 192.168.1.1
setenv serverip 192.168.1.2
tftp 0x44000000 g1660_full_boot.bin
nand erase 0x0 0x100000
nand write 0x44000000 0x0 0xe0000
nand erase 0x180000 0x20000
reset
```
2. 重启后串口应打印 `product_vid = 34`、`94200008 : 555ffff`、`skyhigh SPI NAND was found. 128 MiB`。在 `U-Boot 2021.01` 倒计时按空格进入 `=>`，**先关 D-cache**，再刷入固件并清空 97 MB `plugin_data`：
```text
dcache off
setenv ipaddr 192.168.1.1
setenv serverip 192.168.1.2

# 1) 刷入 UBI 格式 rootfs 到 owrt_ubi (0x0b00000)
#    注意：owrt_ubi 需要带 rootfs + rootfs_data 卷的 UBI 镜像（.ubi），不能直接写入 raw .squashfs
tftp 0x44000000 g1612-root-v5-acp-idm.ubi
nand erase 0x0b00000 0x1000000
nand write 0x44000000 0x0b00000 0x740000

# 2) 刷入内核到 owrt_kernel (0x1b00000)
tftp 0x44000000 g1612-max-v6-led.uImage
nand erase 0x1b00000 0x400000
nand write 0x44000000 0x1b00000 0x380000

# 3) 清空 97 MB plugin_data (0x1f00000 ~ 0x8000000)
nand erase 0x1f00000 0x6100000
```

> **提示**：如需自行从 `g1612-root-v5-acp-idm.squashfs` 重新打包 `g1612-root-v5-acp-idm.ubi`，使用 `ubinize -m 2048 -p 128KiB -s 2048 -O 2048` 并配置 `vol_id=0`（`static`, `rootfs`）与 `vol_id=1`（`dynamic`, `rootfs_data`, `vol_size=4MiB`, `vol_flags=autoresize`）。
> **内存说明**：改电阻 `vid=54 → 34` 后 U-Boot 会按 G1660 ID 显示 `DRAM: 512 MiB`，但 G1612 实际物理颗粒为 **256 MB**（高 256 MB 为低 256 MB 镜像）。DTS 必须保持 `reg = <0x40000000 0x10000000>`，切勿改为 `0x20000000`。

### 第 3 步：写入永久冷启动环境变量并重启
在 `=>` 确认处于 `dcache off` 后依次执行（切勿漏掉 `dcache off;` 和 `0x5f716db0`）：
```text
dcache off
setenv bootargs console=ttyAMA0,115200n8 earlycon e2631.storage.autoadopt=0 zx279128s_eth.wifi_offload=1 ubi.mtd=owrt_ubi ubi.mtd=plugin_data ubi.block=0,0 root=/dev/ubiblock0_0 rootfstype=squashfs rootwait
setenv bootcmd 'dcache off; mw.l 0x00800628 0; nand read 0x44000000 0x1b00000 0x400000; cp.b 0x5f716db0 0x45000000 0x8000; mw.l 0x94200004 0x00effeff; mw.l 0x9420000c 0x003e3f85; gpiotest dir 21 out; gpiotest value 21 1; gpiotest dir 51 out; gpiotest value 51 1; gpiotest dir 10 out; gpiotest value 10 1; gpiotest dir 55 out; gpiotest value 55 0; sleep 1; gpiotest value 55 1; bootm 0x44000000 - 0x45000000'
saveenv
reset
```

### 第 4 步：格式化并启用 82.2 MB `/overlay`、精简双物理网口
进入 OpenWrt 串口（或 `ssh root@192.168.10.1`，默认无密码，请及时 `passwd`）执行：
```sh
# 1) 格式化 mtd6 (plugin_data) 为 82.2 MB UBIFS /overlay
ubidetach -m 6 2>/dev/null
ubiformat /dev/mtd6 -y
ubiattach -m 6 -d 1
ubimkvol /dev/ubi1 -N userdata -m

# 2) 将 fstab extroot 指向 /dev/ubi1_0 并复制当前配置后重启
uci set fstab.e2631_extroot.device='/dev/ubi1_0'
uci set fstab.e2631_extroot.enabled='1'
uci commit fstab
mount -t ubifs /dev/ubi1_0 /mnt && cp -a /overlay/. /mnt/ && sync && umount /mnt
sync && reboot
```
重启后确认 `df -h /overlay` 显示 `/dev/ubi1_0  82.2M`，再执行：
```sh
# 3) 开启 Wi-Fi 6 自启、清理多余虚口 lan2/lan3（仅保留 lan1 + wan）、屏蔽失效 sanechips 源
rm -f /etc/e2631-wifi-noautoload
uci del_list network.@device[0].ports='lan2' 2>/dev/null
uci del_list network.@device[0].ports='lan3' 2>/dev/null
uci commit network
sed -i 's/"lan1",/"lan1"/; /"lan2"/d; /"lan3"/d' /etc/board.json
sed -i 's/lan1 lan2 lan3/lan1/g' /etc/board.d/02_network 2>/dev/null
sed -i '/sanechips/d' /etc/apk/repositories.d/distfeeds.list
/etc/init.d/rpcd restart
```
> **5G HE160 提示**：中国区 160 MHz 涉及 52–64 雷达信道，开机按法规需静默检测 60 秒才广播 5G；希望秒出 5G 可将 `wireless.radio1.htmode` 改为 `HE80`（信道 36 或 149）。

---

## 四、G1660（256 MB）零侵入一步到位刷机教程

G1660 原厂自带 `U-Boot 2021.01`，**免拆机改电阻、不动低 128 MB 原厂双系统**，随时可在 U-Boot 执行 `run bootcmd_stock` 回切原厂。

### 第 1 步：TFTP 刷入高 128 MB 并配置自启动
电脑设静态 IP `192.168.1.2/24`，在 `firmware/` 开 TFTP，串口（`115200 8N1`）进入 U-Boot `=>` 执行：
```text
setenv ipaddr 192.168.1.1
setenv serverip 192.168.1.2

tftp 0x44000000 g1660-flash-v6.uImage
nand erase 0x8000000 0x400000
nand write 0x44000000 0x8000000 0x380000

tftp 0x44000000 g1612-root-v5-acp-idm.squashfs
nand erase 0x8400000 0x1400000
nand write 0x44000000 0x8400000 0x6c0000

nand erase 0x9800000 0x6400000

setenv bootargs console=ttyAMA0,115200n8 earlycon e2631.storage.autoadopt=0 zx279128s_eth.wifi_offload=1 ubi.mtd=owrt_ubi ubi.mtd=plugin_data ubi.block=0,0 root=/dev/ubiblock0_0 rootfstype=squashfs rootwait
setenv bootcmd_stock 'zxboot'
setenv bootcmd 'mw.l 0x00800628 0; nand read 0x44000000 0x8000000 0x400000; cp.b 0x4f716db0 0x43000000 0x8000; bootm 0x44000000 - 0x43000000'
saveenv
reset
```

### 第 2 步：格式化 82.7 MB `/overlay` 并开启 Wi-Fi
进入 OpenWrt 后执行：
```sh
PART=$(awk -F: '/"plugin_data"/{gsub(/mtd/,"",$1); print $1}' /proc/mtd)
ubidetach -m "$PART" 2>/dev/null
ubiformat /dev/mtd"$PART" -y
ubiattach -m "$PART" -d 1
ubimkvol /dev/ubi1 -N userdata -m
mount -t ubifs ubi1_0 /mnt && df -h /mnt && umount /mnt
sync && reboot
```
重启后执行：
```sh
rm -f /etc/e2631-wifi-noautoload
sed -i '/sanechips/d' /etc/apk/repositories.d/distfeeds.list
```

---

## 五、SPI-NAND 闪存 Bug 修复与稳定性说明

针对 ZX279128S 在 PIO 模式下访问 SPI-NAND 偶发数据损坏 / UBIFS 触发只读（`error -117`）的问题，本仓库已完成以下修复与防护：

1. **内核驱动修复（[kernel-patches/skyhigh.c](kernel-patches/skyhigh.c) + [kernel-patches/spi-zx.c](kernel-patches/spi-zx.c)，已合入 `g1612-max-v6-led.uImage` 与 `g1660-flash-v6.uImage`）**：
   - **`skyhigh.c`（根治 512 字节 `0xFF` 丢页问题，参考上游 PR #16）**：将 `update_cache_variants` 的两条变体从 `0x34`（`reset=false`）改为 `0x32/0x02` Program Load（`reset=true`），彻底解决 SkyHigh S35ML01G301（ID `01:15`）在 UBIFS/JFFS2 混合写入与 GC 压力下偶发页首 512 字节变 `0xFF` 导致的损坏与只读；
   - **`spi-zx.c`**：在 PIO 数据传输期间使用 `local_irq_save()` 关本地中断并增加 `wmb()` 屏障，避免 64 字节 TX FIFO 被中断抢占导致欠载丢页；补全 `TX_UNDERRUN / RX_OVERRUN / WDOG_OVERRUN` 状态检查。
2. **大文件落盘与日常使用建议**：
   - 写入大体积文件时建议使用 `dd bs=64k conv=fsync` 落盘，并通过 `echo 3 > /proc/sys/vm/drop_caches && sha256sum` 做回读校验；
   - 将高频写入的缓存、运行日志等目录放到 `/tmp` 内存盘；
   - U-Boot 2021.01 刷写、读取 SPI-NAND 或执行 `saveenv` 前务必保持 `dcache off`。
3. **如果 `/overlay` 意外触发 UBIFS 只读（`ro`）如何快速自救**：
   ```sh
   # 1) 重启恢复 rw 挂载后，全盘扫描找出损坏文件
   echo 3 > /proc/sys/vm/drop_caches
   find /overlay/upper -type f | while read f; do cat "$f" >/dev/null 2>&1 || echo "BAD: $f"; done
   # 2) 对损坏的系统库/软件包直接重装即可（例如 apk fix --reinstall libcurl4）
   ```

---

## 六、引用与致谢

1. **[Zlion-Y/zte-e2631-openwrt](https://github.com/Zlion-Y/zte-e2631-openwrt)**：核心上游平台支持、PPE/PPPoE 硬件卸载、Cortex-A9 ACP 一致性 DMA、NPP IDM 硬件中断卸载与 `e2631-netune` 双核调度。
2. **ZX279128S 驱动与逆向贡献者**：Navid Ghahremani、Sheldon Qi、Stefan Dösinger、`celeron633/ZX279127S-Reverse` 及 `zte-e2631-openwrt` 社区贡献者。
3. **[OpenWrt](https://openwrt.org/)** 与 **[openwrt/mt76](https://github.com/openwrt/mt76)**。

---

## 七、免责声明

本项目仅供学习与技术交流，拆机改电阻与刷机存在硬件损坏风险，请务必提前备份原厂 `bootloader` / `tag` / `wifi` 分区并自行承担操作风险。
