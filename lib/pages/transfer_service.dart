import 'dart:async';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:alian_app_2_0/global.dart';
import 'package:alian_app_2_0/services/preferences_service.dart';

class TransferService {
  static final TransferService instance = TransferService._();
  TransferService._();

  /// 本机正在领取的转账 id：挡住同一张卡片/重复卡片在请求返回前的连点。
  static final Set<int> _claiming = <int>{};

  /// 本机已经成功领过的转账 id：即使数据库状态被别的路径改回 pending，
  /// 也不会在同一台设备上再入账一次。
  static final Set<int> _claimedInSession = <int>{};

  static const String _claimedKeyPrefix = 'claimed_transfer_';

  Timer? _randomTransferTimer;
  final Random _random = Random();

  void startRandomTransferTimer() {
    _randomTransferTimer?.cancel();
    _randomTransferTimer = Timer.periodic(const Duration(minutes: 10), (_) {
      _checkRandomTransfers();
    });
    debugPrint('💰 转账定时器已启动（10分钟检查一次）');
  }

  void stopRandomTransferTimer() {
    _randomTransferTimer?.cancel();
    _randomTransferTimer = null;
  }

  Future<void> _checkRandomTransfers() async {
    if (currentUserId.isEmpty) return;
    for (final name in getAllCharacterNames()) {
      try {
        if (await _shouldCharacterSend(name)) {
          await _characterSendTransfer(name);
        }
      } catch (e) {
        debugPrint('转账检查失败($name): $e');
      }
    }
  }

  Future<bool> _shouldCharacterSend(String charName) async {
    // 偏好设置：关掉「随机转账」的角色不参与
    final charId = characterConfigs[charName]?.dbCharId;
    if (charId != null &&
        !PreferencesService.instance.boolFor(charId, PrefKeys.randomTransfer)) {
      return false;
    }
    try {
      final today = DateTime.now().toIso8601String().split('T')[0];
      final existing = await Supabase.instance.client
          .from(loveTransfers)
          .select('id')
          .eq('user_id', currentUserId)
          .eq('sender_name', charName)
          .eq('sender_type', 'ai')
          .gte('created_at', '${today}T00:00:00')
          .lte('created_at', '${today}T23:59:59')
          .maybeSingle();
      if (existing != null) return false;
    } catch (_) {}
    return _random.nextInt(100) < 5;
  }

  Future<void> _characterSendTransfer(String charName) async {
    final amount = _random.nextInt(20) + 1;
    final messages = [
      '给你发个红包~',
      '拿去花~',
      '今天心情好，给你转点',
      '偷偷给你发的',
      '收好哦~',
      '给你的小奖励',
      '拿去买好吃的',
    ];
    final msg = messages[_random.nextInt(messages.length)];
    await sendTransfer(
      senderType: 'ai',
      senderName: charName,
      amount: amount,
      message: msg,
    );
    debugPrint('💰 $charName 随机转账: $amount Love');
  }

