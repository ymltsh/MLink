import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import '../../tools/services/device_session.dart';
import '../../tools/services/tool_cancellation.dart';
import 'agent_client.dart';
import 'app_state_service.dart';

class CatalogApp {
  final ManagedApp state;
  final String? label, version, path, resourceError;
  final int? versionCode, installed, updated;
  final bool? system;
  final Uint8List? icon;
  final List<String> splits;
  final Future<Uint8List?> Function()? loadIcon;
  const CatalogApp(
    this.state, {
    this.label,
    this.version,
    this.path,
    this.versionCode,
    this.installed,
    this.updated,
    this.system,
    this.icon,
    this.splits = const [],
    this.resourceError,
    this.loadIcon,
  });
  String get package => state.package;
  String get name => label?.isNotEmpty == true ? label! : package;
  CatalogApp withState(ManagedApp value) => CatalogApp(
    value,
    label: label,
    version: version,
    path: path,
    versionCode: versionCode,
    installed: installed,
    updated: updated,
    system: system,
    icon: icon,
    splits: splits,
    resourceError: resourceError,
    loadIcon: loadIcon,
  );
}

class _IconRequest {
  final String key, package, user;
  final Completer<Uint8List?> result = Completer<Uint8List?>();
  _IconRequest(this.key, this.package, this.user);
}

class AppCatalogService {
  final DeviceSession session;
  final AgentClient agent;
  final String locale;
  final _cache = <String, Uint8List?>{};
  final _pending = <String, _IconRequest>{};
  final _inflight = <String, Future<Uint8List?>>{};
  ToolCancellation _icons = ToolCancellation();
  Timer? _batchTimer;
  bool _working = false, _closed = false;
  int _cacheBytes = 0, _generation = 0;
  static const maxIconEntries = 256, maxIconBytes = 8 * 1024 * 1024;
  AppCatalogService(this.session, {AgentClient? agent, this.locale = ''})
    : agent = agent ?? AgentClient(session);
  int get cachedIconCount => _cache.length;
  int get cachedIconBytes => _cacheBytes;

  Future<void> clearData(
    String package,
    String user,
    ToolCancellation token,
  ) async {
    if (!RegExp(
          r'^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)*$',
        ).hasMatch(package) ||
        !RegExp(r'^\d+$').hasMatch(user)) {
      throw const FormatException('包名或用户无效');
    }
    final result = await session.run(
      ['adb', 'shell', 'pm', 'clear', '--user', user, package],
      cancellation: token,
      timeout: const Duration(minutes: 2),
    );
    if (result.stdout.toString().trim() != 'Success') {
      final output = '${result.stdout}\n${result.stderr}'.trim();
      throw StateError(output.isEmpty ? '系统未确认数据清除成功' : output);
    }
  }

  Future<void> launch(
    String package,
    String user,
    ToolCancellation token,
  ) async {
    if (!RegExp(
          r'^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)*$',
        ).hasMatch(package) ||
        !RegExp(r'^\d+$').hasMatch(user)) {
      throw const FormatException('包名或用户无效');
    }
    String? component;
    for (final category in [
      'android.intent.category.LAUNCHER',
      'android.intent.category.LEANBACK_LAUNCHER',
    ]) {
      final resolved = await session.run([
        'adb',
        'shell',
        'cmd',
        'package',
        'resolve-activity',
        '--brief',
        '--user',
        user,
        '-a',
        'android.intent.action.MAIN',
        '-c',
        category,
        package,
      ], cancellation: token);
      final matches = const LineSplitter()
          .convert(resolved.stdout.toString())
          .where(
            (line) => RegExp(
              r'^[A-Za-z][A-Za-z0-9_.]*/[A-Za-z0-9_.$]+$',
            ).hasMatch(line.trim()),
          );
      if (matches.isNotEmpty) {
        component = matches.last.trim();
        break;
      }
    }
    if (component == null || !component.startsWith('$package/')) {
      throw StateError('此应用没有可打开的入口');
    }
    final result = await session.run([
      'adb',
      'shell',
      'am',
      'start',
      '--user',
      user,
      '-n',
      component,
    ], cancellation: token);
    final output = '${result.stdout}\n${result.stderr}';
    if (!output.contains('Starting:') ||
        output.contains('Error:') ||
        output.contains('Exception')) {
      throw StateError(output.trim());
    }
  }

  static final _package = RegExp(r'^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)*$');

