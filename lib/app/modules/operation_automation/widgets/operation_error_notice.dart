import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../utils/app_output.dart';
import '../services/operation_error.dart';

/// 错误区有高度上限，原始命令输出只在日志中显示，不挤占设备预览。
class OperationErrorNotice extends StatelessWidget {
  final OperationErrorInfo error;
  const OperationErrorNotice({super.key, required this.error});

  Future<void> _showLogs(BuildContext context) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('自动化错误日志'),
      content: SizedBox(
        width: 760,
        height: math.min(420, MediaQuery.sizeOf(context).height * .55),
        child: ValueListenableBuilder<String>(
          valueListenable: appOutputNotifier,
          builder: (context, _, _) {
            final log = appOutputNotifier.entries
                .where((entry) => entry.task.startsWith('自动化'))
                .join('\n\n');
            return SingleChildScrollView(
              child: SelectableText(
                log.isEmpty ? '暂无自动化日志' : log,
                style: const TextStyle(fontFamily: 'Consolas', fontSize: 12),
              ),
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => Container(
    color: Theme.of(context).colorScheme.errorContainer,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 140),
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  Icons.info_outline,
                  size: 20,
                  color: Theme.of(context).colorScheme.onErrorContainer,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    error.summary,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onErrorContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () => _showLogs(context),
                  child: const Text('查看日志'),
                ),
              ],
            ),
            if (error.guidance != null)
              Padding(
                padding: const EdgeInsets.only(left: 30, bottom: 4),
                child: SelectableText(
                  error.guidance!,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onErrorContainer,
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}
