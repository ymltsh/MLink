# Linux 手动构建

正式版 Linux x64 归档可从 [发布页](https://github.com/ymltsh/MLink/releases/latest) 下载；Linux 应用“检查更新”会显示对应下载按钮。维护者可按以下方式手动构建新归档。

GitHub 仓库的 **Actions → Linux build → Run workflow** 可构建 Linux x64 Release。仅支持手动触发，不在 push / PR 时运行，也不自动发布 Release。

构建完成后，从运行页面的 Artifacts 下载 `mlink-linux-x64-<版本+构建号>`，包含完整安装目录的 `.tar.gz` 和 SHA256 校验文件。解压归档后运行 `./code`，保留同目录下的 `data/` 与 `lib/`。

当前构建环境为 Ubuntu 22.04 x64、Flutter 3.47.8。构建依赖按 [Flutter Linux 官方说明](https://docs.flutter.dev/platform-integration/linux/setup) 安装。设备侧 Agent APK 和摘要已预置在项目中，构建前校验 SHA256、长度及 DEX 内容后直接打包，无需 Android SDK、JDK 或 Gradle，也不打包 Windows Fastboot 文件。

运行依赖 GTK 3 及相关系统库。首次启动会检查 ADB、scrcpy、Fastboot；缺失时在欢迎页或设置中的运行环境卡片点击“补全环境（需要 root）”，确认安装命令后通过系统 PolicyKit 授权框安装。已安装且运行正常的工具直接复用，后续启动只检查，不自动升级系统软件包。

自动识别 apt-get、dnf、pacman 或 zypper，使用系统已配置的软件源安装缺失的软件包，由包管理器负责下载及签名校验，不添加第三方仓库。Debian / Ubuntu 安装 `adb`、`fastboot`、`scrcpy`，其余支持的包管理器使用 `android-tools`、`scrcpy`。发行版的软件源需提供对应软件包；安装失败、授权取消、缺少软件包或包管理器锁冲突会在界面提示，可查看日志后重试。

工具版本取决于发行版软件源。Linux 基础投屏码率使用兼容新旧 scrcpy 的 `-b` 参数；音频、摄像头、UHID 键鼠、虚拟显示和单应用投屏仍需要对应的新版本 scrcpy，旧发行版请按所需功能升级工具。

需要安装桌面 PolicyKit 授权工具 `pkexec` 及授权代理。若无授权框，可按“详细信息”中的安装命令在终端手动安装，再点击“检查环境”。妙联不读取或保存 root 密码，也不会以 root 身份运行普通 ADB、投屏和 Fastboot 操作。工具按绝对路径解析，scrcpy 的 ADB 路径仅设置在子进程环境中，不修改系统 PATH。USB 访问权限仍按发行版的 udev 规则和设备授权设置。

Linux 提供与 Windows 相同的节点工作流、录制重放、打开 / 结束应用、设备按键及定时任务，详见 [操作自动化](AUTOMATION.md)。定时执行需保持妙联打开、电脑唤醒及目标设备连接；关闭窗口时会提醒运行中的任务、未保存的工作流和启用的定时任务。独立脚本可导出为 `.sh`。

本地构建可先安装同样的 Linux 桌面依赖和 Flutter，再执行：

```sh
python3 tools/verify_bundled_agent.py
flutter build linux --release
```

产物目录：`build/linux/x64/release/bundle/`。Windows 主机不能直接验证 Linux 原生编译，实际结果以手动运行的 Actions 为准。
