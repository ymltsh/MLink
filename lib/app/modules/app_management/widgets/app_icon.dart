import 'package:flutter/material.dart';
import 'dart:typed_data';
import '../services/app_catalog_service.dart';

/// Shared by the catalog, action menu and running-process list.
class AppIcon extends StatefulWidget {
  final CatalogApp? app;
  final double size;
  final IconData fallback;
  const AppIcon({
    super.key,
    this.app,
    this.size = 40,
    this.fallback = Icons.android_rounded,
  });
  @override
  State<AppIcon> createState() => _AppIconState();
}

class _AppIconState extends State<AppIcon> {
  Future<Uint8List?>? _image;
  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    _image = widget.app?.loadIcon?.call();
  }

  @override
  void didUpdateWidget(AppIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.app?.loadIcon != widget.app?.loadIcon) _load();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: widget.size,
    height: widget.size,
    child: FutureBuilder<Uint8List?>(
      key: ObjectKey(_image),
      future: _image,
      builder: (context, snapshot) {
        final bytes = widget.app?.icon ?? snapshot.data;
        if (bytes == null) return Icon(widget.fallback, size: widget.size * .7);
        return Image.memory(
          bytes,
          fit: BoxFit.contain,
          gaplessPlayback: true,
          cacheWidth: 96,
          cacheHeight: 96,
          errorBuilder: (_, __, ___) =>
              Icon(widget.fallback, size: widget.size * .7),
        );
      },
    ),
  );
}

CatalogApp? appForProcess(Map<String, CatalogApp> apps, String process) =>
    apps[process] ?? apps[process.split(':').first];

class ProcessAppIdentity extends StatelessWidget {
  final String process;
  final Map<String, CatalogApp> apps;
  const ProcessAppIdentity({
    super.key,
    required this.process,
    required this.apps,
  });
  @override
  Widget build(BuildContext context) {
    final app = appForProcess(apps, process);
    return Tooltip(
      message: app == null ? process : '${app.name}\n$process',
      child: SizedBox(
        width: 280,
        child: Row(
          children: [
            AppIcon(
              app: app,
              size: 28,
              fallback: process.contains('.')
                  ? Icons.android_rounded
                  : Icons.memory,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    app?.name ?? process,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (app?.label != null)
                    Text(
                      process,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
