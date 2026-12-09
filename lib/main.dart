import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'app/modules/tools/services/local_file_access.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'app/modules/tools/services/tool_process.dart';
import 'app/modules/tools/services/command_runner.dart';
import 'app/modules/device_connection/bloc/device_connection_cubit.dart';
import 'app/modules/tools/widgets/tool_environment_card.dart';
import 'dart:async';
import 'app/modules/tools/services/tool_cancellation.dart';
import 'app/modules/tools/services/mirror_session.dart';
import 'app/modules/screen_mirroring/models/mirror_config.dart';
import 'app/modules/device_connection/services/network_scanner.dart';
import 'app/shell/workspace_shell.dart';
import 'app/widgets/workspace_components.dart';
import 'app/modules/screen_mirroring/models/mirror_draft.dart';
import 'enums/page_category2.dart' as page_category;
import 'pages/device_connection_page.dart';
import 'pages/screen_mirroring_page.dart';
import 'pages/app_management_page.dart';
import 'pages/settings_page.dart';
import 'pages/file_manager_page.dart';
import 'pages/screenshot_page.dart';
import 'pages/operation_automation_page.dart';
import 'app/modules/operation_automation/bloc/operation_automation_cubit.dart';
import 'app/modules/operation_automation/bloc/operation_scheduler_cubit.dart';
import 'app/modules/operation_automation/operation_platform.dart';
import 'app/modules/tools/services/device_session.dart';
import 'package:adb_tool/utils/app_output.dart';
import 'pages/device_operations_page.dart'; // 添加设备操作页面的导入
import 'pages/flashing_page.dart';
import 'app/modules/flashing/bloc/flashing_cubit.dart';
import 'utils/settings_manager.dart'; // 添加这一行
import 'package:adb_tool/app/theme/app_theme.dart';
import 'package:adb_tool/app/modules/settings/bloc/theme_cubit.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isAndroid) {
    LicenseRegistry.addLicense(() async* {
      final entries = await LocalFileAccess.channel.invokeListMethod<dynamic>(
        'licenses',
      );
      for (final entry in entries ?? const []) {
        final data = Map<String, dynamic>.from(entry as Map);
        yield LicenseEntryWithLineBreaks([
          data['name'] as String,
        ], data['text'] as String);
      }
    });
  }

  final themeCubit = ThemeCubit();
  await themeCubit.loadTheme();

  runApp(
    MultiBlocProvider(
      providers: [BlocProvider<ThemeCubit>(create: (_) => themeCubit)],
      child: const AdbToolApp(),
    ),
  );
}

class AdbToolApp extends StatelessWidget {
  const AdbToolApp({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<ThemeCubit, ThemeState>(
      builder: (context, state) {
        return MaterialApp(
          title: '妙联',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.create(state.seedColor, Brightness.light),
          darkTheme: AppTheme.create(state.seedColor, Brightness.dark),
          themeMode: state.themeMode,
          home: const ToolBootstrap(child: AdbHomePage()),
        );
      },
    );
  }
}

class AdbHomePage extends StatefulWidget {
  final CommandRunner? commands;
  final DeviceConnectionCubit? devices;
  final MirrorSession? mirror;
  const AdbHomePage({super.key, this.commands, this.devices, this.mirror});

  @override
  State<AdbHomePage> createState() => _AdbHomePageState();
}

class _AdbHomePageState extends State<AdbHomePage> with WidgetsBindingObserver {
  // 状态变量
  page_category.PageCategory _selectedCategory =
      page_category.PageCategory.deviceConnection;
  set output(String message) => appendAppOutput(message, task: '设备');
  final _lifetime = ToolCancellation();
  late final CommandRunner _commands;
  late final DeviceConnectionCubit _devices;
  StreamSubscription<DeviceConnectionState>? _deviceSubscription;
  late final MirrorSession _mirror;
  late final FlashingCubit _flashing;
  StreamSubscription<FlashingState>? _flashingSubscription;
  final _automation = OperationAutomationCubit();
  StreamSubscription<OperationAutomationState>? _automationSubscription;
  late final OperationSchedulerCubit _scheduler;
  StreamSubscription<OperationSchedulerState>? _schedulerSubscription;
  bool _windowProtected = false;
  bool get _hasProtectedWork =>
      _flashRunning ||
      _automation.state.running ||
      _automation.recordingActive ||
      _automation.state.dirty ||
      _scheduler.hasEnabledTasks;
  bool _flashRunning = false;
  String _flashLabel = '';
  static const _windowGuard = MethodChannel('mlink/window_guard');
  bool get _hasWindowGuard => Platform.isWindows || Platform.isLinux;
  bool _exitPrompt = false;
  String? _mirrorDevice;
  final scanRangeController = TextEditingController();
  final scanPortController = TextEditingController(text: '5555');
  bool _manualScanRange = false;
  final _mirrorDraft = MirrorDraft();
  String? _taskMessage;
  bool _taskError = false;
  int _runningCommands = 0;
  int _taskGeneration = 0;
  List<String> get deviceList => _devices.state.devices;
  String? get selectedDevice => _devices.state.serial;
  List<String> get foundAdbDevices => _devices.state.endpoints;
  String? get selectedFoundDevice => _devices.state.selectedEndpoint;
  List<String> get packageQueryResult => _devices.state.packages;
  Map<String, String> get deviceInfo => _devices.state.info;

