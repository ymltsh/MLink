# Linux 手动构建

GitHub 仓库的 **Actions → Linux build → Run workflow** 可构建 Linux x64 Release。仅支持手动触发，不在 push / PR 时运行，也不自动发布 Release。

构建完成后，从运行页面的 Artifacts 下载 `mlink-linux-x64-<版本+构建号>`，包含完整安装目录的 `.tar.gz` 和 SHA256 校验文件。解压归档后运行 `./code`，保留同目录下的 `data/` 与 `lib/`。

当前构建环境为 Ubuntu 22.04 x64、Flutter 3.47.8。构建依赖按 [Flutter Linux 官方说明](https://docs.flutter.dev/platform-integration/linux/setup) 安装。设备侧 Agent APK 和摘要已预置在项目中，构建前校验 SHA256、长度及 DEX 内容后直接打包，无需 Android SDK、JDK 或 Gradle，也不打包 Windows Fastboot 文件。

运行依赖 GTK 3 及相关系统库。ADB、scrcpy、Fastboot 使用系统安装的版本；请按发行版的包管理方式安装并完成设备授权。Windows 专用自动化页面当前不在 Linux 导航中显示。

本地构建可先安装同样的 Linux 桌面依赖和 Flutter，再执行：

```sh
python3 tools/verify_bundled_agent.py
flutter build linux --release
```

产物目录：`build/linux/x64/release/bundle/`。Windows 主机不能直接验证 Linux 原生编译，实际结果以手动运行的 Actions 为准。
