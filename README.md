# ZTE ZXHN G1612 / G1660 OpenWrt 6.18.55 完整移植与免单片机原生冷启动方案

面向 **中兴 ZXHN G1612（128 MB 闪存，电信版 / UNI）** 与 **中兴 ZXHN G1660（256 MB 闪存）** 的 OpenWrt 6.18.55 固件、内核补丁、超大容量 `/overlay`（G1612 可达 **82.2 MB**，G1660 可达 **82.7 MB**）以及两种冷启动方案：

- **【最新推荐 v3.0】免单片机原生冷启动 + 82.2 MB 大空间 + LED/双网口完全体（见第七节）**：
  - **G1612**：仅钳掉正面 2 颗 Board ID 上拉电阻（`GPIO 62` + `GPIO 43`，`vid=54 → 34`），刷入同密钥签名的 G1660 **`U-Boot 2021.01`**，即可用原生 `saveenv` 永久实现**零单片机、零串口输入冷启动 OpenWrt**，并整合全部剩余闪存得到 **82.2 MB 可用 `/overlay`**，同步修复 3 颗物理 LED（`GPIO 8/41/60`）与精简双物理网口（`lan1` + `wan`）。
  - **G1660**：原厂自带 `U-Boot 2021.01`，**免拆机改电阻、零侵入不动原厂 128 MB 系统**，直接把 OpenWrt 装进高 128 MB 空闲区，原生 `saveenv` 冷启动 + **82.7 MB `/overlay`**，随时 `run bootcmd_stock` 回切原厂系统（见第八节）。
- **【原方案 v2.0】免改主板硬件的双系统 + STC15 单片机冷启动**：保留原厂 `slot0`（不动 `bootloader` / `tag` / `wifi` / `slot0`），OpenWrt 安装在 `slot1` + `plugin_data`（38.4 MB extroot），通过单颗裸片 STC15W408AS-35I-SOP20 自动截获 U-Boot 引导。
- **千兆满血无线**：集成上游 Cortex-A9 **ACP 缓存一致性 DMA** + **NPP IDM 硬件中断卸载** + **PPE 硬件流卸载** + **双核中断隔离**，5G HE160 实测峰值 **1,127 Mbps**（完全跑满千兆 WAN 口），下行硬件卸载命中率 **98.61%**。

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
│   ├── g1612-max-v6-led.uImage                    # 【G1612 免单片机推荐】v3.0 满血版（82.2MB /overlay + LED 修复 + 精简 2 网口）
│   ├── g1612-max-v6-led.dts / .dtb                # G1612 v3.0 设备树源码与编译产物
│   ├── g1660-flash-v6.uImage                      # 【G1660 推荐】256MB 零侵入版（82.7MB /overlay，保留原厂双系统）
│   ├── g1660-flash-v6.dts / .dtb                  # G1660 设备树源码与编译产物
│   ├── g1660_full_boot.bin                        # G1660 原厂签名 secondboot + U-Boot 2021.01（0x000000–0x0E0000）
│   ├── g1612-slot1-flash-v6-openclash.bin         # 【G1612 单片机版】ACP + IDM + 48MB extroot + OpenClash 内核符号
│   ├── g1612-slot1-flash-v5-acp-idm-extroot.bin   # 48MB extroot 版内核（无 OpenClash 符号）
│   ├── g1612-slot1-acp-idm-extroot.dts / .dtb     # extroot 设备树源码与编译产物
│   ├── g1612-slot1-flash-v5-acp-idm.bin           # 基础版内核（plugin_data 只读，使用 5.6MB 内置 overlay）
│   ├── g1612-slot1-acp-idm.dts / .dtb             # 基础版设备树
│   ├── g1612-root-v5-acp-idm.squashfs             # 完整只读 rootfs（G1612 / G1660 通用）
│   └── g1612-slot1-ram-v2.bin                     # TFTP 内存版 initramfs（首次刷机/救援用）
├── docs/
│   └── g1612_vid34_resistor_mod.jpg               # G1612 免单片机硬件改电阻实拍红框标注图（GPIO 62 + GPIO 43）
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

## 七、免单片机终极方案：G1612 改电阻 (`vid=34`) + U-Boot 2021.01 + 82.2 MB `/overlay` + LED/双网口一步到位教程

