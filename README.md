# ZTE ZXHN G1612（电信版）OpenWrt 6.18.55 完整移植与无人值守冷启动方案

面向 **中兴 ZXHN G1612（中国电信版 / UNI）** 的 OpenWrt 6.18.55 固件、内核补丁、大容量扩展分区（38.4 MB 可用 `/overlay`）以及基于**单颗裸片 STC15W408AS-35I-SOP20 单片机**的自动冷启动引导方案。

- **安全双系统**：保留原厂 `slot0`（不动 `bootloader` / `tag` / `wifi` / `slot0`），OpenWrt 安装在 `slot1`（`owrt_kernel` + `owrt_ubi`）+ `plugin_data`（48 MB extroot）。
- **千兆满血无线**：集成上游 Cortex-A9 **ACP 缓存一致性 DMA** + **NPP IDM 硬件中断卸载** + **PPE 硬件流卸载** + **双核中断隔离**，5G HE160 实测峰值 **1,127 Mbps**（完全跑满千兆 WAN 口），下行硬件卸载命中率 **98.61%**。
- **超低成本自动冷启动**：因中兴原厂 U-Boot 开启了 Secure Boot，直接冷启动默认进入原厂 `slot0`；本方案**仅使用一颗裸 IC 单片机（STC15W408AS-35I-SOP20）**，通过 4 根飞线监听串口自动截获 U-Boot 并加载 `slot1` OpenWrt，完成后串口切高阻进入 `<1 μA` 深度休眠。

---

## 一、适用硬件与实测性能

| 项目 | 参数 / 实测结果 |
|---|---|
| 适用型号 | **中兴 ZXHN G1612（电信版 / UNI）** |
| SoC / 内存 / 闪存 | ZX279128S（双核 Cortex-A9 @ 1 GHz）/ 256 MB RAM / 128 MB SPI-NAND |
| 无线芯片 | MediaTek MT7916AN（Wi-Fi 6 DBDC，2×2 HE40 + 2×2 HE160） |
| 5G HE160 实测下载 | 握手 2401.9 Mbps，持续 **1,050 – 1,127 Mbps**（吃满千兆口） |
| 下行硬件卸载命中率 | **98.61%**（PPE + IDM 硬件快路径，零丢包、零中断风暴） |
| 双核负载（1.1 Gbps） | CPU0 48–59%（`mt76-tx` + Wi-Fi IRQ 30 + RPS），CPU1 85–98%（GMAC IRQ 28 + IDM IRQ 29） |
| 可用软件安装空间 | **38.4 MB UBIFS `/overlay`**（含透明压缩，实际可装约 60–80 MB 软件包） |

---

## 二、仓库目录说明

```text
├── firmware/
│   ├── g1612-slot1-flash-v6-openclash.bin         # 【推荐】最新内核（ACP + IDM + 48MB extroot + OpenClash 内核符号）
│   ├── g1612-slot1-flash-v5-acp-idm-extroot.bin   # 48MB extroot 版内核（无 OpenClash 符号）
│   ├── g1612-slot1-acp-idm-extroot.dts / .dtb     # extroot 设备树源码与编译产物
│   ├── g1612-slot1-flash-v5-acp-idm.bin           # 基础版内核（plugin_data 只读，使用 5.6MB 内置 overlay）
│   ├── g1612-slot1-acp-idm.dts / .dtb             # 基础版设备树
│   ├── g1612-root-v5-acp-idm.squashfs             # 完整只读 rootfs（含 LuCI、双核 netune、硬件流卸载默认开启）
│   └── g1612-slot1-ram-v2.bin                     # TFTP 内存版 initramfs（首次刷机/救援用）
├── openclash-bundle/                              # 【一键安装包】OpenClash + 12 个内核模块 + Mihomo ARMv5 软浮点核心
│   ├── kmods/                                     # 预编译好的 6.18.55 内核模块（tun/tproxy/socket/diag/conntrack-netlink）
│   ├── luci-app-openclash-0.48.002.apk            # OpenClash LuCI 安装包
│   ├── clash_meta                                 # Mihomo Meta v1.19.34 (ARMv5 软浮点 + UPX-LZMA 压缩至 15.4MB)
│   └── install_openclash.sh                       # 全自动一键安装与坑点修复脚本
├── adblock-bundle/                                # 【一键安装包】LuCI DNS AdBlock 广告拦截面板
│   ├── files/                                     # LuCI 视图、菜单、ACL 与 ucode RPC 后端
│   └── install_adblock.sh                         # 一键安装脚本
├── kernel-patches/
│   ├── zx279128s.c                                # Cortex-A9 ACP 窗口初始化 (0x00a20000)
│   └── zte-eth/                                   # ZX279128S 以太网 + PPE + 中断式一致 DMA IDM 驱动
├── scripts/
│   ├── tftp_home_boot.py                          # 通过串口 + TFTP 引导内存版 initramfs 的辅助脚本
│   ├── uboot_flash_home.py                        # 串口自动截获 U-Boot 引导 slot1 OpenWrt 的脚本
│   └── fl_v5.sh                                   # 刷写 owrt_ubi 并做 SHA-256 回读校验的脚本
├── stc15/
│   ├── stc15_g1612_autoboot_sdcc.c                # STC15W408AS 自动冷启动源码（SDCC，v2 实时等 read: OK + 推挽 TX）
│   ├── stc15_g1612_autoboot.c                     # Keil C51 参考源码
│   └── stc15_g1612_autoboot.hex                   # 已编译的 Intel HEX 成品（IRC 11.0592 MHz）
└── SHA256SUMS.txt                                 # 所有固件、核心与 HEX 的 SHA-256 校验值
```

