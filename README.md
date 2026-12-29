# TB-9707F Ubuntu Platform

[中文](README.md) | [English](README.en.md)

面向 **联想拯救者 Y700（2022，型号 `TB-9707F`，SM8250-AC）** 的用户态平台文件与 Ubuntu 26.04 LTS（`resolute`，`arm64`）根文件系统构建脚本。

> [!WARNING]
> **刷机前请务必完整备份本机的原厂 `persist` 分区。** 本项目依赖该分区中设备独有的校准数据。请将备份妥善保存在设备之外，切勿擦除该分区或用其他设备的备份覆盖。

> [!WARNING]
> **状态：WIP（持续开发中）。** 配套主线内核见 [TB-9707F_Mainline](https://github.com/ShioUmiusi/TB-9707F_Mainline)；本仓库仅提供用户态集成文件与镜像构建脚本，不包含内核镜像或任何原厂专有固件。

## 仓库结构

| 功能 | 仓库文件 |
|---|---|
| 镜像构建 | [build-image.sh](scripts/build-image.sh) · [lists](lists/) · [profiles](profiles/)<br>构建基础系统、GNOME 或 Gamescope 镜像 |
| 软件包 | [mkdeb.sh](scripts/mkdeb.sh)<br>将本地组件打包为 .deb |
| 启动服务 | [systemd](platform/systemd/system/) · [libexec](platform/libexec/)<br>初始化设备身份、扬声器校准和传感器 |
| 音频 | [alsa-ucm2](platform/alsa-ucm2/) · [pipewire](platform/etc/pipewire/) · [wireplumber](platform/etc/wireplumber/)<br>配置耳机、双麦、外放路由及音频格式 |
| 显示亮度 | [tb9707f-als.c](platform/src/tb9707f-als.c) · [dconf](platform/dconf/) · [gnome-extensions](platform/gnome-extensions/)<br>根据环境光调整背光，同步 GNOME 亮度滑块 |
| 视频解码 | [tb9707f-video](platform/etc/chromium.d/tb9707f-video)<br>启用 Chromium 的 Wayland 与硬件解码参数 |
| 设备访问 | [udev](platform/udev/) · [dbus-1](platform/dbus-1/)<br>配置设备节点权限和 D-Bus 策略 |
| 内核模块 | [modprobe.d](platform/modprobe.d/) · [modules-load.d](platform/modules-load.d/)<br>配置模块参数与启动加载顺序 |
| 日志 | [journald](platform/journald/) · [logrotate](platform/logrotate/)<br>限制持久化日志占用 |
| 上游源码 | [sources](platform/sources/)<br>维护上游组件源码和本地补丁 |

<details>
<summary>查看默认安装路径</summary>

[install.sh](install.sh) 支持 `DESTDIR` / `PREFIX` / `SYSCONFDIR`，不调用包管理器。

```text
platform/libexec/tb9707f-*                     -> /usr/libexec/tb9707f/
platform/systemd/system/                       -> /usr/lib/systemd/system/
platform/alsa-ucm2/                            -> /usr/share/alsa/ucm2/
platform/etc/pipewire/pipewire.conf.d/         -> /etc/pipewire/pipewire.conf.d/
platform/etc/wireplumber/wireplumber.conf.d/   -> /etc/wireplumber/wireplumber.conf.d/
platform/etc/chromium.d/tb9707f-video          -> /etc/chromium.d/tb9707f-video
platform/udev/                                 -> /usr/lib/udev/rules.d/
platform/dbus-1/                               -> /usr/share/dbus-1/system.d/
platform/dconf/                                -> /etc/dconf/
platform/gnome-extensions/                     -> /usr/share/gnome-shell/extensions/
platform/modprobe.d/                           -> /etc/modprobe.d/
platform/modules-load.d/                       -> /etc/modules-load.d/
platform/journald/                             -> /usr/lib/systemd/journald.conf.d/
platform/logrotate/                            -> /etc/logrotate.d/
platform/src/tb9707f-als.c                     -> /usr/libexec/tb9707f/tb9707f-als
```

</details>

## 平台文件与本地组件分层

`install.sh` 负责安装静态配置、辅助脚本与 systemd 单元；以下 4 个需要编译或依赖原厂数据的组件需提前在本地构建到 `build/`，仓库不提交预编译二进制与原厂文件：

| 组件 | 构建脚本 | 来源 / 说明 |
|---|---|---|
| `qbootctl` | `scripts/build-qbootctl.sh` | 标记当前 A/B 槽启动成功，防止 ABL 计数耗尽回退 fastboot |
| `hexagonrpcd` + 传感器配置树 | `VENDOR_IMG=<vendor.img> scripts/build-hexagonrpc.sh` | 编译 `hexagonrpcd` 并从本机原厂 `vendor.img` 提取传感器与 ACDB 文件 |
| `iio-sensor-proxy`（SSC 后端） | `scripts/build-iio-sensor-proxy.sh` | 含 `claim-before-driver` 补丁，通过 `libssc` 接入 SLPI 传感器 |
| `tb9707f-als` | `scripts/build-als.sh` | C 实现的环境光自动亮度守护进程 |

如需在系统升级时防止发行版同名包覆盖，可通过 `scripts/mkdeb.sh NAME VERSION SRCDIR [STOCK] [DEPENDS]` 封装为 `<name>-tb9707f` `.deb`（输出至 `build/deb/`）。

## 安装与启用

```sh
sh scripts/build-tablet.sh         # GNOME (arm64 GCC / aarch64-linux-gnu-gcc)
sh install.sh                      # 安装至 /
DESTDIR=/mnt/root sh install.sh    # 安装至已挂载的根文件系统
```

在目标系统中启用服务单元：

```sh
systemctl enable tb9707f-ids.service tb9707f-boot-successful.service
systemctl enable tb9707f-fastrpc.service hexagonrpcd-sdsp.service iio-sensor-proxy.service
systemctl enable tb9707f-tablet.service  # GNOME
systemctl enable tb9707f-als.service tb9707f-audio.service
```

## 构建 Ubuntu 26.04 根文件系统

```sh
sudo sh scripts/build-image.sh base       # 基础系统（lists/base.seed）
sudo sh scripts/build-image.sh gnome      # GNOME 桌面（+ profiles/gnome.seed）
sudo sh scripts/build-image.sh gamescope  # gamescope 叠加层（+ profiles/gamescope.seed，需 multiverse）
```

脚本调用 `mmdebstrap` 构建 `resolute (arm64)` 镜像，自动执行 `install.sh`、启用上述服务单元，并安装 `build/deb/*.deb`（如存在）。

**双摄预览方向**已在 TB-9707F 实机四向验收。按[构建与回退说明](platform/sources/snapshot/README.md)运行 `bash scripts/build-snapshot.sh` 后，`gnome` 配置会从 `build/snapshot/` 引入指定版本，校验安装结果。未提供包时沿用原配方。相机驱动和 libcamera 栈需单独准备。

## 服务单元与关键约束

| 单元 | 启动时机 | 用途 |
|---|---|---|
| `tb9707f-ids.service` | 本地文件系统就绪后 | 从本机 `persist` 生成扬声器校准文件，准备蓝牙和 Wi-Fi 地址 |
| `tb9707f-boot-successful.service` | `multi-user.target` | 通过 `qbootctl` 标记当前槽位启动成功 |
| `tb9707f-fastrpc.service` | `graphical.target` 之后 | 加载 `fastrpc` 模块并就绪 `/dev/fastrpc-sdsp` |
| `hexagonrpcd-sdsp.service` | `graphical.target` 之后 | SLPI FastRPC 守护进程 |
| `iio-sensor-proxy.service` | `hexagonrpcd-sdsp` 之后 | 通过 D-Bus 暴露 SSC 传感器 |
| `tb9707f-als.service` | `iio-sensor-proxy` 之后 | 环境光自动亮度 |
| `tb9707f-tablet.service` | `display-manager.service` 之前 | GNOME 镜像自动构建并启用平板模式服务。外接键鼠后仍可使用自动旋转，保留用户的旋转锁设置。需要 `CONFIG_INPUT_UINPUT=y`。 |
| `tb9707f-audio.service` | `graphical.target` 之后 | 检查校准就绪标记，通过后加载音频模块并应用 ALSA UCM2 路由 |

### 本机校准与网络地址

升级时重新运行 `sh install.sh`，再在目标系统执行 `systemctl daemon-reload` 和 `systemctl reenable tb9707f-ids.service`。

- **扬声器**：每次启动时，`tb9707f-ids` 只读挂载 `persist`，用两侧的 `cal_r` 和 `ambient` 生成 Y7C1 文件。安装脚本在固件目录创建指向 `/run/tb9707f-factory/tb9707f-speakers.bin` 的链接，保留已有文件。缺少校准或校验失败时，音频服务在加载模块前停止。手动应用 UCM 前也要确认 `/run/tb9707f-factory/speakers-ready` 存在。
- **网络地址**：依次使用用户指定值、原厂地址和从 `machine-id` 派生的地址。只有蓝牙服务调用 `tb9707f-ids --bluetooth` 时才需要控制器。扬声器校准不依赖蓝牙，也不会从 `machine-id` 生成。

### 扬声器方向与采样率

双 CS35L45 外放在 UCM 初始化后默认应用 0° 声场。需要 Python 3、`alsa-utils` 和板载声卡控制权限。运行 `tb9707f-orientation status` 查看两颗功放的 CH_BAL 控件值。将平板横持、充电口朝左时运行 `tb9707f-orientation 270`。角度按 Android 方向编号，0° 为前摄朝上的竖屏。0°/90° 共用一组参数，180°/270° 共用另一组。GNOME 镜像通过用户服务 `tb9707f-orientation-listener.service` 跟随内屏旋转。其他桌面或游戏会话可在方向改变时调用此命令。

外放开启保护时使用 24-bit / 48 kHz。原厂调音标称 48 kHz，外放原生 96 kHz 在停播时可能出现 DSP PAUSE 超时。96 kHz 直通测试绕过了扬声器保护。默认配置始终启用保护。

完整的用户态架构、音频/传感器/摄像头所有权与排障记录见 [docs/bringup.md](docs/bringup.md)。

### 已知冲突与说明

- **发行版 `hexagonrpcd.service`**：Debian/Ubuntu 默认包自带的单元在本机缺少节点参数会报错退出，`install.sh` 会自动将其 mask 为 `/dev/null`，改用 `hexagonrpcd-sdsp.service`。
- **延迟至 `graphical.target` 之后**：`fastrpc` / `hexagonrpcd-sdsp` 与音频初始化刻意排在显示就绪之后，避免早期同步加载阻塞首次 modeset。
- **音频路由与格式约束**：3.5 mm 耳机与双扬声器由双 PCM UCM2（`HiFi.conf`）与 WirePlumber 按原生 `Headphone Jack` 控件自动切换，`alsa-restore.service.d/10-ucm.conf` 与 `90-alsa-restore.rules` 仅跳过板载 `TB9707F` 声卡以防覆盖 UCM 路由（保留外置声卡）。SM8250 ADSP 拒绝 32-bit 有效位宽流，`51-y700-format.conf` 固定播放为 `S24LE`、双麦录音为 `S16LE`；`99-y700-rates.conf` 开放 `44.1 / 48 / 88.2 / 96 kHz`（基于 Ubuntu 26.04 实测环境：`pipewire 1.6.2`、`wireplumber 0.5.13`、`alsa-ucm-conf 1.2.15`）。
- **GNOME 自动亮度冲突**：`platform/dconf/` 默认关闭 GNOME 自带环境光调节，避免与 `tb9707f-als` 争抢背光控制。

## 上游组件

| 组件 | 来源 | 固定版本 |
|---|---|---|
| 目录布局与安装模式 | [tb323fu-linux](https://github.com/joonhoekim/tb323fu-linux) | — |
| `hexagonrpcd` | [linux-msm/hexagonrpc](https://github.com/linux-msm/hexagonrpc) | `0.5.0` |
| `hexagonrpc` 补丁 | `MaSieS4Fun/SteamOS-ARM-SM8550` | `3548c401e6d2193a8a9ba7ef08add7074ea53f9e` |
| `qbootctl` | [linux-msm/qbootctl](https://github.com/linux-msm/qbootctl) | `39a6e6daaf029fb0a083777679a15ea2c18f72de` |
| `iio-sensor-proxy` / `libssc` | 上游源码 + 本地补丁（`!418` `6f2b37f621`、早到 Claim 与 180° 安装矩阵） | `3.9`（见 `platform/sources/`） |
| `libcamera` | [libcamera](https://git.libcamera.org/libcamera/libcamera.git) + S5K4H7 补丁与 SoftISP 调优（`platform/sources/libcamera/`） | `v0.8.0`（`df8e348`） |
| `libspa-0.2-libcamera` | PipeWire `spa/plugins/libcamera`（`libcamera 0.8` ABI 重编 + 6 份流/色彩/缓冲补丁，见 `platform/sources/pipewire-libcamera-spa/`） | `1.6.2` |
| `snapshot`（GNOME Snapshot） | 上游源码 + 本地预览方向补丁（`scripts/build-snapshot.sh`） | `50.0`（`79cc14698813`） |

## 免责声明

- 本项目为社区非官方移植，与联想（Lenovo）及高通（Qualcomm）无隶属或背书关系。
- 刷写或修改系统分区可能导致保修失效、无法启动或数据丢失；软件按「现状」提供，风险由使用者自行承担。
- 启动镜像使用 [TB-9707F_Firmware](https://github.com/ShioUmiusi/TB-9707F_Firmware) 提供的通用固件。按该仓说明将全部 18 份固件打入同一个 gzip initramfs。本机校准文件不随镜像分发。

## 许可

自写脚本与代码采用 GPL-2.0-or-later；随附上游源码沿用其原始许可。见 [LICENSE.md](LICENSE.md)。