> **实测达成状态**：按下面步骤从头做完一遍，即可直接得到：
> - **彻底去掉 STC15 单片机**：断电冷启动 0 串口输入、全自动直进 OpenWrt 6.18.55 SMP；
> - **82.2 MB 可用 `/overlay`**（吃干抹净 128 MB 闪存，同时完整只读保留原厂 `bootloader / others / tag / wifi / usercfg`）；
> - **3 颗物理 LED 修复**（`blue:status` GPIO 8、`green:wan-online` GPIO 41、`red:status` GPIO 60）；
> - **精简双物理网口**（仅显示真实的 `lan1` + `wan`，无多余虚口）；
> - **Wi-Fi 6 (`MT7916AN`) + 硬件流卸载 + OpenClash + DNS AdBlock** 全就绪。

### 原理简述
- G1612 与 G1660 同为 `ZX279128S` 且共用相同的 BootROM AES/RSA-2048 验签密钥，因此 G1612 可直接引导 G1660 的 **`secondboot + U-Boot 2021.01`**（支持标准 `saveenv` 自定义 `bootcmd`）。
- G1660 `U-Boot 2021.01` 在遇到 G1612 原版 `product_vid = 54 (0x36)` 时会清零 SPI-NAND 复用寄存器 `0x94200008`；把主板正面 3.3V 上拉排阻里的 **`GPIO 62` (bit 2)** 和 **`GPIO 43` (bit 4)** 钳掉后，`product_vid` 变为 **`34 (0x22, F3600C0)`**——不仅自动开启 SPI-NAND 复用（`0x94200008 = 0x555ffff`），而且复位键正好匹配原机 `GPIO 18`（不会误触发 TFTP 恢复死循环）。
- `vid=34` 模式下 U-Boot 默认不会拉起 G1612 独有的 MT7916AN 三路供电（`GPIO 21=3.3V`、`GPIO 51=1.8V`、`GPIO 10=1.0V`、`GPIO 55=RST`），且开 D-cache 时读 SPI-NAND 偶发 DMA 缓存不一致；通过在 `bootcmd` 头部加 `dcache off;` 并在 `nand read` 之后补写 G1612 原厂 pinmux（`0x94200004=0x00effeff`, `0x9420000c=0x003e3f85`）与供电时序，即可 100% 稳定冷启动。

### 新分区布局（128 MB SPI-NAND）

| 分区 | 偏移 | 大小 | 说明 |
|---|---|---|---|
| `mtd0` `bootloader` | `0x0000000` | 2 MB | `g1660_full_boot.bin`（`0x000000–0x0E0000`）+ U-Boot 环境变量（`0x180000`），只读 |
| `mtd7` `others` | `0x0200000` | 1 MB | 原厂保留，只读 |
| `mtd1` `tag` | `0x0300000` | 2 MB | 原厂保留，只读 |
| `mtd2` `wifi` | `0x0500000` | 2 MB | MT7916AN 无线校准数据，只读 |
| `mtd3` `usercfg` | `0x0700000` | 4 MB | 原厂保留，只读 |
| `mtd4` `owrt_ubi` | `0x0b00000` | 16 MB | OpenWrt 只读根文件系统（`g1612-root-v5-acp-idm.squashfs`） |
| `mtd5` `owrt_kernel` | `0x1b00000` | 4 MB | OpenWrt 内核（`g1612-max-v6-led.uImage`） |
| `mtd6` `plugin_data` | `0x1f00000` | **97 MB** | 776 PEB 全部划给 UBIFS `/overlay`（实测 **82.2 MB** 总容量 / **77.9 MB** 可用） |

### 完整一步到位操作步骤

#### 第 1 步：拆机钳掉 2 颗 Board ID 上拉电阻（`vid=54 → 34`）
打开屏蔽罩，找到主芯片（ZXIC）左侧红框标出的两颗贴片电阻（对应 **`GPIO 62`** 和 **`GPIO 43`** 的 3.3V 上拉电阻），用斜口钳/镊子直接夹掉即可（**无需补焊接地，背面已有原厂下拉电阻**）：

![G1612 改 vid=34 扣掉的两颗电阻位置](docs/g1612_vid34_resistor_mod.jpg)

