import 'package:flutter/material.dart';
import '../app/modules/tools/services/local_file_access.dart';
import '../utils/app_output.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;

import '../app/modules/file_manager/bloc/file_manager_cubit.dart';
import '../app/modules/file_manager/bloc/file_manager_state.dart';
import '../app/modules/file_manager/models/file_entry.dart';
import '../app/modules/file_manager/widgets/file_permissions_dialog.dart';
import '../app/widgets/workspace_components.dart';

/// File Manager Page with editable address bar, multi-select and toolbar
class FileManagerPage extends StatelessWidget {
  final String serial;
  final FileManagerCubit? controller;

  const FileManagerPage({super.key, required this.serial, this.controller});

  @override
  Widget build(BuildContext context) {
    if (controller != null) {
      return BlocProvider.value(
        value: controller!,
        child: const _FileManagerView(),
      );
    }
    return BlocProvider(
      create: (_) =>
          FileManagerCubit(deviceSerial: serial)..loadPath('/sdcard'),
      child: const _FileManagerView(),
    );
  }
}

class _FileManagerView extends StatefulWidget {
  const _FileManagerView();

  @override
  State<_FileManagerView> createState() => _FileManagerViewState();
}

class _FileManagerViewState extends State<_FileManagerView> {
  final TextEditingController _pathController = TextEditingController(
    text: '/sdcard',
  );
  final _searchController = TextEditingController();
  final TextEditingController _renameController = TextEditingController();
  bool _isEditingPath = false;

  @override
  void dispose() {
    _pathController.dispose();
    _searchController.dispose();
    _renameController.dispose();
    super.dispose();
  }

