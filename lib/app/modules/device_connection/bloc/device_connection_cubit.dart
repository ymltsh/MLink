import 'dart:async';
import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import '../../tools/services/command_runner.dart';
import '../../tools/services/device_session.dart';
import '../../tools/services/tool_cancellation.dart';
import '../services/device_info_service.dart';
import '../services/network_scanner.dart';
import '../services/local_network_service.dart';
import '../../../../utils/app_output.dart';
import '../models/device_entry.dart';

class DeviceConnectionState extends Equatable {
  static const _unchanged = Object();
  final List<String> devices;
  final String? serial;
  final Map<String, String> info;
  final List<String> packages;
  final List<String> endpoints;
  final String? selectedEndpoint;
  final bool scanning;
  final List<DeviceEntry> discovered;
  final bool refreshing;
  final Set<String> reconnecting;
  final bool loadingInfo;
  final bool querying;
  final bool packagesLoaded;
  final String? error;
  final List<LocalNetwork> networks;
  final String? selectedNetworkId;
  final bool loadingNetworks;
  final String? networkError;
  LocalNetwork? get selectedNetwork {
    for (final network in networks) {
      if (network.id == selectedNetworkId) return network;
    }
    return null;
  }

  const DeviceConnectionState({
    this.devices = const [],
    this.serial,
    this.info = const {},
    this.packages = const [],
    this.endpoints = const [],
    this.selectedEndpoint,
    this.scanning = false,
    this.discovered = const [],
    this.refreshing = false,
    this.reconnecting = const {},
    this.loadingInfo = false,
    this.querying = false,
    this.packagesLoaded = false,
    this.error,
    this.networks = const [],
    this.selectedNetworkId,
    this.loadingNetworks = false,
    this.networkError,
  });
  DeviceConnectionState copyWith({
    List<String>? devices,
    Object? serial = _unchanged,
    Map<String, String>? info,
    List<String>? packages,
    List<String>? endpoints,
    Object? selectedEndpoint = _unchanged,
    bool? scanning,
    List<DeviceEntry>? discovered,
    bool? refreshing,
    Set<String>? reconnecting,
    bool? loadingInfo,
    bool? querying,
    bool? packagesLoaded,
    Object? error = _unchanged,
    List<LocalNetwork>? networks,
    Object? selectedNetworkId = _unchanged,
    bool? loadingNetworks,
    Object? networkError = _unchanged,
  }) => DeviceConnectionState(
    devices: devices ?? this.devices,
    serial: identical(serial, _unchanged) ? this.serial : serial as String?,
    info: info ?? this.info,
    packages: packages ?? this.packages,
    endpoints: endpoints ?? this.endpoints,
    selectedEndpoint: identical(selectedEndpoint, _unchanged)
        ? this.selectedEndpoint
        : selectedEndpoint as String?,
    scanning: scanning ?? this.scanning,
    discovered: discovered ?? this.discovered,
    refreshing: refreshing ?? this.refreshing,
    reconnecting: reconnecting ?? this.reconnecting,
    loadingInfo: loadingInfo ?? this.loadingInfo,
    querying: querying ?? this.querying,
    packagesLoaded: packagesLoaded ?? this.packagesLoaded,
    error: identical(error, _unchanged) ? this.error : error as String?,
    networks: networks ?? this.networks,
    selectedNetworkId: identical(selectedNetworkId, _unchanged)
        ? this.selectedNetworkId
        : selectedNetworkId as String?,
    loadingNetworks: loadingNetworks ?? this.loadingNetworks,
    networkError: identical(networkError, _unchanged)
        ? this.networkError
        : networkError as String?,
  );
  @override
  List<Object?> get props => [
    devices,
    serial,
    info,
    packages,
    endpoints,
    selectedEndpoint,
    scanning,
    discovered,
    refreshing,
    reconnecting,
    loadingInfo,
    querying,
    packagesLoaded,
    error,
    networks,
    selectedNetworkId,
    loadingNetworks,
    networkError,
  ];
}