#### 第 2 步：准备 TFTP 与串口，刷入 `U-Boot 2021.01` + `owrt_ubi` + `owrt_kernel`
1. 电脑网口直连 G1612 任意网口，将电脑静态 IP 设为 `192.168.1.2/24`（或与 U-Boot 同网段），在仓库 `firmware/` 目录启动 TFTP 服务（UDP 69），确保以下 3 个文件在 TFTP 根目录：
   - `g1660_full_boot.bin`（917,504 字节）
   - `g1612-root-v5-acp-idm.squashfs`（7,049,216 字节）
   - `g1612-max-v6-led.uImage`（3,567,646 字节）
2. 接好 TTL 串口（`115200 8N1`），上电并在 U-Boot 倒计时按回车进入命令行。
   > **强烈建议先备份原厂 `bootloader`（`0x000000` 大小 `0x100000`）以防万一。**
3. 在原厂 U-Boot 中刷入 G1660 `U-Boot 2021.01` 并清空旧环境变量区（`0x180000`）：
```text
setenv ipaddr 192.168.1.1
setenv serverip 192.168.1.2

tftp 0x44000000 g1660_full_boot.bin
nand erase 0x0 0x100000
nand write 0x44000000 0x0 0xe0000
nand erase 0x180000 0x20000
reset
```
4. 重启后串口应打印：
   - `8s vid 0x22`、`128s product_vid = 34`
   - `94200008 : 555ffff`
   - `spi_nand spi-flash@0: READ ID data: 01-15-01, skyhigh SPI NAND was found. 128 MiB`
5. 在 `U-Boot 2021.01` 倒计时按空格进入 `=>`，**先关 D-cache**，再刷入 `owrt_ubi`、`owrt_kernel` 并清空 97 MB `plugin_data`：
```text
dcache off
setenv ipaddr 192.168.1.1
setenv serverip 192.168.1.2

# 1) 刷写只读 rootfs 到 owrt_ubi (0x0b00000)
tftp 0x44000000 g1612-root-v5-acp-idm.squashfs
nand erase 0x0b00000 0x1000000
nand write 0x44000000 0x0b00000 0x6c0000

# 2) 刷写满血版内核（82.2MB /overlay + LED + 双网口）到 owrt_kernel (0x1b00000)
tftp 0x44000000 g1612-max-v6-led.uImage
nand erase 0x1b00000 0x400000
nand write 0x44000000 0x1b00000 0x380000

# 3) 整块清空 97 MB plugin_data (0x1f00000 ~ 0x8000000)
nand erase 0x1f00000 0x6100000
```

#### 第 3 步：写入永久冷启动环境变量并重启
在 `=>` 逐条执行以下 4 条命令（**注意不要漏掉 `dcache off;` 和 `0x5f716db0`**）：
```text
setenv bootargs console=ttyAMA0,115200n8 earlycon e2631.storage.autoadopt=0 zx279128s_eth.wifi_offload=1 ubi.mtd=owrt_ubi ubi.mtd=plugin_data ubi.block=0,0 root=/dev/ubiblock0_0 rootfstype=squashfs rootwait

setenv bootcmd 'dcache off; mw.l 0x00800628 0; nand read 0x44000000 0x1b00000 0x400000; cp.b 0x5f716db0 0x45000000 0x8000; mw.l 0x94200004 0x00effeff; mw.l 0x9420000c 0x003e3f85; gpiotest dir 21 out; gpiotest value 21 1; gpiotest dir 51 out; gpiotest value 51 1; gpiotest dir 10 out; gpiotest value 10 1; gpiotest dir 55 out; gpiotest value 55 0; sleep 1; gpiotest value 55 1; bootm 0x44000000 - 0x45000000'

saveenv
reset
```
> 此时系统会自动进入 OpenWrt（约 30 秒出现 `Please press Enter to activate this console.`）。

#### 第 4 步：格式化 97 MB `plugin_data` 为 82.2 MB `/overlay`
在 OpenWrt 串口（或 `ssh root@192.168.10.1`）执行：
```sh
ubidetach -m 6 2>/dev/null
ubiformat /dev/mtd6 -y
ubiattach -m 6 -d 1
ubimkvol /dev/ubi1 -N userdata -m
mount -t ubifs ubi1_0 /mnt && df -h /mnt && umount /mnt
sync && reboot
```
重启后执行 `df -h /overlay`，确认看到 `/dev/ubi1_0  82.2M  ...  77.9M  /overlay`。