  /// 发送转账
  Future<Map<String, dynamic>?> sendTransfer({
    required String senderType,
    required String senderName,
    required int amount,
    String message = '',
  }) async {
    if (currentUserId.isEmpty) return null;
    if (amount <= 0 || amount > 20) return null;

    // 1. 扣款（原子条件更新，失败直接返回，不再覆盖别人刚写入的余额）
    final charged = senderType == 'user';
    if (charged) {
      final newBalance = await spendLove(amount);
      if (newBalance == null) return null;
    }

    // 2. 写入 love_transfers（这次失败要回滚，否则卡片没有可领取的记录）
    int transferId = 0;
    bool dbOk = false;
    try {
      final transfer = await Supabase.instance.client
          .from(loveTransfers)
          .insert({
            'user_id': currentUserId,
            'sender_type': senderType,
            'sender_name': senderName,
            'amount': amount,
            'message': message,
            'status': 'pending',
            'created_at': DateTime.now().toIso8601String(),
          })
          .select()
          .single();
      transferId = (transfer['id'] as num).toInt();
      dbOk = true;
    } catch (e) {
      debugPrint('⚠️ love_transfers写入失败: $e');
      if (charged) await creditLove(amount);
      return null;
    }

    // 3. 写入聊天记录（带金额和留言，卡片不依赖DB也能显示）
    final chatTable = getChatTableByName(senderName);
    final chatMsg = '[转账:$transferId|$amount|$message]';

    try {
      await Supabase.instance.client.from(chatTable).insert({
        'sender': senderType,
        'message': chatMsg,
        'create_time': DateTime.now().toIso8601String(),
        'user_id': currentUserId,
      });
    } catch (e) {
      debugPrint('转账消息写入失败，回滚本笔转账: $e');
      if (dbOk) {
        try {
          await Supabase.instance.client
              .from(loveTransfers)
              .delete()
              .eq('id', transferId)
              .eq('user_id', currentUserId);
        } catch (_) {}
      }
      if (charged) await creditLove(amount);
      return null;
    }
    // 转账消息写入聊天表 → 聊天列表实时刷新
    notifyDataChanged('chat');

    // 3.5 记账：失败只影响流水，不阻塞已经成功的转账
    if (charged) {
      try {
        await Supabase.instance.client.from(lovetransactions).insert({
          'user_id': currentUserId,
          'transaction_type': 'expense',
          'amount': -amount,
          'description': '转账给$senderName',
          'created_at': DateTime.now().toIso8601String(),
        });
      } catch (e) {
        debugPrint('转账明细写入失败(不阻塞): $e');
      }
    }

    // 4. 用户转账 → 安排角色回复（全局定时器，不依赖页面）
    if (senderType == 'user') {
      await scheduleTransferReply(
        charName: senderName,
        transferId: transferId,
        amount: amount,
        dbOk: dbOk,
      );
    }

    return {'id': transferId, 'amount': amount, 'message': message};
  }