  // 控制器
  final ipController = TextEditingController();
  final portController = TextEditingController(text: '5555'); // 添加端口控制器并设置默认值
  final apkController = TextEditingController();
  final bitrateController = TextEditingController();
  final sizeController = TextEditingController();
  final appKeywordController = TextEditingController();

  // 设置页面的状态变量
  final defaultBitrateController = TextEditingController(text: '8');
  final defaultResolutionController = TextEditingController(text: '1080');
  final defaultDpiController = TextEditingController(text: '420');
  bool keepScreenOn = false;
  bool showTouches = false;
  bool turnScreenOff = false;
  bool enableH265 = false; // 添加这一行
  bool enablePhysicalKeyboard = false; // 添加这一行
  bool disableAudio = false;
  bool enableRecording = false;
  bool autoCleanAdbProcess = false; // 添加ADB进程清理开关状态

  // 添加输出面板显示状态控制
  bool autoScanAndConnect = false; // 添加这一行

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _commands =
        widget.commands ?? widget.devices?.commands ?? const CommandRunner();
    _devices = widget.devices ?? DeviceConnectionCubit(commands: _commands);
    _deviceSubscription = _devices.stream.listen((_) {
      if (mounted) setState(() {});
    });
    _mirror =
        widget.mirror ??
        MirrorSession(onLog: (line) => appendAppOutput(line, task: '投屏'));
    _mirror.addListener(_onMirrorChanged);
    _flashing = FlashingCubit();
    _scheduler = OperationSchedulerCubit(
      canRun: () => !_exitPrompt && _automation.canRunScheduled,
      run: (workflow, serial) => _automation.runScheduled(
        DeviceSession(serial, commands: _commands),
        workflow,
      ),
      stop: _automation.stop,
    );
    _schedulerSubscription = _scheduler.stream.listen((_) {
      if (mounted) {
        setState(() {});
        _syncWindowProtection();
      }
    });
    if (Platform.isAndroid) {
      _scheduler.setForeground(
        WidgetsBinding.instance.lifecycleState == null ||
            WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed,
      );
    }
    if (supportsOperationAutomation) unawaited(_scheduler.initialize());
    _automationSubscription = _automation.stream.listen((_) {
      if (mounted) {
        setState(() {});
        _syncWindowProtection();
      }
    });
    if (_hasWindowGuard) {
      _windowGuard.setMethodCallHandler((call) async {
        if (call.method == 'requestClose' &&
            await _confirmTaskExit() &&
            mounted) {
          await _windowGuard.invokeMethod<void>('closeConfirmed');
        }
      });
    }
    _flashingSubscription = _flashing.stream.listen((state) {
      _automation.setBlocked(state.running);
      if (mounted &&
          (_flashRunning != state.running || _flashLabel != state.label)) {
        setState(() {
          _flashRunning = state.running;
          _flashLabel = state.label;
        });
        _syncWindowProtection();
      }
    });
    _initializeDevicePage();
  }

  Future<void> _initializeDevicePage() async {
    try {
      await _loadSettings();
      if (mounted && autoCleanAdbProcess) await cleanAdbProcesses();
      if (mounted) await _devices.refresh();
    } catch (error, stack) {
      if (mounted) {
        setState(
          () => output = reportAppError(
            error,
            stackTrace: stack,
            task: '设备',
            summary: '无法连接 ADB，请检查运行环境',
          ),
        );
      }
    }
  }

