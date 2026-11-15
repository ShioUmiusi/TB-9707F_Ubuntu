# TB-9707F Ubuntu

Lenovo Legion Y700 Gen1 (TB-9707F) 的 Ubuntu 24.04 rootfs 与设备侧组件。
内核来自 `Y700-Mainline` 仓库（唯一真源），本仓只放 userspace。

## Upstream sources

Every component borrowed from another project, with the pinned reference.
Anything not listed here was written for this project.

| Component | Source | Pinned at | What we use it for |
|---|---|---|---|
| userspace/platform layout | `tb323fu-linux` (Gen5, same product line; local clone at `the tb323fu-linux repository`) | — | `install.sh` structure, `platform/libexec` + systemd unit split |
| hexagonrpcd | [linux-msm/hexagonrpc](https://github.com/linux-msm/hexagonrpc) | `0.5.0` (Debian orig tarball `707a9b7`) | SSC sensor bridge over fastrpc |
| hexagonrpc patch series | `MaSieS4Fun/SteamOS-ARM-SM8550`, path `external-and-mods/kernel/vendor/qcom-gyro/src/hexagonrpc/` | commit `3548c401e6d2193a8a9ba7ef08add7074ea53f9e` | the 7 patches in `platform/sources/hexagonrpc/patches/`; patch 0002 credited upstream to suckbluefrog's Batocera ARM builds |
| `qbootctl` | [linux-msm/qbootctl](https://github.com/linux-msm/qbootctl) | commit `39a6e6daaf029fb0a083777679a15ea2c18f72de` | marks the boot slot successful in the GPT attribute field |
| SSC topology / sensor config | the device's own `vendor.img` | — | never redistributed here; read at build time |

Kernel-side sources (Cirrus CS35L45 driver, reference device trees) are listed
in the kernel repository's README, not here.

本仓的许可见 [LICENSE.md](LICENSE.md)（本项目代码 GPL-2.0-or-later，上游组件各自保留原许可）。
## 目录

```
scripts/build-hexagonrpc.sh      cross-build hexagonrpcd + collect the SSC data (needs VENDOR_IMG)
install.sh                       DESTDIR 安装器（照 TB323FU 的 userspace/platform/install.sh）
platform/libexec/                装到 /usr/libexec/tb9707f/
platform/systemd/system/         装到 /usr/lib/systemd/system/
platform/sources/hexagonrpc/     hexagonrpc source + patch series (no binaries)
build/                           构建产物，gitignore，由 scripts/ 生成
```

## 固件：从你自己的 vendor.img 取，不进仓库

本仓**不包含任何本机固件**。传感器要用的 49 个 `kona_*.json`、`sns_reg_config`、
`acdbdata` 全部在构建时从 **vendor.img** 读出来。

**vendor.img 必须先在 recovery 里备份。**这台机器的 vendor 在 `super` 动态分区里
（`/dev/disk/by-partlabel/super`，8 GiB），运行中的系统既挂不上也拷不出——
`lsblk` 里没有独立的 `vendor` 分区。

```
adb shell ls -l /dev/block/by-name/super
adb pull /dev/block/by-name/super super.img          # 8 GiB
lpunpack super.img .                                 # 得到 vendor.img / product.img / ...
```

然后在 Linux 下直接作为 loop 设备挂载即可（不需要解包）：

```
mount -o loop,ro vendor.img /mnt/vt2
ls /mnt/vt2/etc/sensors/config | wc -l      # 本板应为 49
```

构建时传入：

```
VENDOR_IMG=/path/to/vendor.img sh scripts/build-hexagonrpc.sh
sh install.sh
```

vendor.img 不匹配不会大声报错：DSP 会把配置读进去，找不到它要的传感器，
registry 却是空的。**看到 `sensors/config` 不是 49 个文件就停下。**

## tb9707f-ids

给本机发蓝牙和 WiFi 的地址。**一次挂载 persist，取走所有身份值。**

两个地址都是出厂值，只存在于 `persist` 分区（`/dev/sda2`）：

| 值 | persist 路径 | 消费方 |
|---|---|---|
| 蓝牙 BD_ADDR | `bt_macaddress`（18 B 文本） | QCA6391，通过 `btmgmt public-addr` |
| WiFi MAC | `qca6390/wlan_mac.bin`（`Intf0MacAddress=...`） | QCA6391，通过 udev `.link` |

**为什么必须由 userspace 做**：DTS 是发给每一台机器的同一个文件，而地址每台不同。
用户 m09546 逐字：「出厂地址肯定是不能写进DT的 每颗都不一样 我们怎么对外发布？」

**为什么必须是一个服务**：用户 m09655 明确要求，音频和震动开工时不要再起第二个挂载 persist 的服务。

### persist 里还有、但本服务暂不使用

以下值存在、已记录在案，等对应子系统开工时**扩展本脚本**，不要另起服务：

| persist 路径 | 大小 | 归属 |
|---|---|---|
| `audio/spk_{1,2}_{f0,cal_r,ambient}` | 2–4 B 每个 | 喇叭校准 |
| `aw8697_f0` / `aw8697x_f0` | 4 B（`1700`） | 震动 |
| `aw_cali_lra.txt` | 5 B | 震动校准 |
| `sensors/sensors_list.txt` | 147 B | 传感器 |

这些值该写到哪个路径、给哪个驱动读，**还没查**。先不采集，免得写错地方。

### 地址优先级

1. `/etc/tb9707f/bt-address`、`/etc/tb9707f/wlan-address` —— 用户手工钉的值
2. `persist` 里的出厂值
3. `/etc/machine-id` 派生 —— 稳定且每台唯一，但不是出厂地址

### 为什么 WiFi 不立即生效

`.link` 在接口创建时由 udev 应用；服务运行时 `wlp1s0` 已经存在并且可能正被用来 SSH。
写入 `.link` 后**下次开机生效**。实测：写入后重启，`wlp1s0` 变成 `78:D6:DC`，
与 persist 里的 `78D6DC` 一致（OUI 是联想的 `78:D6:DC`）。

**同时必须删掉 netplan 的 `macaddress: "permanent"`**：NetworkManager 的
`cloned-mac-address=permanent` 会覆盖 udev `.link`，而 QCA 的「permanent」地址
本身每次开机都由固件重新生成（OUI 恒为 `00:03:7F`，后三字节随机）。
本机已改：`/etc/netplan/90-NM-*.yaml` 删掉该行，备份 `.bak-1113`。
**这一改动目前只存在于设备上，尚未进任何仓库** —— mkosi 配置建好后要带上。

### 蓝牙

`btmgmt` 在 stdin 是 `/dev/null` 时不返回；脚本用 `echo |` 给它一个立即结束的 stdin。
对已 powered 的控制器直接设地址会返 `Rejected (0x0b)`，脚本的做法是先 `btmgmt info` 查、
不匹配就直接设，重试最多 6 次（实测第 2 次成功）。

## 安装

```
sh install.sh                          # into /
DESTDIR=/mnt/root sh install.sh        # into a mounted rootfs
```

装完在目标系统里 `systemctl enable tb9707f-ids.service`。

## 传感器（SSC）

传感器的真正介质在 SLPI 上，它**没有存储**：它打开的每个文件都由 `hexagonrpcd`
从本地一棵树里回答。

```
内核 fastrpc -> /dev/fastrpc-sdsp -> hexagonrpcd -> QRTR service 400 -> libssc -> ssccli / iio-sensor-proxy
```

`hexagonrpcd` 必须自己编。Ubuntu 24.04 的 0.4.0 和 Debian 的 0.5.0 **都没有**
`sns_registry` 反向接口，DSP 读 registry 时会报 `Could not find local interface sns_registry`，
然后 `sensor_process` 在 `sns_registry_sensor.c:94` 崩掉，整个 SLPI 被 remoteproc 重置。

```
PDM: service 'sensor_process' crash: '...:SNS_REG_INIT:0x62:sns_registry_s'
qcom_q6v5_pas 5c00000.remoteproc: fatal error received: ...:SNS_RC_SUCCESS == rc
```

补丁在 `platform/sources/hexagonrpc/patches/`，七个。

### 启动顺序不能随便改

`hexagonrpcd-sdsp.service` 是 **`After=graphical.target`**，不是 `sysinit.target`。
早期同步段里插一个 DSP 往返，面板会丢首次 modeset，GNOME 起来但没画面
（内核仓 `the development notes` §9.141）。用户定的硬约束：**所有子系统都要在显示初始化完成后再去初始化。**

实测启动 55 ms，不在 `systemd-analyze blame` 前段。

### registry 为什么要复制

persist 里同时有出厂蓝牙 MAC、Wi-Fi MAC、喇叭校准。DSP 每次启动都写 registry。
让它直写 persist 等于把一块重建不了的分区放在不控制的写路径后面。

`tb9707f-sensors` 把 `persist/sensors/registry/registry` 复制到
`/var/lib/hexagonrpcd/registry`（2.0 MB，251 个条目），DSP 在副本上工作；
副本丢了从 persist 重新种，DSP 写坏了 persist 不受影响。

### 当前状态

`ssccli --sensor accelerometer` 等六类都有真实读数。
**但 GNOME 还看不到**：`iio-sensor-proxy` 3.5（noble）没有 SSC 后端，3.9 才加。

## 待办

- 进 mkosi 构建流程（目前手工 install）
- netplan 的 `macaddress` 改动要进镜像配置
- 音频/震动的校准值采集（扩展 `tb9707f-ids`）
- `iio-sensor-proxy` 3.9（含 SSC 后端）要自己编；noble 只有 3.5
- 固件返回的 mount matrix 全 0，屏幕方向类功能需要真矩阵