#### 第 5 步：开启无线自启、清理 LuCI 虚口并联网安装 OpenClash + DNS AdBlock
将 G1612 的 `wan` 口接上级路由器联网，在 OpenWrt 终端执行：
```sh
# 1) 开启 Wi-Fi 6 开机自动加载，清理 /etc/board.json 和网络配置里多余的 lan2/lan3 虚口
rm -f /etc/e2631-wifi-noautoload
uci del_list network.@device[0].ports='lan2' 2>/dev/null
uci del_list network.@device[0].ports='lan3' 2>/dev/null
uci commit network
sed -i 's/"lan1",/"lan1"/; /"lan2"/d; /"lan3"/d' /etc/board.json
sed -i 's/lan1 lan2 lan3/lan1/g' /etc/board.d/02_network 2>/dev/null
/etc/init.d/rpcd restart

# 2) 屏蔽不存在的 sanechips 源并同步升级 ucode（确保 LuCI Lua 桥接正常显示 OpenClash）
sed -i '/sanechips/d' /etc/apk/repositories.d/distfeeds.list
apk update && apk upgrade ucode
```
随后按第六节上传并执行 `openclash-bundle/install_openclash.sh` 和 `adblock-bundle/install_adblock.sh`（或通过 `apk add adblock-fast luci-app-adblock-fast luci-i18n-adblock-fast-zh-cn` 安装官方新版 AdBlock Fast 并启用 `https://anti-ad.net/domains.txt`），最后 `sync && reboot` 即可彻底拔掉串口线正常使用！

---

## 八、ZTE ZXHN G1660（256 MB 闪存）零侵入免单片机一步到位教程

G1660 与 G1612 同为 `ZX279128S` + `MT7916AN`（256 MB RAM），但原厂自带 **256 MB Winbond SPI-NAND（`ef-aa-22`）** 与 **`U-Boot 2021.01`（`vid=56`）**，所以比 G1612 更省事：
- **免拆机改电阻、免刷 U-Boot、免单片机**；
- **零侵入保留原厂低 128 MB 双系统**，OpenWrt 全部装在高 128 MB 空闲区；
- 随时可在 U-Boot 执行 `run bootcmd_stock` 一键回切原厂系统。

### 高 128 MB 分区规划

| 分区 | 偏移 | 大小 | 说明 |
|---|---|---|---|
| 低 128 MB | `0x0000000`–`0x7ffffff` | 128 MB | 原厂 `bootloader / tag / wifi / usercfg / 双槽系统` 完整保留不动 |
| `owrt_kernel` | `0x8000000` | 4 MB | OpenWrt 内核（`firmware/g1660-flash-v6.uImage`） |
| `owrt_ubi` | `0x8400000` | 20 MB | OpenWrt 只读根文件系统（`firmware/g1612-root-v5-acp-idm.squashfs`） |
| `plugin_data` | `0x9800000` | **100 MB** | 800 PEB 全部划给 UBIFS `/overlay`（实测 **82.7 MB** 可用） |

### 一步到位操作步骤

#### 第 1 步：在 G1660 `U-Boot 2021.01` 下 TFTP 刷入并配置双系统自启动
电脑设静态 IP `192.168.1.2/24`，在 `firmware/` 目录开 TFTP 服务，串口（`115200 8N1`）打断 U-Boot 进入 `=>` 后依次执行：
```text
setenv ipaddr 192.168.1.1
setenv serverip 192.168.1.2

# 1) 刷写 G1660 内核到 0x8000000
tftp 0x44000000 g1660-flash-v6.uImage
nand erase 0x8000000 0x400000
nand write 0x44000000 0x8000000 0x380000

# 2) 刷写通用只读 rootfs 到 0x8400000
tftp 0x44000000 g1612-root-v5-acp-idm.squashfs
nand erase 0x8400000 0x1400000
nand write 0x44000000 0x8400000 0x6c0000

# 3) 清空 100 MB plugin_data
nand erase 0x9800000 0x6400000

# 4) 配置永久免单片机自启动（同时保留原厂回切命令 bootcmd_stock）
setenv bootargs console=ttyAMA0,115200n8 earlycon e2631.storage.autoadopt=0 zx279128s_eth.wifi_offload=1 ubi.mtd=owrt_ubi ubi.mtd=plugin_data ubi.block=0,0 root=/dev/ubiblock0_0 rootfstype=squashfs rootwait
setenv bootcmd_stock 'zxboot'
setenv bootcmd 'mw.l 0x00800628 0; nand read 0x44000000 0x8000000 0x400000; cp.b 0x4f716db0 0x43000000 0x8000; bootm 0x44000000 - 0x43000000'
saveenv
reset
```

