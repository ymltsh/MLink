import 'package:adb_tool/app/widgets/view_logs_button.dart';
import 'package:adb_tool/app/widgets/workspace_components.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../tools/services/device_session.dart';
import '../bloc/app_catalog_cubit.dart';
import '../services/app_catalog_service.dart';
import '../services/app_state_service.dart';
import 'app_mirror_dialog.dart';
import 'app_export_dialog.dart';
import 'app_icon.dart';
import '../../tools/services/tool_cancellation.dart';

class AppCatalogPanel extends StatefulWidget {
  final DeviceSession session;
  final Future<void> Function() onInstall;
  final AppCatalogCubit? controller;
  final MirrorApp? onMirrorApp;
  final bool mirrorActive;
  const AppCatalogPanel({
    super.key,
    required this.session,
    required this.onInstall,
    this.controller,
    this.onMirrorApp,
    this.mirrorActive = false,
  });
  @override
  State<AppCatalogPanel> createState() => _AppCatalogPanelState();
}

class _AppCatalogPanelState extends State<AppCatalogPanel> {
  late final AppCatalogCubit _cubit =
      widget.controller ??
      AppCatalogCubit(
        AppStateService(widget.session),
        AppCatalogService(widget.session),
      );
  final _search = TextEditingController();
  final Set<String> _selection = {};
  String _kind = '用户应用', _status = '全部状态', _sort = '名称排序';
  bool _root = false;
  bool _selectionMode = false;
  final _owner = ToolCancellation();
  @override
  void initState() {
    super.initState();
    if (!_cubit.state.loading && _cubit.state.user == null) {
      unawaited(_cubit.refresh());
    }
  }

  @override
  void dispose() {
    _owner.cancel();
    _search.dispose();
    if (widget.controller == null) unawaited(_cubit.close());
    super.dispose();
  }

  Widget _icon(CatalogApp app, {double size = 40}) =>
      AppIcon(app: app, size: size);

  void _clearSelection() => setState(() {
    _selectionMode = false;
    _selection.clear();
  });

  void _toggleSelection(String package) => setState(() {
    if (!_selection.remove(package)) _selection.add(package);
  });

  void _toggleAll(List<CatalogApp> apps) => setState(() {
    if (apps.every((app) => _selection.contains(app.package))) {
      _selection.removeAll(apps.map((app) => app.package));
    } else {
      _selection.addAll(apps.map((app) => app.package));
    }
  });

  Future<void> _refresh() async {
    if (!mounted || _cubit.state.loading || _cubit.state.busy) return;
    _clearSelection();
    await _cubit.refresh();
  }

  Future<void> _install() async {
    if (_cubit.state.loading || _cubit.state.busy) return;
    await widget.onInstall();
    if (mounted) await _refresh();
  }

