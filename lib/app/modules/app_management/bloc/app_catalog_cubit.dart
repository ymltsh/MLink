import 'package:adb_tool/utils/app_output.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'dart:async';
import '../../tools/services/tool_cancellation.dart';
import '../services/app_catalog_service.dart';
import '../services/app_state_service.dart';

class AppCatalogState {
  final List<CatalogApp> apps;
  final String? user, error, metadataError, message;
  final bool loading, enriching, busy;
  const AppCatalogState({
    this.apps = const [],
    this.user,
    this.error,
    this.metadataError,
    this.message,
    this.loading = false,
    this.enriching = false,
    this.busy = false,
  });
}

class AppCatalogCubit extends Cubit<AppCatalogState> {
  final AppStateService states;
  final AppCatalogService catalog;
  ToolCancellation? _read;
  final _lifetime = ToolCancellation();
  AppCatalogCubit(this.states, this.catalog) : super(const AppCatalogState());

  Future<void> refresh() async {
    if (state.busy || isClosed) return;
    _read?.cancel();
    final token = _read = ToolCancellation();
    final entries = <String, CatalogApp>{};
    Timer? publish;
    String? user;
    emit(const AppCatalogState(loading: true));
    void snapshot() {
      if (!isClosed && !token.isCancelled) {
        emit(
          AppCatalogState(
            apps: entries.values.toList(),
            user: user,
            loading: true,
          ),
        );
      }
    }

    try {
      user = await states.currentUser(token);
      final apps = await catalog.read(
        user,
        token,
        onEntry: (app) {
          if (token.isCancelled || isClosed) return;
          entries[app.package] = app;
          // 合并同一帧内的批次，避免逐项复制整个目录造成平方级工作量。
          publish ??= Timer(const Duration(milliseconds: 16), () {
            publish = null;
            snapshot();
          });
        },
      );
      token.check();
      if (!isClosed) {
        emit(AppCatalogState(apps: apps.values.toList(), user: user));
      }
    } on ToolCancelled {
      // 新请求或页面释放已经接管。
    } catch (error, stack) {
      if (!isClosed && !token.isCancelled) {
        emit(
          AppCatalogState(
            apps: entries.values.toList(),
            user: user,
            error: reportAppError(
              error,
              stackTrace: stack,
              task: '应用',
              summary: 'Agent 应用目录读取未完成，请重试',
            ),
          ),
        );
      }
    } finally {
      publish?.cancel();
    }
  }

  Future<void> perform(
    List<String> packages,
    Future<void> Function(String, String, ToolCancellation) action,
  ) async {
    if (state.loading || state.busy || state.user == null) return;
    _read?.cancel();
    final before = state;
    emit(AppCatalogState(apps: before.apps, user: before.user, busy: true));
    final results = <String>[];
    for (final package in packages) {
      if (_lifetime.isCancelled) return;
      try {
        await action(package, before.user!, _lifetime);
        results.add('$package：成功');
      } on ToolCancelled {
        return;
      } catch (e, stack) {
        reportAppError(
          e,
          stackTrace: stack,
          task: '应用',
          summary: '应用操作失败：$package',
        );
        results.add('$package：失败，请查看日志');
      }
    }
    if (isClosed) return;
    emit(AppCatalogState(apps: before.apps, user: before.user));
    await refresh();
    if (!isClosed) {
      emit(
        AppCatalogState(
          apps: state.apps,
          user: state.user,
          error: state.error,
          metadataError: state.metadataError,
          message: results.join('\n'),
        ),
      );
    }
  }

  @override
  Future<void> close() {
    _read?.cancel();
    _lifetime.cancel();
    catalog.close();
    return super.close();
  }
}
