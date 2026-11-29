# TB-9707F Ubuntu

[中文](README.md) | [English](README.en.md)

联想拯救者 Y700（TB-9707F）的 Ubuntu 26.04 LTS（resolute）用户态平台文件。
内核来自 [TB-9707F_Mainline](https://github.com/ShioUmiusi/TB-9707F_Mainline)。

## 内容

| 路径 | 安装到 | 用途 |
|---|---|---|
| `install.sh` | — | 安装器，支持 `DESTDIR` / `PREFIX` / `SYSCONFDIR` |
| `platform/libexec/tb9707f-*` | `/usr/libexec/tb9707f/` | 服务脚本 |
| `platform/systemd/system/` | `/usr/lib/systemd/system/` | systemd 单元 |
| `platform/alsa-ucm2/` | `/usr/share/alsa/ucm2/` | WCD9385 + 2× CS35L45 的 UCM |
| `platform/wireplumber/` | `/etc/wireplumber/` | PipeWire 规则 |
| `platform/udev/` | `/usr/lib/udev/rules.d/` | iio-sensor-proxy 与 fastrpc 节点 |
| `platform/dbus-1/` | `/usr/share/dbus-1/system.d/` | SensorProxy 策略 |
| `platform/dconf/`、`platform/gnome-extensions/` | `/etc/dconf/`、`/usr/share/gnome-shell/extensions/` | 环境光亮度、滑块同步 |
| `platform/modprobe.d/`、`platform/modules-load.d/` | `/etc/` | 仅 provider 模块 |
| `platform/journald/`、`platform/logrotate/` | `/etc/` | 日志容量限制 |
| `platform/src/tb9707f-als.c` | 由 `scripts/build-als.sh` 构建 | 环境光亮度守护进程 |
| `platform/sources/` | — | hexagonrpc、iio-sensor-proxy、libssc 源码与补丁 |
| `lists/`、`profiles/` | — | 26.04 基础/桌面/游戏包种子清单 |
| `scripts/build-image.sh` | — | 用 mmdebstrap 组装 26.04 镜像 |
| `scripts/mkdeb.sh` | — | 构建产物打成 `-tb9707f` 后缀 .deb |

## 安装

```sh
sh install.sh                      # 安装到 /
DESTDIR=/mnt/root sh install.sh    # 安装到已挂载的 rootfs
```

安装后启用：

```sh
systemctl enable tb9707f-ids.service tb9707f-boot-successful.service
systemctl enable hexagonrpcd-sdsp.service iio-sensor-proxy.service
systemctl enable tb9707f-als.service tb9707f-audio.service tb9707f-jack.service
systemctl enable tb9707f-usb3-retrain.service
```

`install.sh` 不调用包管理器。
`install.sh` 不调用包管理器。

## 构建 26.04 LTS 镜像

底座是 Ubuntu 26.04 LTS（resolute，arm64），包清单拆三层喂给 mmdebstrap：

```
lists/base.seed          # 共用底座（DE 无关，含 apt / systemd-timesyncd）
profiles/gnome.seed      # GNOME 桌面叠加
profiles/gamescope.seed  # gamescope 叠加（需 multiverse）
```

```sh
sudo sh scripts/build-image.sh base        # 纯底座
sudo sh scripts/build-image.sh gnome       # base + GNOME
sudo sh scripts/build-image.sh gamescope   # base + gamescope
```

脚本在镜像里跑 `install.sh` 铺平台文件、enable 单元，并把 `build/deb/*.deb` 顺带装上。清单来源与实测包数见 `docs/planning/research/06`（base 332 / gnome 621 / gamescope 156 行闭包）。resolute 的坑：minbase 无 `apt`；`chrony` 与 `systemd-timesyncd` 互斥（base 用后者）；gamescope 在 multiverse。

## 自编译组件打包（deb）

自编的 `hexagonrpcd`、`qbootctl`、`iio-sensor-proxy`、`tb9707f-als` 用 `scripts/mkdeb.sh` 打成 **模型后缀** 包（`<name>-tb9707f`），并对同名发行版包声明 `Conflicts/Replaces/Provides`，这样发行版升级不会覆盖我们的二进制。各 `scripts/build-*.sh` 末尾自行调用，产物落 `build/deb/`。

```sh
sh scripts/build-qbootctl.sh        # 末尾产出 qbootctl-tb9707f_*.deb
sh scripts/mkdeb.sh NAME VERSION SRCDIR [STOCK] [DEPENDS]   # 通用入口
```

装好后 `apt-mark hold <name>-tb9707f` 可进一步钉住版本。

## 运行时依赖

```
alsa-ucm-conf >= 1.2.10      pipewire 1.0.5      wireplumber 0.4.17
libspa-0.2-bluetooth         iio-sensor-proxy（本仓构建）   gnome-shell（扩展宿主）
```

## 音频

```
q6asm -> ADSP ASM -> MultiMedia1 -> +-- RX_CODEC_DMA_RX_0 -> SoundWire -> WCD9385 -> 3.5 mm
                                    +-- PRIMARY_MI2S_RX   -> 2x CS35L45  -> 扬声器
```

- 同一时刻只挂一个后端；两条 FE 路由由 `tb9707f-jack.service` 独占，UCM 不碰。
- 插孔状态无 sysfs 节点，读 evdev 的 `EV_SW`。
- UCM 顺序：无耳机 `verb -> Mic -> Speaker`；有耳机 `verb -> Mic -> Speaker -> disdev Speaker -> Headphone`。

## 传感器

`fastrpc -> /dev/fastrpc-sdsp -> hexagonrpcd -> QRTR 400 -> libssc -> iio-sensor-proxy`。

固件数据（`kona_*.json`、`sns_reg_config`、`acdbdata`）由构建者提供的 `vendor.img` 读取（`VENDOR_IMG`），本仓不再分发。
`vendor` 位于 `super` 分区，需先在 recovery 里备份。

## 服务

| 单元 | 顺序 | 说明 |
|---|---|---|
| `tb9707f-ids.service` | 早期 | 由 `machine-id` + `persist` 派生稳定机器标识 |
| `hexagonrpcd-sdsp.service` | `graphical.target` 之后 | DSP 往返不得阻塞首次 modeset |
| `iio-sensor-proxy.service` | `hexagonrpcd-sdsp` 之后 | SSC 后端 |
| `tb9707f-audio.service` | `graphical.target` 之后 | 模块加载 + UCM 设置 |
| `tb9707f-jack.service` | 音频之后 | 插孔路由 |
| `tb9707f-usb3-retrain.service` | 开机 | USB3 retrain 规避 |
| `tb9707f-logrotate.timer` | 开机 | 日志轮转 |

叶子设备不写入 `modules-load.d`，由 udev 按 modalias 绑定。

## 上游来源

| 组件 | 来源 | 固定版本 |
|---|---|---|
| 目录布局（`install.sh`、`platform/`） | `tb323fu-linux` | — |
| hexagonrpcd | [linux-msm/hexagonrpc](https://github.com/linux-msm/hexagonrpc) | 0.5.0 |
| hexagonrpc 补丁 | `MaSieS4Fun/SteamOS-ARM-SM8550` | `3548c401e6d2193a8a9ba7ef08add7074ea53f9e` |
| qbootctl | [linux-msm/qbootctl](https://github.com/linux-msm/qbootctl) | `39a6e6daaf029fb0a083777679a15ea2c18f72de` |
| iio-sensor-proxy / libssc | 上游 tarball + 本地补丁 | 见 `platform/sources/` |

## 免责声明

- 本项目非官方，与联想（Lenovo）、高通（Qualcomm）无隶属或背书关系。
- 修改系统分区会使保修失效，并可能导致设备无法开机、数据丢失。
- 软件按「现状」提供，不附带任何明示或暗示担保；使用风险由使用者承担。
- 本仓不含任何本机固件；`vendor.img` 需自行备份并从自己的设备提取。
- 设备前提：bootloader 必须已解锁（解锁会清空数据、可能失去保修，且需在 Android 侧申请解锁文件）；未解锁的设备不要尝试刷写。

## 致谢
- [Cirrus CS35L45 驱动](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/sound/soc/codecs/cs35l45.c)
- [linux-msm/hexagonrpc](https://github.com/linux-msm/hexagonrpc)、[linux-msm/qbootctl](https://github.com/linux-msm/qbootctl)
- [iio-sensor-proxy / libssc](https://gitlab.freedesktop.org/hadess/iio-sensor-proxy)
- [tb323fu-linux](https://github.com/joonhoekim/tb323fu-linux)：目录与安装器结构参考

## 许可

本项目代码 GPL-2.0-or-later；随附上游组件保持各自许可。见 `LICENSE.md`。
