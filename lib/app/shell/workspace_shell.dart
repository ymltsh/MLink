import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../enums/page_category2.dart';
import '../../utils/app_output.dart';
import '../modules/device_connection/bloc/device_connection_cubit.dart';
import '../widgets/workspace_components.dart';
import '../widgets/app_logo.dart';
import '../modules/operation_automation/operation_platform.dart';

class WorkspaceShell extends StatefulWidget {
  final PageCategory selected;
  final ValueChanged<PageCategory> onNavigate;
  final DeviceConnectionState devices;
  final ValueChanged<String?> onSelectDevice;
  final VoidCallback onRefresh;
  final bool mirrorActive;
  final bool mirrorStopping;
  final String? mirrorDevice;
  final VoidCallback onStopMirror;
  final String? taskMessage;
  final bool taskError;
  final bool taskBusy;
  final Widget child;
  const WorkspaceShell({
    super.key,
    required this.selected,
    required this.onNavigate,
    required this.devices,
    required this.onSelectDevice,
    required this.onRefresh,
    required this.mirrorActive,
    required this.mirrorStopping,
    this.mirrorDevice,
    required this.onStopMirror,
    this.taskMessage,
    this.taskError = false,
    this.taskBusy = false,
    required this.child,
  });

  @override
  State<WorkspaceShell> createState() => _WorkspaceShellState();
}

class _WorkspaceShellState extends State<WorkspaceShell> {
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final _logScroll = ScrollController();
  bool _logsOpen = false;
  bool _drawerLogsOpen = false;
  bool _followLogs = true;
  bool _scrollScheduled = false;
  bool _logsDocked = true;

  @override
  void initState() {
    super.initState();
    appOutputNotifier.addListener(_onLogChanged);
    logPanelRequests.addListener(_showRequestedLogs);
    _logScroll.addListener(() {
      if (_logScroll.hasClients) {
        _followLogs = _logScroll.position.extentAfter < 48;
      }
    });
  }