#### 第 2 步：格式化 100 MB `plugin_data` 为 82.7 MB `/overlay`
首次冷启动自动进入 OpenWrt 后，在串口或 `ssh root@192.168.10.1` 执行（先用 `cat /proc/mtd` 确认 `plugin_data` 对应的 `mtdN` 编号，一般为 `mtd7`）：
```sh
PART=$(awk -F: '/"plugin_data"/{gsub(/mtd/,"",$1); print $1}' /proc/mtd)
ubidetach -m "$PART" 2>/dev/null
ubiformat /dev/mtd"$PART" -y
ubiattach -m "$PART" -d 1
ubimkvol /dev/ubi1 -N userdata -m
mount -t ubifs ubi1_0 /mnt && df -h /mnt && umount /mnt
sync && reboot
```

#### 第 3 步：开启无线自启并安装 OpenClash + DNS AdBlock
重启确认 `df -h /overlay` 显示 **82.7 MB** 后，接通 WAN 口联网执行：
```sh
rm -f /etc/e2631-wifi-noautoload
sed -i '/sanechips/d' /etc/apk/repositories.d/distfeeds.list
apk update && apk upgrade ucode
```
随后同样按第六节执行 `openclash-bundle/install_openclash.sh` 和 `adblock-bundle/install_adblock.sh`（或安装官方 `adblock-fast`），`sync && reboot` 即可完成。如需临时切回原厂系统，在 U-Boot 下执行 `run bootcmd_stock` 即可。

---

## 九、引用与致谢（References & Acknowledgments）

本项目的实现建立在众多优秀开源社区工作的基础之上，特此致谢：

1. **[Zlion-Y/zte-e2631-openwrt](https://github.com/Zlion-Y/zte-e2631-openwrt)**：本移植的核心上游仓库。本项目直接复用了其 ZX279128S 平台支持、PR #4（PPE/PPPoE 硬件卸载）、PR #5（`wifi-acp` Cortex-A9 ACP 一致性 DMA）、PR #6（`wifi-idm` NPP IDM 中断驱动硬件卸载）、`e2631-netune` 双核调度脚本以及 `e2631-userdata` 大容量 UBIFS extroot 架构。
2. **ZX279128S 内核与以太网/PPE/FFE 驱动贡献者**：感谢 **Navid Ghahremani**、**Sheldon Qi** 以及 `zte-e2631-openwrt` 社区贡献者（`tigaotg`、`zwthys-cyber`、`cnjn` 等）在 ZX279128S / ZX279133 逆向与驱动开发中的开创性工作。
3. **[celeron633/ZX279127S-Reverse](https://github.com/celeron633/ZX279127S-Reverse)**：感谢其公开的中兴 ZX279127S/128S U-Boot 安全启动逆向资料。
4. **[OpenWrt](https://openwrt.org/)** 与 **[openwrt/mt76](https://github.com/openwrt/mt76)**：感谢 OpenWrt 社区及 MT7915/MT7916 无线驱动维护者（Felix Fietkau 等）。
5. **[vernesong/OpenClash](https://github.com/vernesong/OpenClash)**、**[MetaCubeX/mihomo](https://github.com/MetaCubeX/mihomo)**、**[Zephyruso/zashboard](https://github.com/Zephyruso/zashboard)** 与 **[UPX](https://upx.github.io/)**：提供透明代理插件、软浮点 ARMv5 Mihomo 核心、轻量控制面板与可执行文件压缩支持。
6. **[SDCC (Small Device C Compiler)](https://sdcc.sourceforge.net/)** 与 **STC**：用于开源编译和烧录 STC15W408AS 自动引导单片机固件。

---

## 十、免责声明

本项目仅供学习与技术交流，刷机与焊接存在一定硬件损坏风险，请务必提前备份原厂 `bootloader` / `tag` / `wifi` 分区并自行承担操作风险。
