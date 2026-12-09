import '../operation_program.dart';
import '../operation_workflow.dart';
import '../operation_adb_command.dart';
import 'operation_workflow_batch.dart';

/// 独立脚本保留节点、循环和分支；通过参数指定 ADB 和目标设备。
class OperationWorkflowExport {
  static String batch(OperationWorkflow workflow) =>
      OperationWorkflowBatch.export(workflow);
  static String powerShell(OperationWorkflow workflow) {
    workflow.validate();
    final out = StringBuffer(r'''param(
  [Parameter(Mandatory=$true)][string]$Serial,
  [string]$Adb = 'adb'
)
$ErrorActionPreference = 'Stop'
function Invoke-Adb {
  & $Adb -s $Serial @args
  if ($LASTEXITCODE -ne 0) { throw "ADB failed: $LASTEXITCODE" }
}
function Test-ForegroundPackage([string]$Package) {
  $activity = @(Invoke-Adb shell dumpsys activity activities)
  $resumed = @($activity | Where-Object { $_ -match '\btopResumedActivity\b' })
  if ($resumed.Count -eq 0) {
    $resumed = @($activity | Where-Object { $_ -match '\bmResumedActivity\b' })
  }
  $packages = @($resumed | ForEach-Object {
    if ($_ -match '\s([A-Za-z_][A-Za-z0-9_.]*)/') { $Matches[1] }
  })
  if ($packages.Count -eq 0) { throw 'Cannot identify foreground application' }
  return $packages -contains $Package
}
function Open-WorkflowApp([string]$Package) {
  $androidUser = (Invoke-Adb shell am get-current-user | Out-String).Trim()
  if ($androidUser -notmatch '^\d+$') { throw 'Cannot identify Android user' }
  $entryPoint = $null
  foreach ($category in @('android.intent.category.LAUNCHER', 'android.intent.category.LEANBACK_LAUNCHER')) {
    $resolved = @(Invoke-Adb shell cmd package resolve-activity --brief --user $androidUser -a android.intent.action.MAIN -c $category $Package)
    $entryPoint = $resolved | ForEach-Object { $_.Trim() } | Where-Object {
      $_ -match '^[A-Za-z][A-Za-z0-9_.]*/[A-Za-z0-9_.$]+$' -and $_.StartsWith($Package + '/')
    } | Select-Object -Last 1
    if ($entryPoint) { break }
  }
  if (-not $entryPoint) { throw "No launch activity: $Package" }
  $launchResult = Invoke-Adb shell am start --user $androidUser -n $entryPoint | Out-String
  if ($launchResult -notmatch 'Starting:' -or $launchResult -match 'Error:|Exception') {
    throw "Cannot open application: $launchResult"
  }
}
function Stop-WorkflowApp([string]$Package) {
  $androidUser = (Invoke-Adb shell am get-current-user | Out-String).Trim()
  if ($androidUser -notmatch '^\d+$') { throw 'Cannot identify Android user' }
  Invoke-Adb shell am force-stop --user $androidUser $Package
}
Invoke-Adb get-state
# Verify display size and orientation before running coordinate operations.
''');
    var loopId = 0;
    void visit(List<OperationNode> nodes, int depth) {
      final indent = '  ' * depth;
      for (final node in nodes.where((n) => n.enabled)) {
        out.writeln('$indent# ${_comment(node.label)}');
        if (node.type == OperationNodeType.loop) {
          final variable = '\$mlinkLoop${loopId++}';
          out.writeln(
            '$indent'
            'for ($variable = 0; $variable -lt ${node.repeat}; $variable++) {',
          );
          visit(node.children, depth + 1);
          out.writeln('$indent}');
        } else if ({
          OperationNodeType.openApp,
          OperationNodeType.stopApp,
        }.contains(node.type)) {
          out.writeln(
            "$indent${node.type == OperationNodeType.openApp ? 'Open' : 'Stop'}-WorkflowApp '${node.packageName}'",
          );
          if (node.durationMs > 0)
            out.writeln(
              '${indent}Start-Sleep -Milliseconds ${node.durationMs}',
            );
        } else if (node.type == OperationNodeType.adbCommand) {
          final arguments = OperationAdbCommand.parse(
            node.adbCommand,
          ).arguments;
          out.writeln(
            '${indent}Invoke-Adb ${arguments.map(_powerShellArgument).join(' ')}',
          );
        } else if (node.type == OperationNodeType.condition) {
          out.writeln(
            "${indent}if (Test-ForegroundPackage '${node.packageName}') {",
          );
          visit(node.children, depth + 1);
          out.writeln('$indent} else {');
          visit(node.otherwise, depth + 1);
          out.writeln('$indent}');
        } else {
          final program = _program(workflow, node);
          out.writeln('$indent# Display: ${program.width}x${program.height}');
          for (final step in program.steps) {
            out.writeln(
              step.args.isEmpty
                  ? '${indent}Start-Sleep -Milliseconds ${step.waitMs}'
                  : '${indent}Invoke-Adb shell ${['input', ...step.args].map((s) => "'$s'").join(' ')}',
            );
          }
        }
      }
    }

    visit(workflow.nodes, 0);
    return out.toString();
  }