class DeviceConnectionCubit extends Cubit<DeviceConnectionState> {
  final CommandRunner commands;
  final DeviceInfoService _info;
  final NetworkScanner _scanner;
  final LocalNetworkService _networks;
  final _lifetime = ToolCancellation();
  ToolCancellation _selection = ToolCancellation();
  ToolCancellation? _scan;
  bool _closing = false;
  int _refreshGeneration = 0;
  int _queryGeneration = 0;
  int _networkGeneration = 0;
  bool get _alive => !_closing && !isClosed;
  DeviceSession get session => DeviceSession(state.serial, commands: commands);
  DeviceConnectionCubit({
    this.commands = const CommandRunner(),
    DeviceInfoService info = const DeviceInfoService(),
    NetworkScanner? scanner,
    LocalNetworkService networks = const LocalNetworkService(),
  }) : _info = info,
       _scanner = scanner ?? NetworkScanner(),
       _networks = networks,
       super(const DeviceConnectionState());

  Future<void> refresh() async {
    if (!_alive) return;
    final generation = ++_refreshGeneration;
    emit(state.copyWith(refreshing: true, error: null));
    try {
      final result = await commands.run([
        'adb',
        'devices',
        '-l',
      ], cancellation: _lifetime);
      if (!_alive || generation != _refreshGeneration) return;
      final discovered = DeviceEntry.parse(result.stdout.toString());
      final devices = discovered
          .where((entry) => entry.status == DeviceStatus.ready)
          .map((entry) => entry.serial)
          .toList();
      emit(
        state.copyWith(
          devices: List.unmodifiable(devices),
          discovered: discovered,
          refreshing: false,
        ),
      );
      if (state.serial != null && !devices.contains(state.serial)) {
        await select(null);
      }
    } on ToolCancelled {
      /* 已关闭 */
    } catch (error, stack) {
      if (_alive && generation == _refreshGeneration) {
        final message = reportAppError(
          error,
          stackTrace: stack,
          task: '设备',
          summary: '刷新设备失败，请检查连接后重试',
        );
        emit(state.copyWith(error: message));
      }
    } finally {
      if (_alive && generation == _refreshGeneration && state.refreshing) {
        emit(state.copyWith(refreshing: false));
      }
    }
  }

  Future<void> reconnect(String serial) async {
    if (!_alive || state.reconnecting.contains(serial)) return;
    final entries = state.discovered.where((entry) => entry.serial == serial);
    if (entries.isEmpty || entries.first.status != DeviceStatus.offline) return;
    emit(
      state.copyWith(
        reconnecting: Set.unmodifiable({...state.reconnecting, serial}),
        error: null,
      ),
    );
    try {
      final address = Uri.tryParse('tcp://$serial');
      final wireless =
          address != null && address.host.isNotEmpty && address.hasPort;
      final result = await DeviceSession(serial, commands: commands).run(
        wireless ? ['adb', 'connect', serial] : ['adb', 'reconnect'],
        cancellation: _lifetime,
      );
      appendAppOutput(result.stdout.toString(), task: '设备');
      final output = '${result.stdout}\n${result.stderr}';
      if (RegExp(
        r'failed|cannot|unable|error:',
        caseSensitive: false,
      ).hasMatch(output)) {
        throw StateError(output);
      }
      // USB 重连由 ADB 异步完成，短暂等待重新枚举。
      for (var attempt = 0; attempt < 7; attempt++) {
        _lifetime.check();
        await refresh();
        _lifetime.check();
        if (state.error != null) return;
        final current = state.discovered.where(
          (entry) => entry.serial == serial,
        );
        if (current.isNotEmpty && current.first.status == DeviceStatus.ready) {
          appendAppOutput('设备已重新连接：$serial', task: '设备');
          return;
        }
        if (current.isNotEmpty &&
            current.first.status == DeviceStatus.unauthorized) {
          throw StateError('设备 $serial 等待 USB 调试授权');
        }
        if (attempt < 6) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
      }
      throw StateError('设备 $serial 在重连后仍未就绪。ADB 输出：$output');
    } on ToolCancelled {
      /* 已关闭 */
    } catch (error, stack) {
      if (_alive) {
        emit(
          state.copyWith(
            error: reportAppError(
              error,
              stackTrace: stack,
              task: '设备',
              summary: '重连未成功，请检查连接与设备授权后重试',
            ),
          ),
        );
      }
    } finally {
      if (_alive) {
        emit(
          state.copyWith(
            reconnecting: Set.unmodifiable(
              {...state.reconnecting}..remove(serial),
            ),
          ),
        );
      }
    }
  }

