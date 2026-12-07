import 'package:flutter/material.dart';
import '../services/app_catalog_service.dart';

/// Shared by the catalog, action menu and running-process list.
class AppIcon extends StatelessWidget {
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
  Widget build(BuildContext context) => SizedBox(
    width: size,
    height: size,
    child: app?.icon == null
        ? Icon(fallback, size: size * .7)
        : Image.memory(
            app!.icon!,
            fit: BoxFit.contain,
            gaplessPlayback: true,
            errorBuilder: (_, __, ___) => Icon(fallback, size: size * .7),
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
