import 'package:flutter/material.dart';
import '../app/modules/tools/services/local_file_access.dart';
import '../utils/app_output.dart';

class LocalFilesPage extends StatefulWidget {
  const LocalFilesPage({super.key});
  @override
  State<LocalFilesPage> createState() => _LocalFilesPageState();
}

class _LocalFilesPageState extends State<LocalFilesPage> {
  late Future<List<dynamic>?> _files;
  @override
  void initState() {
    super.initState();
    _files = LocalFileAccess.channel.invokeListMethod<dynamic>(
      'listLocalFiles',
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('本机文件')),
    body: FutureBuilder<List<dynamic>?>(
      future: _files,
      builder: (context, snapshot) {
        if (snapshot.hasError)
          return const Center(child: Text('读取本机文件失败，请返回后重试'));
        if (!snapshot.hasData)
          return const Center(child: CircularProgressIndicator());
        final files = snapshot.data!;
        if (files.isEmpty) return const Center(child: Text('截图、录制与下载文件会显示在这里'));
        return ListView.builder(
          itemCount: files.length,
          itemBuilder: (context, index) {
            final file = Map<String, dynamic>.from(files[index] as Map);
            return ListTile(
              leading: const Icon(Icons.insert_drive_file_outlined),
              title: Text(file['name'] as String),
              subtitle: Text(
                '${((file['size'] as num) / 1024).toStringAsFixed(1)} KB',
              ),
              trailing: const Icon(Icons.ios_share),
              onTap: () async {
                try {
                  await LocalFileAccess.open(file['path'] as String);
                } catch (error, stack) {
                  if (context.mounted)
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          reportAppError(
                            error,
                            stackTrace: stack,
                            task: '本机文件',
                            summary: '打开文件失败',
                          ),
                        ),
                      ),
                    );
                }
              },
            );
          },
        );
      },
    ),
  );
}