  void _onLogChanged() {
    if ((!_logsOpen && !_drawerLogsOpen) ||
        !_followLogs ||
        _scrollScheduled ||
        !mounted) {
      return;
    }
    _scrollScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollScheduled = false;
      if (mounted && _logScroll.hasClients) {
        _logScroll.jumpTo(_logScroll.position.maxScrollExtent);
      }
    });
  }

  void _showRequestedLogs() {
    if (!mounted) return;
    if (_logsDocked) {
      setState(() {
        _logsOpen = true;
        _followLogs = true;
      });
      _onLogChanged();
    } else {
      _scaffoldKey.currentState?.openEndDrawer();
    }
  }

  @override
  void dispose() {
    appOutputNotifier.removeListener(_onLogChanged);
    logPanelRequests.removeListener(_showRequestedLogs);
    _logScroll.dispose();
    super.dispose();
  }

  static final _pages = [
    PageCategory.deviceConnection,
    PageCategory.screenMirroring,
    if (supportsOperationAutomation) PageCategory.operationAutomation,
    PageCategory.fileManager,
    PageCategory.appManagement,
    PageCategory.superScreenshot,
    PageCategory.deviceOperations,
    PageCategory.flashing,
  ];

  Widget _navigation(bool compact, {bool drawer = false}) {
    final colors = Theme.of(context).colorScheme;
    Widget item(PageCategory page) {
      final selected = widget.selected == page;
      final button = Semantics(
        selected: selected,
        button: true,
        label: compact ? page.label : null,
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(24),
          child: InkWell(
            key: ValueKey('nav-${page.name}'),
            borderRadius: BorderRadius.circular(24),
            onTap: () {
              if (drawer) Navigator.of(context).pop();
              widget.onNavigate(page);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: Row(
                mainAxisAlignment: compact
                    ? MainAxisAlignment.center
                    : MainAxisAlignment.start,
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    width: 56,
                    height: 34,
                    decoration: BoxDecoration(
                      color: selected
                          ? colors.secondaryContainer
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(22),
                    ),
                    child: Icon(
                      page.icon,
                      size: 23,
                      color: selected
                          ? colors.primary
                          : colors.onSurfaceVariant,
                    ),
                  ),
                  if (!compact) ...[
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        page.label,
                        style: TextStyle(
                          fontSize: 14,
                          color: selected
                              ? colors.onSurface
                              : colors.onSurfaceVariant,
                          fontWeight: selected
                              ? FontWeight.w600
                              : FontWeight.w400,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: compact ? Tooltip(message: page.label, child: button) : button,
      );
    }

    return ColoredBox(
      color: colors.surfaceContainer,
      child: SizedBox(
        width: compact ? 80 : 224,
        child: Column(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                compact ? 12 : 28,
                30,
                compact ? 12 : 24,
                28,
              ),
              child: Row(
                mainAxisAlignment: compact
                    ? MainAxisAlignment.center
                    : MainAxisAlignment.start,
                children: [
                  const AppLogo(size: 32),
                  if (!compact) ...[
                    const SizedBox(width: 12),
                    Text(
                      '妙联',
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                  ],
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [..._pages.map(item)],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
              child: _deviceSwitcher(compact),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
              child: item(PageCategory.settings),
            ),
          ],
        ),
      ),
    );
  }

  Widget _deviceSwitcher(bool compact) {
    final state = widget.devices;
    final colors = Theme.of(context).colorScheme;
    final selected = state.discovered
        .where((entry) => entry.serial == state.serial)
        .firstOrNull;
    final label =
        selected?.label ??
        state.serial ??
        (state.devices.isEmpty ? '未连接设备' : '选择设备');
    final menu = PopupMenuButton<String>(
      key: const ValueKey('global-device-picker'),
      tooltip: state.serial == null ? '选择设备' : '$label\n${state.serial}',
      icon: compact ? const Icon(Icons.devices_outlined, size: 23) : null,
      position: PopupMenuPosition.over,
      onSelected: widget.onSelectDevice,
      itemBuilder: (context) => [
        for (final serial in state.devices)
          CheckedPopupMenuItem<String>(
            value: serial,
            checked: serial == state.serial,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  state.discovered
                          .where((entry) => entry.serial == serial)
                          .firstOrNull
                          ?.label ??
                      serial,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(serial, style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
        if (state.devices.isEmpty)
          const PopupMenuItem<String>(enabled: false, child: Text('未连接设备')),
        const PopupMenuDivider(),
        PopupMenuItem<String>(
          enabled: !state.refreshing,
          onTap: widget.onRefresh,
          child: const Text('刷新设备'),
        ),
      ],
      child: compact
          ? null
          : Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              decoration: BoxDecoration(
                color: colors.surfaceContainerLow,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                children: [
                  Icon(Icons.devices_outlined, size: 20, color: colors.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          label,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                              ),
                        ),
                        if (state.serial != null) ...[
                          const SizedBox(height: 3),
                          Text(
                            state.serial!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(
                              context,
                            ).textTheme.bodySmall?.copyWith(fontSize: 10),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const Icon(Icons.expand_more, size: 16),
                ],
              ),
            ),
    );
    if (compact) return menu;
    return Row(
      children: [
        Expanded(child: menu),
        const SizedBox(width: 2),
        IconButton(
          tooltip: '刷新设备',
          onPressed: state.refreshing ? null : widget.onRefresh,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints.tightFor(width: 28, height: 36),
          icon: state.refreshing
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.refresh_rounded, size: 18),
        ),
      ],
    );
  }

  Widget _deviceBar(bool narrow, bool docked) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      color: colors.surfaceContainerLow,
      padding: EdgeInsets.fromLTRB(
        narrow ? 8 : 24,
        narrow ? 12 : 24,
        24,
        narrow ? 12 : 18,
      ),
      child: Row(
        children: [
          if (narrow)
            IconButton(
              tooltip: '打开导航',
              onPressed: () => _scaffoldKey.currentState?.openDrawer(),
              icon: const Icon(Icons.menu_rounded, size: 20),
            ),
          Expanded(
            child: Text(
              widget.selected.label,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
          ),
          if (widget.mirrorActive)
            Tooltip(
              message: '停止 ${widget.mirrorDevice ?? "设备"} 的投屏',
              child: narrow
                  ? IconButton(
                      key: const ValueKey('global-stop-mirror'),
                      onPressed: widget.mirrorStopping
                          ? null
                          : widget.onStopMirror,
                      icon: const Icon(Icons.stop_circle_outlined, size: 20),
                    )
                  : OutlinedButton.icon(
                      key: const ValueKey('global-stop-mirror'),
                      onPressed: widget.mirrorStopping
                          ? null
                          : widget.onStopMirror,
                      icon: const Icon(Icons.stop_rounded, size: 18),
                      label: Text(widget.mirrorStopping ? '正在停止' : '停止投屏'),
                    ),
            ),
          IconButton(
            key: const ValueKey('toggle-task-logs'),
            tooltip: '日志',
            onPressed: () => _toggleLogs(docked),
            icon: Icon(
              Icons.view_sidebar_outlined,
              size: 20,
              color: (docked ? _logsOpen : _drawerLogsOpen)
                  ? colors.primary
                  : colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  void _toggleLogs(bool docked) {
    _followLogs = true;
    if (docked) {
      setState(() => _logsOpen = !_logsOpen);
      _onLogChanged();
    } else {
      _scaffoldKey.currentState?.openEndDrawer();
    }
  }

  Widget _logPanel({required bool docked}) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      key: const ValueKey('right-log-panel'),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLowest,
        border: Border(left: BorderSide(color: colors.outlineVariant)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
            child: Row(
              children: [
                Text('运行日志', style: Theme.of(context).textTheme.titleSmall),
                const Spacer(),
                IconButton(
                  tooltip: '复制日志',
                  icon: const Icon(Icons.copy_outlined, size: 17),
                  onPressed: () async {
                    await Clipboard.setData(
                      ClipboardData(text: appOutputNotifier.value),
                    );
                    if (mounted) {
                      ScaffoldMessenger.of(
                        context,
                      ).showSnackBar(const SnackBar(content: Text('日志已复制')));
                    }
                  },
                ),
                IconButton(
                  tooltip: '清除日志',
                  icon: const Icon(Icons.delete_outline, size: 18),
                  onPressed: clearAppOutput,
                ),
                IconButton(
                  key: const ValueKey('close-task-logs'),
                  tooltip: '收起日志',
                  icon: const Icon(Icons.chevron_right_rounded),
                  onPressed: () {
                    if (docked) {
                      _toggleLogs(true);
                    } else {
                      _scaffoldKey.currentState?.closeEndDrawer();
                    }
                  },
                ),
              ],
            ),
          ),
          const Divider(),
          Expanded(
            child: Scrollbar(
              controller: _logScroll,
              child: SingleChildScrollView(
                controller: _logScroll,
                padding: const EdgeInsets.all(16),
                child: SizedBox(
                  width: double.infinity,
                  child: ValueListenableBuilder<String>(
                    valueListenable: appOutputNotifier,
                    builder: (_, value, __) => SelectableText(
                      value.isEmpty ? '暂无运行日志' : value,
                      style: Theme.of(
                        context,
                      ).textTheme.bodySmall?.copyWith(fontFamily: 'Consolas'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _page(bool narrow) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.taskError && widget.taskMessage != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 4, 24, 0),
            child: WorkspaceNotice(widget.taskMessage!, error: true),
          ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, area) {
              if (area.maxHeight >= 360) {
                return Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1280),
                    child: widget.child,
                  ),
                );
              }
              return SingleChildScrollView(
                child: SizedBox(height: 500, child: widget.child),
              );
            },
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final narrow = constraints.maxWidth < 680;
      final docked = constraints.maxWidth >= 1000;
      _logsDocked = docked;
      return Scaffold(
        key: _scaffoldKey,
        drawer: narrow
            ? Drawer(child: SafeArea(child: _navigation(false, drawer: true)))
            : null,
        endDrawer: docked
            ? null
            : Drawer(
                width: math.min(380, constraints.maxWidth * .92),
                child: SafeArea(child: _logPanel(docked: false)),
              ),
        onEndDrawerChanged: (open) {
          if (!mounted) return;
          setState(() => _drawerLogsOpen = open);
          if (open) {
            _followLogs = true;
            _onLogChanged();
          }
        },
        body: SafeArea(
          child: Row(
            children: [
              if (!narrow) _navigation(constraints.maxWidth < 960),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _deviceBar(narrow, docked),
                    Expanded(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: SizedBox(
                              key: const ValueKey('workspace-content'),
                              child: _page(narrow),
                            ),
                          ),
                          if (docked && _logsOpen)
                            SizedBox(
                              width: (constraints.maxWidth * .28).clamp(
                                280.0,
                                400.0,
                              ),
                              child: _logPanel(docked: true),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