  Future<Map<String, CatalogApp>> read(
    String user,
    ToolCancellation cancellation, {
    void Function(CatalogApp)? onEntry,
  }) async {
    if (_closed) throw StateError('应用目录已关闭');
    if (!RegExp(r'^\d+$').hasMatch(user)) throw const FormatException('用户无效');
    invalidateIcons();
    final generation = _generation;
    final apps = <String, CatalogApp>{};
    await agent.request(
      'list',
      {'user': int.parse(user), 'locale': locale},
      cancellation,
      (type, data) {
        if (type != 'apps') return;
        for (final value in data['items'] as List) {
          final row = value as Map<String, dynamic>;
          final package = row['package'] as String;
          if (!_package.hasMatch(package) ||
              apps.containsKey(package) ||
              row['user'] != int.parse(user)) {
            throw const FormatException('Agent 应用身份无效或重复');
          }
          final key =
              '$generation|$user|$locale|$package|${row['code']}|${row['updated']}';
          final app = CatalogApp(
            ManagedApp(
              package,
              row['enabled'] == false,
              row['hidden'] == true,
              system: row['system'] as bool?,
            ),
            label: row['label'] as String?,
            version: row['version'] as String?,
            versionCode: row['code'] as int?,
            installed: row['installed'] as int?,
            updated: row['updated'] as int?,
            system: row['system'] as bool?,
            path: row['path'] as String?,
            splits: (row['splits'] as List? ?? const []).cast<String>(),
            resourceError: (row['resourceError'] as Map?)?['code'] as String?,
            loadIcon: () => _icon(key, package, user, generation),
          );
          apps[package] = app;
          onEntry?.call(app);
        }
      },
    );
    return apps;
  }

  Future<Uint8List?> _icon(
    String key,
    String package,
    String user,
    int generation,
  ) {
    if (_closed || generation != _generation) return Future.value(null);
    if (_cache.containsKey(key)) {
      final value = _cache.remove(key);
      _cache[key] = value;
      return Future.value(value);
    }
    if (_inflight.containsKey(key)) return _inflight[key]!;
    // 限制等待队列，不限制应用目录规模；可见项卸载后由下一次挂载重试。
    if (_pending.length >= 256) return Future.value(null);
    final request = _IconRequest(key, package, user);
    _pending[key] = request;
    _inflight[key] = request.result.future;
    if (!_working) {
      _batchTimer ??= Timer(const Duration(milliseconds: 12), () {
        _batchTimer = null;
        unawaited(_drain());
      });
    }
    return request.result.future;
  }

  void _remember(String key, Uint8List? bytes) {
    if (_cache.containsKey(key)) _cacheBytes -= _cache.remove(key)?.length ?? 0;
    _cache[key] = bytes;
    _cacheBytes += bytes?.length ?? 0;
    while (_cache.length > maxIconEntries || _cacheBytes > maxIconBytes) {
      _cacheBytes -= _cache.remove(_cache.keys.first)?.length ?? 0;
    }
  }

  Future<void> _drain() async {
    if (_working || _closed) return;
    _working = true;
    final token = _icons;
    try {
      while (_pending.isNotEmpty && !token.isCancelled && !_closed) {
        final user = _pending.values.first.user;
        final batch = _pending.values
            .where((r) => r.user == user)
            .take(48)
            .toList();
        for (final request in batch) {
          _pending.remove(request.key);
        }
        final byName = {for (final r in batch) r.package: r};
        final received = <String>{};
        try {
          await agent.request(
            'icons',
            {
              'user': int.parse(user),
              'locale': locale,
              'size': 96,
              'packages': byName.keys.toList(),
            },
            token,
            (type, row) {
              if (type != 'icon') return;
              final name = row['package'] as String;
              final request = byName[name];
              if (request == null || !received.add(name)) {
                throw const FormatException('Agent 图标身份无效');
              }
              final png = row['png'] as String?;
              if (png != null && png.length > 262144) {
                throw const FormatException('Agent 图标过大');
              }
              if (png == null && row['error'] is! Map) {
                throw const FormatException('Agent 图标缺少结果');
              }
              final bytes = png == null ? null : base64Decode(png);
              if (!token.isCancelled) _remember(request.key, bytes);
              if (!request.result.isCompleted) request.result.complete(bytes);
            },
            timeout: const Duration(seconds: 30),
          );
          if (received.length != batch.length) {
            throw const FormatException('Agent 图标批次未完成');
          }
        } catch (error, stack) {
          for (final request in batch) {
            if (!request.result.isCompleted) {
              request.result.completeError(error, stack);
            }
          }
        } finally {
          for (final request in batch) {
            _inflight.remove(request.key);
          }
        }
      }
    } finally {
      _working = false;
      if (_pending.isNotEmpty && !_closed) unawaited(_drain());
    }
  }

  void invalidateIcons() {
    _generation++;
    _icons.cancel();
    _icons = ToolCancellation();
    _batchTimer?.cancel();
    _batchTimer = null;
    for (final request in _pending.values) {
      if (!request.result.isCompleted) request.result.complete(null);
    }
    _pending.clear();
    _inflight.clear();
    _cache.clear();
    _cacheBytes = 0;
  }

  void close() {
    _closed = true;
    invalidateIcons();
  }
}
