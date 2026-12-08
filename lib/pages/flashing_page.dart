import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:path/path.dart' as p;
import '../app/modules/flashing/bloc/flashing_cubit.dart';
import '../app/modules/flashing/models/flash_command.dart';
import '../app/modules/tools/services/tool_cancellation.dart';
import '../app/widgets/workspace_components.dart';
import '../utils/app_output.dart';

class FlashingPage extends StatefulWidget {
  final FlashingCubit controller;
  const FlashingPage({super.key, required this.controller});
  @override
  State<FlashingPage> createState() => _FlashingPageState();
}

class _RunConsole extends Intent {
  const _RunConsole();
}

class _HistoryConsole extends Intent {
  final int direction;
  const _HistoryConsole(this.direction);
}

class _FlashingPageState extends State<FlashingPage> {
  FlashingCubit get _cubit => widget.controller;
  final _command = TextEditingController();
  final _partition = TextEditingController(text: 'boot');
  final _expected = TextEditingController();
  final _scroll = ScrollController();
  ToolCancellation? _fileRead;
  FlashFile? _image, _zip;
  int _tab = 0, _historyIndex = -1;
  String _historyDraft = '', _slot = 'a';
  bool _hashing = false,
      _confirming = false,
      _follow = true,
      _scrollPending = false;
  bool get _locked =>
      _cubit.state.running ||
      _cubit.state.refreshing ||
      _hashing ||
      _confirming;
  @override
  void initState() {
    super.initState();
    _command.text = _cubit.state.draft;
    if (_cubit.state.devices.isEmpty && !_cubit.state.running)
      unawaited(_cubit.refresh());
    _scroll.addListener(() {
      if (_scroll.hasClients) _follow = _scroll.position.extentAfter < 64;
    });
  }

