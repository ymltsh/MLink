import 'package:adb_tool/utils/app_output.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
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
  final Map<String, CatalogApp> _metadata = {};
  AppCatalogCubit(this.states, this.catalog) : super(const AppCatalogState());

  Future<void> refresh() async {
    if (state.busy) return;
    _read?.cancel();
    final token = _read = ToolCancellation();
    emit(AppCatalogState(apps: state.apps, loading: true));
    try {
      final user = await states.currentUser(token);
      final apps = await states.load(user, token);
      token.check();
      if (isClosed) return;
      List<CatalogApp> merged() => apps
          .map(
            (a) =>
                _metadata[a.package]?.withState(a) ??
                CatalogApp(a, system: a.system),
          )
          .toList();
      emit(AppCatalogState(apps: merged(), user: user, enriching: true));
      try {
        final metadata = await catalog.read(
          user,
          token,
          onEntry: (app) {
            if (isClosed || token.isCancelled) return;
            _metadata[app.package] = app;
            emit(AppCatalogState(apps: merged(), user: user, enriching: true));
          },
        );
        token.check();
        if (isClosed) return;
        _metadata
          ..clear()
          ..addAll(metadata);
        emit(AppCatalogState(apps: merged(), user: user));
      } on ToolCancelled {
        rethrow;
      } catch (e, stack) {
        if (!isClosed && !token.isCancelled) {
          emit(
            AppCatalogState(
              apps: merged(),
              user: user,
              metadataError: reportAppError(
                e,
                stackTrace: stack,
                task: '应用',
                summary: '名称与图标读取失败，请刷新重试',
              ),
            ),
          );
        }
      }
    } on ToolCancelled {
      /* Superseded or disposed. */
    } catch (e, stack) {
      if (!isClosed && !token.isCancelled) {
        emit(
          AppCatalogState(
            error: reportAppError(
              e,
              stackTrace: stack,
              task: '应用',
              summary: '读取应用失败，请重试',
            ),
          ),
        );
      }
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
    return super.close();
  }
}
