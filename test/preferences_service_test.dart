import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:alian_app_2_0/services/preferences_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    PreferencesService.instance.clearCache();
  });

  test('没存过任何偏好时，角色级和账号级开关都默认开启', () async {
    SharedPreferences.setMockInitialValues({});
    await PreferencesService.instance.warmUp();
    final prefs = PreferencesService.instance;

    expect(prefs.boolFor(1, PrefKeys.autoMessage), isTrue);
    expect(prefs.boolFor(7, PrefKeys.notifyChar), isTrue);
    expect(prefs.autoMessageEnabled(3), isTrue);
    expect(prefs.isMuted(5), isFalse);
    expect(prefs.globalBool(PrefKeys.notifyPrivate), isTrue);
    expect(prefs.globalBool(PrefKeys.groupAmbient), isTrue);
    expect(prefs.levelFor(1), PreferencesService.levelNormal);
    expect(prefs.intervalFactor(1), 1.0);
  });

  test('读回已保存的 JSON：关掉的角色开关生效，没写过的键仍默认开启', () async {
    SharedPreferences.setMockInitialValues({
      'char_prefs_2': '{"auto_message":false,"auto_message_level":"high"}',
      'char_prefs_3': '{"random_transfer":false}',
      'char_prefs_6': '{"notify_char":false}',
      'global_prefs': '{"notify_group":false}',
    });
    await PreferencesService.instance.warmUp();
    final prefs = PreferencesService.instance;

    expect(prefs.boolFor(2, PrefKeys.autoMessage), isFalse);
    expect(prefs.boolFor(2, PrefKeys.randomTransfer), isTrue);
    expect(prefs.levelFor(2), PreferencesService.levelHigh);
    expect(prefs.intervalFactor(2), 0.4);
    // 高频 = 间隔更短，低频 = 3 倍
    expect(prefs.boolFor(3, PrefKeys.randomTransfer), isFalse);
    expect(prefs.boolFor(3, PrefKeys.autoMessage), isTrue);
    // 免打扰存的是正向 notify_char 的反相
    expect(prefs.isMuted(6), isTrue);
    expect(prefs.isMuted(3), isFalse);
    expect(prefs.globalBool(PrefKeys.notifyGroup), isFalse);
    expect(prefs.globalBool(PrefKeys.notifyPrivate), isTrue);
  });

  test('低频倍率是 3 倍，未知等级退回标准', () async {
    SharedPreferences.setMockInitialValues({
      'char_prefs_4': '{"auto_message_level":"low"}',
      'char_prefs_5': '{"auto_message_level":"whatever"}',
    });
    await PreferencesService.instance.warmUp();
    final prefs = PreferencesService.instance;

    expect(prefs.intervalFactor(4), 3.0);
    expect(prefs.levelFor(5), PreferencesService.levelNormal);
    expect(prefs.intervalFactor(5), 1.0);
  });

  test('JSON 损坏时退化为全开，不抛异常', () async {
    SharedPreferences.setMockInitialValues({
      'char_prefs_1': '{not json',
      'global_prefs': '[]',
    });
    await PreferencesService.instance.warmUp();
    final prefs = PreferencesService.instance;

    expect(prefs.boolFor(1, PrefKeys.autoMessage), isTrue);
    expect(prefs.globalBool(PrefKeys.notifyShowContent), isTrue);
  });

  test('charIdOf 用的是 dbCharId：莉莉是 1 而不是 charId 0', () {
    final prefs = PreferencesService.instance;
    expect(prefs.charIdOf('莉莉'), 1);
    expect(prefs.charIdOf('言伶'), 2);
    expect(prefs.charIdOf('司木楠'), 7);
    expect(prefs.charIdOf('不存在的角色'), isNull);
    // 找不到角色时按「开启」处理，避免误伤自定义角色
    expect(prefs.boolForName('不存在的角色', PrefKeys.autoMessage), isTrue);
  });
}
