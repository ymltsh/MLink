/// 与设备控制页一致的 Android 按键，并补充确定的休眠、唤醒操作。
const operationKeyPresets = <String, Map<String, int>>{
  '导航按键': {'返回': 4, '主页': 3, '最近任务': 187, '菜单': 82},
  '屏幕与电源': {'电源键': 26, '锁屏 / 休眠': 223, '唤醒屏幕': 224},
  '音量控制': {'增加音量': 24, '降低音量': 25, '静音切换': 164},
};

String operationKeyLabel(int code) {
  for (final group in operationKeyPresets.values) {
    for (final entry in group.entries) {
      if (entry.value == code) return entry.key;
    }
  }
  return '键码 $code';
}

bool isOperationAppPackage(String value) =>
    RegExp(r'^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)*$').hasMatch(value);