---

## 三、SPI-NAND 分区布局（128 MB）

| 分区 | 起始地址 | 大小 | 名称 | 说明 |
|---|---|---|---|---|
| `mtd0` | `0x0000000` | 2 MiB | `bootloader` | 原厂引导（只读，切勿修改） |
| `mtd9` | `0x0200000` | 1 MiB | `others` | U-Boot 环境/启动标记（只读） |
| `mtd1` | `0x0300000` | 2 MiB | `tag` | 硬件 MAC / SN（只读，刷机前务必备份） |
| `mtd2` | `0x0500000` | 2 MiB | `wifi` | MT7916 校准 EEPROM（只读，刷机前务必备份） |
| `mtd3` | `0x0700000` | 4 MiB | `usercfg` | 原厂配置（只读） |
| `mtd4` | `0x0b00000` | 24 MiB | `framework` | 原厂插件框架（只读） |
| `mtd5` | `0x2300000` | 22.5 MiB | `slot0` | **原厂电信固件（只读保留，救砖后路）** |
| `mtd6` | `0x3980000` | 4 MiB | `owrt_kernel` | **OpenWrt 内核 + DTB** |
| `mtd7` | `0x3d80000` | 18.5 MiB | `owrt_ubi` | **OpenWrt UBI（`ubi0_0` rootfs + `ubi0_1` 备用 overlay）** |
| `mtd8` | `0x5000000` | 48 MiB | `plugin_data` | **OpenWrt 扩展 `/overlay`（`ubi1_0`，可用 38.4 MB）** |

---

## 四、手把手刷机教程

> **风险提示**：操作前请先通过内存版 OpenWrt 备份 `mtd0 (bootloader)`、`mtd1 (tag)`、`mtd2 (wifi)` 到电脑妥善保存。切勿擦写 `mtd0`/`mtd1`/`mtd2`/`mtd5`。

### 第 1 步：准备环境与串口连接
1. 准备一个 **3.3V USB-TTL 串口模块**（115200 8N1），连接 G1612 主板 UART0：`GND ↔ GND`、`TX ↔ RX`、`RX ↔ TX`（**不要接 5V/3.3V 电源线**）。
2. 将 G1612 的 **WAN 口**用网线接到上级路由器的 LAN 口（或直接与电脑同网段直连）。
3. 下载本仓库后核对 `SHA256SUMS.txt`。

### 第 2 步：通过 U-Boot + TFTP 启动内存版 OpenWrt
在电脑上开启 TFTP 服务（把 `firmware/g1612-slot1-ram-v2.bin` 放在 TFTP 根目录），或直接设置环境变量运行 `scripts/tftp_home_boot.py`：
```bash
HOST_IP=192.168.1.100 TARGET_IP=192.168.1.250 python3 scripts/tftp_home_boot.py g1612-slot1-ram-v2.bin
```
或者手动在 U-Boot `=>` 提示符下输入：
```text
mw.l 0x00800628 0
watchdog disable
setenv ipaddr 192.168.1.250
setenv serverip 192.168.1.100
tftp 0x42000000 g1612-slot1-ram-v2.bin
bootz 0x42000000
```

### 第 3 步：刷入 OpenWrt 根文件系统（`owrt_ubi`）与内核（`owrt_kernel`）
进入内存版 OpenWrt 后，在电脑的 `firmware/` 目录下起一个临时 HTTP 服务（例如 `python3 -m http.server 18085`），在路由器串口执行：