  Future<void> _loadSettings() async {
    final settings = await SettingsManager.loadSettings();
    if (!mounted) return;
    setState(() {
      autoScanAndConnect = settings[SettingsManager.keyAutoScanAndConnect];
      keepScreenOn = settings[SettingsManager.keyKeepScreenOn];
      showTouches = settings[SettingsManager.keyShowTouches];
      defaultBitrateController.text =
          settings[SettingsManager.keyDefaultBitrate];
      defaultResolutionController.text =
          settings[SettingsManager.keyDefaultResolution];
      defaultDpiController.text = settings[SettingsManager.keyDefaultDpi];
      turnScreenOff = settings[SettingsManager.keyTurnScreenOff];
      enableH265 = settings[SettingsManager.keyEnableH265]; // 添加这一行
      enablePhysicalKeyboard =
          settings[SettingsManager.keyEnablePhysicalKeyboard]; // 添加这一行
      disableAudio = settings[SettingsManager.keyDisableAudio];
      enableRecording = settings[SettingsManager.keyEnableRecording];
      autoCleanAdbProcess =
          settings[SettingsManager.keyAutoCleanAdbProcess]; // 添加这一行
    });

    scanRangeController.text = settings[SettingsManager.keyScanRange];
    scanPortController.text = settings[SettingsManager.keyScanPort];
    if (autoScanAndConnect && mounted) {
      final found = await scanAdbDevices();
      if (!mounted || found == null) return;
      for (final endpoint in found) {
        if (!mounted) return;
        await runCommand(['adb', 'connect', endpoint]);
      }
    }
  }

