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

装完在目标系统里启用这几个服务（install.sh 自己不动 systemd）：

```
systemctl enable tb9707f-ids.service
systemctl enable tb9707f-boot-successful.service
systemctl enable hexagonrpcd-sdsp.service
systemctl enable tb9707f-audio.service
systemctl enable tb9707f-jack.service
```

## 音频

两条独立的输出，共用同一个前端 `MultiMedia1`：

```
q6asm -> ADSP ASM -> +-- RX_CODEC_DMA_RX_0 -> SoundWire -> WCD9385 -> 3.5 mm
                     +-- PRIMARY_MI2S_RX   -> 2 x CS35L45 -> 扬声器
```

**同一时刻只能挂一个后端。** 耳机和扬声器都在 `MultiMedia1` 上，两条路由同时开时，
只要其中一边不消费（典型情况：耳机没插，codec 不收 SoundWire 帧），整个 ASM 会话就卡死，
`hw_ptr` 停在前两个 buffer，之后所有播放都失败。所以两条 FE 路由由
`tb9707f-jack.service` 独占开关，**UCM 文件故意不碰它们**：

- 插入耳机 → 耳机路由 on、扬声器路由与两个 AMP off
- 拔下 → 反向

插孔状态没有 sysfs 节点（`/sys/class/switch`、`h2w` 都不存在），只能读 evdev 的 `EV_SW`：

- 进程睡在 `select()` 上，插拔事件毫秒级响应；`EVIOCGSW` 读状态，每 30 s 自检一次
- 实测 60 秒 CPU 增量 0 ms

UCM 有三条容易踩的语义，写错就会出现「插着耳机却从扬声器出声」：

1. `set _verb` 会重置整个设备集合（已启用设备的 DisableSequence 全部执行）
2. 同一 verb 里的播放设备互斥——启用一个会跑上一个的 DisableSequence，**顺序决定结果**
3. `set _disdev X` 对本次会话没 `_enadev` 过的设备是空操作

因此：无耳机 `verb → Mic → Speaker`；有耳机 `verb → Mic → Speaker → disdev Speaker → Headphone`。

### 需要哪些东西

运行时包（install.sh 不装包，由镜像配方负责）：

```
alsa-ucm-conf  1.2.10 或更新    # 没有它 /usr/share/alsa/ucm2 整个目录不存在
pipewire       1.0.5
wireplumber    0.4.17
libspa-0.2-bluetooth            # 蓝牙 A2DP
```

内核侧（细节在内核仓 `the development notes` §9.178–§9.211）：

- `CONFIG_SND_SOC_CS35L45=m`、`CONFIG_SND_SOC_CS35L45_I2C=m`（自动选中 `WM_ADSP`）
- `&q6asmdai` 必须手写 `dai@0..2` 子节点，上游 `sm8250.dtsi` 和 `sm8250-mtp.dts` 都没写
- `audio-codec` 必须是根节点的直接子节点；放进 `/chosen` 就不会被 platform 总线枚举
- MI2S 扬声器：`&q6afedai/dai@16` 的 `qcom,sd-lines = <1>`（SD1/gpio140），
  写 `<0>` 会被解释成 SD0，数据发到没有器件的线上
- SoundWire 端口字长跟随流（16/24 位），由 `qcom_swrm_stream_alloc_ports()` 从 hw_params 取
- 手工 `make` 必须带 `LOCALVERSION=`，否则内核变 `7.3.0+`，所有模块 vermagic 不匹配

### 启动顺序

`tb9707f-audio.service` 是 **`After=graphical.target`**。音频模块的 probe 会在 DSP 上做同步往返，
放在早期启动段里会让面板丢第一次 modeset（内核仓 §9.141）。

`ExecStartPre` 跑 `tb9707f-audio-modules`（按依赖顺序 modprobe，含两个 CS35L45），
`ExecStartPost` 跑 `tb9707f-audio-ucm`（`alsaucm` 一次会话内设 verb 与设备）。
`tb9707f-jack.service` 在两者之后。