```sh
# 1. 下载固件到内存并校验 SHA-256（对照 SHA256SUMS.txt）
wget -O /tmp/root.sq http://<电脑IP>:18085/g1612-root-v5-acp-idm.squashfs
wget -O /tmp/kernel.bin http://<电脑IP>:18085/g1612-slot1-flash-v5-acp-idm-extroot.bin
sha256sum /tmp/root.sq /tmp/kernel.bin

# 2. 格式化 mtd7 (owrt_ubi) 并写入只读 rootfs（务必回读校验 SHA-256！）
ROOT_SIZE=$(wc -c < /tmp/root.sq)
[ -e /dev/ubi0 ] && ubidetach /dev/ubi_ctrl -d 0 || true
ubiformat /dev/mtd7 -y -q
ubiattach /dev/ubi_ctrl -d 0 -m 7
ubimkvol /dev/ubi0 -n 0 -N rootfs -t static -s "$ROOT_SIZE"
ubiupdatevol /dev/ubi0_0 /tmp/root.sq
sync && echo 3 > /proc/sys/vm/drop_caches
sha256sum /dev/ubi0_0   # 必须与 /tmp/root.sq 的 SHA-256 完全一致！若不一致请重跑 ubiupdatevol
ubimkvol /dev/ubi0 -n 1 -N rootfs_data -m
ubidetach /dev/ubi_ctrl -d 0

# 3. 写入内核到 mtd6 (owrt_kernel) 并回读校验 SHA-256
KERN_SIZE=$(wc -c < /tmp/kernel.bin)
mtd write /tmp/kernel.bin owrt_kernel
sync && echo 3 > /proc/sys/vm/drop_caches
head -c "$KERN_SIZE" /dev/mtd6 | sha256sum   # 必须与 /tmp/kernel.bin 一致！
sync
```

> **注意**：SPI-NAND 写入偶发漏页，**每次 `mtd write` 或 `ubiupdatevol` 后务必执行 `echo 3 > /proc/sys/vm/drop_caches` 再做 `sha256sum` 回读校验**，确保 100% 匹配。

### 第 4 步：从 Flash 首次引导 OpenWrt
重启路由器并在 U-Boot `=>` 输入以下 4 条命令（后续将由 STC15 单片机自动完成）：
```text
mw.l 0x00800628 0
watchdog disable
nand read 0x42000000 0x3980000 0x400000
bootz 0x42000000
```
启动完成后，可通过 WAN 口 DHCP 获取的 IP 访问 SSH（`root`，初始无密码，请尽快 `passwd`）和 LuCI 管理页（默认 LAN 网段为 `192.168.10.1`）。

### 第 5 步：启用 Wi-Fi 自动加载与 5G/2.4G 配置
```sh
# 取消默认禁用自动加载标记，并将延时从 25s 缩短为 5s
rm -f /etc/e2631-wifi-noautoload
sed -i 's/DEFER=${DEFER:-25}/DEFER=${DEFER:-5}/' /etc/init.d/e2631-wifi-load

# 配置 2.4G (HE40) 与 5G (HE160)，密码请自行修改
uci set wireless.radio0.disabled='0'
uci set wireless.radio0.channel='6'
uci set wireless.radio0.htmode='HE40'
uci set wireless.radio0.country='CN'
uci set wireless.default_radio0.disabled='0'
uci set wireless.default_radio0.ssid='G1612-OpenWrt-2G'
uci set wireless.default_radio0.encryption='psk2'
uci set wireless.default_radio0.key='请改成你的密码'

uci set wireless.radio1.disabled='0'
uci set wireless.radio1.channel='36'
uci set wireless.radio1.htmode='HE160'
uci set wireless.radio1.country='CN'
uci set wireless.default_radio1.disabled='0'
uci set wireless.default_radio1.ssid='G1612-OpenWrt-5G'
uci set wireless.default_radio1.encryption='psk2'
uci set wireless.default_radio1.key='请改成你的密码'
uci commit wireless
touch /etc/e2631-wifi-provisioned
```

> **关于 5G HE160 的 60 秒 DFS 雷达检测**：中国区 160 MHz 会占用 52–64 雷达频段，`hostapd` 每次启动按法规静默检测 60 秒后才广播 5G 信号（属正常现象）。如果希望开机秒出 5G，可将 `radio1.htmode` 改为 `HE80`（信道 36 或 149）。

