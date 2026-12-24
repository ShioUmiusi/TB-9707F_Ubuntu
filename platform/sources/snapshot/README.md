# TB-9707F 双摄预览方向

在 GNOME Snapshot 50 中跟随内屏旋转。2026-12-20，用户在 K36 实机上确认前、后摄各方向均正常。此补丁只影响预览，保留传感器标定和 PipeWire 流。它不提供相机驱动或软件 ISP。

## 适用范围

实测组合为 Ubuntu 26.04 arm64、内核 7.3.0 #36、libcamera-tb9707f 0.8.0+af1-1tb9707f1、libspa-0.2-libcamera 1.6.2-1ubuntu1.2+tb9707f5、gstreamer1.0-libcamera-tb9707f 1.28.2+lc080-3tb9707f1 和 gnome-snapshot 50.0-0ubuntu1+tb9707f1。重装时先确认两路 Video/Source 存在。发行版默认相机栈没有在本轮验证。

以 USB 接口朝下、内屏 `DSI-1` 的 Mutter transform 1 为基准。GTK 绘制对象的显式方向会取代自动标签。切换镜头或接到 `MonitorsChanged` 后，重新应用方向。仅匹配补丁中的两条 `object.path`，未匹配、找不到面板或变换超出 0–3 时回到 `auto`。

| 镜头 | 原流标签 | t=1 | t=2 | t=3 | t=0 | 镜像 |
|---|---|---:|---:|---:|---:|---|
| 后摄 OV13B10 | rotate-270 | 90° | 180° | 270° | 0° | 无 |
| 前摄 S5K4H7 | rotate-0 | 270° | 180° | 90° | 0° | 水平一次 |

## 离线交叉构建

在仓库根目录执行。Linux x86_64 需要 Git、Bash、Python 3、dpkg-deb、pkg-config、aarch64-linux-gnu-gcc 和对应 binutils、Rust/Cargo 1.94.0 及 aarch64-unknown-linux-gnu 标准库。先准备 [Snapshot 50.0](https://github.com/GNOME/snapshot/tree/50.0) 的 Git 副本与完整锁定依赖。工具按指定提交导出源码，忽略工作树改动。

```bash
git clone --branch 50.0 --depth 1 https://github.com/GNOME/snapshot.git /tmp/snapshot-50
git -C /tmp/snapshot-50 rev-parse HEAD  # 79cc14698813eb067d7042c3ab4e5bfdf99f204d
cargo vendor --locked --versioned-dirs --manifest-path /tmp/snapshot-50/Cargo.toml /tmp/snapshot-vendor
```

构建使用 Ubuntu 原版包作为资源与依赖模板，并从已知正常的目标系统取得实际共享库。`LIBS` 指向单独的目录，放入 [abi.tsv](abi.tsv) 第三列的库文件（按 SONAME 命名，需复制实际内容）。清单同时列出构建时使用的 pkg-config 描述和库哈希，脚本逐项校验。换库后要重新核对 ABI 和实机表现。

```bash
BASE=/path/to/gnome-snapshot_50.0-0ubuntu1_arm64.deb
LIBS=/path/to/arm64-libs
bash scripts/build-snapshot.sh /tmp/snapshot-50 "$BASE" "$LIBS" /tmp/snapshot-vendor
```

输出到 `build/snapshot/`，可通过 `OUT` 指定不同的输出目录或用 `JOBS` 控制并行度。构建程序和测试时不访问网络。`scripts/build-image.sh gnome` 在默认目录找到上述版本时，经 mmdebstrap 的 `file-mirror-automount` 钩子传给 APT，结束时检查安装状态和版本。缺包时保持原配方。`base` 和 `gamescope` 不使用此目录。不要将本包置于所有配置共用的 `build/deb`。

## 回归及回退

原版 deb、实机验收包及程序的 SHA256 如下。归档时间会影响整包哈希，重建时比较解包内容和权限。

```text
b408152d36e58dd550924f9539b23575a9146dd3e04060b4b828fda9b0ae2585  gnome-snapshot_50.0-0ubuntu1_arm64.deb
2c61e7e759210dfe975df7e5e06a18bf2c46e0e41c8e8ac3df804737f98a4a65  gnome-snapshot_50.0-0ubuntu1+tb9707f1_arm64.deb
6d0fca1a7bab590e03e48b96f0edfaec202fb808828b0c89632ce8f10819d3ca  /usr/bin/snapshot
48b505da591cbf1436bcf2e9d464353ee3b01f9699ce7522c1f56b3bc7c2f735  rotation-tests
```

同一设备升级前先备份原包，关闭取景器。模拟安装应只升级 Snapshot，若 APT 提议移除定制相机栈，停止并核对依赖。在平板上验证 `ldd -r /usr/bin/snapshot`、`dpkg -V gnome-snapshot` 和 `apt-get check`。要恢复旧版，在平板上对校验过的原包执行 `sudo dpkg -i ./gnome-snapshot_50.0-0ubuntu1_arm64.deb`，随后重新检查依赖。

把 ARM64 测试程序 `rotation-tests` 和 [tests](tests) 下的两个脚本复制到平板同一目录，在已登录的 GNOME 用户会话用 `bash test-private.sh` 运行。需要 Python GI、dbus-run-session、GTK 和可用的 Wayland 显示。单独创建 D-Bus 仍可能共用桌面 AT-SPI 端点，必须同时隔离 XDG 运行目录。应有三项测试通过，覆盖面板选择、相机映射与 GTK 连续 11 个方向状态。最后用真实应用分别观察前后摄四向是否正立、切换时是否重复镜像。模拟事件无法代替手持验收。

换用其他内核、桌面或相机栈时，复核摄像头路径、`DSI-1` 和图像标签。照片文件方向、视频录制、外接相机、后摄 AF 和锁定旋转场景应分别验收。
