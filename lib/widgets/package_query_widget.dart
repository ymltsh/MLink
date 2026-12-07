import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class PackageQueryWidget extends StatelessWidget {
  final TextEditingController packageController;
  final VoidCallback onQueryPackages;
  final List<String> packageQueryResult;
  final bool showCopyButton;
  final bool useChips;
  final bool querying;
  final bool hasQueried;
  final void Function(String)? onPackageSelected;
  final List<Widget> Function(String)? trailingButtons;

  const PackageQueryWidget({
    super.key,
    required this.packageController,
    required this.onQueryPackages,
    required this.packageQueryResult,
    this.showCopyButton = false,
    this.useChips = false,
    this.querying = false,
    this.hasQueried = false,
    this.onPackageSelected,
    this.trailingButtons,
  });

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          Expanded(
            child: TextField(
              controller: packageController,
              decoration: const InputDecoration(
                labelText: '按包名查找',
                hintText: '输入包名或关键字',
                prefixIcon: Icon(Icons.search),
              ),
              onSubmitted: querying ? null : (_) => onQueryPackages(),
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton(
            onPressed: querying ? null : onQueryPackages,
            child: Text(querying ? '查询中…' : '查询包名'),
          ),
        ],
      ),
      if (querying)
        const Padding(
          padding: EdgeInsets.only(top: 12),
          child: LinearProgressIndicator(),
        ),
      if (hasQueried && !querying && packageQueryResult.isEmpty)
        const Padding(
          padding: EdgeInsets.only(top: 16),
          child: Text('未找到匹配的应用包名，请更换关键字。'),
        ),
      if (packageQueryResult.isNotEmpty) ...[
        const SizedBox(height: 12),
        if (useChips)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: packageQueryResult
                .map(
                  (pkg) => ActionChip(
                    label: Text(pkg.trim()),
                    onPressed: onPackageSelected == null
                        ? null
                        : () => onPackageSelected!(pkg.trim()),
                  ),
                )
                .toList(),
          )
        else
          Column(
            children: packageQueryResult.map((pkg) {
              final name = pkg.trim();
              final actions = <Widget>[
                if (showCopyButton)
                  IconButton(
                    icon: const Icon(Icons.copy_outlined, size: 18),
                    tooltip: '复制包名',
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: name));
                      if (context.mounted) {
                        ScaffoldMessenger.of(
                          context,
                        ).showSnackBar(const SnackBar(content: Text('包名已复制')));
                      }
                    },
                  ),
                ...?trailingButtons?.call(name),
                if (onPackageSelected != null)
                  TextButton(
                    onPressed: () => onPackageSelected!(name),
                    child: const Text('选择'),
                  ),
              ];
              return Container(
                padding: const EdgeInsets.symmetric(vertical: 12),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(
                      color: Theme.of(context).colorScheme.outlineVariant,
                    ),
                  ),
                ),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final title = SelectableText(
                      name,
                      style: Theme.of(context).textTheme.bodyMedium,
                    );
                    if (constraints.maxWidth < 600) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          title,
                          if (actions.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Wrap(spacing: 4, runSpacing: 4, children: actions),
                          ],
                        ],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(child: title),
                        const SizedBox(width: 12),
                        ...actions,
                      ],
                    );
                  },
                ),
              );
            }).toList(),
          ),
      ],
    ],
  );
}
