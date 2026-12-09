import 'dart:convert';

import '../operation_program.dart';
import '../operation_workflow.dart';
import '../operation_adb_command.dart';

/// BAT 用子程序表示序列，避免嵌套块中的变量提前展开改变流程语义。
class OperationWorkflowBatch {
  static String export(OperationWorkflow workflow) {
    workflow.validate();
    final routines = <String>[];
    var nextId = 0;
    String sequence(List<OperationNode> nodes, int depth) {
      final label = 'workflow_${nextId++}';
      final body = StringBuffer(':$label\n');
      void check() => body.writeln('if errorlevel 1 exit /b 1');
      void wait(int ms) {
        if (ms <= 0) return;
        // 使用设备端等待，BAT 不依赖 PowerShell 或额外的 Windows 运行时。
        body.writeln(
          '"!MLINK_ADB!" -s "!MLINK_SERIAL!" shell sleep ${(ms / 1000).toStringAsFixed(3)}',
        );
        check();
      }

      for (final node in nodes.where((node) => node.enabled)) {
        // 不把可编辑的节点名称嵌入 BAT，避免名称中的元字符成为命令。
        body.writeln('rem ${node.type.label}');
        switch (node.type) {
          case OperationNodeType.loop:
            final child = sequence(node.children, depth + 1);
            final counter = String.fromCharCode('A'.codeUnitAt(0) + depth);
            body.writeln('for /l %%$counter in (1,1,${node.repeat}) do (');
            body.writeln('  call :$child');
            body.writeln('  if errorlevel 1 exit /b 1');
            body.writeln(')');
          case OperationNodeType.condition:
            final yes = sequence(node.children, depth + 1);
            final no = sequence(node.otherwise, depth + 1);
            body.writeln('call :foreground "${node.packageName}"');
            body.writeln('if errorlevel 2 exit /b 1');
            body.writeln('if errorlevel 1 (');
            body.writeln('  call :$no');
            body.writeln(') else (');
            body.writeln('  call :$yes');
            body.writeln(')');
            check();
          case OperationNodeType.openApp:
          case OperationNodeType.stopApp:
            body.writeln(
              'call :${node.type == OperationNodeType.openApp ? 'open_app' : 'stop_app'} "${node.packageName}"',
            );
            check();
            wait(node.durationMs);
          case OperationNodeType.adbCommand:
            var arguments = OperationAdbCommand.parse(
              node.adbCommand,
            ).arguments;
            if (arguments.first == 'shell' || arguments.first == 'exec-out') {
              // 设备脚本编码为安全的 ASCII，管道只在目标 Android 上执行。
              final encoded = base64Encode(utf8.encode('${arguments[1]}\n'));
              arguments = [arguments.first, 'echo $encoded | base64 -d | sh'];
            }
            final line =
                '"%MLINK_ADB%" -s "%MLINK_SERIAL%" ${arguments.map(_argument).join(' ')}';
            if (line.length > 7000) {
              throw const FormatException(
                '自定义 ADB 命令超过 BAT 单行长度限制，请缩短命令或导出 Shell 脚本',
              );
            }
            // 不经 CALL 二次展开；关闭延迟展开以保留参数中的 !。
            body.writeln('setlocal DisableDelayedExpansion');
            body.writeln(line);
            body.writeln('if errorlevel 1 (endlocal & exit /b 1)');
            body.writeln('endlocal');
          default:
            final program = OperationProgram.parse(
              node.type == OperationNodeType.recording
                  ? node.recordingSource
                  : 'screen ${workflow.width} ${workflow.height}\n${node.primitiveSource()}',
            );
            body.writeln('rem Display: ${program.width}x${program.height}');
            for (final step in program.steps) {
              if (step.args.isEmpty) {
                wait(step.waitMs);
              } else {
                // 不经 CALL 二次展开；%% 在 BAT 中变成 ADB 文本所需的字面量 %s。
                final args = [
                  'input',
                  ...step.args,
                ].map((arg) => '"${arg.replaceAll('%', '%%')}"').join(' ');
                body.writeln('"!MLINK_ADB!" -s "!MLINK_SERIAL!" shell $args');
                check();
              }
            }
        }
      }
      body.writeln('exit /b 0');
      routines.add(body.toString());
      return label;
    }

    final entry = sequence(workflow.nodes, 0);
    final out = StringBuffer(r'''@echo off
setlocal EnableExtensions DisableDelayedExpansion
chcp 65001 >nul
set "MLINK_SERIAL=%~1"
set "MLINK_ADB=%~2"
if not defined MLINK_SERIAL (
  echo 用法：workflow.bat "设备序列号" ["ADB 可执行文件路径"]
  exit /b 2
)
if not defined MLINK_ADB set "MLINK_ADB=adb"
setlocal EnableDelayedExpansion
set "MLINK_WORK=%TEMP%\mlink-workflow-%RANDOM%-%RANDOM%"
mkdir "!MLINK_WORK!" >nul 2>&1
if errorlevel 1 (
  echo 无法创建工作流临时目录。
  exit /b 1
)
echo 请先确认设备屏幕尺寸和方向与节点配置一致。
call :adb get-state
if errorlevel 1 goto failed
''');
    out.writeln('call :$entry');
    out.write(r'''if errorlevel 1 goto failed
call :cleanup
echo 工作流运行完成。
exit /b 0

:failed
echo 工作流已停止，请检查以上错误、设备连接和调试权限。
call :cleanup
exit /b 1

''');
    for (final routine in routines) {
      out.writeln(routine);
    }
    out.write(r''':adb
"!MLINK_ADB!" -s "!MLINK_SERIAL!" %*
exit /b !errorlevel!

:android_user
call :adb shell am get-current-user >"!MLINK_WORK!\user.txt"
if errorlevel 1 exit /b 1
set "MLINK_USER="
for /f "usebackq delims=0123456789" %%U in ("!MLINK_WORK!\user.txt") do exit /b 1
set /p "MLINK_USER=" <"!MLINK_WORK!\user.txt"
if not defined MLINK_USER exit /b 1
exit /b 0

:resolve_app
call :adb shell cmd package resolve-activity --brief --user !MLINK_USER! -a android.intent.action.MAIN -c %2 %1 >"!MLINK_WORK!\resolved.txt"
if errorlevel 1 exit /b 1
set "MLINK_PATTERN=%~1"
set "MLINK_PATTERN=!MLINK_PATTERN:.=[.]!"
findstr /r /x /c:"!MLINK_PATTERN!/[A-Za-z0-9_.$][A-Za-z0-9_.$]*" "!MLINK_WORK!\resolved.txt" >"!MLINK_WORK!\component.txt"
if errorlevel 1 exit /b 1
set "MLINK_COMPONENT="
set /p "MLINK_COMPONENT=" <"!MLINK_WORK!\component.txt"
if not defined MLINK_COMPONENT exit /b 1
exit /b 0

:open_app
call :android_user
if errorlevel 1 exit /b 1
call :resolve_app %1 android.intent.category.LAUNCHER
if errorlevel 1 call :resolve_app %1 android.intent.category.LEANBACK_LAUNCHER
if errorlevel 1 (
  echo 此应用没有可打开的入口：%1
  exit /b 1
)
"!MLINK_ADB!" -s "!MLINK_SERIAL!" shell am start --user !MLINK_USER! -n "!MLINK_COMPONENT!" >"!MLINK_WORK!\result.txt" 2>&1
if errorlevel 1 (
  type "!MLINK_WORK!\result.txt"
  exit /b 1
)
findstr /c:"Starting:" "!MLINK_WORK!\result.txt" >nul
if errorlevel 1 (
  type "!MLINK_WORK!\result.txt"
  exit /b 1
)
findstr /c:"Error:" /c:"Exception" "!MLINK_WORK!\result.txt" >nul
if not errorlevel 1 (
  type "!MLINK_WORK!\result.txt"
  exit /b 1
)
exit /b 0

:stop_app
call :android_user
if errorlevel 1 exit /b 1
call :adb shell am force-stop --user !MLINK_USER! %1
exit /b !errorlevel!

:foreground
call :adb shell dumpsys activity activities >"!MLINK_WORK!\activity.txt"
if errorlevel 1 exit /b 2
findstr /c:"topResumedActivity" "!MLINK_WORK!\activity.txt" >"!MLINK_WORK!\resumed.txt"
if errorlevel 1 findstr /c:"mResumedActivity" "!MLINK_WORK!\activity.txt" >"!MLINK_WORK!\resumed.txt"
if errorlevel 1 exit /b 2
findstr /r /c:" [A-Za-z_][A-Za-z0-9_.]*/" "!MLINK_WORK!\resumed.txt" >nul
if errorlevel 1 (
  echo 无法识别前台应用。
  exit /b 2
)
set "MLINK_PATTERN=%~1"
set "MLINK_PATTERN=!MLINK_PATTERN:.=[.]!"
findstr /r /c:" !MLINK_PATTERN!/" "!MLINK_WORK!\resumed.txt" >nul
exit /b !errorlevel!

:cleanup
del /q "!MLINK_WORK!\user.txt" "!MLINK_WORK!\resolved.txt" "!MLINK_WORK!\component.txt" "!MLINK_WORK!\result.txt" "!MLINK_WORK!\activity.txt" "!MLINK_WORK!\resumed.txt" >nul 2>&1
rmdir "!MLINK_WORK!" >nul 2>&1
exit /b 0
''');
    return out.toString().replaceAll('\r\n', '\n').replaceAll('\n', '\r\n');
  }

  static String _argument(String value) {
    if (value.contains(RegExp('["\r\n\u0000]'))) {
      throw const FormatException(
        '此 ADB 参数包含 BAT 不支持的嵌入引号或换行，请改用 shell 命令或导出 Shell 脚本',
      );
    }
    // Windows 参数末尾的反斜杠需要加倍，避免吞掉结束引号。
    final escaped = value.replaceAllMapped(
      RegExp(r'(\\+)$'),
      (match) => '${match[0]}${match[0]}',
    );
    return '"${escaped.replaceAll('%', '%%')}"';
  }
}
