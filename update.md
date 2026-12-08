# 妙联更新发布体系

参考 SylphyMusic 的简化流程：编译打包 → 上传 Release → 更新并只提交推送版本清单。源码提交独立处理，功能与设备验收由用户负责。

## 更新接口

- 原始清单：https://raw.githubusercontent.com/ymltsh/MLink/main/version.json
- 应用读取：https://hub.wgen.top/https://raw.githubusercontent.com/ymltsh/MLink/main/version.json
- 发布页：https://github.com/ymltsh/MLink/releases/latest

启动不检查；“设置 → 关于 → 检查更新”才读取清单。先按三段数值比较版本，版本相同再比较 build。
有更新展示说明和当前平台下载按钮，无对应产物可打开发布页；错误提示并可点击重试。
链接只接受 HTTPS，网络总超时 15 秒。下载按钮通过系统浏览器打开，不自动安装。

`version.json` 使用 `latest` 和 `history`。latest 必填 version（x.y.z）、build（正整数）、name；
可选 date、notes、urls、page。urls 支持 windows、windows_portable、android。
首次初始化没有虚构下载链接，首次正式发布后由工具写入真实链接。
应用源码版本由发布工具同步到 `pubspec.yaml` 与 `lib/core/config/app_config.dart`；稳定清单以最后一次公开发布为准，旧关于页的 1.0.5 不作为已发布版本依据。

## 前置条件

- Python 3.9+（CI 使用 3.11）、Flutter 3.47.8 与 Windows C++ 桌面工具链。
- 安装 Inno Setup 6，ISCC.exe 在 PATH 或设置 `INNO_SETUP_COMPILER`。
- Flutter 不在 PATH 时设置 `FLUTTER_BIN`。
- 上传需 GitHub CLI，执行 `gh auth login`；Git 推送凭据需可写 `ymltsh/MLink`。
- `release_config.json` 固定 repo、main 分支、品牌、产物前缀与现有 `code.exe` 名称。
- 构建前手动关闭本应用；工具不终止 `code.exe`，避免误伤同名进程。
- 安装包不内嵌 ADB / scrcpy；Windows x64 首次运行从官方 latest 补全环境。版本元数据及必要的 SHA256SUMS 直连官方，只有 ZIP 默认通过 `https://hub.wgen.top/` 加速。官方校验信息不可达时不改用代理提供的摘要；已有有效环境仍可离线使用。macOS/Linux 暂使用系统安装的工具。
- Windows 构建需要本机 Android SDK Build Tools（应用图标解析）和 Platform Tools（Fastboot）。构建脚本将 Fastboot 及其辅助文件、许可证和摘要清单写入忽略提交的资源目录，随应用分发；首次使用提取并校验到私有缓存。

手动检查最新环境时先验证本地缓存，再比较官方 tag 和 ZIP 摘要；二者未变化就复用当前目录，不重复下载。
安装使用独立目录及原子清单切换，失败保留旧环境，并回收尚未切换成功的新目录。
回收仅处理本应用标记且位于缓存根目录内的目录，保留当前版本和一个回退版本。
工具进程持有文件锁租约直到退出，回收会跳过仍在使用的目录；无法清理的文件留待下次检查重试。
旧缓存只有在完整校验后才纳入本应用回收范围，未知目录不会删除。

## 一条命令发布

```powershell
python release.py --version 1.0.2 --build 3 --notes '更新说明'
```

无参数 `python release.py` 可交互填写版本、构建号、类型和多行说明。
工具同步 `pubspec.yaml` 和 AppConfig 版本后，构建 Windows、打包便携 ZIP 与安装程序，
创建草稿、上传全部资产与 SHA256SUMS，成功后公开 Release，最后更新并只提交推送 `version.json`。
Flutter 构建会自行解析依赖，不再单独执行 pub get。

默认不运行 analyze、Flutter/Python 测试、启动冒烟或真机检查，不生成源码指纹、工具链记录或 `artifacts.json`。
编译打包成功即可交付，功能和设备验证由用户自行进行；历史测试失败不作为打包发布的门槛。
CI 仅支持手动触发 Windows Release 编译，不再在 push / PR 时自动运行全套检查。

