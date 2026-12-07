import 'package:flutter/foundation.dart';
import 'mirror_config.dart';

enum MirrorSource { screen, audio, camera }

/// 本次会话的临时偏好由工作台持有，切换页面时保留，不改写持久化默认值。
class MirrorDraft extends ChangeNotifier {
  MirrorSource source = MirrorSource.screen;
  bool? audio;
  bool? screenOff;
  bool? recording;

  void setSource(MirrorSource value) {
    source = value;
    notifyListeners();
  }

  void setAudio(bool value) {
    audio = value;
    notifyListeners();
  }

  void setScreenOff(bool value) {
    screenOff = value;
    notifyListeners();
  }

  void setRecording(bool value) {
    recording = value;
    notifyListeners();
  }

  void reset() {
    source = MirrorSource.screen;
    audio = null;
    screenOff = null;
    recording = null;
    notifyListeners();
  }

  MirrorConfig resolve(MirrorConfig defaults) => MirrorConfig(
    bitrate: defaults.bitrate,
    maxSize: defaults.maxSize,
    dpi: defaults.dpi,
    turnScreenOff: screenOff ?? defaults.turnScreenOff,
    disableAudio: audio == null ? defaults.disableAudio : !audio!,
    record: recording ?? defaults.record,
    h265: defaults.h265,
    physicalKeyboard: defaults.physicalKeyboard,
  );
}
