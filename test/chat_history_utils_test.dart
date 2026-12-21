import 'package:flutter_test/flutter_test.dart';

import 'package:alian_app_2_0/services/chat_history_utils.dart';

Map<String, dynamic> row(
  int id,
  String time, {
  String sender = 'user',
  String message = '',
}) {
  return {'id': id, 'create_time': time, 'sender': sender, 'message': message};
}

void main() {
  group('mergeChatRows 去重与排序', () {
    test('相同 id 只保留一条', () {
      final merged = mergeChatRows([
        row(1, '2026-01-01T10:00:00'),
        row(1, '2026-01-01T10:00:00'),
        row(2, '2026-01-01T10:01:00'),
      ]);

      expect(merged.length, 2);
      expect(merged.map((e) => e['id']), [1, 2]);
    });

    test('跨页合并后按时间升序', () {
      final page1 = [row(1, '2026-01-01T10:00:00')];
      final page2 = [row(2, '2026-01-01T10:05:00')];

      final merged = mergeChatRows([...page2, ...page1]);

      expect(merged.map((e) => e['id']), [1, 2]);
    });

    test('keepLatest 只保留最新的 N 条', () {
      final rows = [
        for (var i = 1; i <= 5; i++) row(i, '2026-01-01T10:0${i - 1}:00'),
      ];

      final merged = mergeChatRows(rows, keepLatest: 3);

      expect(merged.map((e) => e['id']), [3, 4, 5]);
    });

    test('缺少 create_time 的行排在最前且不抛异常', () {
      final merged = mergeChatRows([
        row(2, '2026-01-01T10:05:00'),
        {'id': 1, 'sender': 'user', 'message': 'no time'},
      ]);

      expect(merged.first['id'], 1);
      expect(merged.last['id'], 2);
    });

    test('没有 id 时用内容兜底去重', () {
      final merged = mergeChatRows([
        {
          'create_time': '2026-01-01T10:00:00',
          'sender': 'user',
          'message': 'a',
        },
        {
          'create_time': '2026-01-01T10:00:00',
          'sender': 'user',
          'message': 'a',
        },
        {
          'create_time': '2026-01-01T10:01:00',
          'sender': 'user',
          'message': 'b',
        },
      ]);

      expect(merged.length, 2);
    });

    test('空输入返回空列表', () {
      expect(mergeChatRows(const []), isEmpty);
    });
  });

  group('oldestChatRowTime 分页游标', () {
    test('返回最早的一条时间', () {
      final rows = [
        row(1, '2026-01-01T10:00:00'),
        row(2, '2026-01-01T10:05:00'),
      ];

      expect(oldestChatRowTime(rows), '2026-01-01T10:00:00');
    });

    test('空列表返回 null', () {
      expect(oldestChatRowTime(const []), isNull);
    });

    test('时间字段为空时跳到下一条', () {
      final rows = [
        {'id': 1, 'create_time': null},
        row(2, '2026-01-01T10:05:00'),
      ];

      expect(oldestChatRowTime(rows), '2026-01-01T10:05:00');
    });
  });

  test('chatPageSize 是正数且能被分页逻辑使用', () {
    expect(chatPageSize, greaterThan(0));
    expect(chatLoadOlderThreshold, greaterThan(0));
  });
}
