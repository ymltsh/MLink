import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app_management/services/app_catalog_service.dart';
import '../../app_management/services/app_state_service.dart';
import '../../tools/services/device_session.dart';
import '../../tools/services/tool_cancellation.dart';
import '../services/operation_error.dart';
import 'operation_error_notice.dart';

class OperationAppPicker extends StatefulWidget {
  final DeviceSession session;
  const OperationAppPicker({super.key, required this.session});
  @override
  State<OperationAppPicker> createState() => _OperationAppPickerState();
}

class _OperationAppPickerState extends State<OperationAppPicker> {
  final _token = ToolCancellation();
  final _search = TextEditingController();
  late final AppCatalogService _catalog;
  List<CatalogApp> _apps = [];
  bool _loading = false;
  OperationErrorInfo? _error;

  @override
  void initState() {
    super.initState();
    _catalog = AppCatalogService(widget.session);
    unawaited(_load());
  }

  Future<void> _load() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final user = await AppStateService(widget.session).currentUser(_token);
      final apps = await _catalog.read(user, _token);
      if (mounted)
        setState(() {
          _apps = apps.values.toList()
            ..sort((a, b) => a.name.compareTo(b.name));
        });
    } on ToolCancelled {
      // 关闭选择窗口时取消请求。
    } catch (e, stack) {
      if (mounted)
        setState(
          () => _error = reportOperationError(
            e,
            stack,
            fallback: '读取设备应用失败，可返回手动填写包名',
            task: '自动化应用选择',
            serial: widget.session.serial,
          ),
        );
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    _token.cancel();
    _catalog.close();
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    final apps = _apps
        .where(
          (app) =>
              app.name.toLowerCase().contains(query) ||
              app.package.toLowerCase().contains(query),
        )
        .toList();
    return AlertDialog(
      title: const Text('选择要打开的应用'),
      content: SizedBox(
        width: 620,
        height: math.min(540, MediaQuery.sizeOf(context).height * .65),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('当前设备：${widget.session.serial}'),
            const SizedBox(height: 12),
            TextField(
              controller: _search,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                labelText: '搜索应用名称或包名',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            if (_loading) const LinearProgressIndicator(),
            if (_error != null) OperationErrorNotice(error: _error!),
            Expanded(
              child: apps.isEmpty
                  ? Center(
                      child: Text(
                        _loading
                            ? '正在读取应用列表…'
                            : _error != null
                            ? '也可以返回节点属性，手动输入包名'
                            : '没有匹配的应用',
                      ),
                    )
                  : ListView.builder(
                      itemCount: apps.length,
                      itemBuilder: (context, index) {
                        final app = apps[index];
                        final unavailable =
                            app.state.disabled || app.state.hidden;
                        return ListTile(
                          leading: const Icon(Icons.android),
                          title: Text(app.name),
                          subtitle: Text(
                            '${app.package}${unavailable ? ' · 已停用或隐藏' : ''}',
                          ),
                          enabled: !unavailable && !_loading,
                          onTap: () => Navigator.pop(context, app.package),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _loading ? null : _load,
          child: const Text('刷新列表'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
      ],
    );
  }
}
