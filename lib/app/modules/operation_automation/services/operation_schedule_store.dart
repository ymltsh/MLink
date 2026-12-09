import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../operation_schedule.dart';

class OperationScheduleStore {
  const OperationScheduleStore();
  static const maxTasks = 20;
  static const maxBytes = 20 * 1024 * 1024;

  Future<File> _file() async {
    final root = await getApplicationSupportDirectory();
    final directory = Directory('${root.path}/automation');
    await directory.create(recursive: true);
    return File('${directory.path}/schedules.json');
  }

  Future<List<OperationSchedule>> load() async {
    final file = await _file();
    if (!await file.exists()) return [];
    if (await file.length() > maxBytes) throw const FormatException('定时任务文件过大');
    final value = jsonDecode(await file.readAsString());
    if (value is! Map ||
        value['version'] != 1 ||
        value['tasks'] is! List ||
        (value['tasks'] as List).length > maxTasks) {
      throw const FormatException('定时任务文件格式无效');
    }
    final tasks = (value['tasks'] as List)
        .map(
          (v) =>
              OperationSchedule.fromJson(Map<String, dynamic>.from(v as Map)),
        )
        .toList();
    if (tasks.map((task) => task.id).toSet().length != tasks.length)
      throw const FormatException('定时任务编号重复');
    return tasks;
  }

  Future<void> save(List<OperationSchedule> tasks) async {
    if (tasks.length > maxTasks) throw const FormatException('最多保存20个定时任务');
    final bytes = utf8.encode(
      jsonEncode({
        'version': 1,
        'tasks': tasks.map((task) => task.toJson()).toList(),
      }),
    );
    if (bytes.length > maxBytes)
      throw const FormatException('定时任务内容超过20 MB，请减少任务或片段');
    final file = await _file();
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsBytes(bytes, flush: true);
    await temporary.rename(file.path);
  }
}
