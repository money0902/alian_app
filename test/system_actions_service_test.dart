import 'package:flutter_test/flutter_test.dart';

import 'package:alian_app_2_0/services/anniversary_service.dart';
import 'package:alian_app_2_0/services/system_actions_service.dart';

void main() {
  final actions = SystemActionsService.instance;

  group('时间 / 日程识别', () {
    test('「明天七点半叫我」识别成闹钟', () {
      final action = actions.parse('明天七点半叫我起床');
      expect(action, isNotNull);
      expect(action!.kind, TimeActionKind.alarm);
      expect(action.at!.hour, 7);
      expect(action.at!.minute, 30);
    });

    test('「八点叫我」已经过了就顺延到明天', () {
      final action = actions.parse('八点叫我');
      expect(action, isNotNull);
      expect(action!.kind, TimeActionKind.alarm);
      expect(action.at!.isAfter(DateTime.now()), isTrue);
    });

    test('「下午三点开会」识别成日程，并按 24 小时制', () {
      final action = actions.parse('下午三点开会，别忘了');
      expect(action, isNotNull);
      expect(action!.kind, TimeActionKind.event);
      expect(action.at!.hour, 15);
    });

    test('「晚上十二点半」算 0 点而不是中午 12 点', () {
      final action = actions.parse('晚上十二点半叫我');
      expect(action, isNotNull);
      expect(action!.kind, TimeActionKind.alarm);
      expect(action.at!.hour, 0);
      expect(action.at!.minute, 30);
    });

    test('「凌晨十二点」也是 0 点', () {
      final action = actions.parse('凌晨十二点叫我');
      expect(action, isNotNull);
      expect(action!.at!.hour, 0);
    });

    test('「中午十二点」仍然是 12 点', () {
      final action = actions.parse('中午十二点提醒我吃饭');
      expect(action, isNotNull);
      expect(action!.at!.hour, 12);
    });

    test('「20 分钟后提醒我关火」识别成倒计时', () {
      final action = actions.parse('20分钟后提醒我关火');
      expect(action, isNotNull);
      expect(action!.kind, TimeActionKind.timer);
      expect(action.minutes, 20);
    });

    test('「半个小时后」是 30 分钟倒计时', () {
      final action = actions.parse('半个小时后提醒我');
      expect(action, isNotNull);
      expect(action!.kind, TimeActionKind.timer);
      expect(action.minutes, 30);
    });

    test('「一个小时以后」是 60 分钟倒计时', () {
      final action = actions.parse('一个小时以后叫我');
      expect(action, isNotNull);
      expect(action!.minutes, 60);
    });

    test('只是普通聊天不会乱出卡片', () {
      expect(actions.parse('今天好累啊'), isNull);
      expect(actions.parse('你在干嘛'), isNull);
      expect(actions.parse(''), isNull);
    });
  });

  group('纪念日天数', () {
    test('当天算第 1 天', () {
      final service = AnniversaryService.instance;
      final start = DateTime(2026, 1, 1);
      expect(service.daysBetweenForTest(start, DateTime(2026, 1, 1)), 1);
      expect(service.daysBetweenForTest(start, DateTime(2026, 1, 2)), 2);
      expect(service.daysBetweenForTest(start, DateTime(2026, 1, 31)), 31);
    });

    test('起始日期晚于今天也不会出现负数', () {
      final service = AnniversaryService.instance;
      expect(
        service.daysBetweenForTest(DateTime(2026, 5, 1), DateTime(2026, 1, 1)),
        1,
      );
    });
  });
}