  void _onMirrorChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (Platform.isAndroid) {
      _scheduler.setForeground(state == AppLifecycleState.resumed);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_hasWindowGuard) _windowGuard.setMethodCallHandler(null);
    _mirrorDraft.dispose();
    _lifetime.cancel();
    unawaited(_flashingSubscription?.cancel());
    unawaited(_flashing.close());
    unawaited(_automationSubscription?.cancel());
    unawaited(_schedulerSubscription?.cancel());
    unawaited(_scheduler.close());
    unawaited(_automation.close());
    unawaited(_deviceSubscription?.cancel());
    if (widget.devices == null) unawaited(_devices.close());
    _mirror.removeListener(_onMirrorChanged);
    if (widget.mirror == null) _mirror.dispose();
    scanRangeController.dispose();
    scanPortController.dispose();
    // 释放所有控制器
    ipController.dispose();
    portController.dispose(); // 添加端口控制器释放
    apkController.dispose();
    bitrateController.dispose();
    sizeController.dispose();
    appKeywordController.dispose();
    defaultBitrateController.dispose();
    defaultResolutionController.dispose();
    defaultDpiController.dispose();
    super.dispose();
  }

  // 核心功能方法
  void _setTask(String message, {bool error = false}) {
    if (!mounted) return;
    setState(() {
      _taskMessage = message;
      _taskError = error;
    });
  }

  Future<void> runCommand(
    List<String> cmd, {
    bool rethrowErrors = false,
  }) async {
    if (!mounted || cmd.isEmpty) return;
    final session = _devices.session;
    final generation = ++_taskGeneration;
    final label = cmd.length > 1 && cmd[1] == 'pair'
        ? '无线配对'
        : (cmd.first == 'scrcpy' ? '投屏' : '设备操作');
    appendAppOutput('开始执行', task: label);
    setState(() {
      _runningCommands++;
      _taskMessage = '$label正在执行…';
      _taskError = false;
    });
    try {
      final bound = session.bind(cmd);
      if (cmd.first == 'scrcpy') {
        if (_mirror.isActive) throw StateError('已有投屏会话，请先停止');
        _mirrorDevice = session.serial;
        await _mirror.start(bound);
        if (generation == _taskGeneration) {
          _setTask(
            '已为 ${session.serial} 启动${Platform.isAndroid ? '投屏' : '独立投屏窗口'}',
          );
        }
      } else {
        final result = await _commands.run(bound, cancellation: _lifetime);
        if (!mounted) return;
        final out = result.stdout.toString().trim();
        final err = result.stderr.toString().trim();
        final message = [out, err].where((part) => part.isNotEmpty).join('\n');
        appendAppOutput(message.isEmpty ? '执行成功' : message, task: label);
        if (cmd.length > 1 &&
            [
              'connect',
              'disconnect',
              'pair',
              'usb',
              'tcpip',
            ].contains(cmd[1])) {
          await _devices.refresh();
          if (!mounted) return;
          if (cmd[1] == 'connect' &&
              selectedDevice == null &&
              deviceList.length == 1) {
            await _devices.select(deviceList.single);
          }
        }
        if (generation == _taskGeneration) {
          _setTask(
            message.isEmpty
                ? '$label已完成'
                : '$label：${message.split('\n').first}',
          );
        }
      }
    } on ToolCancelled {
      if (generation == _taskGeneration) _setTask('$label已取消');
      if (rethrowErrors) rethrow;
    } catch (error, stack) {
      if (!mounted) return;
      final message = reportAppError(
        error,
        stackTrace: stack,
        task: label,
        summary: label == '无线配对' ? '配对失败，请核对地址、端口和配对码' : '$label失败，请查看日志',
        redact: label == '无线配对' ? [cmd.last] : const [],
      );
      if (generation == _taskGeneration) _setTask(message, error: true);
      if (rethrowErrors) rethrow;
    } finally {
      if (mounted) setState(() => _runningCommands--);
    }
  }

  Future<void> _stopMirror() async {
    try {
      await _mirror.stop();
      if (mounted) {
        _setTask(
          _mirror.isActive ? '投屏仍在运行，请关闭投屏窗口后重试' : '投屏已停止',
          error: _mirror.isActive,
        );
      }
    } catch (error, stack) {
      _setTask(
        reportAppError(
          error,
          stackTrace: stack,
          task: '投屏',
          summary: '停止投屏失败，请查看日志',
        ),
        error: true,
      );
    }
  }

  Future<void> queryPackages() =>
      _devices.queryPackages(appKeywordController.text);

  // 仅终止本应用持有句柄的客户端，不终止共享 ADB 服务。
  Future<void> cleanAdbProcesses() async {
    final count = ownedAdbProcesses.clean();
    if (!mounted) return;
    setState(
      () => output = count == 0
          ? '没有可清理的本应用 ADB 客户端进程'
          : '已请求停止 $count 个本应用 ADB 客户端进程',
    );
  }

  Future<List<String>?> scanAdbDevices() async {
    if (!mounted) return null;
    if (_devices.state.scanning) {
      _devices.cancelScan();
      _setTask('已请求停止扫描');
      return null;
    }
    _setTask(_manualScanRange ? '正在扫描指定范围…' : '正在读取网卡并扫描局域网…');
    try {
      final range = scanRangeController.text.trim();
      if (_manualScanRange) Ipv4Range.parse(range);
      final port = int.tryParse(scanPortController.text.trim());
      if (port == null || port < 1 || port > 65535) {
        throw const FormatException('端口范围为 1–65535');
      }
      final pending = _manualScanRange
          ? _devices.scan(range, port)
          : _devices.scanLocalNetwork(port);
      try {
        await SettingsManager.saveSettings(
          scanRange: range,
          scanPort: port.toString(),
        );
      } catch (error, stack) {
        if (mounted) {
          reportAppError(
            error,
            stackTrace: stack,
            task: '扫描',
            summary: '保存扫描设置失败',
          );
        }
      }
      return await pending;
    } catch (error, stack) {
      if (mounted) {
        _setTask(
          reportAppError(
            error,
            stackTrace: stack,
            task: '扫描',
            summary: '扫描失败，请查看日志',
          ),
          error: true,
        );
      }
      return null;
    }
  }

  MirrorConfig _defaultMirrorConfig() => MirrorConfig(
    bitrate: defaultBitrateController.text,
    maxSize: defaultResolutionController.text,
    dpi: defaultDpiController.text,
    turnScreenOff: turnScreenOff,
    disableAudio: disableAudio,
    h265: enableH265,
    physicalKeyboard: enablePhysicalKeyboard,
    record: enableRecording,
  );

  Future<void> _startOverviewMirroring() async {
    if (_mirror.isActive || selectedDevice == null) return;
    try {
      _mirrorDraft.setSource(MirrorSource.screen);
      final command = _mirrorDraft
          .resolve(_defaultMirrorConfig())
          .command(
            bitrateOverride: bitrateController.text,
            sizeOverride: sizeController.text,
          );
      await runCommand(command);
    } on FormatException catch (error, stack) {
      _setTask(
        reportAppError(
          error,
          stackTrace: stack,
          task: '投屏',
          summary: error.message.toString(),
        ),
        error: true,
      );
    }
  }

  void _syncWindowProtection() {
    if (!_hasWindowGuard || _windowProtected == _hasProtectedWork) return;
    _windowProtected = _hasProtectedWork;
    unawaited(
      _windowGuard
          .invokeMethod<void>('setFlashingBusy', _windowProtected)
          .catchError((Object _) {}),
    );
  }

  Future<bool> _confirmTaskExit() async {
    if (_exitPrompt) return false;
    if (!_hasProtectedWork) return true;
    _exitPrompt = true;
    try {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(
            _flashRunning
                ? '刷机任务仍在运行'
                : _automation.state.running
                ? '自动化工作流仍在运行'
                : _automation.recordingActive
                ? '录制窗口仍在打开'
                : _automation.state.dirty
                ? '工作流尚未保存'
                : '仍有定时任务等待执行',
          ),
          content: Text(
            _flashRunning
                ? '退出会停止当前客户端，不能撤销已执行的命令。刷写或安装期间中断可能导致设备无法启动。是否停止任务并退出？'
                : '${_automation.state.running ? '退出会停止后续节点，已发送的设备操作无法撤回。' : ''}'
                      '${_automation.recordingActive ? '退出会停止录制，尚未保存到节点的片段修改会丢失。' : ''}'
                      '${_automation.state.dirty ? '工作流尚未保存，退出会丢失修改。' : ''}'
                      '${_scheduler.hasEnabledTasks ? '定时任务已保存在本机，但关闭妙联后不会执行，错过的时间不会补跑。' : ''}是否退出？',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('继续使用'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(
                _flashRunning || _automation.state.running
                    ? '停止并退出'
                    : _automation.state.dirty
                    ? '放弃并退出'
                    : '退出',
              ),
            ),
          ],
        ),
      );
      if (!mounted || accepted != true) return false;
      if (_flashRunning) {
        _flashing.stop();
        await _flashing.waitForIdle();
      }
      _automation.stop();
      await _automation.waitForIdle();
      return true;
    } finally {
      _exitPrompt = false;
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_hasProtectedWork,
    onPopInvokedWithResult: (didPop, result) async {
      if (!didPop && _hasProtectedWork && await _confirmTaskExit() && mounted) {
        await SystemNavigator.pop();
      }
    },
    child: WorkspaceShell(
      selected: _selectedCategory,
      onNavigate: (page) => setState(() {
        _selectedCategory = page;
        _taskError = false;
        _taskMessage = null;
      }),
      devices: _devices.state,
      onSelectDevice: (serial) => unawaited(_devices.select(serial)),
      onRefresh: () => unawaited(_devices.refresh()),
      mirrorActive: _mirror.isActive,
      mirrorStopping: _mirror.isStopping,
      mirrorDevice: _mirrorDevice,
      onStopMirror: () => unawaited(_stopMirror()),
      taskMessage: _flashRunning
          ? '刷机：$_flashLabel'
          : _automation.state.running
          ? '自动化（${_automation.state.runningSerial}）：${_automation.state.runningWorkflowName} · ${_automation.state.status}'
          : _devices.state.error ?? _taskMessage,
      taskError:
          !_flashRunning &&
          !_automation.state.running &&
          (_devices.state.error != null || _taskError),
      taskBusy:
          _flashRunning ||
          _automation.state.running ||
          _runningCommands > 0 ||
          _devices.state.scanning ||
          _devices.state.querying,
      child: _buildContent(),
    ),
  );

  Widget _buildContent() {
    final pageDevice = selectedDevice;
    final needsDevice =
        _selectedCategory != page_category.PageCategory.deviceConnection &&
        _selectedCategory != page_category.PageCategory.flashing &&
        _selectedCategory != page_category.PageCategory.operationAutomation &&
        _selectedCategory != page_category.PageCategory.settings;
    if (needsDevice &&
        selectedDevice == null &&
        !(_selectedCategory == page_category.PageCategory.screenMirroring &&
            _mirror.isActive)) {
      final waiting = _devices.state.discovered.where(
        (entry) => entry.statusLabel == '待授权',
      );
      return WorkspaceEmptyState(
        title: waiting.isEmpty ? '先选择一台设备' : '等待手机授权',
        message: waiting.isEmpty
            ? '${Platform.isAndroid ? '连接目标设备的无线调试端口' : '连接手机并开启 USB 调试'}，在顶部选择设备后，即可使用${_selectedCategory.label}。'
            : waiting.first.guidance,
        action: FilledButton.icon(
          onPressed: () => setState(
            () =>
                _selectedCategory = page_category.PageCategory.deviceConnection,
          ),
          icon: const Icon(Icons.add_link),
          label: const Text('前往连接设备'),
        ),
      );
    }
    switch (_selectedCategory) {
      case page_category.PageCategory.flashing:
        return FlashingPage(controller: _flashing);
      case page_category.PageCategory.deviceConnection:
        return DeviceConnectionPage(
          networks: _devices.state.networks,
          selectedNetworkId: _devices.state.selectedNetworkId,
          loadingNetworks: _devices.state.loadingNetworks,
          networkError: _devices.state.networkError,
          onRefreshNetworks: () => unawaited(_devices.refreshNetworks()),
          onNetworkSelected: _devices.selectNetwork,
          manualScanRange: _manualScanRange,
          onManualScanRangeChanged: (value) =>
              setState(() => _manualScanRange = value),
          scanPortController: scanPortController,
          discovered: _devices.state.discovered,
          reconnecting: _devices.state.reconnecting,
          onReconnect: (serial) => unawaited(_devices.reconnect(serial)),
          refreshing: _devices.state.refreshing,
          loadingInfo: _devices.state.loadingInfo,
          isBusy: _runningCommands > 0,
          onStartMirroring: () => unawaited(_startOverviewMirroring()),
          onOpenMirroring: () => setState(
            () =>
                _selectedCategory = page_category.PageCategory.screenMirroring,
          ),
          onStopMirroring: () => unawaited(_stopMirror()),
          isMirrorActive: _mirror.isActive,
          isMirrorStopping: _mirror.isStopping,
          mirrorDevice: _mirrorDevice,
          operationMessage: _devices.state.error ?? _taskMessage,
          operationError: _devices.state.error != null || _taskError,
          scanRangeController: scanRangeController,
          isScanning: _devices.state.scanning,
          deviceList: deviceList,
          selectedDevice: selectedDevice,
          foundAdbDevices: foundAdbDevices,
          selectedFoundDevice: selectedFoundDevice,
          ipController: ipController,
          portController: portController,
          onDeviceSelected: (device) {
            unawaited(_devices.select(device));
          },
          onFoundDeviceSelected: (endpoint) {
            _devices.selectEndpoint(endpoint);
            if (endpoint != null) {
              final parts = endpoint.split(':');
              ipController.text = parts.first;
              if (parts.length == 2) portController.text = parts.last;
            }
          },
          onRefreshDevices: () {
            unawaited(_devices.refresh());
          },
          onRunCommand: runCommand,
          onScanDevices: scanAdbDevices,
          deviceInfo: deviceInfo, // 添加这一行
        );

      case page_category.PageCategory.screenMirroring:
        return ScreenMirroringPage(
          draft: _mirrorDraft,
          selectedDevice: selectedDevice,
          mirrorDevice: _mirrorDevice,
          canStart: selectedDevice != null,
          isStopping: _mirror.isStopping,
          config: _defaultMirrorConfig,
          deviceLabel: deviceInfo['model'],
          isMirrorActive: _mirror.isActive,
          onStop: () {
            unawaited(_stopMirror());
          },
          bitrateController: bitrateController,
          sizeController: sizeController,
          onRunCommand: runCommand,
        );

      case page_category.PageCategory.operationAutomation:
        if (!supportsOperationAutomation) return const SizedBox.shrink();
        return OperationAutomationPage(
          controller: _automation,
          scheduler: _scheduler,
          session: _devices.session,
          blocked: _flashRunning,
        );
      case page_category.PageCategory.appManagement:
        return AppManagementPage(
          querying: _devices.state.querying,
          packagesLoaded: _devices.state.packagesLoaded,
          key: ValueKey(selectedDevice),
          session: _devices.session,
          mirrorActive: _mirror.isActive,
          onMirrorApp: (package, size, dpi) async {
            if (!mounted ||
                selectedDevice == null ||
                selectedDevice != pageDevice ||
                _mirror.isActive) {
              throw StateError('请先停止当前投屏并确认设备连接');
            }
            final command = _mirrorDraft
                .resolve(_defaultMirrorConfig())
                .command(
                  package: package,
                  displaySize: size,
                  dpiOverride: dpi,
                  bitrateOverride: bitrateController.text,
                  sizeOverride: sizeController.text,
                );
            await runCommand(command, rethrowErrors: true);
          },
          apkController: apkController,
          appKeywordController: appKeywordController,
          onRunCommand: runCommand,
          onQueryPackages: () => queryPackages(),
          packageQueryResult: packageQueryResult,
        );

      case page_category.PageCategory.deviceOperations:
        return DeviceOperationsPage(
          key: ValueKey(selectedDevice),
          session: _devices.session,
          onRunCommand: runCommand,
        );

      case page_category.PageCategory.superScreenshot:
        return ScreenshotPage(
          key: ValueKey(selectedDevice),
          serial: selectedDevice ?? '',
        );

      case page_category.PageCategory.fileManager:
        return FileManagerPage(
          key: ValueKey(selectedDevice),
          serial: selectedDevice ?? '',
        );

      case page_category.PageCategory.settings:
        return SettingsPage(
          canControlDevice: selectedDevice != null,
          defaultBitrateController: defaultBitrateController,
          defaultResolutionController: defaultResolutionController,
          defaultDpiController: defaultDpiController,
          onRunCommand: (List<String> command) async {
            try {
              final process = await _devices.session.run(
                command,
                cancellation: _lifetime,
              );
              if (process.exitCode == 0) {
                debugPrint('命令执行成功: ${command.join(" ")}');
                return true;
              } else {
                reportAppError(
                  StateError('${process.stdout}\n${process.stderr}'),
                  task: '设置',
                  summary: '设备设置命令执行失败',
                );
                return false;
              }
            } catch (e, stack) {
              reportAppError(
                e,
                stackTrace: stack,
                task: '设置',
                summary: '设备设置命令执行失败',
              );
              return false;
            }
          },
          keepScreenOn: keepScreenOn,
          showTouches: showTouches,
          autoScanAndConnect: autoScanAndConnect,
          turnScreenOff: turnScreenOff, // 添加这一行
          onKeepScreenOnChanged: (value) {
            setState(() => keepScreenOn = value);
            SettingsManager.saveSettings(keepScreenOn: value);
          },
          onShowTouchesChanged: (value) {
            setState(() => showTouches = value);
            SettingsManager.saveSettings(showTouches: value);
          },
          onAutoScanAndConnectChanged: (value) {
            setState(() => autoScanAndConnect = value);
            SettingsManager.saveSettings(autoScanAndConnect: value);
          },
          onTurnScreenOffChanged: (value) {
            // 添加这一行
            setState(() => turnScreenOff = value);
            SettingsManager.saveSettings(turnScreenOff: value);
          }, // 添加这一行
          enableH265: enableH265, // 添加这一行
          enablePhysicalKeyboard: enablePhysicalKeyboard, // 添加这一行
          onEnableH265Changed: (value) {
            // 添加这一行
            setState(() => enableH265 = value);
            SettingsManager.saveSettings(enableH265: value);
          },
          onEnablePhysicalKeyboardChanged: (value) {
            // 添加这一行
            setState(() => enablePhysicalKeyboard = value);
            SettingsManager.saveSettings(enablePhysicalKeyboard: value);
          },
          disableAudio: disableAudio,
          enableRecording: enableRecording,
          onDisableAudioChanged: (value) {
            setState(() => disableAudio = value);
            SettingsManager.saveSettings(disableAudio: value);
          },
          onEnableRecordingChanged: (value) {
            setState(() => enableRecording = value);
            SettingsManager.saveSettings(enableRecording: value);
          },
          autoCleanAdbProcess: autoCleanAdbProcess,
          onAutoCleanAdbProcessChanged: (value) {
            setState(() => autoCleanAdbProcess = value);
            SettingsManager.saveSettings(autoCleanAdbProcess: value);

            // 如果启用了自动清理，立即执行一次清理
            if (value) {
              cleanAdbProcesses();
            }
          },
          onManualCleanAdbProcess: cleanAdbProcesses,
        );
    }
  }
}