### 第 6 步：启用 48 MB `plugin_data` 大容量 `/overlay`（可用 38.4 MB）
使用 `g1612-slot1-flash-v5-acp-idm-extroot.bin` 启动后，执行一次以下命令即可把 48 MB 的 `mtd8 (plugin_data)` 格式化为 UBIFS 并迁移配置：

```sh
set -e
[ -e /dev/ubi1 ] && ubidetach /dev/ubi_ctrl -d 1 || true
ubiformat /dev/mtd8 -y -q
ubiattach /dev/ubi_ctrl -d 1 -m 8
ubimkvol /dev/ubi1 -n 0 -N extroot -m
mkdir -p /tmp/ext
mount -t ubifs /dev/ubi1_0 /tmp/ext
cp -a /overlay/* /tmp/ext/
uci set fstab.e2631_extroot.device='/dev/ubi1_0'
uci set fstab.e2631_extroot.target='/overlay'
uci set fstab.e2631_extroot.fstype='ubifs'
uci set fstab.e2631_extroot.options='rw'
uci set fstab.e2631_extroot.enabled='1'
uci commit fstab
cp -a /etc/config/fstab /tmp/ext/upper/etc/config/fstab
sync
umount /tmp/ext
```
重启后执行 `df -h / /overlay`，即可看到 `/dev/ubi1_0` 已挂载为 `38.4M`（可用约 `36.4M`）。

---

## 五、STC15W408AS 裸片单片机自动冷启动方案

本方案**仅使用一颗裸 IC 单片机（STC15W408AS-35I-SOP20，无开发板、无需热缩管等复杂外围）**，成本仅需 1~2 元。

### 1. 烧录固件
1. 使用官方 **STC-ISP** 上位机（或 `stcgal`），选择芯片 `STC15W408AS`，加载 `stc15/stc15_g1612_autoboot.hex`。
2. **关键参数**：内部 IRC 时钟频率务必选择 **`11.0592 MHz`**（与代码中 115200 bps 0% 误差分频值 `0xFFE8` 对应）。
3. 烧录完成后，建议先在电脑串口助手（115200 8N1）给单片机发字符串 `any key`，验证单片机能正常吐出 `mw.l` / `watchdog disable` / `nand read` / `bootz` 指令。

### 2. 接线与安装建议
仅需连接 **4 根线**（以实际芯片手册/烧录时使用的 `VCC`/`GND`/`P3.0`/`P3.1` 引脚为准）：
- 单片机 **`VCC`** → G1612 主板 **3.3V**（与路由器同步上电）
- 单片机 **`GND`** → G1612 主板 **GND**
- 单片机 **`P3.0 (RXD)`** → G1612 主板 UART0 **`TX`**（注意交叉）
- 单片机 **`P3.1 (TXD)`** → G1612 主板 UART0 **`RX`**（注意交叉）

**安装实践经验**：
- 建议先将这颗裸 IC 临时飞线焊接好，**拔掉电脑 USB-TTL** 后直接给 G1612 断电再上电，确认能稳定自动跳转进入 OpenWrt（约 30~40 秒出 2.4G，HE160 约 90 秒出 5G）后，**再把裸 IC 做最终固定并装壳**。
- 注意：单片机在完成冷启动跳转后会主动将 `P3.0`/`P3.1` 设为高阻态并进入掉电休眠（`<1 μA`），因此**软件 `reboot` 不会唤醒单片机**；需要重启进 OpenWrt 时直接断电再上电即可。

---

## 六、一键安装 OpenClash 与 DNS AdBlock（已内置全部踩坑修复）

### 1. 一键安装 OpenClash（含 12 个内核模块 + Mihomo 软浮点核心）
前提：路由器已刷入 **`firmware/g1612-slot1-flash-v6-openclash.bin`** 并开启 **48 MB `plugin_data` extroot**（见第四节第 6 步）。