  Future<void> _showFilters() {
    FocusScope.of(context).unfocus();
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, updateSheet) {
          void change(VoidCallback update) {
            if (!mounted) return;
            setState(update);
            updateSheet(() {});
          }

          Widget filter(
            String label,
            String value,
            List<String> options,
            ValueChanged<String> update,
          ) => Padding(
            padding: const EdgeInsets.only(top: 16),
            child: InputDecorator(
              decoration: InputDecoration(labelText: label),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  value: value,
                  isExpanded: true,
                  isDense: true,
                  items: [
                    for (final option in options)
                      DropdownMenuItem(value: option, child: Text(option)),
                  ],
                  onChanged: (value) {
                    if (value != null) change(() => update(value));
                  },
                ),
              ),
            ),
          );
          return ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * .85,
            ),
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                20,
                0,
                20,
                20 + MediaQuery.viewInsetsOf(context).bottom,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '筛选与排序',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      TextButton(
                        onPressed: () => change(() {
                          _kind = '用户应用';
                          _status = '全部状态';
                          _sort = '名称排序';
                        }),
                        child: const Text('重置'),
                      ),
                      IconButton(
                        tooltip: '关闭筛选',
                        onPressed: () => Navigator.pop(sheetContext),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                  filter('应用类型', _kind, const [
                    '用户应用',
                    '系统应用',
                    '全部应用',
                  ], (value) => _kind = value),
                  filter('应用状态', _status, const [
                    '全部状态',
                    '已启用',
                    '已禁用',
                    '已隐藏',
                  ], (value) => _status = value),
                  filter('排序方式', _sort, const [
                    '名称排序',
                    '包名排序',
                  ], (value) => _sort = value),
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: () => Navigator.pop(sheetContext),
                    child: const Text('完成'),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _compactHeader(
    AppCatalogState state,
    List<CatalogApp> apps,
    List<CatalogApp> selected,
  ) {
    final locked = state.loading || state.busy;
    final selecting = _selectionMode || _selection.isNotEmpty;
    final filtersChanged =
        _kind != '用户应用' || _status != '全部状态' || _sort != '名称排序';
    final allSelected =
        apps.isNotEmpty &&
        apps.every((app) => _selection.contains(app.package));
    final someSelected = apps.any((app) => _selection.contains(app.package));
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _search,
                  style: Theme.of(context).textTheme.bodyMedium,
                  decoration: InputDecoration(
                    hintText: '搜索应用',
                    prefixIcon: const Icon(Icons.search, size: 20),
                    prefixIconConstraints: const BoxConstraints(
                      minWidth: 36,
                      minHeight: 44,
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 10,
                    ),
                    suffixIcon: _search.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: '清空搜索',
                            icon: const Icon(Icons.close, size: 18),
                            onPressed: () => setState(_search.clear),
                          ),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                tooltip: '筛选与排序',
                onPressed: _showFilters,
                icon: Icon(
                  Icons.tune,
                  size: 20,
                  color: filtersChanged
                      ? Theme.of(context).colorScheme.primary
                      : null,
                ),
                isSelected: filtersChanged,
              ),
              IconButton(
                tooltip: '刷新应用',
                onPressed: locked ? null : _refresh,
                icon: const Icon(Icons.refresh, size: 20),
              ),
              PopupMenuButton<String>(
                tooltip: '更多应用操作',
                icon: const Icon(Icons.more_vert, size: 20),
                onSelected: (value) {
                  if (value == 'install') {
                    unawaited(_install());
                  } else if (value == 'select') {
                    setState(() => _selectionMode = true);
                  } else {
                    _clearSelection();
                  }
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 'install',
                    enabled: !locked,
                    child: const Text('安装 APK'),
                  ),
                  if (!selecting)
                    PopupMenuItem(
                      value: 'select',
                      enabled: !locked && apps.isNotEmpty,
                      child: const Text('批量选择'),
                    ),
                  if (selecting)
                    const PopupMenuItem(value: 'cancel', child: Text('退出选择')),
                ],
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: Text(
                  '${apps.length} 个应用 · $_kind${_status == '全部状态' ? '' : ' · $_status'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              if (state.enriching) ...[
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    '图标 ${state.apps.where((app) => app.label != null).length}/${state.apps.length}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
            ],
          ),
          if (selecting)
            Row(
              children: [
                Checkbox(
                  tristate: true,
                  value: allSelected
                      ? true
                      : someSelected
                      ? null
                      : false,
                  onChanged: locked || apps.isEmpty
                      ? null
                      : (_) => _toggleAll(apps),
                ),
                Expanded(
                  child: Text(
                    '已选 ${selected.length} 项',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: '批量操作',
                  icon: const Icon(Icons.playlist_play, size: 20),
                  enabled: !locked && selected.isNotEmpty,
                  onSelected: (verb) => unawaited(_action(selected, verb)),
                  itemBuilder: (_) => [
                    for (final verb in ['强行停止', '禁用', '启用', '卸载'])
                      PopupMenuItem(value: verb, child: Text(verb)),
                  ],
                ),
                IconButton(
                  tooltip: '取消选择',
                  onPressed: _clearSelection,
                  icon: const Icon(Icons.close, size: 20),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Future<void> _action(List<CatalogApp> apps, String verb) async {
    if (apps.isEmpty || _cubit.state.busy) return;
    final root = _root;
    final confirmed = verb == '打开'
        ? true
        : await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              title: Text(
                verb == '清除数据'
                    ? '清除应用数据'
                    : '$verb${apps.length > 1 ? ' ${apps.length} 个应用' : '应用'}',
              ),
              content: SingleChildScrollView(
                child: Text(
                  '设备：${widget.session.serial}\nAndroid 用户：${_cubit.state.user}\n\n'
                  '${apps.map((a) => '${a.name}\n${a.package}').join('\n\n')}\n\n'
                  '${verb == '清除数据'
                      ? '将删除此应用的登录状态、设置、数据库及本地应用数据，无法撤销。应用本身会保留。'
                      : verb == '卸载'
                      ? '将卸载当前用户的应用并删除其数据。'
                      : verb == '禁用' || verb == '隐藏'
                      ? '系统组件可能影响设备功能，可通过启用或恢复显示撤销。'
                      : verb == '强行停止'
                      ? '未保存的应用状态可能丢失。'
                      : '将修改应用状态。'}',
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: Text(verb),
                ),
              ],
            ),
          );
    if (!mounted || confirmed != true) return;
    await _cubit.perform(apps.map((a) => a.package).toList(), (
      package,
      user,
      token,
    ) async {
      final stateAction = switch (verb) {
        '禁用' => AppAction.disable,
        '启用' => AppAction.enable,
        '隐藏' => AppAction.hide,
        '恢复显示' => AppAction.restore,
        _ => null,
      };
      if (stateAction != null) {
        await _cubit.states.apply(
          package,
          user,
          stateAction,
          token,
          root: root,
        );
      } else if (verb == '打开') {
        await _cubit.catalog.launch(package, user, token);
      } else if (verb == '清除数据') {
        await _cubit.catalog.clearData(package, user, token);
      } else {
        final args = switch (verb) {
          '强行停止' => ['shell', 'am', 'force-stop', '--user', user, package],
          '卸载' => ['shell', 'pm', 'uninstall', '--user', user, package],
          _ => throw ArgumentError('未知操作'),
        };
        final result = await widget.session.run([
          'adb',
          ...args,
        ], cancellation: token);
        final output = '${result.stdout}\n${result.stderr}';
        if (verb == '卸载' && result.stdout.toString().trim() != 'Success' ||
            output.contains('Error:') ||
            output.contains('Exception')) {
          throw StateError(output.trim().isEmpty ? '系统未确认操作成功' : output.trim());
        }
      }
    });
    if (mounted) setState(_selection.clear);
  }

  Future<void> _actions(CatalogApp original) => showDialog<void>(
    context: context,
    builder: (menuContext) => BlocBuilder<AppCatalogCubit, AppCatalogState>(
      bloc: _cubit,
      builder: (context, state) {
        final app =
            state.apps
                .where((a) => a.package == original.package)
                .firstOrNull ??
            original;
        final available =
            state.apps.any((a) => a.package == original.package) &&
            !state.busy &&
            !state.loading;
        final colors = Theme.of(context).colorScheme;
        Widget action(
          String title,
          IconData icon,
          VoidCallback? onTap, {
          Key? key,
          bool danger = false,
        }) => ListTile(
          key: key,
          enabled: onTap != null,
          onTap: onTap,
          minTileHeight: 48,
          contentPadding: const EdgeInsets.symmetric(horizontal: 24),
          leading: Icon(
            icon,
            size: 22,
            color: onTap == null
                ? colors.onSurface.withValues(alpha: .38)
                : danger
                ? colors.error
                : colors.onSurfaceVariant,
          ),
          title: Text(
            title,
            style: TextStyle(
              fontSize: 14,
              color: danger && onTap != null ? colors.error : null,
            ),
          ),
          hoverColor: colors.primary.withValues(alpha: .06),
        );
        return Dialog(
          backgroundColor: colors.surfaceContainerLowest,
          insetPadding: const EdgeInsets.all(24),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 400,
              maxHeight: MediaQuery.sizeOf(context).height * .85,
            ),
            child: SizedBox(
              width: 400,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 16, 12, 16),
                    child: Row(
                      children: [
                        _icon(app, size: 32),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Text(
                            app.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(
                              context,
                            ).textTheme.titleLarge?.copyWith(fontSize: 20),
                          ),
                        ),
                        IconButton(
                          key: const ValueKey('close-app-actions'),
                          tooltip: '关闭',
                          onPressed: () => Navigator.pop(menuContext),
                          icon: const Icon(Icons.close, size: 18),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Flexible(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          action(
                            '应用详情',
                            Icons.info_outline,
                            () => _details(app),
                          ),
                          action(
                            '在设备上启动',
                            Icons.open_in_new,
                            available &&
                                    !app.state.disabled &&
                                    !app.state.hidden
                                ? () => _action([app], '打开')
                                : null,
                          ),
                          if (widget.onMirrorApp != null)
                            action(
                              widget.mirrorActive ? '请先停止当前投屏' : '单应用投屏',
                              Icons.desktop_windows_outlined,
                              available &&
                                      !widget.mirrorActive &&
                                      !app.state.disabled &&
                                      !app.state.hidden
                                  ? () => showDialog<void>(
                                      context: context,
                                      builder: (_) => AppMirrorDialog(
                                        package: app.package,
                                        name: app.name,
                                        onStart: widget.onMirrorApp!,
                                      ),
                                    )
                                  : null,
                              key: const ValueKey('mirror-selected-app'),
                            ),
                          action(
                            '强行停止',
                            Icons.stop_circle_outlined,
                            available ? () => _action([app], '强行停止') : null,
                          ),
                          action(
                            app.state.disabled ? '启用' : '禁用',
                            app.state.disabled
                                ? Icons.check_circle_outline
                                : Icons.block,
                            available
                                ? () => _action([
                                    app,
                                  ], app.state.disabled ? '启用' : '禁用')
                                : null,
                          ),
                          action(
                            app.state.hidden ? '恢复显示' : '隐藏',
                            app.state.hidden
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                            available
                                ? () => _action([
                                    app,
                                  ], app.state.hidden ? '恢复显示' : '隐藏')
                                : null,
                          ),
                          action(
                            '卸载',
                            Icons.delete_outline,
                            available ? () => _action([app], '卸载') : null,
                            danger: true,
                          ),
                          action(
                            '清除应用数据',
                            Icons.cleaning_services_outlined,
                            available ? () => _action([app], '清除数据') : null,
                            key: const ValueKey('clear-app-data'),
                            danger: true,
                          ),
                          const Divider(height: 1),
                          action(
                            '提取安装包',
                            Icons.file_download_outlined,
                            available
                                ? () => showDialog<void>(
                                    context: context,
                                    builder: (_) => AppExportDialog(
                                      session: widget.session,
                                      package: app.package,
                                      name: app.name,
                                      owner: _owner,
                                    ),
                                  )
                                : null,
                            key: const ValueKey('export-selected-app'),
                          ),
                          ExpansionTile(
                            title: const Text(
                              '高级选项',
                              style: TextStyle(fontSize: 13),
                            ),
                            tilePadding: const EdgeInsets.symmetric(
                              horizontal: 24,
                            ),
                            children: [
                              StatefulBuilder(
                                builder: (context, update) => CheckboxListTile(
                                  title: const Text('使用 Root 修改状态'),
                                  value: _root,
                                  onChanged: state.busy
                                      ? null
                                      : (v) => update(() => _root = v!),
                                ),
                              ),
                            ],
                          ),
                          if (state.message != null)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
                              child: SelectableText(
                                state.message!,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ),
                          if (state.message?.contains('失败') == true)
                            const ViewLogsButton(),
                          if (state.busy)
                            const LinearProgressIndicator(minHeight: 2),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );

  Future<void> _details(CatalogApp original) => showDialog<void>(
    context: context,
    builder: (dialogContext) => BlocBuilder<AppCatalogCubit, AppCatalogState>(
      bloc: _cubit,
      builder: (context, state) {
        final matches = state.apps.where((a) => a.package == original.package);
        final app = matches.isEmpty ? original : matches.first;
        String date(int? value) => value == null
            ? '未知'
            : DateTime.fromMillisecondsSinceEpoch(
                value,
              ).toLocal().toString().split('.').first;
        return AlertDialog(
          title: Row(
            children: [
              _icon(app),
              const SizedBox(width: 16),
              Expanded(child: Text(app.name)),
            ],
          ),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  SelectableText(app.package),
                  const SizedBox(height: 16),
                  for (final entry in {
                    '版本':
                        '${app.version ?? '未知'}${app.versionCode == null ? '' : ' (${app.versionCode})'}',
                    '类型': app.system == null
                        ? '读取中'
                        : app.system!
                        ? '系统应用'
                        : '用户应用',
                    '状态': app.state.hidden
                        ? '已隐藏'
                        : app.state.disabled
                        ? '已禁用'
                        : '已启用',
                    '安装时间': app.state.firstInstallTime ?? date(app.installed),
                    '更新时间': app.state.lastUpdateTime ?? date(app.updated),
                    '安装路径': app.path ?? '未知',
                    if (app.splits.isNotEmpty)
                      'Split APK': app.splits.join('\n'),
                    if (app.resourceError != null) '资源提示': app.resourceError!,
                  }.entries)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: SelectableText('${entry.key}　${entry.value}'),
                    ),
                  TextButton.icon(
                    onPressed: () =>
                        Clipboard.setData(ClipboardData(text: app.package)),
                    icon: const Icon(Icons.copy_outlined, size: 16),
                    label: const Text('复制包名'),
                  ),
                  if (matches.isEmpty) const Text('此应用已不在当前列表中'),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('关闭'),
            ),
          ],
        );
      },
    ),
  );

  @override
  Widget build(
    BuildContext context,
  ) => BlocBuilder<AppCatalogCubit, AppCatalogState>(
    bloc: _cubit,
    builder: (context, state) {
      final query = _search.text.trim().toLowerCase();
      final apps =
          state.apps
              .where(
                (a) =>
                    (a.name.toLowerCase().contains(query) ||
                        a.package.toLowerCase().contains(query)) &&
                    (_kind == '全部应用' ||
                        a.system == null ||
                        (_kind == '系统应用') == a.system) &&
                    (_status == '全部状态' ||
                        _status == '已禁用' && a.state.disabled ||
                        _status == '已隐藏' && a.state.hidden ||
                        _status == '已启用' &&
                            !a.state.disabled &&
                            !a.state.hidden),
              )
              .toList()
            ..sort(
              (a, b) => (_sort == '包名排序' ? a.package : a.name)
                  .toLowerCase()
                  .compareTo(
                    (_sort == '包名排序' ? b.package : b.name).toLowerCase(),
                  ),
            );
      final selected = state.apps
          .where((a) => _selection.contains(a.package))
          .toList();
      final locked = state.loading || state.busy;
      return LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 680;
          final selecting = _selectionMode || _selection.isNotEmpty;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (compact) _compactHeader(state, apps, selected),
              if (!compact)
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 16, 24, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _search,
                              decoration: const InputDecoration(
                                hintText: '搜索应用名称或包名',
                                prefixIcon: Icon(Icons.search),
                              ),
                              onChanged: (_) => setState(() {}),
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton(
                            tooltip: '刷新应用',
                            onPressed: locked ? null : _refresh,
                            icon: const Icon(Icons.refresh),
                          ),
                          IconButton(
                            tooltip: '安装 APK',
                            onPressed: locked ? null : _install,
                            icon: const Icon(Icons.install_mobile_outlined),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          WorkspaceFilter(
                            value: _kind,
                            values: const ['用户应用', '系统应用', '全部应用'],
                            onChanged: (value) => setState(() => _kind = value),
                          ),
                          WorkspaceFilter(
                            value: _status,
                            values: const ['全部状态', '已启用', '已禁用', '已隐藏'],
                            onChanged: (value) =>
                                setState(() => _status = value),
                          ),
                          WorkspaceFilter(
                            value: _sort,
                            values: const ['名称排序', '包名排序'],
                            onChanged: (value) => setState(() => _sort = value),
                          ),
                          Text(
                            '${apps.length} 个应用',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          if (apps.isNotEmpty)
                            TextButton(
                              onPressed: locked ? null : () => _toggleAll(apps),
                              child: const Text('选择当前列表'),
                            ),
                        ],
                      ),
                      if (selected.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text('已选 ${selected.length} 项'),
                              for (final verb in ['强行停止', '禁用', '启用', '卸载'])
                                TextButton(
                                  onPressed: locked
                                      ? null
                                      : () => _action(selected, verb),
                                  child: Text(verb),
                                ),
                              TextButton(
                                onPressed: locked ? null : _clearSelection,
                                child: const Text('取消选择'),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              if (state.loading || state.enriching || state.busy)
                const LinearProgressIndicator(minHeight: 2),
              if (state.enriching && !compact)
                Padding(
                  padding: EdgeInsets.fromLTRB(24, 8, 24, 8),
                  child: Text('正在读取设备侧应用目录，图标按需加载'),
                ),
              if (state.error != null || state.metadataError != null)
                Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: compact ? 12 : 24,
                    vertical: 8,
                  ),
                  child: WorkspaceNotice(
                    state.error ?? state.metadataError!,
                    error: true,
                  ),
                ),
              if (state.message != null)
                ExpansionTile(
                  title: const Text('操作结果'),
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: SelectableText(state.message!),
                    ),
                  ],
                ),
              if (state.message?.contains('失败') == true)
                const Align(
                  alignment: Alignment.centerLeft,
                  child: ViewLogsButton(),
                ),
              Expanded(
                child: Padding(
                  padding: compact
                      ? const EdgeInsets.fromLTRB(12, 4, 12, 8)
                      : const EdgeInsets.fromLTRB(24, 8, 24, 24),
                  child: Card(
                    child: apps.isEmpty
                        ? Center(
                            child: Text(
                              state.loading
                                  ? '正在读取应用…'
                                  : state.error != null
                                  ? '请检查连接后刷新'
                                  : '没有匹配的应用',
                            ),
                          )
                        : ListView.builder(
                            padding: EdgeInsets.symmetric(
                              horizontal: compact ? 4 : 16,
                              vertical: compact ? 4 : 8,
                            ),
                            itemCount: apps.length,
                            itemBuilder: (context, index) {
                              final app = apps[index];
                              return ListTile(
                                key: ValueKey('catalog-${app.package}'),
                                onTap: compact && selecting
                                    ? locked
                                          ? null
                                          : () => _toggleSelection(app.package)
                                    : () => _actions(app),
                                onLongPress: compact && !locked
                                    ? () => setState(() {
                                        _selectionMode = true;
                                        _selection.add(app.package);
                                      })
                                    : null,
                                minTileHeight: compact ? 64 : null,
                                minVerticalPadding: compact ? 6 : null,
                                horizontalTitleGap: compact ? 12 : null,
                                contentPadding: compact
                                    ? const EdgeInsets.symmetric(horizontal: 12)
                                    : null,
                                leading: compact && !selecting
                                    ? _icon(app, size: 36)
                                    : Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Checkbox(
                                            value: _selection.contains(
                                              app.package,
                                            ),
                                            onChanged: locked
                                                ? null
                                                : (v) => setState(() {
                                                    if (v!) {
                                                      _selection.add(
                                                        app.package,
                                                      );
                                                    } else {
                                                      _selection.remove(
                                                        app.package,
                                                      );
                                                    }
                                                  }),
                                          ),
                                          _icon(app, size: compact ? 32 : 40),
                                        ],
                                      ),
                                title: Text(
                                  app.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: compact
                                      ? Theme.of(
                                          context,
                                        ).textTheme.bodyMedium?.copyWith(
                                          fontWeight: FontWeight.w500,
                                        )
                                      : null,
                                ),
                                subtitle: Text(
                                  [
                                    if (app.label != null) app.package,
                                    if (app.version != null) app.version!,
                                    if (app.state.disabled) '已禁用',
                                    if (app.state.hidden) '已隐藏',
                                  ].join(' · '),
                                  maxLines: compact ? 1 : 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: compact
                                      ? Theme.of(context).textTheme.bodySmall
                                      : null,
                                ),
                                trailing: const Icon(
                                  Icons.chevron_right,
                                  size: 20,
                                ),
                              );
                            },
                          ),
                  ),
                ),
              ),
            ],
          );
        },
      );
    },
  );
}