  @override
  void dispose() {
    _fileRead?.cancel();
    _command.dispose();
    _partition.dispose();
    _expected.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _error(Object error, [StackTrace? stack]) {
    final message = reportAppError(
      error,
      stackTrace: stack,
      task: '刷机',
      summary: '操作未执行，请检查输入',
    );
    if (mounted)
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('$message：$error')));
  }

  void _setCommand(String text) {
    _command.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _cubit.setDraft(text);
  }

  Future<void> _pick(bool zip) async {
    if (_locked) return;
    setState(() => _hashing = true);
    _fileRead?.cancel();
    final token = _fileRead = ToolCancellation();
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: zip ? ['zip'] : ['img', 'bin'],
      );
      if (!mounted || picked == null || picked.files.single.path == null)
        return;
      final file = await FlashFile.inspect(picked.files.single.path!, token);
      if (!mounted) return;
      setState(() {
        if (zip)
          _zip = file;
        else
          _image = file;
        _expected.clear();
      });
    } on ToolCancelled {
      /* 页面已关闭。 */
    } catch (error, stack) {
      _error(error, stack);
    } finally {
      if (mounted) setState(() => _hashing = false);
    }
  }

  Future<void> _executeText() async {
    if (_cubit.state.running) {
      if (_cubit.state.interactive) {
        final text = _command.text;
        final sent = await _cubit.sendInput(text);
        if (mounted && sent && _command.text == text) _setCommand('');
      }
      return;
    }
    try {
      await _execute(_cubit.prepare(_command.text));
    } catch (error, stack) {
      _error(error, stack);
    }
  }

  Future<void> _guided(
    FlashTool tool,
    List<String> args,
    String label,
    String notice, {
    FlashFile? file,
  }) async {
    if (_locked) return;
    try {
      if (file != null) {
        final expected = _expected.text.trim().toLowerCase();
        if (expected.isNotEmpty &&
            (!RegExp(r'^[a-f0-9]{64}$').hasMatch(expected) ||
                expected != file.sha256Hash)) {
          throw const FormatException('预期 SHA256 与所选文件不匹配');
        }
      }
      final text = FlashCommand.format([tool.name, ...args]);
      final plan = _cubit.prepare(
        text,
        label: label,
        notice: notice,
        file: file,
      );
      await _execute(plan);
    } catch (error, stack) {
      _error(error, stack);
    }
  }

  Future<void> _execute(FlashCommand command) async {
    if (_cubit.state.running || _cubit.state.refreshing || _confirming) return;
    setState(() => _confirming = true);
    try {
      await command.file?.check();
      if (!mounted) return;
      final accepted =
          command.readOnly ||
          await showDialog<bool>(
                context: context,
                builder: (dialog) => AlertDialog(
                  title: Text(command.label),
                  content: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          '工具：${command.tool.label}\n目标：${command.target ?? '全局操作'}',
                        ),
                        const SizedBox(height: 12),
                        SelectableText(
                          command.preview,
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 12,
                          ),
                        ),
                        if (command.file != null) ...[
                          const SizedBox(height: 12),
                          Text(
                            '文件：${p.basename(command.file!.path)}\n大小：${(command.file!.size / 1048576).toStringAsFixed(2)} MB',
                          ),
                          const SizedBox(height: 8),
                          SelectableText(
                            'SHA256\n${command.file!.sha256Hash}',
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11,
                            ),
                          ),
                        ],
                        const SizedBox(height: 16),
                        Text(command.notice),
                      ],
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(dialog, false),
                      child: const Text('取消'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(dialog, true),
                      child: const Text('确认执行'),
                    ),
                  ],
                ),
              ) ==
              true;
      if (!mounted || !accepted) return;
      setState(() {
        _confirming = false;
        _tab = 1;
        _follow = true;
      });
      unawaited(_cubit.run(command));
      if (command.interactive) _setCommand('');
    } finally {
      if (mounted && _confirming) setState(() => _confirming = false);
    }
  }

  Future<void> _stop() async {
    if (!_cubit.state.running || _confirming) return;
    setState(() => _confirming = true);
    try {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('停止当前任务？'),
          content: const Text(
            '停止客户端不会撤销已经执行的命令。若正在刷写或安装，中断可能导致设备无法启动；设备端操作也可能继续，请核对设备屏幕。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('继续等待'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('停止'),
            ),
          ],
        ),
      );
      if (mounted && accepted == true && _cubit.state.running) _cubit.stop();
    } finally {
      if (mounted) setState(() => _confirming = false);
    }
  }

  Future<void> _insertFile() async {
    try {
      final result = await FilePicker.platform.pickFiles();
      if (!mounted || result == null || result.files.single.path == null)
        return;
      final path = FlashCommand.format([result.files.single.path!]);
      final selection = _command.selection;
      final start = selection.isValid ? selection.start : _command.text.length;
      final end = selection.isValid ? selection.end : _command.text.length;
      final prefix =
          start > 0 && !RegExp(r'\s').hasMatch(_command.text[start - 1])
          ? ' '
          : '';
      _setCommand(_command.text.replaceRange(start, end, '$prefix$path'));
    } catch (error, stack) {
      _error(error, stack);
    }
  }

  Future<void> _exportOutput() async {
    try {
      final bytes = utf8.encode(_cubit.state.output);
      final path = await FilePicker.platform.saveFile(
        dialogTitle: '保存控制台日志',
        fileName: 'mlink-console.txt',
        type: FileType.custom,
        allowedExtensions: ['txt'],
        bytes: Uint8List.fromList(bytes),
      );
      if (path == null) return;
      if (!Platform.isAndroid)
        await File(path).writeAsBytes(bytes, flush: true);
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('日志已保存')));
    } catch (error, stack) {
      _error(error, stack);
    }
  }

  void _history(int direction) {
    final values = _cubit.state.history;
    if (values.isEmpty) return;
    if (_historyIndex < 0) _historyDraft = _command.text;
    _historyIndex = (_historyIndex + direction).clamp(-1, values.length - 1);
    _setCommand(_historyIndex < 0 ? _historyDraft : values[_historyIndex]);
  }

  void _followOutput() {
    if (!_follow || _scrollPending || !mounted) return;
    _scrollPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollPending = false;
      if (mounted && _scroll.hasClients)
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  Widget _targets(FlashingState state) {
    final devices = state.devices
        .where((device) => device.tool == state.tool)
        .toList();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            SizedBox(
              width: 110,
              child: DropdownButtonFormField<FlashTool>(
                initialValue: state.tool,
                key: ValueKey(state.tool),
                decoration: const InputDecoration(
                  labelText: '工具',
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 10,
                  ),
                ),
                isExpanded: true,
                items: [
                  for (final tool in FlashTool.values)
                    DropdownMenuItem(
                      value: tool,
                      child: Text(
                        tool.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: _locked
                    ? null
                    : (tool) {
                        if (tool != null) _cubit.setTool(tool);
                      },
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: DropdownButtonFormField<String>(
                key: ValueKey(
                  '${state.tool}:${state.targets[state.tool]}:${devices.map((device) => device.serial).join(',')}',
                ),
                initialValue: state.targets[state.tool],
                decoration: const InputDecoration(
                  labelText: '目标设备',
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 10,
                  ),
                ),
                isExpanded: true,
                hint: const Text('请选择'),
                items: [
                  for (final device in devices)
                    DropdownMenuItem(
                      value: device.serial,
                      enabled: device.available,
                      child: Text(
                        device.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: _locked ? null : _cubit.select,
              ),
            ),
            IconButton(
              tooltip: '刷新 ADB / Fastboot 设备',
              onPressed: _locked ? null : _cubit.refresh,
              icon: state.refreshing
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh),
            ),
          ],
        ),
      ),
    );
  }

  Widget _filePanel(FlashFile? file, bool zip) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      OutlinedButton.icon(
        onPressed: _locked ? null : () => _pick(zip),
        icon: const Icon(Icons.file_open_outlined),
        label: Text(
          file == null ? (zip ? '选择 ZIP 文件' : '选择镜像文件') : p.basename(file.path),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      if (_hashing) const LinearProgressIndicator(minHeight: 2),
      if (file != null) ...[
        Text(
          '${(file.size / 1048576).toStringAsFixed(2)} MB',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: const Text('SHA256 校验'),
          childrenPadding: const EdgeInsets.only(bottom: 12),
          children: [
            SelectableText(
              file.sha256Hash,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _expected,
              enabled: !_locked,
              decoration: const InputDecoration(
                labelText: '预期 SHA256（可选）',
                hintText: '粘贴官方摘要以核对文件',
              ),
            ),
          ],
        ),
      ],
    ],
  );
  Widget _modes(FlashingState state) => WorkspaceSection(
    title: '模式切换',
    child: Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final entry in <String, String>{
          '系统': '',
          'Recovery': 'recovery',
          'Bootloader': 'bootloader',
          'Fastbootd': 'fastboot',
          if (state.tool == FlashTool.adb) 'Sideload': 'sideload',
        }.entries)
          OutlinedButton(
            onPressed: _locked
                ? null
                : () => _guided(
                    state.tool,
                    ['reboot', if (entry.value.isNotEmpty) entry.value],
                    '重启到${entry.key}',
                    '将中断当前连接。进入目标模式后，请确认设备屏幕，再刷新并重新选择设备。',
                  ),
            child: Text(entry.key),
          ),
      ],
    ),
  );
  Widget _tools(FlashingState state) => ListView(
    padding: EdgeInsets.zero,
    children: [
      _modes(state),
      const SizedBox(height: 12),
      if (state.tool == FlashTool.adb)
        WorkspaceSection(
          title: 'Recovery Sideload',
          subtitle: '在 Recovery 选择 Apply update from ADB 后，刷新并选择目标设备。',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _filePanel(_zip, true),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: _locked || _zip == null
                    ? null
                    : () => _guided(
                        FlashTool.adb,
                        ['sideload', _zip!.path],
                        '发送 Recovery ZIP',
                        '将向目标 Recovery 提供安装包。请确保 ZIP 适用于该设备；传输结束不代表安装已成功，结果以设备屏幕为准。',
                        file: _zip,
                      ),
                icon: const Icon(Icons.system_update_alt),
                label: const Text('开始 Sideload'),
              ),
            ],
          ),
        ),
      if (state.tool == FlashTool.fastboot) ...[
        WorkspaceSection(
          title: '镜像操作',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _partition,
                enabled: !_locked,
                decoration: InputDecoration(
                  labelText: '分区',
                  hintText: '如 boot、init_boot、recovery、boot_a',
                  suffixIcon: PopupMenuButton<String>(
                    tooltip: '常用分区',
                    enabled: !_locked,
                    onSelected: (value) => _partition.text = value,
                    itemBuilder: (_) => [
                      for (final name in [
                        'boot',
                        'init_boot',
                        'vendor_boot',
                        'recovery',
                        'vbmeta',
                        'system',
                        'vendor',
                        'super',
                      ])
                        PopupMenuItem(value: name, child: Text(name)),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              _filePanel(_image, false),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: _locked || _image == null
                    ? null
                    : () {
                        final partition = _partition.text.trim();
                        if (!RegExp(
                          r'^[A-Za-z0-9_.-]{1,64}$',
                        ).hasMatch(partition)) {
                          _error(const FormatException('请输入有效分区名称'));
                          return;
                        }
                        _guided(
                          FlashTool.fastboot,
                          ['flash', partition, _image!.path],
                          '刷入 $partition',
                          '将写入指定分区，无法撤销。请核对设备型号、分区名与镜像；A/B 分区需按实际情况指定 boot_a / boot_b 等名称。',
                          file: _image,
                        );
                      },
                icon: const Icon(Icons.flash_on),
                label: const Text('刷入分区'),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: _locked || _image == null
                    ? null
                    : () => _guided(
                        FlashTool.fastboot,
                        ['boot', _image!.path],
                        '临时启动镜像',
                        '将在目标设备上运行所选 boot 镜像，不写入分区。设备必须支持该命令且镜像适用。',
                        file: _image,
                      ),
                child: const Text('临时启动镜像'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: ExpansionTile(
            title: const Text('高级 Fastboot 操作'),
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: _locked
                      ? null
                      : () => _guided(
                          FlashTool.fastboot,
                          ['getvar', 'all'],
                          '读取 Fastboot 信息',
                          '只读取变量。',
                        ),
                  child: const Text('读取全部设备变量'),
                ),
              ),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _slot,
                      decoration: const InputDecoration(labelText: '活动槽位'),
                      items: const [
                        DropdownMenuItem(value: 'a', child: Text('A')),
                        DropdownMenuItem(value: 'b', child: Text('B')),
                      ],
                      onChanged: _locked
                          ? null
                          : (value) {
                              if (value != null) setState(() => _slot = value);
                            },
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: _locked
                        ? null
                        : () => _guided(
                            FlashTool.fastboot,
                            ['set_active', _slot],
                            '切换到槽位 ${_slot.toUpperCase()}',
                            '将改变下一次启动槽位。目标槽位必须存在有效系统，否则设备可能无法启动。',
                          ),
                    child: const Text('切换槽位'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: _locked
                        ? null
                        : () {
                            final partition = _partition.text.trim();
                            if (!RegExp(
                              r'^[A-Za-z0-9_.-]{1,64}$',
                            ).hasMatch(partition)) {
                              _error(const FormatException('请输入有效分区名称'));
                              return;
                            }
                            _guided(
                              FlashTool.fastboot,
                              ['erase', partition],
                              '擦除 $partition',
                              '将清空该分区，无法撤销。擦除 userdata 会删除用户数据；擦除启动或系统分区可能导致无法启动。',
                            );
                          },
                    child: const Text('擦除当前分区'),
                  ),
                  OutlinedButton(
                    onPressed: _locked
                        ? null
                        : () => _guided(
                            FlashTool.fastboot,
                            ['flashing', 'unlock'],
                            '解锁 Bootloader',
                            '解锁通常会清除设备数据并降低启动保护，需要在设备上确认。请先完成备份。',
                          ),
                    child: const Text('解锁 Bootloader'),
                  ),
                  OutlinedButton(
                    onPressed: _locked
                        ? null
                        : () => _guided(
                            FlashTool.fastboot,
                            ['flashing', 'lock'],
                            '重新上锁 Bootloader',
                            '重新上锁通常会清除数据。仅在设备运行完整、匹配且正确签名的原厂系统时使用，否则可能无法启动。',
                          ),
                    child: const Text('重新上锁'),
                  ),
                ],
              ),
              if (Platform.isAndroid)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: Text(
                    '手机端支持 USB 单镜像操作。超出设备缓冲区的大镜像拆分、format 和整包 update 请使用 Windows 端。',
                  ),
                ),
            ],
          ),
        ),
        if (Platform.isWindows) ...[
          const SizedBox(height: 12),
          Card(
            child: ExpansionTile(
              title: const Text('Fastboot 完整固件 ZIP'),
              children: [
                _filePanel(_zip, true),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: _locked || _zip == null
                      ? null
                      : () => _guided(
                          FlashTool.fastboot,
                          ['update', _zip!.path],
                          '刷入完整 Fastboot 固件',
                          '这是 Fastboot 工厂固件 ZIP，不是 Recovery OTA。将按包内清单写入多个分区并可能重启，错误固件或刷写选项可能清除数据或导致无法启动。',
                          file: _zip,
                        ),
                  child: const Text('执行 Fastboot update'),
                ),
              ],
            ),
          ),
        ],
      ],
      const SizedBox(height: 12),
      const Card(
        child: ExpansionTile(
          title: Text('连接与命令帮助'),
          children: [
            Text(
              '模式切换后设备会重新枚举，请刷新并重新选择。Bootloader Fastboot 与用户空间 Fastbootd 是不同模式，部分动态分区需在 Fastbootd 刷写。\n\n命令按独立参数执行，不调用控制端本地 shell；adb shell 后的内容在目标设备上解释。本页不执行厂商刷机脚本。\n\n命令行支持实时输出、历史和交互式 adb shell。Ctrl+Enter 执行/发送；Alt+↑/↓ 浏览历史。',
            ),
          ],
        ),
      ),
    ],
  );
  static const _templates = [
    'adb shell',
    'adb shell getprop',
    'adb shell id',
    'adb logcat -d',
    'adb reboot recovery',
    'adb reboot bootloader',
    'adb sideload ',
    'fastboot getvar all',
    'fastboot getvar current-slot',
    'fastboot getvar unlocked',
    'fastboot getvar is-userspace',
    'fastboot flashing get_unlock_ability',
    'fastboot flash boot ',
    'fastboot boot ',
  ];
  Widget _console(FlashingState state) => Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '命令行',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              PopupMenuButton<String>(
                tooltip: '常用命令',
                icon: const Icon(Icons.code, size: 20),
                onSelected: _setCommand,
                itemBuilder: (_) => [
                  for (final command in _templates)
                    PopupMenuItem(value: command, child: Text(command.trim())),
                ],
              ),
              PopupMenuButton<String>(
                tooltip: '命令历史',
                enabled: state.history.isNotEmpty,
                icon: const Icon(Icons.history, size: 20),
                onSelected: _setCommand,
                itemBuilder: (_) => [
                  for (final command in state.history)
                    PopupMenuItem(
                      value: command,
                      child: Text(
                        command,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
              ),
              PopupMenuButton<String>(
                tooltip: '日志操作',
                icon: const Icon(Icons.more_vert, size: 20),
                onSelected: (value) {
                  if (value == 'copy') {
                    unawaited(
                      Clipboard.setData(ClipboardData(text: state.output)),
                    );
                  } else if (value == 'save') {
                    unawaited(_exportOutput());
                  } else {
                    _cubit.clearOutput();
                  }
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'copy', child: Text('复制输出')),
                  const PopupMenuItem(value: 'save', child: Text('保存日志')),
                  const PopupMenuItem(value: 'clear', child: Text('清空输出')),
                ],
              ),
            ],
          ),
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Scrollbar(
                controller: _scroll,
                child: SingleChildScrollView(
                  controller: _scroll,
                  padding: const EdgeInsets.all(12),
                  child: SelectableText(
                    state.output.isEmpty
                        ? '选择目标设备并输入 adb / fastboot 命令。'
                        : state.output,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                      height: 1.45,
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _command,
            enabled: (!state.running || state.interactive) && !_confirming,
            minLines: 1,
            maxLines: 3,
            textInputAction: TextInputAction.send,
            onSubmitted: (_) => _executeText(),
            onChanged: _cubit.setDraft,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
            decoration: InputDecoration(
              hintText: state.interactive
                  ? '向当前 shell 发送输入'
                  : 'adb / fastboot 命令',
              contentPadding: const EdgeInsets.all(12),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              IconButton(
                tooltip: '插入文件路径',
                onPressed: state.running ? null : _insertFile,
                icon: const Icon(Icons.attach_file, size: 20),
              ),
              Expanded(
                child: Text(
                  state.interactive
                      ? '交互式 shell'
                      : '${state.tool.label} · ${state.targets[state.tool] ?? '未选择设备'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              if (state.running && !state.interactive)
                OutlinedButton(onPressed: _stop, child: const Text('停止'))
              else
                FilledButton.icon(
                  onPressed: state.refreshing || _confirming
                      ? null
                      : _executeText,
                  icon: Icon(
                    state.interactive ? Icons.send : Icons.play_arrow,
                    size: 18,
                  ),
                  label: Text(state.interactive ? '发送' : '执行'),
                ),
              if (state.interactive)
                IconButton(
                  tooltip: '关闭 shell',
                  onPressed: _stop,
                  icon: const Icon(Icons.stop_circle_outlined),
                ),
            ],
          ),
        ],
      ),
    ),
  );
  @override
  Widget build(BuildContext context) => Shortcuts(
    shortcuts: const <ShortcutActivator, Intent>{
      SingleActivator(LogicalKeyboardKey.enter, control: true): _RunConsole(),
      SingleActivator(LogicalKeyboardKey.arrowUp, alt: true): _HistoryConsole(
        1,
      ),
      SingleActivator(LogicalKeyboardKey.arrowDown, alt: true): _HistoryConsole(
        -1,
      ),
    },
    child: Actions(
      actions: <Type, Action<Intent>>{
        _RunConsole: CallbackAction<_RunConsole>(
          onInvoke: (_) {
            unawaited(_executeText());
            return null;
          },
        ),
        _HistoryConsole: CallbackAction<_HistoryConsole>(
          onInvoke: (intent) {
            _history(intent.direction);
            return null;
          },
        ),
      },
      child: BlocConsumer<FlashingCubit, FlashingState>(
        bloc: _cubit,
        listenWhen: (before, after) => before.output != after.output,
        listener: (_, __) => _followOutput(),
        builder: (context, state) => LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 1000;
            return Padding(
              padding: EdgeInsets.all(wide ? 24 : 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _targets(state),
                  if (state.error.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: WorkspaceNotice(state.error, error: true),
                    ),
                  if (state.running) ...[
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            state.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        TextButton(onPressed: _stop, child: const Text('停止')),
                      ],
                    ),
                    LinearProgressIndicator(
                      value: state.progress,
                      minHeight: 2,
                    ),
                  ],
                  const SizedBox(height: 12),
                  if (!wide) ...[
                    WorkspaceTabs(
                      labels: const ['刷写工具', '命令行'],
                      selected: _tab,
                      onSelected: (value) => setState(() => _tab = value),
                      compact: true,
                      keyPrefix: 'flash-tab',
                    ),
                    const SizedBox(height: 8),
                  ],
                  Expanded(
                    child: wide
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              SizedBox(width: 380, child: _tools(state)),
                              const SizedBox(width: 16),
                              Expanded(child: _console(state)),
                            ],
                          )
                        : _tab == 0
                        ? _tools(state)
                        : _console(state),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    ),
  );
}