单独建一个 unit 装 UCM 会形成 ordering cycle 并被 systemd 丢弃，所以是 `ExecStartPost`
而不是独立服务。

### 已知限制

- **32-bit PCM 与 DSD 不可行**：ADSP 的 `ASM_STREAM_CMD_OPEN_WRITE_V3` 只接受
  `bits_per_sample` 16 与 24，填 32 返回 `EBADPARAM`。这不是 codec 或 SoundWire 的限制。
- **扬声器与耳机共用一个前端**（`MultiMedia1`），由 `tb9707f-jack.service` 按插孔状态二选一；
  不是硬件静音，切换时会有一次 mixer 变更。两条路由同时开会让整个 PCM 卡死。
- **PipeWire 的 sink 固定为 `S24LE`**（`platform/wireplumber/main.lua.d/51-tb9707f-s24.lua`）。
  PipeWire 默认用 `S32LE`，ADSP 的 AFE 端口不接受 32 valid-bit 流，端口起不来、PCM 挂住。
  24-bit 在耳机与扬声器两条路上都验证过。
- **`vdd-batt` 用 `vph_pwr` 占位**：原厂 DT 只声明了 `VA-supply`（S4A），VDD_BATT 的实际电源未确认。
- **boost 调音参数（`cirrus,bst-bpe-*`）主线驱动不支持**，只有 Cirrus 官方 `v6.12-cs35l45` 分支认。
- 扬声器保护固件（`cs35l45-dsp1-spk-prot.wmfw`）已加载，但音频走的是 DSP 旁路，
  保护算法是否真正生效未验证。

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

桌面侧由 `iio-sensor-proxy` 3.9（含 SSC 后端）供给，由 `scripts/build-iio-sensor-proxy.sh` 编出，带一条我们自己的补丁（`platform/sources/iio-sensor-proxy/patches/`）：客户端先于驱动就绪就 claim 会留下残留条目，之后传感器永不启动、延迟的 D-Bus 回复永不返回。实测 `ClaimLight` 返回 `LightLevel = 151.596`（同一时刻 `ssccli` 149 Lux），释放自己的 claim 后仍是 151.596 ⇒ `gsd-power` 持着光感。

udev 规则多加了两条 `fastrpc-adsp*` / `fastrpc-sdsp*` ⇒ `ssc-*` 驱动：上游规则只匹配真正的 IIO 设备，这台机器的传感器都在 SLPI 后面，否则守护进程起来时传感器列表是空的。启停由 `iio-sensor-proxy.service` 负责，排在 `hexagonrpcd-sdsp.service` 之后。

### 自动亮度：`tb9707f-als`

GNOME 自带的环境光处理（gsd 46 `iio_proxy_changed()`）对 lux **线性**映射并截断成**整数百分比**；这块屏 `max_brightness=2047`，1% 就是 20 个寄存器步，所以每次变化都是肉眼可见的跳，且室内 100–300 lux 被挤进几个百分点。

`platform/libexec/tb9707f-als` 接管这条路径：对数曲线（`/etc/tb9707f/als.conf` 可调节点）、200 ms 轮询 + D-Bus 信号双路取数、寄存器级爬坡限速。**手拉亮度条参与计算**：手拉值被当成曲线锚点（`gain = 手拉值 / 曲线值`，限 0.4–4.0，存 `/var/lib/tb9707f/als-gain`），且在光照真正变化前保持用户值不被抢回去。必须先关掉 GNOME 自己那套：

```
gsettings set org.gnome.settings-daemon.plugins.power ambient-enabled false
systemctl enable tb9707f-als.service
```

自测：`/usr/libexec/tb9707f/tb9707f-als --self-test`。

## 待办

- 进 mkosi 构建流程（目前手工 install）
- netplan 的 `macaddress` 改动要进镜像配置
- 音频/震动的校准值采集（扩展 `tb9707f-ids`）
- `iio-sensor-proxy` 3.9 已有构建脚本与补丁；待上机回归一次（重启后走 install.sh 产物，而非 `/usr/local`）。
- 固件返回的 mount matrix 全 0，屏幕方向类功能需要真矩阵
