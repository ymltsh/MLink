import 'dart:convert';

import 'operation_workflow.dart';

enum OperationScheduleRepeat { once, daily, weekly }

enum OperationScheduleOutcome {
  none,
  running,
  completed,
  failed,
  skipped,
  missed,
  interrupted,
}

extension OperationScheduleRepeatLabel on OperationScheduleRepeat {
  String get label => switch (this) {
    OperationScheduleRepeat.once => '仅执行一次',
    OperationScheduleRepeat.daily => '每天',
    OperationScheduleRepeat.weekly => '每周',
  };
}

String operationScheduleTime(DateTime time) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '${time.year}-${two(time.month)}-${two(time.day)} ${two(time.hour)}:${two(time.minute)}';
}

class ScheduleRunResult {
  final bool success;
  final String message;
  const ScheduleRunResult(this.success, this.message);
}

class OperationSchedule {
  final String id, name, serial;
  final OperationWorkflow workflow;
  final DateTime nextRun;
  final OperationScheduleRepeat repeat;
  final List<int> weekdays;
  final bool enabled;
  final DateTime? lastRun;
  final OperationScheduleOutcome outcome;
  final String lastMessage;
  const OperationSchedule({
    required this.id,
    required this.name,
    required this.serial,
    required this.workflow,
    required this.nextRun,
    this.repeat = OperationScheduleRepeat.once,
    this.weekdays = const [],
    this.enabled = true,
    this.lastRun,
    this.outcome = OperationScheduleOutcome.none,
    this.lastMessage = '',
  });

  OperationSchedule copyWith({
    bool? enabled,
    DateTime? nextRun,
    DateTime? lastRun,
    OperationScheduleOutcome? outcome,
    String? lastMessage,
  }) => OperationSchedule(
    id: id,
    name: name,
    serial: serial,
    workflow: workflow,
    nextRun: nextRun ?? this.nextRun,
    repeat: repeat,
    weekdays: weekdays,
    enabled: enabled ?? this.enabled,
    lastRun: lastRun ?? this.lastRun,
    outcome: outcome ?? this.outcome,
    lastMessage: lastMessage ?? this.lastMessage,
  );

  DateTime? occurrenceAfter(DateTime after) {
    if (repeat == OperationScheduleRepeat.once) return null;
    for (var day = 0; day <= 7; day++) {
      final candidate = DateTime(
        after.year,
        after.month,
        after.day + day,
        nextRun.hour,
        nextRun.minute,
      );
      if (candidate.isAfter(after) &&
          (repeat == OperationScheduleRepeat.daily ||
              weekdays.contains(candidate.weekday))) {
        return candidate;
      }
    }
    throw const FormatException('每周计划至少选择一天');
  }

  OperationSchedule consume(DateTime now) {
    final next = occurrenceAfter(now);
    return copyWith(enabled: next != null, nextRun: next, lastRun: now);
  }

  void validate() {
    if (id.isEmpty ||
        id.length > 100 ||
        name.trim().isEmpty ||
        name.length > 80 ||
        serial.trim().isEmpty ||
        serial.length > 256 ||
        serial.contains(RegExp(r'[\r\n]'))) {
      throw const FormatException('任务名称或目标设备无效');
    }
    if (weekdays.any((day) => day < 1 || day > 7) ||
        (repeat == OperationScheduleRepeat.weekly && weekdays.isEmpty))
      throw const FormatException('请选择有效的执行星期');
    workflow.validate();
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'serial': serial,
    'workflow': jsonDecode(workflow.encode()),
    'nextRun': nextRun.toIso8601String(),
    'repeat': repeat.name,
    'weekdays': weekdays,
    'enabled': enabled,
    'lastRun': lastRun?.toIso8601String(),
    'outcome': outcome.name,
    'lastMessage': lastMessage,
  };

  factory OperationSchedule.fromJson(Map<String, dynamic> value) {
    final schedule = OperationSchedule(
      id: value['id'] as String,
      name: value['name'] as String,
      serial: value['serial'] as String,
      workflow: OperationWorkflow.decode(jsonEncode(value['workflow'])),
      nextRun: DateTime.parse(value['nextRun'] as String).toLocal(),
      repeat: OperationScheduleRepeat.values.byName(value['repeat'] as String),
      weekdays: List<int>.unmodifiable((value['weekdays'] as List).cast<int>()),
      enabled: value['enabled'] as bool,
      lastRun: value['lastRun'] == null
          ? null
          : DateTime.parse(value['lastRun'] as String).toLocal(),
      outcome: OperationScheduleOutcome.values.byName(
        value['outcome'] as String? ?? 'none',
      ),
      lastMessage: value['lastMessage'] as String? ?? '',
    );
    schedule.validate();
    return schedule;
  }
}
