import 'package:adb_tool/utils/app_output.dart';
import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../app/modules/device_connection/models/device_entry.dart';
import '../app/modules/device_connection/services/local_network_service.dart';
import '../app/modules/device_connection/widgets/pair_device_dialog.dart';
import '../app/widgets/workspace_components.dart';

class DeviceConnectionPage extends StatefulWidget {
  final TextEditingController scanRangeController;
  final bool isScanning;
  final TextEditingController scanPortController;
  final List<LocalNetwork> networks;
  final String? selectedNetworkId;
  final bool loadingNetworks;
  final String? networkError;
  final bool manualScanRange;
  final VoidCallback onRefreshNetworks;
  final ValueChanged<String> onNetworkSelected;
  final ValueChanged<bool> onManualScanRangeChanged;
  final List<String> deviceList;
  final List<DeviceEntry> discovered;
  final bool refreshing;
  final Set<String> reconnecting;
  final ValueChanged<String>? onReconnect;
  final bool loadingInfo;
  final bool isBusy;
  final String? selectedDevice;
  final List<String> foundAdbDevices;
  final String? selectedFoundDevice;
  final TextEditingController ipController;
  final TextEditingController portController;
  final Function(String?) onDeviceSelected;
  final Function(String?) onFoundDeviceSelected;
  final VoidCallback onRefreshDevices;
  final Function(List<String>) onRunCommand;
  final VoidCallback onScanDevices;
  final VoidCallback? onStartMirroring;
  final Map<String, String> deviceInfo;
  final VoidCallback? onOpenMirroring;
  final VoidCallback? onStopMirroring;
  final bool isMirrorActive;
  final bool isMirrorStopping;
  final String? mirrorDevice;
  final String? operationMessage;
  final bool operationError;

  const DeviceConnectionPage({
    super.key,
    required this.scanRangeController,
    required this.isScanning,
    required this.scanPortController,
    this.networks = const [],
    this.selectedNetworkId,
    this.loadingNetworks = false,
    this.networkError,
    this.manualScanRange = false,
    required this.onRefreshNetworks,
    required this.onNetworkSelected,
    required this.onManualScanRangeChanged,
    required this.deviceList,
    this.discovered = const [],
    this.refreshing = false,
    this.reconnecting = const {},
    this.onReconnect,
    this.loadingInfo = false,
    this.isBusy = false,
    required this.selectedDevice,
    required this.foundAdbDevices,
    required this.selectedFoundDevice,
    required this.ipController,
    required this.portController,
    required this.onDeviceSelected,
    required this.onFoundDeviceSelected,
    required this.onRefreshDevices,
    required this.onRunCommand,
    required this.onScanDevices,
    required this.deviceInfo,
    this.onStartMirroring,
    this.onOpenMirroring,
    this.onStopMirroring,
    this.isMirrorActive = false,
    this.isMirrorStopping = false,
    this.mirrorDevice,
    this.operationMessage,
    this.operationError = false,
  });

  @override
  State<DeviceConnectionPage> createState() => _DeviceConnectionPageState();
}

class _DeviceConnectionPageState extends State<DeviceConnectionPage> {
  final _connectionForm = GlobalKey<FormState>();
  List<String> _history = [];
  String? _error;
  bool _connecting = false;
  final _connectorUpdates = ValueNotifier<int>(0);
  bool _connectorOpen = false;
  bool _connectorRefreshScheduled = false;
  int _connectorTab = 0;
  bool get _busy => _connecting || widget.isBusy;

  @override
  void initState() {
    super.initState();
    unawaited(_loadHistory());
  }

  void _update(VoidCallback change) {
    if (!mounted) return;
    setState(change);
    _refreshConnector();
  }

