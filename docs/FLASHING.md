# 刷机与命令行

从侧栏或手机抽屉进入“刷机”。此页分别维护 ADB / Recovery 与 Fastboot 的目标列表，不依赖其他页面的当前设备。刷新后手动选择目标；重启进入另一模式后再次刷新、重新选择。离线和未授权设备不可执行操作。

## 常用操作

| 操作 | Windows | Android 控制端 |
| --- | --- | --- |
| ADB 重启到系统、Recovery、Bootloader、Fastbootd、Sideload | 支持，取决于目标系统 | 相同 |
| Recovery ZIP Sideload | 官方 ADB | 原生 sideload-host 协议 |
| Fastboot 查询、刷写单分区、临时启动镜像 | 官方 Fastboot | USB OTG 原生 Fastboot |
| 擦除、槽位 A/B、解锁与重新上锁 | 支持，取决于目标实现 | 相同 |
| 整包 Fastboot update、flashall、format | 官方工具命令；页面提供 update ZIP 入口 | 未实现，使用 Windows |
| 超过设备下载缓冲区的镜像自动拆分 | 官方工具处理其支持的镜像 | 未实现，超限明确拒绝 |

Recovery 必须支持 ADB 并已进入“Apply update from ADB”等接收状态。选择 ZIP 后可填写官方提供的 SHA256；计算摘要期间文件变化会要求重选。Sideload 的传输进度和退出码不能代替设备屏幕上的安装结果。

Fastboot 镜像入口接受 IMG / BIN，分区名可自填。临时启动是否支持、分区是否可写、Bootloader 与 Fastbootd 的区别及槽位规则由目标设备决定。解锁通常清除数据，重新上锁需要完整匹配的官方签名系统；页面不会自动替用户判断镜像兼容性，也不会自动擦除数据或切槽。

执行前展示固定目标、实际参数、文件大小与 SHA256、操作影响。刷写、擦除、槽位和锁状态变更需要确认。任务开始后不会随全局设备选择变化而换目标，切换页面仍继续执行，工作台顶部保留运行状态。退出应用或点击停止前需要确认；停止仅取消本应用客户端，不能撤销设备已经执行的操作，也不能保证设备端安装立即停止。Android 后台存活受系统限制，刷写期间保持应用在前台。

## 命令行

输入以 `adb` 或 `fastboot` 开头的命令，页面自动绑定所选目标，无需添加 `-s`。连接、配对、设备列表等全局命令无需选择目标。禁止命令覆盖页面目标或停止共享 ADB 服务。

```text
adb shell getprop
adb shell getprop ro.boot.slot_suffix
adb logcat -d
fastboot getvar all
fastboot getvar current-slot
```

模板、最近 50 条会话内历史、文件路径插入、实时标准输出/错误、退出码、复制与保存日志均在页面提供。Ctrl+Enter 执行，Alt+↑ / ↓ 选择历史。执行 `adb shell` 进入交互输入；`exit` 结束，停止按钮只停止当前客户端。命令按独立参数传给工具，不通过本机 shell，因此本机管道、重定向和脚本语法不会展开；目标端 shell 命令仍由目标系统解释。

输出保留约 256 KiB，超过上限会截断较早内容。配对命令不保留在历史，配对码在输出中脱敏。其他命令可能包含个人信息，分享日志前自行检查。Android 保存日志使用系统保存窗口。

## 实现与参考

Windows Fastboot 来自构建机官方 Android SDK Platform Tools，连同所需辅助文件和 NOTICE 随包分发；资源摘要验证后提取到独立私有目录，不覆盖正在使用的工具，不修改系统 PATH。ADB 保留现有私有 scrcpy 运行环境。所有调用经 `tool_process.dart`。

Android 不执行桌面二进制。ADB 沿用现有原生协议层；Fastboot 仅认领所选 USB 设备的 Fastboot 接口，逐个处理 INFO / TEXT / DATA / OKAY / FAIL。一次只运行一个刷机页任务，取消和释放仅影响本应用持有的流及 USB 接口。

界面分组参考 [PixelFlasher](https://github.com/badabing2005/PixelFlasher) 的目标、镜像与控制台组织，以及 [Android Toolbox GUI](https://github.com/fatalvirus76/Android_Toolbox_GUI) 的常用 ADB / Fastboot 操作入口；未复制这些项目的实现代码。
协议实现依据 [AOSP Fastboot 文档](https://android.googlesource.com/platform/system/core/+/refs/heads/main/fastboot/README.md) 和 [AOSP ADB Sideload 客户端](https://android.googlesource.com/platform/packages/modules/adb/+/refs/heads/main/client/commandline.cpp)。

按项目约定仅完成 Windows / Android Release 编译；未执行自动测试、启动冒烟、连接设备或实际刷写，厂商设备兼容性需实际验收。
