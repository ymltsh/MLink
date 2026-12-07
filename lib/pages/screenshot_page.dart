import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../app/modules/screenshot/bloc/screenshot_cubit.dart';
import '../app/modules/screenshot/bloc/screenshot_state.dart';
import '../app/modules/screenshot/services/screenshot_service.dart';
import '../app/widgets/workspace_components.dart';

class _CaptureIntent extends Intent {
  const _CaptureIntent();
}

class ScreenshotPage extends StatelessWidget {
  final String serial;
  final ScreenshotService? service;
  const ScreenshotPage({super.key, required this.serial, this.service});

  @override
  Widget build(BuildContext context) => BlocProvider(
    create: (_) => ScreenshotCubit(service ?? ScreenshotService()),
    child: _ScreenshotView(serial: serial),
  );
}

class _ScreenshotView extends StatefulWidget {
  final String serial;
  const _ScreenshotView({required this.serial});
  @override
  State<_ScreenshotView> createState() => _ScreenshotViewState();
}

class _ScreenshotViewState extends State<_ScreenshotView> {
  final _intervalController = TextEditingController();
  late final ScreenshotCubit cubit;

  @override
  void initState() {
    super.initState();
    cubit = context.read<ScreenshotCubit>();
    _intervalController.text = cubit.state.continuousCaptureInterval.toString();
  }

  @override
  void dispose() {
    _intervalController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Shortcuts(
    shortcuts: const {
      SingleActivator(LogicalKeyboardKey.keyS, control: true, shift: true):
          _CaptureIntent(),
    },
    child: Actions(
      actions: {
        _CaptureIntent: CallbackAction<_CaptureIntent>(
          onInvoke: (_) {
            cubit.capture(widget.serial);
            return null;
          },
        ),
      },
      child: Focus(
        autofocus: true,
        child: BlocConsumer<ScreenshotCubit, ScreenshotState>(
          listenWhen: (previous, current) =>
              previous.continuousCaptureInterval !=
              current.continuousCaptureInterval,
          listener: (_, state) {
            final value = state.continuousCaptureInterval.toString();
            if (_intervalController.text != value) {
              _intervalController.text = value;
            }
          },
          builder: (context, state) => Padding(
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FilledButton.icon(
                      onPressed: state.isCapturing
                          ? null
                          : () => cubit.capture(widget.serial),
                      icon: const Icon(Icons.camera_alt_outlined, size: 18),
                      label: Text(state.isCapturing ? '正在截图…' : '立即截图'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => state.isContinuousCapturing
                          ? cubit.stopContinuousCapture()
                          : cubit.startContinuousCapture(widget.serial),
                      icon: Icon(
                        state.isContinuousCapturing
                            ? Icons.stop_rounded
                            : Icons.timer_outlined,
                        size: 18,
                      ),
                      label: Text(
                        state.isContinuousCapturing ? '停止连续截图' : '连续截图',
                      ),
                    ),
                    SizedBox(
                      width: 130,
                      child: TextFormField(
                        controller: _intervalController,
                        keyboardType: TextInputType.number,
                        autovalidateMode: AutovalidateMode.onUserInteraction,
                        decoration: const InputDecoration(
                          labelText: '间隔（秒）',
                          helperText: '1–60 秒',
                        ),
                        validator: (text) {
                          final interval = int.tryParse(text ?? '');
                          return interval == null ||
                                  interval < 1 ||
                                  interval > 60
                              ? '请输入 1–60'
                              : null;
                        },
                        onChanged: (text) {
                          final interval = int.tryParse(text);
                          if (interval != null &&
                              interval >= 1 &&
                              interval <= 60) {
                            cubit.setContinuousCaptureInterval(
                              interval,
                              serial: widget.serial,
                            );
                          }
                        },
                      ),
                    ),
                    if (state.latestScreenshot != null)
                      TextButton.icon(
                        onPressed: () => cubit.open(state.latestScreenshot!),
                        icon: const Icon(Icons.open_in_new, size: 18),
                        label: const Text('打开截图'),
                      ),
                    if (state.isContinuousCapturing)
                      Text(
                        '已捕获 ${state.continuousCaptureCount} 张',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                  ],
                ),
                if (state.errorMessage != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: WorkspaceNotice(state.errorMessage!, error: true),
                  ),
                const SizedBox(height: 16),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final wide = constraints.maxWidth >= 820;
                      final preview = _preview(context, state);
                      final history = _history(
                        context,
                        state,
                        horizontal: !wide,
                      );
                      return wide
                          ? Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(flex: 7, child: preview),
                                const SizedBox(width: 20),
                                Expanded(flex: 3, child: history),
                              ],
                            )
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(child: preview),
                                const SizedBox(height: 12),
                                SizedBox(
                                  height: constraints.maxHeight < 320
                                      ? 92
                                      : 132,
                                  child: history,
                                ),
                              ],
                            );
                    },
                  ),
                ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  Widget _preview(BuildContext context, ScreenshotState state) => Card(
    clipBehavior: Clip.antiAlias,
    child: Stack(
      children: [
        Positioned.fill(
          child: ColoredBox(
            color: Theme.of(context).colorScheme.surfaceContainer,
            child: state.latestScreenshot == null
                ? const WorkspaceEmptyState(
                    icon: Icons.image_outlined,
                    title: '暂无截图',
                    message: '点击“立即截图”，在此查看设备画面。',
                  )
                : GestureDetector(
                    onDoubleTap: () => cubit.open(state.latestScreenshot!),
                    child: Image.file(
                      state.latestScreenshot!,
                      fit: BoxFit.contain,
                      errorBuilder: (_, __, ___) =>
                          const Center(child: Text('图片无法读取，请重新截图。')),
                    ),
                  ),
          ),
        ),
        if (state.isCapturing)
          const Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: LinearProgressIndicator(),
          ),
      ],
    ),
  );

  Widget _history(
    BuildContext context,
    ScreenshotState state, {
    required bool horizontal,
  }) => Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '本机截图历史（${state.history.length}）',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          Expanded(
            child: state.history.isEmpty
                ? const Center(child: Text('暂无历史截图'))
                : GridView.builder(
                    scrollDirection: horizontal
                        ? Axis.horizontal
                        : Axis.vertical,
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: horizontal ? 1 : 2,
                      mainAxisSpacing: 8,
                      crossAxisSpacing: 8,
                    ),
                    itemCount: state.history.length,
                    itemBuilder: (context, index) {
                      final file = state.history[index];
                      return Tooltip(
                        message: '查看截图 · 双击打开',
                        child: Material(
                          color: Theme.of(context).colorScheme.surfaceContainer,
                          borderRadius: BorderRadius.circular(6),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: () => cubit.setPreview(file),
                            onDoubleTap: () => cubit.open(file),
                            child: Image.file(
                              file,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) =>
                                  const Icon(Icons.broken_image_outlined),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    ),
  );
}