允许源码、配置及暂存区存在其他未提交改动，工具不会提交它们。
正式版自动推送清单时，HEAD 仍需与 origin/main 一致，以免顺带推送尚未发布的本地源码提交；
可用 `--no-push` 仅发布并更新本地清单。已有未提交的 `version.json` 改动会阻止正式发布，避免覆盖。
Release tag 指向发布开始时的 HEAD；未提交的本地源码可参与编译，但不会出现在该标签源码中。需要源码对应时自行提交同步。

构建号须高于本地稳定清单及历史中的最大值，且不得低于当前源码构建号；新版本须递增构建号。
相同版本重试时显式使用同一 `--build`。不再逐个请求远端历史 Release 源码，跨机器发布时由维护者协调构建号。
Beta/Beta2 创建预发布，仍不覆盖稳定更新清单。

只需本地包或已准备好产物时：

```powershell
python release.py --version 1.0.2 --build 3 --local-only
python release.py --version 1.0.2 --build 3 --notes '更新说明' --skip-build
```

`--local-only` 不需要发布说明、GitHub CLI 或 Git 提交。
`--skip-build` 直接使用对应版本目录中的非空产物，同步源码版本后上传，不重跑测试、构建或打包，也不读取旧准备记录。
复用产物是否来自目标源码由维护者负责；需要重新生成时去掉 `--skip-build`。

| 参数 | 作用 |
| --- | --- |
| --version / --build | 版本号与构建号；构建号缺省当前+1，重复运行须显式指定 |
| --name / --notes / --notes-file | 标题、说明或 UTF-8 说明文件 |
| --beta / --beta2 | tag 与文件名加后缀，创建预发布，不更新稳定清单 |
| --android | 附加 Android 控制端 APK；构建需本机正式签名，见 docs/ANDROID.md |
| --dry-run | 打印计划，不改文件、不构建、不读取凭据、不访问远端 |
| --local-only | 同步版本并只构建本地产物，不发布或改稳定清单 |
| --skip-build | 直接复用对应版本目录中的产物，不要求准备记录 |
| --no-push | 仍创建远端 Release、写本地清单，但不提交推送 |

旧命令的 `--skip-checks` 仍兼容，已无需传入。`--dry-run` 可独立预览计划，不是发布的必经步骤。
发布说明描述用户可感知的新增、修复与使用提示，编译、测试和提交过程留在本地交付汇报中。

## 产物与安装

产物在 `build/releases/<version[-beta|-beta2]>+<build>/`：

- `mlink-setup-<version[-suffix]>.exe`：当前用户安装至 `%LOCALAPPDATA%\Programs\MLink`，无需管理员权限。
- `mlink-windows-<version[-suffix]>.zip`：完整 Windows Release 目录，排除旧 ZIP 与 PDB。
- `mlink-<version[-suffix]>.apk`：仅 --android 时提供。
- `SHA256SUMS.txt`：随 Release 上传校验和。

安装程序创建开始菜单快捷方式、可选桌面快捷方式并注册卸载项。
macOS/Linux 暂无自动打包发布，更新弹窗仍可访问发布页。

## 失败恢复

- 构建失败：版本可能已经同步，修复后使用相同 --version / --build 重跑原命令。
- 上传失败：保留草稿；清单不会提前更新。使用 gh release upload 补全全部产物与校验和，再公开草稿并手动同步清单；或删除失败草稿后重跑。
- 已存在同名 Release：工具拒绝覆盖。新的同版本构建须使用不同版本 tag，或维护者手动处理原 Release。
- 公开成功但推送失败：Release 已存在，勿盲目重跑；检查本地 version.json 和 Git 提交后补推送。
- Beta/Beta2 仅供手动下载；正式版 build 高于已有 beta build，稳定检查入口不分发测试版本。

用户按需检查安装、卸载、便携启动、更新入口和 ADB / scrcpy 真机操作，参考 [测试与真机验收](docs/TESTING.md)。
这些验收独立于发布脚本；编译成功不表示功能验收通过。