  Future<void> select(String? serial) async {
    if (!_alive) return;
    _selection.cancel();
    final cancellation = _selection = ToolCancellation();
    _queryGeneration++;
    emit(
      state.copyWith(
        serial: serial,
        info: {},
        packages: [],
        loadingInfo: serial != null,
        querying: false,
        packagesLoaded: false,
        error: null,
      ),
    );
    if (serial == null) return;
    try {
      final info = await _info.load(session, cancellation);
      if (_alive &&
          identical(cancellation, _selection) &&
          !cancellation.isCancelled) {
        emit(state.copyWith(info: Map.unmodifiable(info), loadingInfo: false));
      }
    } on ToolCancelled {
      /* 设备已切换 */
    } catch (error, stack) {
      if (_alive && identical(cancellation, _selection)) {
        final message = reportAppError(
          error,
          stackTrace: stack,
          task: '设备',
          summary: '读取设备信息失败，请刷新后重试',
        );
        emit(state.copyWith(loadingInfo: false, error: message));
      }
    }
  }

  Future<void> queryPackages(String keyword) async {
    if (!_alive) return;
    final query = keyword.trim();
    final generation = ++_queryGeneration;
    final cancellation = _selection;
    emit(
      state.copyWith(
        packages: [],
        querying: query.isNotEmpty,
        packagesLoaded: false,
        error: null,
      ),
    );
    if (query.isEmpty) return;
    try {
      final result = await session.run([
        'adb',
        'shell',
        'pm',
        'list',
        'packages',
      ], cancellation: cancellation);
      if (!_alive ||
          generation != _queryGeneration ||
          cancellation.isCancelled) {
        return;
      }
      final packages = result.stdout
          .toString()
          .split('\n')
          .map((line) => line.trim())
          .where((line) => line.startsWith('package:'))
          .map((line) => line.substring(8).trim())
          .where((line) => line.contains(query) && line.isNotEmpty)
          .toSet()
          .toList();
      emit(
        state.copyWith(
          packages: List.unmodifiable(packages),
          querying: false,
          packagesLoaded: true,
        ),
      );
      appendAppOutput(
        packages.isEmpty ? '未找到相关包名' : packages.join('\n'),
        task: '包名查询',
      );
    } on ToolCancelled {
      /* 设备已切换 */
    } catch (error, stack) {
      if (_alive && generation == _queryGeneration) {
        final message = reportAppError(
          error,
          stackTrace: stack,
          task: '包名查询',
          summary: '包名查询失败，请重试',
        );
        emit(state.copyWith(querying: false, error: message));
      }
    }
  }

  void selectEndpoint(String? endpoint) {
    if (_alive) emit(state.copyWith(selectedEndpoint: endpoint));
  }

