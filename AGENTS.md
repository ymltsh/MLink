# 妙联（MLink）项目协作约定

## 项目定位与结构
- Flutter 桌面端屏幕互联工具，使用 ADB / scrcpy；主要发布目标是 Windows x64。
- Dart 包名为 `adb_tool`，Windows 二进制仍为 `code.exe`，勿凭品牌名猜测可执行文件名。
- `lib/pages/` 为现有页面，`lib/app/modules/` 按业务组织状态与服务；新增业务优先放对应模块。
- `lib/datasources/` 与 `lib/models/` 管理设备数据；外部命令调用与界面展示分离。
- `lib/core/config/app_config.dart` 管理应用版本与更新接口。
- 本文档以实际源码为准，README 中部分宣传、目录与协议描述可能尚未同步。

## 开发约定
- 使用简体中文沟通、文档和用户提示；保持现有 Material / BLoC 风格。
- 修改前检查 `git status`，保留用户未提交改动，不覆盖、回滚或自动提交无关文件。
- Dart 文件使用 `dart format`，只格式化本次涉及的文件，不全仓格式化。
- 异步操作检查 mounted，释放控制器、网络客户端与子进程资源。
- 执行 ADB / scrcpy / Fastboot 使用独立参数列表，不将用户输入拼接进本机 shell 命令。
- 不结束所有 `code.exe`、ADB 或 scrcpy 进程；只管理能明确识别为本应用启动的进程。
- 不提交设备标识、访问令牌、签名密钥、机器路径与构建产物。
- 新分支默认 `codex/` 前缀，提交消息采用 Conventional Commits。

## 验证
```powershell
dart format <本次修改的 Dart 文件>
flutter build windows --release
```
- 参考 SylphyMusic：编译成功即可交付，测试、功能验证和设备验收由用户负责。默认不新增或运行验证测试，不运行 `flutter analyze`、单元 / Widget / 集成测试、启动冒烟或设备检查；仅在用户明确要求时执行。
- 修复编译错误后重新编译即可，不因历史测试或分析失败追加修复或阻断交付。仅文档或流程配置变更不重建应用。
- CI 仅手动触发 Windows Release 编译，不在 push / PR 时自动运行检查。用户要求检查时如实报告结果，不修改规则掩盖失败。
- Windows 构建依赖 Visual Studio C++ 桌面工具链；安装程序需 Inno Setup 6。

## 更新与发布
- 遵循 `update.md`；配置见 `release_config.json`，工具为 `release.py`。
- `pubspec.yaml` 与 AppConfig 版本、构建号一致；稳定 `version.json` 表示已发布版本，可在本地准备新版时落后。
- 构建号递增，重试显式使用同一 `--build`，不要依赖自动加一。
- 应用自身版本检查仅用户点击“设置 → 关于 → 检查更新”时联网；数值比较 x.y.z，再比较 build。
- Windows x64 首次运行自动从 scrcpy 官方 latest 补全 ADB / scrcpy，默认 `https://hub.wgen.top/` 加速；后续验证并复用本地缓存，不在每次启动追踪 latest。
- 所有 ADB / scrcpy / Fastboot 执行必须经过 `lib/app/modules/tools/services/tool_process.dart`，使用私有运行环境的绝对路径与子进程环境，不修改系统 PATH。Windows Fastboot 从构建机官方 Android SDK Platform Tools 随包带入、按摘要提取到独立私有缓存；生成二进制不提交。
- 刷机任务由工作台持有，固定目标与文件快照，切换页面不停止任务。写入、擦除、解锁等操作必须预览命令并确认；Android Fastboot 通过 USB Host 原生协议执行，能力边界见 `docs/FLASHING.md`。
- Android 作为控制端，经同一入口分派到原生 ADB 协议层，支持无线调试和 USB OTG；投屏采用固定协议版本的 scrcpy 服务端及原生解码，不尝试执行桌面程序。Android 文件保存使用系统目录授权，主机身份仅在应用私有存储加密保存。
- 运行环境安装需先校验官方 SHA256、拒绝不安全归档路径，再验证可执行文件；更新失败保留旧环境，避免覆盖正在使用的文件。
- Windows 默认发布安装程序和便携 ZIP；Android 通过 `--android` 选择，发布要求本机 `android/key.properties` 正式签名。密钥须备份复用且永不提交；详见 `docs/ANDROID.md`。
- Beta/Beta2 创建预发布 Release，不覆盖稳定更新入口；不迁移参考项目的星座彩蛋规则。
- 默认一条 `python release.py --version x.y.z --build N --notes '更新说明'` 完成版本同步、编译、打包和发布，不运行 analyze/test，不要求源码指纹、工具链记录或准备记录。
- `--local-only` 仅打本地包，无需发布说明；`--skip-build` 直接复用对应版本目录的非空产物。旧 `--skip-checks` 兼容但无需传入。
- 允许源码及暂存区有其他改动，只提交 `version.json`。自动推送清单仍要求 HEAD 与远端分支一致，避免附带推送本地源码提交；`--no-push` 可仅发布并写本地清单。正式发布不覆盖已有未提交清单改动。
- Release tag 指向发布开始时的 HEAD，未提交源码不会进入标签；源码提交和同步由维护者独立处理。不遍历远端历史构建号，跨机器发布需协调递增 build。
- Release 先创建草稿、全部资产上传成功后公开，最后写入并只提交 `version.json`。
- 生成发布工具不等于执行发布。只有用户任务包含实际发布意图时，才创建远端 Release、推送或上传产物。