  void _refreshConnector() {
    if (!_connectorOpen || _connectorRefreshScheduled) return;
    _connectorRefreshScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _connectorRefreshScheduled = false;
      if (mounted && _connectorOpen) _connectorUpdates.value++;
    });
  }

  @override
  void didUpdateWidget(covariant DeviceConnectionPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _refreshConnector();
  }

  @override
  void dispose() {
    _connectorUpdates.dispose();
    super.dispose();
  }

  Future<void> _loadHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (mounted) {
        _update(() => _history = prefs.getStringList('historyDevices') ?? []);
      }
    } catch (error, stack) {
      if (mounted) {
        _update(
          () => _error = reportAppError(
            error,
            stackTrace: stack,
            task: '设备',
            summary: '读取最近连接地址失败，可继续手动连接。',
          ),
        );
      }
    }
  }

  Future<void> _saveHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList('historyDevices', _history);
    } catch (error, stack) {
      if (mounted) {
        _update(
          () => _error = reportAppError(
            error,
            stackTrace: stack,
            task: '设备',
            summary: '保存最近连接地址失败。',
          ),
        );
      }
    }
  }

  Future<void> _connect() async {
    if (_busy || !(_connectionForm.currentState?.validate() ?? false)) return;
    await _connectAddress(
      '${widget.ipController.text.trim()}:${widget.portController.text.trim()}',
    );
  }

  Future<void> _connectAddress(String endpoint) async {
    if (_busy || !mounted) return;
    _update(() {
      _connecting = true;
      _error = null;
      _history = [
        endpoint,
        ..._history.where((item) => item != endpoint),
      ].take(10).toList();
    });
    await _saveHistory();
    if (!mounted) return;
    try {
      await widget.onRunCommand(['adb', 'connect', endpoint]);
    } catch (error, stack) {
      if (mounted) {
        _update(
          () => _error = reportAppError(
            error,
            stackTrace: stack,
            task: '设备',
            summary: '连接失败，请查看日志',
          ),
        );
      }
    } finally {
      if (mounted) _update(() => _connecting = false);
    }
  }

  Future<void> _pair() async {
    final command = await showDialog<List<String>>(
      context: context,
      builder: (_) => PairDeviceDialog(initialHost: widget.ipController.text),
    );
    if (mounted && command != null) await widget.onRunCommand(command);
  }

  List<DeviceEntry> get _entries => widget.discovered.isEmpty
      ? widget.deviceList
            .map((serial) => DeviceEntry(serial, DeviceStatus.ready))
            .toList()
      : widget.discovered;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(24),
    children: [
      if (_error != null && !_connectorOpen) ...[
        WorkspaceNotice(_error!, error: true),
        const SizedBox(height: 16),
      ],
      if (widget.selectedDevice != null) ...[
        _deviceOverview(context),
        const SizedBox(height: 20),
        _information(context),
        if (_entries.any((entry) => entry.serial != widget.selectedDevice)) ...[
          const SizedBox(height: 20),
          Card(
            child: ExpansionTile(
              title: Text('其他设备（${_entries.length - 1}）'),
              children: [
                _deviceList(
                  context,
                  _entries
                      .where((entry) => entry.serial != widget.selectedDevice)
                      .toList(),
                ),
              ],
            ),
          ),
        ],
      ] else if (_entries.isNotEmpty) ...[
        Row(
          children: [
            Text('已发现设备', style: Theme.of(context).textTheme.titleMedium),
            const Spacer(),
            _addButton(),
          ],
        ),
        const SizedBox(height: 16),
        WorkspaceSection(child: _deviceList(context, _entries)),
      ] else
        WorkspaceSection(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 36),
            child: Column(
              children: [
                Icon(
                  Icons.devices_other_rounded,
                  size: 48,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(height: 20),
                Text('连接设备', style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 8),
                Text(
                  '连接 USB 并开启 USB 调试',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 24),
                _addButton(),
              ],
            ),
          ),
        ),
      if (widget.refreshing)
        const Padding(
          padding: EdgeInsets.only(top: 12),
          child: LinearProgressIndicator(),
        ),
    ],
  );

  Widget _addButton() => OutlinedButton.icon(
    key: const ValueKey('add-device'),
    onPressed: _showConnector,
    icon: const Icon(Icons.add_rounded, size: 18),
    label: const Text('添加设备'),
  );

  Widget _deviceOverview(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final model = widget.deviceInfo['model'];
    final entry = _entries.where(
      (entry) => entry.serial == widget.selectedDevice,
    );
    final label = model != null && model.isNotEmpty && model != '未知'
        ? model
        : entry.isEmpty
        ? widget.selectedDevice!
        : entry.first.label;
    final activeHere =
        widget.isMirrorActive && widget.mirrorDevice == widget.selectedDevice;
    return WorkspaceSection(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text('当前设备', style: Theme.of(context).textTheme.bodySmall),
              const Spacer(),
              _addButton(),
            ],
          ),
          const SizedBox(height: 20),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: colors.primary.withValues(alpha: .10),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(
                  Icons.devices_other_rounded,
                  size: 32,
                  color: colors.primary,
                ),
              ),
              const SizedBox(width: 20),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                    const SizedBox(height: 6),
                    SelectableText(
                      widget.selectedDevice!,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.circle, size: 7, color: colors.primary),
                        const SizedBox(width: 6),
                        Text(
                          activeHere ? '投屏中' : '已连接',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: colors.primary),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          Wrap(
            spacing: 12,
            runSpacing: 10,
            children: [
              FilledButton.icon(
                key: const ValueKey('overview-start-mirror'),
                onPressed: activeHere
                    ? (widget.isMirrorStopping ? null : widget.onStopMirroring)
                    : (widget.isMirrorActive || _busy
                          ? null
                          : widget.onStartMirroring),
                icon: Icon(
                  activeHere ? Icons.stop_rounded : Icons.play_arrow_rounded,
                  size: 20,
                ),
                label: Text(
                  activeHere
                      ? '停止投屏'
                      : widget.isMirrorActive
                      ? '其他设备正在投屏'
                      : '开始投屏',
                ),
              ),
              OutlinedButton.icon(
                onPressed: widget.onOpenMirroring,
                icon: const Icon(Icons.tune_rounded, size: 18),
                label: const Text('投屏设置'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _deviceList(BuildContext context, List<DeviceEntry> entries) => Column(
    children: entries.map((entry) {
      final ready = entry.status == DeviceStatus.ready;
      return ListTile(
        key: ValueKey('device-${entry.serial}'),
        contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        leading: Icon(
          ready ? Icons.devices_outlined : Icons.warning_amber_rounded,
          color: ready
              ? Theme.of(context).colorScheme.primary
              : Theme.of(context).colorScheme.onSurfaceVariant,
        ),
        title: Text(entry.label, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              ready ? entry.serial : entry.guidance,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            if (entry.status == DeviceStatus.offline &&
                widget.onReconnect != null &&
                MediaQuery.sizeOf(context).width < 600)
              _reconnectButton(entry),
          ],
        ),
        trailing: ready
            ? const Icon(Icons.chevron_right_rounded, size: 20)
            : entry.status == DeviceStatus.offline &&
                  widget.onReconnect != null &&
                  MediaQuery.sizeOf(context).width >= 600
            ? _reconnectButton(entry)
            : Text(
                entry.statusLabel,
                style: Theme.of(context).textTheme.bodySmall,
              ),
        onTap: ready ? () => widget.onDeviceSelected(entry.serial) : null,
      );
    }).toList(),
  );

  Widget _reconnectButton(DeviceEntry entry) {
    final busy = widget.reconnecting.contains(entry.serial);
    return TextButton.icon(
      key: ValueKey('reconnect-${entry.serial}'),
      onPressed: busy ? null : () => widget.onReconnect!(entry.serial),
      icon: busy
          ? const SizedBox.square(
              dimension: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.refresh_rounded, size: 18),
      label: Text(busy ? '重连中…' : '尝试重连'),
    );
  }

  Widget _information(BuildContext context) => WorkspaceSection(
    title: '设备信息',
    child: widget.loadingInfo
        ? const LinearProgressIndicator()
        : LayoutBuilder(
            builder: (context, area) {
              final columns = (area.maxWidth / 250).floor().clamp(1, 3);
              final width = (area.maxWidth - (columns - 1) * 24) / columns;
              return Wrap(
                spacing: 24,
                runSpacing: 24,
                children: [
                  for (final field in {
                    'android_version': 'Android',
                    'screen_size': '分辨率',
                    'memory': '内存',
                    'storage': '存储',
                    'cpu_abi': '架构',
                    'battery': '电量',
                  }.entries)
                    SizedBox(
                      width: width,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            field.value,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          const SizedBox(height: 6),
                          SelectableText(
                            widget.deviceInfo[field.key] ?? '未知',
                            style: Theme.of(context).textTheme.bodyLarge,
                          ),
                        ],
                      ),
                    ),
                ],
              );
            },
          ),
  );

  Future<void> _showConnector() async {
    if (_connectorOpen) return;
    _connectorOpen = true;
    if (widget.networks.isEmpty && !widget.loadingNetworks) {
      widget.onRefreshNetworks();
    }
    try {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => ListenableBuilder(
          listenable: _connectorUpdates,
          builder: (context, _) => Dialog(
            insetPadding: const EdgeInsets.all(20),
            clipBehavior: Clip.antiAlias,
            child: Container(
              width: 620,
              constraints: BoxConstraints(
                maxHeight: math.min(
                  660,
                  MediaQuery.sizeOf(context).height - 64,
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 16, 12, 8),
                    child: Row(
                      children: [
                        Text(
                          '添加设备',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const Spacer(),
                        IconButton(
                          key: const ValueKey('close-add-device'),
                          tooltip: '关闭',
                          onPressed: () => Navigator.pop(dialogContext),
                          icon: const Icon(Icons.close_rounded, size: 20),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
                    child: WorkspaceTabs(
                      labels: const ['无线连接', '局域网扫描', '最近地址'],
                      selected: _connectorTab,
                      keyPrefix: 'connect-tab',
                      onSelected: (tab) {
                        _connectorTab = tab;
                        _connectorUpdates.value++;
                      },
                    ),
                  ),
                  const Divider(),
                  Flexible(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (_error != null || widget.operationError) ...[
                            WorkspaceNotice(
                              _error ?? widget.operationMessage ?? '操作失败',
                              error: true,
                            ),
                            const SizedBox(height: 16),
                          ],
                          if (_connectorTab == 0) _wireless(context),
                          if (_connectorTab == 1) _scanNetwork(context),
                          if (_connectorTab == 2) _historySection(context),
                          if (!widget.operationError &&
                              widget.operationMessage != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 16),
                              child: Text(
                                widget.operationMessage!,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    } finally {
      if (mounted) _connectorOpen = false;
    }
  }

  Widget _wireless(BuildContext context) => Form(
    key: _connectionForm,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextFormField(
          controller: widget.ipController,
          enabled: !_busy,
          decoration: const InputDecoration(labelText: 'IP / 主机名'),
          validator: (value) {
            final host = value?.trim() ?? '';
            if (host.isEmpty) return '请输入设备地址';
            if (!RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9.\-]*$').hasMatch(host)) {
              return '请输入有效的 IP 或主机名';
            }
            return null;
          },
        ),
        const SizedBox(height: 20),
        TextFormField(
          controller: widget.portController,
          enabled: !_busy,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: '连接端口'),
          validator: (value) {
            final port = int.tryParse(value?.trim() ?? '');
            return port == null || port < 1 || port > 65535
                ? '端口范围为 1–65535'
                : null;
          },
          onFieldSubmitted: (_) => _connect(),
        ),
        const SizedBox(height: 20),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: _busy ? null : _connect,
              icon: const Icon(Icons.link_rounded, size: 18),
              label: Text(_connecting ? '正在连接…' : '连接'),
            ),
            OutlinedButton(
              onPressed: _busy ? null : _pair,
              child: const Text('配对码配对'),
            ),
          ],
        ),
        const SizedBox(height: 20),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          childrenPadding: EdgeInsets.zero,
          title: const Text('高级连接'),
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton(
                  onPressed: widget.selectedDevice == null || _busy
                      ? null
                      : () => widget.onRunCommand(['adb', 'tcpip', '5555']),
                  child: const Text('启用 TCP/IP 5555'),
                ),
                OutlinedButton(
                  onPressed: widget.selectedDevice == null || _busy
                      ? null
                      : () => widget.onRunCommand(['adb', 'usb']),
                  child: const Text('切换 USB 模式'),
                ),
                TextButton(
                  onPressed: widget.selectedDevice == null || _busy
                      ? null
                      : () => widget.onRunCommand(['adb', 'disconnect']),
                  child: const Text('断开无线连接'),
                ),
              ],
            ),
          ],
        ),
      ],
    ),
  );

  Widget _scanNetwork(BuildContext context) {
    final matches = widget.networks.where(
      (entry) => entry.id == widget.selectedNetworkId,
    );
    final selected = matches.isEmpty ? null : matches.first;
    final canScan =
        widget.manualScanRange ||
        (!widget.loadingNetworks &&
            selected != null &&
            selected.rangeError == null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.loadingNetworks) const LinearProgressIndicator(),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text('手动范围'),
          value: widget.manualScanRange,
          onChanged: widget.isScanning ? null : widget.onManualScanRangeChanged,
        ),
        if (widget.manualScanRange)
          TextField(
            controller: widget.scanRangeController,
            enabled: !widget.isScanning,
            decoration: const InputDecoration(
              labelText: '扫描范围',
              hintText: '起始 IP-结束 IP',
            ),
          )
        else if (widget.networks.isNotEmpty) ...[
          Row(
            children: [
              Expanded(
                child: InputDecorator(
                  decoration: const InputDecoration(labelText: '网卡'),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      key: const ValueKey('scan-network-picker'),
                      value: selected?.id,
                      isExpanded: true,
                      items: widget.networks
                          .map(
                            (network) => DropdownMenuItem(
                              value: network.id,
                              child: Text(
                                '${network.name} · ${network.address}/${network.prefixLength}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: widget.isScanning || widget.loadingNetworks
                          ? null
                          : (id) {
                              if (id != null) widget.onNetworkSelected(id);
                            },
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: '重新读取网卡',
                onPressed: widget.loadingNetworks || widget.isScanning
                    ? null
                    : widget.onRefreshNetworks,
                icon: const Icon(Icons.refresh_rounded, size: 20),
              ),
            ],
          ),
          if (selected != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                selected.range,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          if (selected?.rangeError != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: WorkspaceNotice(selected!.rangeError!),
            ),
        ] else if (!widget.loadingNetworks)
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.networkError ?? '未找到物理网卡',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              IconButton(
                tooltip: '重新读取网卡',
                onPressed: widget.onRefreshNetworks,
                icon: const Icon(Icons.refresh_rounded, size: 20),
              ),
            ],
          ),
        const SizedBox(height: 20),
        TextFormField(
          controller: widget.scanPortController,
          enabled: !widget.isScanning,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: '扫描端口'),
        ),
        const SizedBox(height: 20),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.icon(
            key: const ValueKey('scan-network'),
            onPressed: widget.isScanning || canScan
                ? widget.onScanDevices
                : null,
            icon: Icon(
              widget.isScanning ? Icons.stop_rounded : Icons.radar_rounded,
              size: 18,
            ),
            label: Text(widget.isScanning ? '停止扫描' : '开始扫描'),
          ),
        ),
        if (widget.isScanning && !widget.loadingNetworks)
          const Padding(
            padding: EdgeInsets.only(top: 16),
            child: LinearProgressIndicator(),
          ),
        if (widget.foundAdbDevices.isNotEmpty) ...[
          const SizedBox(height: 20),
          const Divider(),
          ...widget.foundAdbDevices.map(
            (endpoint) => ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.devices_outlined, size: 20),
              title: Text(endpoint),
              trailing: IconButton(
                tooltip: '连接设备',
                icon: const Icon(Icons.link_rounded, size: 20),
                onPressed: _busy
                    ? null
                    : () {
                        widget.onFoundDeviceSelected(endpoint);
                        _connectAddress(endpoint);
                      },
              ),
              onTap: () {
                widget.onFoundDeviceSelected(endpoint);
                _connectorTab = 0;
                _connectorUpdates.value++;
              },
            ),
          ),
        ],
      ],
    );
  }

  Widget _historySection(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (_history.isEmpty)
        const Padding(
          padding: EdgeInsets.all(20),
          child: Center(child: Text('暂无记录')),
        ),
      ..._history.map(
        (endpoint) => ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.history_rounded, size: 20),
          title: Text(endpoint),
          trailing: IconButton(
            tooltip: '移除地址',
            icon: const Icon(Icons.close_rounded, size: 18),
            onPressed: () {
              _update(() => _history.remove(endpoint));
              unawaited(_saveHistory());
            },
          ),
          onTap: _busy
              ? null
              : () {
                  final separator = endpoint.lastIndexOf(':');
                  widget.ipController.text = separator < 0
                      ? endpoint
                      : endpoint.substring(0, separator);
                  widget.portController.text = separator < 0
                      ? '5555'
                      : endpoint.substring(separator + 1);
                  _connectorTab = 0;
                  _connectorUpdates.value++;
                },
        ),
      ),
      if (_history.isNotEmpty)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () {
              _update(() => _history.clear());
              unawaited(_saveHistory());
            },
            child: const Text('清空记录'),
          ),
        ),
    ],
  );
}
