import 'package:flutter/material.dart';

enum PageCategory {
  deviceConnection,
  screenMirroring,
  operationAutomation,
  appManagement,
  deviceOperations, // 设备操作
  superScreenshot, // 超级截屏
  fileManager, // 文件管理
  flashing,
  settings,
}

extension PageCategoryExtension on PageCategory {
  String get label {
    switch (this) {
      case PageCategory.deviceConnection:
        return '设备';
      case PageCategory.screenMirroring:
        return '投屏';
      case PageCategory.operationAutomation:
        return '操作自动化';
      case PageCategory.appManagement:
        return '应用';
      case PageCategory.deviceOperations:
        return '设备控制';
      case PageCategory.superScreenshot:
        return '截图';
      case PageCategory.fileManager:
        return '文件';
      case PageCategory.flashing:
        return '刷机';
      case PageCategory.settings:
        return '设置';
    }
  }

  String get description => switch (this) {
    PageCategory.deviceConnection => '连接、授权和切换你的 Android 设备',
    PageCategory.screenMirroring => '在电脑上操控手机，使用独立窗口投屏',
    PageCategory.operationAutomation => '编排操作节点、循环和条件分支，将录制片段插入工作流',
    PageCategory.appManagement => '安装 APK、查找应用与管理运行状态',
    PageCategory.deviceOperations => '导航按键、音量与常用设备控制',
    PageCategory.superScreenshot => '捕获设备画面，查看截图与历史记录',
    PageCategory.fileManager => '浏览设备存储，上传和下载文件',
    PageCategory.flashing => 'Fastboot、Recovery Sideload 与设备命令行',
    PageCategory.settings => '管理外观、默认行为与运行环境',
  };

  IconData get icon {
    switch (this) {
      case PageCategory.deviceConnection:
        return Icons.usb;
      case PageCategory.screenMirroring:
        return Icons.screen_share;
      case PageCategory.operationAutomation:
        return Icons.account_tree_outlined;
      case PageCategory.appManagement:
        return Icons.apps;
      case PageCategory.deviceOperations:
        return Icons.phone_android;
      case PageCategory.superScreenshot:
        return Icons.screenshot_monitor;
      case PageCategory.fileManager:
        return Icons.folder;
      case PageCategory.flashing:
        return Icons.system_update_alt;
      case PageCategory.settings:
        return Icons.settings;
    }
  }
}