  void cancelScan() => _scan?.cancel();
  Future<bool> refreshNetworks() async {
    if (!_alive) return false;
    final generation = ++_networkGeneration;
    emit(state.copyWith(loadingNetworks: true, networkError: null));
    try {
      final networks = await _networks.read().timeout(
        const Duration(seconds: 5),
      );
      if (!_alive || generation != _networkGeneration) return false;
      final selected =
          networks.any((entry) => entry.id == state.selectedNetworkId)
          ? state.selectedNetworkId
          : networks.isEmpty
          ? null
          : networks.first.id;
      emit(
        state.copyWith(
          networks: networks,
          selectedNetworkId: selected,
          loadingNetworks: false,
        ),
      );
      return true;
    } catch (error, stack) {
      if (_alive && generation == _networkGeneration) {
        emit(
          state.copyWith(
            networks: const [],
            selectedNetworkId: null,
            loadingNetworks: false,
            networkError: reportAppError(
              error,
              stackTrace: stack,
              task: '扫描',
              summary: '读取网卡失败，请重试',
            ),
          ),
        );
      }
      return false;
    }
  }

  void selectNetwork(String id) {
    if (_alive &&
        !state.scanning &&
        state.networks.any((entry) => entry.id == id)) {
      emit(state.copyWith(selectedNetworkId: id));
    }
  }

  Future<List<String>?> scan(String range, int port) =>
      _scanRange(port, () => (range, <String>{}));

  Future<List<String>?> scanLocalNetwork(int port) {
    final selectedId = state.selectedNetworkId;
    return _scanRange(port, () async {
      if (!await refreshNetworks()) {
        throw FormatException(state.networkError ?? '网卡信息读取已取消，请重试');
      }
      final network = state.selectedNetwork;
      if (network == null) {
        throw FormatException('未找到已启用的物理网卡，请检查有线或 Wi-Fi 连接，也可手动指定范围');
      }
      if (selectedId != null && selectedId != network.id) {
        throw FormatException('所选网卡已断开或地址已变化，请重新选择后扫描');
      }
      if (network.rangeError != null) {
        throw FormatException(network.rangeError!);
      }
      return (
        network.range,
        state.networks.map((entry) => entry.address).toSet(),
      );
    });
  }

  Future<List<String>?> _scanRange(
    int port,
    FutureOr<(String, Set<String>)> Function() resolve,
  ) async {
    if (!_alive) return null;
    if (_scan != null) {
      cancelScan();
      return null;
    }
    final cancellation = _scan = ToolCancellation();
    emit(
      state.copyWith(
        scanning: true,
        endpoints: [],
        selectedEndpoint: null,
        error: null,
      ),
    );
    try {
      if (port < 1 || port > 65535) {
        throw const FormatException('端口范围为 1–65535');
      }
      final target = resolve();
      final (range, exclude) = target is Future<(String, Set<String>)>
          ? await target
          : target;
      cancellation.check();
      final addresses = Ipv4Range.parse(range);
      appendAppOutput('扫描 $range 的 $port 端口', task: '扫描');
      final found = await _scanner.scan(
        addresses,
        port,
        cancellation,
        onFound: (endpoint) {
          if (_alive && !cancellation.isCancelled) {
            emit(
              state.copyWith(
                endpoints: List.unmodifiable([...state.endpoints, endpoint]),
              ),
            );
          }
        },
        exclude: exclude,
      );
      if (!_alive || cancellation.isCancelled) return null;
      appendAppOutput(
        '扫描完成，发现 ${found.length} 个 ADB 服务（连接后确认授权状态）',
        task: '扫描',
      );
      return List.unmodifiable(found);
    } on ToolCancelled {
      return null;
    } catch (error, stack) {
      if (_alive) {
        final message = reportAppError(
          error,
          stackTrace: stack,
          task: '扫描',
          summary: error is FormatException
              ? error.message.toString()
              : '扫描失败，请重试',
        );
        emit(state.copyWith(error: message));
      }
      return null;
    } finally {
      if (_alive) {
        _scan = null;
        emit(state.copyWith(scanning: false));
      }
    }
  }

  @override
  Future<void> close() {
    _closing = true;
    _lifetime.cancel();
    _selection.cancel();
    _scan?.cancel();
    return super.close();
  }
}