  static String shell(OperationWorkflow workflow) {
    workflow.validate();
    final out = StringBuffer(r'''#!/bin/sh
set -eu
serial=${1:?Usage: sh workflow.sh DEVICE_SERIAL}
adb_executable=${MLINK_ADB:-adb}
invoke_adb() {
  "$adb_executable" -s "$serial" "$@" || { echo 'ADB failed' >&2; exit 1; }
}
test_foreground() {
  activity=$(invoke_adb shell dumpsys activity activities) || exit 1
  resumed=$(printf '%s\n' "$activity" | awk '/topResumedActivity/')
  if [ -z "$resumed" ]; then
    resumed=$(printf '%s\n' "$activity" | awk '/mResumedActivity/')
  fi
  packages=$(printf '%s\n' "$resumed" | awk '{
    for (i=1; i<=NF; i++) if ($i ~ /^[A-Za-z_][A-Za-z0-9_.]*\//) {
      split($i, parts, "/"); print parts[1]
    }
  }')
  [ -n "$packages" ] || { echo 'Cannot identify foreground application' >&2; exit 1; }
  printf '%s\n' "$packages" | grep -F -x "$1" >/dev/null
}
open_workflow_app() {
  android_user=$(invoke_adb shell am get-current-user | tr -d '\r') || exit 1
  case "$android_user" in ''|*[!0-9]*) echo 'Cannot identify Android user' >&2; exit 1;; esac
  entry_point=
  for category in android.intent.category.LAUNCHER android.intent.category.LEANBACK_LAUNCHER; do
    resolved=$(invoke_adb shell cmd package resolve-activity --brief --user "$android_user" -a android.intent.action.MAIN -c "$category" "$1") || exit 1
    entry_point=$(printf '%s\n' "$resolved" | tr -d '\r' | awk -v prefix="$1/" '
      /^[A-Za-z][A-Za-z0-9_.]*\/[A-Za-z0-9_.$]+$/ && index($0, prefix) == 1 { component=$0 }
      END { print component }
    ')
    [ -z "$entry_point" ] || break
  done
  [ -n "$entry_point" ] || { echo 'Application has no launch activity' >&2; exit 1; }
  launch_result=$(invoke_adb shell am start --user "$android_user" -n "$entry_point") || exit 1
  case "$launch_result" in *Starting:*) ;; *) echo 'Cannot open application' >&2; exit 1;; esac
  case "$launch_result" in *Error:*|*Exception*) printf '%s\n' "$launch_result" >&2; exit 1;; esac
  return 0
}
stop_workflow_app() {
  android_user=$(invoke_adb shell am get-current-user | tr -d '\r') || exit 1
  case "$android_user" in ''|*[!0-9]*) echo 'Cannot identify Android user' >&2; exit 1;; esac
  invoke_adb shell am force-stop --user "$android_user" "$1"
}
invoke_adb get-state
# Verify display size and orientation before running coordinate operations.
''');
    var loopId = 0;
    void visit(List<OperationNode> nodes, int depth) {
      final indent = '  ' * depth;
      for (final node in nodes.where((n) => n.enabled)) {
        out.writeln('$indent# ${_comment(node.label)}');
        if (node.type == OperationNodeType.loop) {
          final variable = 'mlink_loop_${loopId++}';
          out.writeln('$indent$variable=0');
          out.writeln(
            '$indent'
            'while [ "\$$variable" -lt ${node.repeat} ]; do',
          );
          out.writeln('$indent  $variable=\$((\$$variable + 1))');
          visit(node.children, depth + 1);
          out.writeln('${indent}done');
        } else if ({
          OperationNodeType.openApp,
          OperationNodeType.stopApp,
        }.contains(node.type)) {
          out.writeln(
            "$indent${node.type == OperationNodeType.openApp ? 'open' : 'stop'}_workflow_app '${node.packageName}'",
          );
          if (node.durationMs > 0)
            out.writeln(
              '${indent}sleep ${(node.durationMs / 1000).toStringAsFixed(3)}',
            );
        } else if (node.type == OperationNodeType.adbCommand) {
          final arguments = OperationAdbCommand.parse(
            node.adbCommand,
          ).arguments;
          out.writeln(
            '${indent}invoke_adb ${arguments.map(_shellArgument).join(' ')}',
          );
        } else if (node.type == OperationNodeType.condition) {
          out.writeln(
            "${indent}if test_foreground '${node.packageName}'; then",
          );
          out.writeln('$indent  :');
          visit(node.children, depth + 1);
          out.writeln('${indent}else');
          out.writeln('$indent  :');
          visit(node.otherwise, depth + 1);
          out.writeln('${indent}fi');
        } else {
          final program = _program(workflow, node);
          out.writeln('$indent# Display: ${program.width}x${program.height}');
          for (final step in program.steps) {
            out.writeln(
              step.args.isEmpty
                  ? '${indent}sleep ${(step.waitMs / 1000).toStringAsFixed(3)}'
                  : '${indent}invoke_adb shell ${['input', ...step.args].map((s) => "'$s'").join(' ')}',
            );
          }
        }
      }
    }

    visit(workflow.nodes, 0);
    return out.toString();
  }

  static String _comment(String value) =>
      value.replaceAll(RegExp(r'[\r\n]'), ' ');
  static String _powerShellArgument(String value) =>
      "'${value.replaceAll("'", "''")}'";
  static String _shellArgument(String value) =>
      "'${value.replaceAll("'", "'\"'\"'")}'";
  static OperationProgram _program(
    OperationWorkflow workflow,
    OperationNode node,
  ) => OperationProgram.parse(
    node.type == OperationNodeType.recording
        ? node.recordingSource
        : 'screen ${workflow.width} ${workflow.height}\n${node.primitiveSource()}',
  );
}
