import 'package:flutter_test/flutter_test.dart';

import 'package:alian_app_2_0/config/constants.dart';

void main() {
  group('accountIntIdFromUid', () {
    test('空 uid 返回 0', () {
      expect(accountIntIdFromUid(''), 0);
    });

    test('同一个 uid 每次结果都一样', () {
      const uid = '7af20ea6-5b90-4486-bb73-52fa0ede4562';
      final first = accountIntIdFromUid(uid);
      for (var i = 0; i < 5; i++) {
        expect(accountIntIdFromUid(uid), first);
      }
    });

    test('结果落在 1000..2000001000 之间', () {
      const uid = '7af20ea6-5b90-4486-bb73-52fa0ede4562';
      final value = accountIntIdFromUid(uid);
      expect(value, greaterThanOrEqualTo(1000));
      expect(value, lessThanOrEqualTo(1000 + 2000000000 - 1));
    });

    test('不会和旧数据里的 0 / 角色 id(1~7) 撞车', () {
      final uids = [for (var i = 0; i < 200; i++) 'user-$i-7af20ea6-5b90-4486'];
      for (final uid in uids) {
        final value = accountIntIdFromUid(uid);
        expect(value, isNot(0));
        expect(value > 7, isTrue);
      }
    });

    test('不同 uid 的映射值不重复（抽样 500 个）', () {
      final values = <int>{};
      for (var i = 0; i < 500; i++) {
        values.add(accountIntIdFromUid('uid-$i'));
      }
      // 哈希碰撞概率极低，这里只要求没有大面积碰撞
      expect(values.length, greaterThan(495));
    });
  });

  group('isCurrentIntUserId', () {
    test('null 和非法值返回 false', () {
      expect(isCurrentIntUserId(null), isFalse);
      expect(isCurrentIntUserId('abc'), isFalse);
    });

    test('与当前账号映射值相等时返回 true', () {
      if (globalUserId.isEmpty) {
        // 测试环境没有登录态，只能验证 0 的映射
        expect(isCurrentIntUserId(0), isTrue);
        return;
      }
      expect(isCurrentIntUserId(currentIntUserId), isTrue);
    });
  });
}