从本仓库 **[Releases (v2.0)](https://github.com/hehedalala/zte-g1612-openwrt/releases/tag/v2.0)** 下载 `openclash-bundle-g1612-v6.tar.gz` 解压后，将 `openclash-bundle/` 目录上传到路由器 `/tmp/openclash-bundle` 后执行一条命令即可：
```bash
# 在电脑上上传安装包
scp -O -r openclash-bundle root@192.168.10.1:/tmp/

# 在路由器上执行一键安装
ssh root@192.168.10.1 "sh /tmp/openclash-bundle/install_openclash.sh"
```

该脚本已自动解决移植过程中遇到的 **7 个核心坑点**：
1. **补齐全部 12 个 `6.18.55` 内核模块并开机自启**：`tun`、`/dev/net/tun`、`nft_tproxy`、`nf_tproxy_ipv4/6`、`nft_socket`、`nf_socket_ipv4/6`、`inet_diag`、`tcp/udp/raw_diag`、`nf_conntrack_netlink`。
2. **修复 `apk` 依赖解析**：自动屏蔽失效的 `targets/sanechips` 源，并在 `/lib/apk/db/installed` 中注册本地 `kmod-*` 与 `libpthread`/`librt` 虚拟提供项。
3. **修复 `dnsmasq-full` 在 `ujail` 中崩溃导致无法分配 DHCP IP 的问题**：自动注释 `/etc/init.d/dnsmasq` 中的 `ujail`/`capabilities` 沙箱调用。
4. **修复 LuCI 不显示 OpenClash 菜单与 `RPCError` 弹窗**：自动把 `ucode`、`ucode-mod-*` 与 `rpcd`/`rpcd-mod-ucode` 统一升级对齐至 `libucode.so.20261009`。
5. **解决 ZX279128S 无硬件 VFP 浮点导致 `Illegal instruction` 的问题**：内置软浮点 **`mihomo-linux-armv5`（v1.19.34）** 并经 UPX-LZMA 压缩至 15.4 MB（实测可用）。
6. **避免 UBIFS 大文件落盘截断**：先清理重复的 `metacubexd`（软链到 `zashboard`）和旧核心释放空间，再拷贝并做 `sync` + `drop_caches` + SHA-256 回读校验。
7. **预置国内上游 DNS + 放行 9090 控制面板**：自动配置 `223.5.5.5` / `119.29.29.29` / 阿里 DoH 避免订阅节点解析超时，并放行私网 `192.168.0.0/16` 访问 TCP `9090`。

安装完成后刷新 LuCI（`Ctrl+F5`），进入 **服务 → OpenClash** 填入你的订阅链接即可启用。

### 2. 一键安装 DNS AdBlock 广告拦截面板
```bash
scp -O -r adblock-bundle root@192.168.10.1:/tmp/
ssh root@192.168.10.1 "sh /tmp/adblock-bundle/install_adblock.sh"
```
安装完成后在 LuCI **服务 → DNS AdBlock** 即可管理拦截规则和白名单（已自动处理 `/etc/dnsmasq-ad.conf` 权限为 `0644` 与 `ujail` 兼容性）。

---

## 七、引用与致谢（References & Acknowledgments）

本项目的实现建立在众多优秀开源社区工作的基础之上，特此致谢：

1. **[Zlion-Y/zte-e2631-openwrt](https://github.com/Zlion-Y/zte-e2631-openwrt)**：本移植的核心上游仓库。本项目直接复用了其 ZX279128S 平台支持、PR #4（PPE/PPPoE 硬件卸载）、PR #5（`wifi-acp` Cortex-A9 ACP 一致性 DMA）、PR #6（`wifi-idm` NPP IDM 中断驱动硬件卸载）、`e2631-netune` 双核调度脚本以及 `e2631-userdata` 大容量 UBIFS extroot 架构。
2. **ZX279128S 内核与以太网/PPE/FFE 驱动贡献者**：感谢 **Navid Ghahremani**、**Sheldon Qi** 以及 `zte-e2631-openwrt` 社区贡献者（`tigaotg`、`zwthys-cyber`、`cnjn` 等）在 ZX279128S / ZX279133 逆向与驱动开发中的开创性工作。
3. **[OpenWrt](https://openwrt.org/)** 与 **[openwrt/mt76](https://github.com/openwrt/mt76)**：感谢 OpenWrt 社区及 MT7915/MT7916 无线驱动维护者（Felix Fietkau 等）。
4. **[vernesong/OpenClash](https://github.com/vernesong/OpenClash)**、**[MetaCubeX/mihomo](https://github.com/MetaCubeX/mihomo)**、**[Zephyruso/zashboard](https://github.com/Zephyruso/zashboard)** 与 **[UPX](https://upx.github.io/)**：提供透明代理插件、软浮点 ARMv5 Mihomo 核心、轻量控制面板与可执行文件压缩支持。
5. **[SDCC (Small Device C Compiler)](https://sdcc.sourceforge.net/)** 与 **STC**：用于开源编译和烧录 STC15W408AS 自动引导单片机固件。

---

## 八、免责声明

本项目仅供学习与技术交流，刷机与焊接存在一定硬件损坏风险，请务必提前备份原厂 `bootloader` / `tag` / `wifi` 分区并自行承担操作风险。
