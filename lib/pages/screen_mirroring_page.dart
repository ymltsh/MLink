import 'package:adb_tool/utils/app_output.dart';
import 'package:flutter/material.dart';
import '../app/modules/screen_mirroring/models/mirror_config.dart';
import '../app/modules/screen_mirroring/models/mirror_draft.dart';
import '../app/widgets/workspace_components.dart';

class ScreenMirroringPage extends StatefulWidget {
  final MirrorConfig Function() config;
  final MirrorDraft? draft;
  final bool isMirrorActive;
  final bool isStopping;
  final bool canStart;
  final String? selectedDevice;
  final String? deviceLabel;
  final String? mirrorDevice;
  final VoidCallback onStop;
  final TextEditingController bitrateController;
  final TextEditingController sizeController;
  final Function(List<String>) onRunCommand;

  const ScreenMirroringPage({
    super.key,
    required this.config,
    this.draft,
    required this.isMirrorActive,
    this.isStopping = false,
    this.canStart = true,
    this.selectedDevice,
    this.deviceLabel,
    this.mirrorDevice,
    required this.onStop,
    required this.bitrateController,
    required this.sizeController,
    required this.onRunCommand,
  });

  @override
  ScreenMirroringPageState createState() => ScreenMirroringPageState();
}

class ScreenMirroringPageState extends State<ScreenMirroringPage> {
  late MirrorDraft _draft;
  String? _error;
  bool _launching = false;
  bool get _locked => widget.isMirrorActive || _launching;

  @override
  void initState() {
    super.initState();
    _draft = widget.draft ?? MirrorDraft();
  }

