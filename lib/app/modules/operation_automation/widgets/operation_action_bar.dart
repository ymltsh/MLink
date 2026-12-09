import 'package:flutter/material.dart';

/// 窄屏横向滚动操作栏，给画布和设备预览保留足够的高度。
class OperationActionBar extends StatelessWidget {
  final List<Widget> children;
  final double spacing;
  final double runSpacing;
  const OperationActionBar({
    super.key,
    required this.children,
    this.spacing = 8,
    this.runSpacing = 8,
  });

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      if (constraints.maxWidth < 600 ||
          MediaQuery.sizeOf(context).height < 560) {
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (var index = 0; index < children.length; index++) ...[
                if (index > 0) SizedBox(width: spacing),
                children[index],
              ],
            ],
          ),
        );
      }
      return Wrap(
        spacing: spacing,
        runSpacing: runSpacing,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: children,
      );
    },
  );
}

/// 横屏或软键盘压缩窗口时允许整体滚动，避免挤掉画布与录制预览。
class OperationViewport extends StatelessWidget {
  final double minHeight;
  final Widget child;
  const OperationViewport({
    super.key,
    required this.child,
    this.minHeight = 480,
  });

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => constraints.maxHeight < minHeight
        ? SingleChildScrollView(
            child: SizedBox(height: minHeight, child: child),
          )
        : child,
  );
}