  /// 本机是否已经成功领过这笔转账（内存 + 持久化台账）。
  /// 用于卡片加载时直接显示「已领取」，避免已领过的卡先闪一下「待领取」。
  Future<bool> isAlreadyClaimed(int transferId) async {
    if (_claimedInSession.contains(transferId)) return true;
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool('$_claimedKeyPrefix$transferId') == true;
    } catch (_) {
      return false;
    }
  }

  /// 数据库里表示「已领取」的状态值，按顺序尝试。
  ///
  /// 线上这张表最早建的时候只允许 `pending` / `received`，
  /// 后来代码改成了 `accepted`，但约束没跟着改，结果领取的 UPDATE
  /// 每条都报 23514（check constraint），界面就永远停在「待领取」。
  /// 这里先写 `received`（线上可用），不行再退回 `accepted`（SQL 脚本里的写法），
  /// 两个都失败才算真失败。
  static const List<String> _claimedStatuses = ['received', 'accepted'];

  /// 领取结果：成功 / 已经领过 / 记录不是待领取 / 网络或数据库失败。
  Future<TransferClaimResult> receiveTransfer(int transferId) async {
    if (transferId <= 0) return TransferClaimResult.invalid;
    if (_claiming.contains(transferId)) return TransferClaimResult.busy;
    _claiming.add(transferId);
    try {
      return await _receiveTransferLocked(transferId);
    } finally {
      _claiming.remove(transferId);
    }
  }

  /// 领取角色转账。
  ///
  /// 金额和归属都以数据库记录为准。
  /// 只有 `status` 从 pending 成功改成已领取的那一次才加余额，
  /// 同一张卡片重复点击 / 旧消息重放都不会重复入账。
  ///
  /// 防重复一共三层：
  /// 1. 本机 in-flight 集合：请求没返回前再点直接拒绝；
  /// 2. 数据库条件更新：`status = pending` 且 `received_at` 为空才会命中；
  /// 3. 本机已领取台账：成功一次就落 `claimed_transfer_<id>`。
  Future<TransferClaimResult> _receiveTransferLocked(int transferId) async {
    final uid = currentUserId;
    if (uid.isEmpty) return TransferClaimResult.notLoggedIn;

    final prefs = await SharedPreferences.getInstance();
    final ledgerKey = '$_claimedKeyPrefix$transferId';
    if (_claimedInSession.contains(transferId) ||
        prefs.getBool(ledgerKey) == true) {
      _claimedInSession.add(transferId);
      return TransferClaimResult.alreadyDone;
    }

    final receivedAt = DateTime.now().toIso8601String();

    try {
      Map<String, dynamic>? claimedRow;
      Object? lastError;

      // 先抢占这一行：只有 status 还是 pending、并且没有被退回过的才更新得到。
      for (final status in _claimedStatuses) {
        try {
          final updated = await Supabase.instance.client
              .from(loveTransfers)
              .update({'status': status, 'received_at': receivedAt})
              .eq('id', transferId)
              .eq('user_id', uid)
              .eq('status', 'pending')
              .filter('received_at', 'is', null)
              .select('amount');
          if (updated.isNotEmpty) {
            claimedRow = updated.first;
            break;
          }
          // 命中 0 行：可能已经领过 / 已退回 / 不是待领取，查一次真实状态
          final current = await Supabase.instance.client
              .from(loveTransfers)
              .select('status, received_at')
              .eq('id', transferId)
              .eq('user_id', uid)
              .maybeSingle();
          if (current == null) {
            return TransferClaimResult.notFound;
          }
          if (!_isPending(current)) {
            return TransferClaimResult.alreadyDone;
          }
        } catch (e) {
          // 大概率是 check 约束不认这个状态值，换下一个值再试
          lastError = e;
          debugPrint('领取转账写状态失败($status): $e');
        }
      }

      if (claimedRow == null) {
        debugPrint('领取转账失败：数据库没有接受任何状态值 $lastError');
        return TransferClaimResult.failed;
      }

      final realAmount = (claimedRow['amount'] as num?)?.toInt() ?? 0;
      if (realAmount <= 0) {
        await _releaseClaim(uid, transferId, receivedAt);
        return TransferClaimResult.failed;
      }

      final newBalance = await creditLove(realAmount);
      if (newBalance == null) {
        // 加余额失败：把状态改回 pending，允许下次重试，避免钱消失。
        await _releaseClaim(uid, transferId, receivedAt);
        return TransferClaimResult.failed;
      }

      _claimedInSession.add(transferId);
      try {
        await prefs.setBool(ledgerKey, true);
      } catch (_) {}

      try {
        await Supabase.instance.client.from(lovetransactions).insert({
          'user_id': uid,
          'transaction_type': 'income',
          'amount': realAmount,
          'description': '收到转账',
          'created_at': DateTime.now().toIso8601String(),
        });
      } catch (_) {}

      // 同一笔转账可能在页面上有多张卡片，通知它们一起刷新状态
      globalTransferTick.value++;
      return TransferClaimResult.success;
    } catch (e) {
      debugPrint('领取转账失败: $e');
      return TransferClaimResult.failed;
    }
  }

  /// pending 且没有退回时间才是真正可领取
  bool _isPending(Map<String, dynamic> row) =>
      (row['status'] ?? 'pending').toString() == 'pending' &&
      row['received_at'] == null;

  /// 只回滚本次领取：status / received_at 都对得上才改回 pending。
  Future<void> _releaseClaim(
    String uid,
    int transferId,
    String receivedAt,
  ) async {
    for (final status in _claimedStatuses) {
      try {
        await Supabase.instance.client
            .from(loveTransfers)
            .update({'status': 'pending', 'received_at': null})
            .eq('id', transferId)
            .eq('user_id', uid)
            .eq('status', status)
            .eq('received_at', receivedAt);
      } catch (_) {}
    }
  }
}

/// 领取结果，界面用它决定显示「已领取」还是「重试」
class TransferClaimResult {
  final bool ok;
  final bool alreadyClaimed;
  final String message;

  const TransferClaimResult._({
    required this.ok,
    required this.alreadyClaimed,
    required this.message,
  });

  static const success = TransferClaimResult._(
    ok: true,
    alreadyClaimed: false,
    message: '已领取',
  );
  static const alreadyDone = TransferClaimResult._(
    ok: false,
    alreadyClaimed: true,
    message: '这笔已经领过了',
  );
  static const failed = TransferClaimResult._(
    ok: false,
    alreadyClaimed: false,
    message: '领取失败，检查一下网络再点一次',
  );
  static const busy = TransferClaimResult._(
    ok: false,
    alreadyClaimed: false,
    message: '正在领取，稍等一下',
  );
  static const notLoggedIn = TransferClaimResult._(
    ok: false,
    alreadyClaimed: false,
    message: '登录状态失效了，重新登录一下',
  );
  static const notFound = TransferClaimResult._(
    ok: false,
    alreadyClaimed: true,
    message: '这笔转账已经不在了',
  );
  static const invalid = TransferClaimResult._(
    ok: false,
    alreadyClaimed: true,
    message: '这张卡片的数据不完整',
  );
}