  @override
  void didUpdateWidget(covariant ScreenMirroringPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.draft != widget.draft) {
      if (oldWidget.draft == null) _draft.dispose();
      _draft = widget.draft ?? MirrorDraft();
    }
  }

  @override
  void dispose() {
    if (widget.draft == null) _draft.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    if (_locked || !widget.canStart) return;
    try {
      final args = _draft
          .resolve(widget.config())
          .command(
            bitrateOverride: widget.bitrateController.text,
            sizeOverride: widget.sizeController.text,
            audioOnly: _draft.source == MirrorSource.audio,
            camera: _draft.source == MirrorSource.camera,
          );
      setState(() {
        _error = null;
        _launching = true;
      });
      await widget.onRunCommand(args);
    } on FormatException catch (error, stack) {
      if (mounted) {
        setState(() {
          _error = reportAppError(
            error,
            stackTrace: stack,
            task: '投屏',
            summary: error.message.toString(),
          );
        });
      }
    } catch (error, stack) {
      if (mounted) {
        setState(() {
          _error = reportAppError(
            error,
            stackTrace: stack,
            task: '投屏',
            summary: '启动失败，请查看日志',
          );
        });
      }
    } finally {
      if (mounted && _launching) setState(() => _launching = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      _draft,
      widget.bitrateController,
      widget.sizeController,
    ]),
    builder: (context, _) => ListView(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
      children: [
        if (_error != null) ...[
          WorkspaceNotice(_error!, error: true),
          const SizedBox(height: 16),
        ],
        WorkspaceColumns(
          primaryFlex: 3,
          secondaryFlex: 5,
          primary: _session(context),
          secondary: _configuration(context),
        ),
      ],
    ),
  );

  Widget _session(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final config = _draft.resolve(widget.config());
    final rate = widget.bitrateController.text.trim().isEmpty
        ? config.bitrate
        : widget.bitrateController.text.trim();
    final size = widget.sizeController.text.trim().isEmpty
        ? config.maxSize
        : widget.sizeController.text.trim();
    return WorkspaceSection(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: colors.primary.withValues(alpha: .10),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  Icons.desktop_windows_outlined,
                  color: colors.primary,
                  size: 28,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.isMirrorActive ? '投屏中' : '投屏',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      (widget.isMirrorActive
                              ? widget.mirrorDevice
                              : widget.deviceLabel ?? widget.selectedDevice) ??
                          '设备',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          if (!widget.isMirrorActive)
            FilledButton.icon(
              key: const ValueKey('start-mirror'),
              onPressed: _locked || !widget.canStart ? null : () => _start(),
              icon: const Icon(Icons.play_arrow_rounded),
              label: Text(_launching ? '正在启动…' : '开始投屏'),
            )
          else
            OutlinedButton.icon(
              onPressed: widget.isStopping ? null : widget.onStop,
              icon: const Icon(Icons.stop_rounded),
              label: Text(widget.isStopping ? '正在停止…' : '停止投屏'),
            ),
          const SizedBox(height: 16),
          const Divider(),
          _info(
            context,
            widget.isMirrorActive ? '窗口' : '画质',
            widget.isMirrorActive
                ? '独立窗口'
                : _draft.source == MirrorSource.audio
                ? '仅音频'
                : '$size px · $rate Mbps',
          ),
          if (widget.isMirrorActive)
            Text('停止后可修改参数', style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }

  Widget _info(BuildContext context, String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(width: 16),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.end,
            overflow: TextOverflow.ellipsis,
            maxLines: 2,
          ),
        ),
      ],
    ),
  );

  Widget _configuration(BuildContext context) {
    final config = _draft.resolve(widget.config());
    final audioOnly = _draft.source == MirrorSource.audio;
    final rate = widget.bitrateController.text.trim();
    final size = widget.sizeController.text.trim();
    final presets = {
      '流畅': ('4', '720'),
      '均衡': ('8', '1080'),
      '清晰': ('16', '1440'),
    };
    return WorkspaceSection(
      title: '投屏配置',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InputDecorator(
            decoration: const InputDecoration(labelText: '投送内容'),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<MirrorSource>(
                isExpanded: true,
                value: _draft.source,
                items: const [
                  DropdownMenuItem(
                    value: MirrorSource.screen,
                    child: Text('手机屏幕'),
                  ),
                  DropdownMenuItem(
                    value: MirrorSource.audio,
                    child: Text('仅音频（Android 11+）'),
                  ),
                  DropdownMenuItem(
                    value: MirrorSource.camera,
                    child: Text('摄像头（Android 12+）'),
                  ),
                ],
                onChanged: _locked
                    ? null
                    : (source) {
                        if (source != null) _draft.setSource(source);
                      },
              ),
            ),
          ),
          const SizedBox(height: 20),
          Text('画质预设', style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: presets.entries
                .map(
                  (preset) => ChoiceChip(
                    label: Text(preset.key),
                    selected:
                        rate == preset.value.$1 && size == preset.value.$2,
                    onSelected: _locked || audioOnly
                        ? null
                        : (_) {
                            widget.bitrateController.text = preset.value.$1;
                            widget.sizeController.text = preset.value.$2;
                            setState(() => _error = null);
                          },
                  ),
                )
                .toList(),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: _locked
                  ? null
                  : () {
                      widget.bitrateController.clear();
                      widget.sizeController.clear();
                      _draft.reset();
                      setState(() => _error = null);
                    },
              child: Text('恢复默认'),
            ),
          ),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text('传输设备音频'),
            value: audioOnly || !config.disableAudio,
            onChanged: _locked || audioOnly ? null : _draft.setAudio,
          ),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text('投屏时关闭手机屏幕'),
            value: config.turnScreenOff,
            onChanged: _locked ? null : _draft.setScreenOff,
          ),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text('同时录制视频'),
            value: config.record,
            onChanged: _locked ? null : _draft.setRecording,
          ),
          const Divider(),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            childrenPadding: EdgeInsets.zero,
            title: const Text('高级画质参数'),
            children: [
              const SizedBox(height: 8),
              TextField(
                controller: widget.bitrateController,
                enabled: !_locked && !audioOnly,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: '码率（Mbps）',
                  hintText: '默认 ${config.bitrate}',
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: widget.sizeController,
                enabled: !_locked && !audioOnly,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: '最大边长（px）',
                  hintText: '默认 ${config.maxSize}',
                ),
              ),
              const SizedBox(height: 12),
            ],
          ),
        ],
      ),
    );
  }
}
