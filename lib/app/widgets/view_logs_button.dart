import 'package:flutter/material.dart';
import '../../utils/app_output.dart';

void showLogPanel(BuildContext context) {
  Navigator.of(context).popUntil((route) => route is! PopupRoute);
  requestLogPanel();
}

class ViewLogsButton extends StatelessWidget {
  const ViewLogsButton({super.key});
  @override
  Widget build(BuildContext context) => TextButton.icon(
    onPressed: () {
      // A dialog must not obscure the diagnostics panel it opens.
      showLogPanel(context);
    },
    icon: const Icon(Icons.article_outlined, size: 16),
    label: const Text('查看日志'),
  );
}
