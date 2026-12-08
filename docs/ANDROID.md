# Android 控制端

Android 与 Windows 一样作为控制端，连接并管理另一台已开启调试的 Android 设备；无需在控制端安装命令行 ADB、Root 或 Termux。

## 连接

- 无线调试：在目标设备的开发者选项中开启无线调试，用“使用配对码配对设备”提供的地址、配对端口和六位码完成配对，再使用无线调试首页的连接端口连接。两个端口不能混用。控制端与目标设备应处于可互通的网络。
- 传统 TCP ADB：目标设备已开启 TCP ADB 时，直接填写地址与端口连接；在目标设备上允许 RSA 调试授权。
- USB OTG：控制端手机需支持 USB Host，使用可传输数据的 OTG 连接，在控制端允许应用访问 USB，在目标设备允许 USB 调试授权，然后刷新设备。只认领 ADB 接口，不访问其他 USB 功能。
- 支持多台设备连接；操作始终绑定当前选择的设备。退出或取消只清理本应用的流、连接和 USB 句柄。
- Fastboot 使用 USB OTG，进入 Bootloader / Fastbootd 后在“刷机”页重新刷新并选择设备。模式切换后 USB 标识可能变化，不能沿用之前的 ADB 目标。Windows 使用 Fastboot 时另需系统正确安装设备驱动。

## 功能与保存

复用现有设备信息、进程、应用管理、文件管理、权限修改、截图和重启操作。ADB shell 使用 v2 协议分别接收标准输出、错误和退出码；文件使用二进制 sync 协议，下载先写临时文件，完成后替换目标。

应用名称、版本和图标通过控制端 PackageManager 解析下载到缓存的目标 APK，Windows 继续使用 aapt2。
上传使用系统文件选择器；下载与安装包提取使用系统目录授权，先下载到应用内，再复制到所选目录。保存失败时保留本机副本。
设置中的“本机文件”提供下载、提取包、截图和录制的打开、分享与另存入口。

投屏在 Android 原生页面显示，使用 MediaCodec 解码 H.264/H.265，AudioTrack 播放 AAC 音频，支持触控、多指、导航键、外接键盘、文字粘贴、音频模式、摄像头来源、单应用虚拟显示和 MP4 录制。录制保存在本机文件中；编码与虚拟显示是否可用取决于目标系统和硬件。桌面的 UHID 键盘选项在手机端由原生按键转发替代。
返回键退出投屏，页面内“返回”按钮向目标设备发送返回键；屏幕旋转保留同一会话。切到其他应用后，不承诺系统后台保活。

最低 Android 版本由当前 Flutter SDK 决定，本轮构建为 Android 7.0（API 24）。目标设备必须提供所用 ADB 服务；高级投屏、音频、摄像头与虚拟显示有各自系统要求。
Root 文件传输沿用现有明确拒绝的行为；对目标设备的 Root 操作仍需设备本身已授权。

“刷机”页支持 ADB Recovery Sideload 和原生 USB Fastboot。手机端提供镜像传输、单分区刷写、临时启动、擦除、槽位和锁状态命令；大型镜像自动拆分、整包 Fastboot update / flashall、format 使用 Windows 官方 Fastboot。Sideload 需要目标 Recovery 进入接收状态且支持 ADB；完成传输不代表 Recovery 安装成功。完整范围与命令行用法见 [刷机与命令行](FLASHING.md)。

## 构建与签名

```powershell
flutter build apk --release
python release.py --version 1.0.2 --build 3 --android --local-only
```

Android 工程使用 Gradle 8.14.3、AGP 8.11.1、Kotlin 2.2.20、Java 17 编译设置；本轮构建使用 Flutter 3.47.8 与 JDK 21。
`release.py --android` 要求本机 `android/key.properties`，只打普通开发包时可使用既有调试签名。
配置内容如下，路径相对 android 目录，实际密码不得提交：

```properties
storeFile=mlink-release.jks
storePassword=<本机密码>
keyAlias=mlink
keyPassword=<本机密码>
```

签名密钥与配置已在 Git 忽略范围内，必须单独备份并在后续升级时复用。保持现有包名 `com.example.code`；若旧调试包与新版冲突，先备份本机文件，再卸载旧包后安装。
发布命令附加 `--android` 后，同时生成并上传 APK、Windows 安装程序和便携 ZIP，稳定清单增加 Android 下载地址。

## 实现与依赖

- 所有业务仍经过 `tool_process.dart`；Android 分派到 `AndroidToolProcess`，通过平台通道将字节流、退出码和取消映射到现有 Process 接口。
- `AdbBridge` 使用 [libadb-android 3.1.1](https://github.com/MuntashirAkon/libadb-android/tree/3.1.1)，通过 Conscrypt 处理无线调试 TLS 与配对。RSA 主机身份由 AndroidKeyStore 的 AES-GCM 密钥加密，保存在应用不备份目录；不会写入源码或日志。
- 身份证书签名通过 `JcaContentSignerBuilder("SHA256withRSA")` 使用 Android JCA 默认 Provider 选择，不绑定 BC。显式创建的 BC Provider 依赖反射注册算法，Release 的 R8 裁剪可能移除 RSA 注册类并导致初始化失败；无需为此替换系统 Provider 或重置已有身份。
- `UsbAdbTransport` 将应用已获得权限的 USB ADB 接口接入同一协议层，本地代理只监听回环地址、只接受一次连接并随会话关闭。
- `AndroidFastboot` 按 USB Fastboot 接口及状态协议独占所选目标，按设备缓冲区检查单镜像大小；`AdbBridge` 实现 `sideload-host` 分块按需读取，并将交互 shell 输入映射到独立任务流。
- 投屏固定使用官方 [scrcpy 3.3.4](https://github.com/Genymobile/scrcpy/tree/v3.3.4) 的服务端和对应协议。构建时下载并核对固定官方 SHA256：`8588238c9a5a00aa542906b6ec7e6d5541d9ffb9b5d0f6e1bc0e365e2303079e`；仅写入忽略提交的构建目录。Android 启动无需联网下载工具。
- Android APK 附带 libadb、scrcpy、Conscrypt、Bouncy Castle 和 Spake2 许可，设置“开源许可”可查看。Spake2 为动态原生依赖，其 LGPL 许可及所引用 GPL 文本一同分发；对应源码和重建方式见 [Spake2 Java](https://github.com/MuntashirAkon/spake2-java)。修改原生库时可在 Gradle 中替换该依赖后重新打包安装。

本轮按协作约定只编译交付，没有运行静态分析、自动测试、启动冒烟或连接实际设备；编译成功不代表已完成 Android 厂商、USB 和投屏兼容性验收。