  @override
  Widget build(
    BuildContext context,
  ) => BlocListener<FileManagerCubit, FileManagerState>(
    listener: (context, state) {
      if (!_isEditingPath && _pathController.text != state.currentPath) {
        _pathController.text = state.currentPath;
      }
    },
    child: BlocBuilder<FileManagerCubit, FileManagerState>(
      builder: (context, state) {
        final cubit = context.read<FileManagerCubit>();
        final selected = state.selectedFiles;
        final busy = state.status == FileManagerStatus.loading;
        final colors = Theme.of(context).colorScheme;
        return Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
          child: Card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: '返回上级目录',
                        onPressed: state.currentPath == '/'
                            ? null
                            : cubit.mapsUp,
                        icon: const Icon(Icons.arrow_upward_rounded, size: 20),
                      ),
                      Expanded(
                        child: TextField(
                          controller: _pathController,
                          decoration: const InputDecoration(
                            hintText: '设备路径',
                            prefixIcon: Icon(Icons.folder_outlined),
                          ),
                          onTap: () => _isEditingPath = true,
                          onChanged: (_) => _isEditingPath = true,
                          onSubmitted: (value) {
                            _isEditingPath = false;
                            if (value.trim().isNotEmpty) {
                              cubit.jumpToPath(value.trim());
                            }
                          },
                        ),
                      ),
                      IconButton(
                        tooltip: '刷新目录',
                        onPressed: () => cubit.loadPath(state.currentPath),
                        icon: const Icon(Icons.refresh_rounded, size: 20),
                      ),
                      PopupMenuButton<String>(
                        tooltip: '目录选项',
                        icon: const Icon(Icons.more_horiz),
                        onSelected: (action) {
                          if (action == 'home') cubit.loadPath('/sdcard');
                          if (action == 'root') cubit.toggleRootMode();
                          if (action == 'all') cubit.selectAll();
                        },
                        itemBuilder: (_) => [
                          const PopupMenuItem(
                            value: 'home',
                            child: Text('返回内部存储'),
                          ),
                          const PopupMenuItem(
                            value: 'all',
                            child: Text('全选当前条目'),
                          ),
                          CheckedPopupMenuItem(
                            value: 'root',
                            checked: state.isRootMode,
                            child: const Text('Root 模式'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const Divider(),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      FilledButton.icon(
                        onPressed: busy ? null : () => _upload(cubit),
                        icon: const Icon(Icons.upload_file_outlined, size: 18),
                        label: const Text('上传'),
                      ),
                      OutlinedButton.icon(
                        onPressed: busy ? null : () => _makeDirectory(cubit),
                        icon: const Icon(
                          Icons.create_new_folder_outlined,
                          size: 18,
                        ),
                        label: const Text('新建文件夹'),
                      ),
                      if (selected.isNotEmpty) ...[
                        OutlinedButton.icon(
                          onPressed: busy || selected.any((file) => file.isLink)
                              ? null
                              : () => _permissions(cubit, selected.toList()),
                          icon: const Icon(
                            Icons.admin_panel_settings_outlined,
                            size: 18,
                          ),
                          label: const Text('设置权限'),
                        ),
                        OutlinedButton.icon(
                          onPressed: busy ? null : () => _download(cubit),
                          icon: const Icon(Icons.download_outlined, size: 18),
                          label: const Text('下载'),
                        ),
                        if (selected.length == 1)
                          OutlinedButton(
                            onPressed: busy ? null : () => _rename(cubit),
                            child: const Text('重命名'),
                          ),
                        TextButton.icon(
                          onPressed: busy ? null : () => _delete(cubit),
                          icon: Icon(
                            Icons.delete_outline,
                            color: colors.error,
                            size: 18,
                          ),
                          label: Text(
                            '删除',
                            style: TextStyle(color: colors.error),
                          ),
                        ),
                        TextButton(
                          onPressed: cubit.clearSelection,
                          child: Text('取消选择（${selected.length}）'),
                        ),
                      ],
                      SizedBox(
                        width: 220,
                        child: TextField(
                          controller: _searchController,
                          decoration: const InputDecoration(
                            hintText: '搜索当前目录',
                            prefixIcon: Icon(Icons.search),
                            contentPadding: EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                          ),
                          onSubmitted: cubit.search,
                        ),
                      ),
                    ],
                  ),
                ),
                if (state.isRootMode)
                  const Padding(
                    padding: EdgeInsets.fromLTRB(12, 0, 12, 12),
                    child: WorkspaceNotice('Root 模式的上传和下载尚不支持，传输前请关闭此模式。'),
                  ),
                if (state.errorMessage != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    child: WorkspaceNotice(state.errorMessage!, error: true),
                  ),
                if (busy || state.progress != null)
                  LinearProgressIndicator(value: state.progress, minHeight: 3),
                Expanded(
                  child: state.files.isEmpty
                      ? WorkspaceEmptyState(
                          icon: Icons.folder_open_outlined,
                          title: busy
                              ? '正在读取目录'
                              : state.status == FileManagerStatus.failure
                              ? '无法读取目录'
                              : '这个目录还是空的',
                          message: busy
                              ? '请稍候，正在读取设备文件。'
                              : state.status == FileManagerStatus.failure
                              ? '检查连接和目录权限后重试。'
                              : '可以上传文件，或新建一个文件夹。',
                          action: state.status == FileManagerStatus.failure
                              ? OutlinedButton(
                                  onPressed: () =>
                                      cubit.loadPath(state.currentPath),
                                  child: const Text('重新读取'),
                                )
                              : null,
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          itemCount: state.files.length,
                          separatorBuilder: (_, __) => const Divider(),
                          itemBuilder: (context, index) {
                            final entry = state.files[index];
                            final checked = selected.any(
                              (item) => item.path == entry.path,
                            );
                            return ListTile(
                              selected: checked,
                              selectedTileColor: colors.secondaryContainer
                                  .withValues(alpha: .5),
                              leading: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Checkbox(
                                    value: checked,
                                    onChanged: (_) =>
                                        cubit.toggleSelection(entry),
                                  ),
                                  Icon(
                                    entry.isDirectory
                                        ? Icons.folder_outlined
                                        : Icons.insert_drive_file_outlined,
                                    color: entry.isDirectory
                                        ? colors.primary
                                        : colors.onSurfaceVariant,
                                  ),
                                ],
                              ),
                              title: Text(
                                entry.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                [
                                  if (entry.size != null && !entry.isDirectory)
                                    _formatSize(entry.size!),
                                  if (entry.permission != null)
                                    entry.permission!,
                                ].join(' · '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              trailing: IconButton(
                                tooltip: '文件操作',
                                icon: const Icon(Icons.more_horiz),
                                onPressed: () =>
                                    _showContextMenu(context, entry, cubit),
                              ),
                              onTap: () => entry.isDirectory
                                  ? cubit.enterDirectory(entry)
                                  : cubit.toggleSelection(entry),
                              onLongPress: () =>
                                  _showContextMenu(context, entry, cubit),
                            );
                          },
                        ),
                ),
                const Divider(),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  child: Text(
                    '${state.files.length} 个条目${selected.isEmpty ? '' : ' · 已选择 ${selected.length} 项'}${state.progress == null ? '' : ' · 传输 ${(state.progress! * 100).round()}%'}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );

  Future<void> _upload(FileManagerCubit cubit) async {
    final result = await FilePicker.platform.pickFiles(allowMultiple: true);
    if (!mounted || result == null) return;
    final paths = result.paths.whereType<String>().toList();
    if (paths.isNotEmpty) await cubit.uploadFiles(paths);
  }

  Future<void> _download(FileManagerCubit cubit) async {
    final directory = await LocalFileAccess.pickDirectory();
    if (mounted && directory != null) {
      await cubit.downloadSelected(directory);
      if (cubit.state.status != FileManagerStatus.failure) {
        try {
          await LocalFileAccess.finishSave(directory);
        } catch (error, stack) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  reportAppError(
                    error,
                    stackTrace: stack,
                    task: '文件',
                    summary: '保存文件失败，本机副本已保留',
                  ),
                ),
              ),
            );
          }
        }
      }
    }
  }

  Future<String?> _nameDialog(String title, String initial) async {
    _renameController.text = initial;
    return showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: _renameController,
          autofocus: true,
          decoration: const InputDecoration(labelText: '名称'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              final name = _renameController.text.trim();
              if (name.isNotEmpty) Navigator.pop(dialogContext, name);
            },
            child: const Text('确定'),
          ),
        ],
      ),
    );
  }

  Future<void> _makeDirectory(FileManagerCubit cubit) async {
    final name = await _nameDialog('新建文件夹', '');
    if (mounted && name != null) await cubit.makeDir(name);
  }

  Future<void> _rename(FileManagerCubit cubit) async {
    final name = await _nameDialog('重命名', cubit.state.selectedFiles.first.name);
    if (mounted && name != null) await cubit.renameSelected(name);
  }

  Future<void> _delete(FileManagerCubit cubit) async {
    final count = cubit.state.selectedFiles.length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除所选文件'),
        content: Text('将从当前设备删除 $count 个条目，此操作无法撤销。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (mounted && confirmed == true) await cubit.deleteSelected();
  }

  String _formatSize(int size) {
    if (size >= 1024 * 1024) {
      return '${(size / (1024 * 1024)).toStringAsFixed(2)} MB';
    }
    if (size >= 1024) return '${(size / 1024).toStringAsFixed(2)} KB';
    return '$size B';
  }

  void _showContextMenu(
    BuildContext context,
    FileEntry entry,
    FileManagerCubit cubit,
  ) {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.admin_panel_settings_outlined),
              title: const Text('设置权限'),
              enabled:
                  !entry.isLink &&
                  cubit.state.status != FileManagerStatus.loading,
              onTap: () {
                Navigator.pop(ctx);
                _permissions(cubit, [entry]);
              },
            ),
            ListTile(
              leading: const Icon(Icons.download),
              title: const Text('下载'),
              onTap: () async {
                Navigator.of(ctx).pop();
                final dir = await LocalFileAccess.pickDirectory();
                if (mounted && dir != null) {
                  final local = p.join(dir, entry.name);
                  await cubit.downloadFile(entry, local);
                  if (cubit.state.status != FileManagerStatus.failure) {
                    try {
                      await LocalFileAccess.finishSave(dir);
                    } catch (error, stack) {
                      if (mounted)
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              reportAppError(
                                error,
                                stackTrace: stack,
                                task: '文件',
                                summary: '保存文件失败，本机副本已保留',
                              ),
                            ),
                          ),
                        );
                    }
                  }
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete),
              title: const Text('删除'),
              onTap: () async {
                Navigator.of(ctx).pop();
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (dctx) => AlertDialog(
                    title: const Text('确认删除'),
                    content: Text('确定删除 ${entry.name} 吗？'),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(dctx, false),
                        child: const Text('取消'),
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(dctx, true),
                        child: const Text('删除'),
                      ),
                    ],
                  ),
                );
                if (mounted && ok == true) cubit.deleteFile(entry);
              },
            ),
            ListTile(
              leading: const Icon(Icons.drive_file_rename_outline),
              title: const Text('重命名'),
              onTap: () async {
                Navigator.of(ctx).pop();
                _renameController.text = entry.name;
                final newName = await showDialog<String?>(
                  context: context,
                  builder: (dctx) => AlertDialog(
                    title: const Text('重命名'),
                    content: TextField(controller: _renameController),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(dctx, null),
                        child: const Text('取消'),
                      ),
                      TextButton(
                        onPressed: () =>
                            Navigator.pop(dctx, _renameController.text.trim()),
                        child: const Text('确定'),
                      ),
                    ],
                  ),
                );
                if (mounted && newName != null && newName.isNotEmpty) {
                  cubit.rename(entry, newName);
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: const Text('属性'),
              onTap: () {
                Navigator.of(ctx).pop();
                showDialog<void>(
                  context: context,
                  builder: (dctx) => AlertDialog(
                    title: const Text('属性'),
                    content: Text(
                      '路径: ${entry.path}\n类型: ${entry.isDirectory ? '目录' : '文件'}\n大小: ${entry.size ?? '-'}',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(dctx),
                        child: const Text('关闭'),
                      ),
                    ],
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _permissions(
    FileManagerCubit cubit,
    List<FileEntry> files,
  ) async {
    final change = await showDialog<PermissionChange>(
      context: context,
      builder: (_) => FilePermissionsDialog(
        files: List.unmodifiable(files),
        useRoot: cubit.state.isRootMode,
        device: cubit.service.deviceSerial,
      ),
    );
    if (!mounted || cubit.isClosed || change == null) return;
    await cubit.setPermissions(files, change.mode, recursive: change.recursive);
    if (mounted &&
        !cubit.isClosed &&
        cubit.state.status == FileManagerStatus.success) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('权限已更新')));
    }
  }
}
