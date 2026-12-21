# Love 转账功能 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add WeChat-style Love currency transfers between user and characters, with random character-initiated transfers.

**Architecture:** Transfers are stored in a dedicated `love_transfers` table. Transfer messages appear in chat as special cards (not regular text). A global timer triggers random character transfers after app launch.

**Tech Stack:** Flutter, Supabase (PostgreSQL), existing love_transactions table for balance tracking

---

## File Structure

| File | Action | Responsibility |
|------|--------|---------------|
| `lib/config/constants.dart` | Modify | Add `loveTransfers` table constant |
| `lib/pages/transfer_service.dart` | Create | Transfer business logic (send, receive, random trigger) |
| `lib/pages/transfer_card.dart` | Create | WeChat-style transfer card widget + receive dialog |
| `lib/pages/chat_page.dart` | Modify | Render transfer cards in chat, add send transfer button |
| `lib/main.dart` | Modify | Start random transfer timer on app launch |
| `lib/global.dart` | Modify | Add global transfer timer variable |
| `supabase/love_transfers.sql` | Create | Database table creation SQL |

---

## Task 1: Database Table + Constants

**Files:**
- Create: `D:\alian\alian_app\alian_app2.4\supabase\love_transfers.sql`
- Modify: `D:\alian\alian_app\alian_app2.4\lib\config\constants.dart:269`

- [ ] **Step 1: Create SQL file**

```sql
-- love_transfers.sql
CREATE TABLE IF NOT EXISTS love_transfers (
  id BIGSERIAL PRIMARY KEY,
  user_id TEXT NOT NULL,
  sender_type TEXT NOT NULL CHECK (sender_type IN ('user', 'ai')),
  sender_name TEXT NOT NULL,
  amount INTEGER NOT NULL CHECK (amount > 0 AND amount <= 20),
  message TEXT DEFAULT '',
  status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'received')),
  created_at TIMESTAMPTZ DEFAULT NOW(),
  received_at TIMESTAMPTZ
);

CREATE INDEX IF NOT EXISTS idx_love_transfers_user ON love_transfers(user_id);
CREATE INDEX IF NOT EXISTS idx_love_transfers_status ON love_transfers(status);
CREATE INDEX IF NOT EXISTS idx_love_transfers_created ON love_transfers(created_at);
```

- [ ] **Step 2: Add constant to constants.dart**

After line 269 (`musicPlayHistory`), add:

```dart
const String loveTransfers = "love_transfers";
```

- [ ] **Step 3: Verify**

Run `flutter analyze` — should have 0 new errors.

---

## Task 2: Transfer Service

**Files:**
- Create: `D:\alian\alian_app\alian_app2.4\lib\pages\transfer_service.dart`

- [ ] **Step 1: Create transfer_service.dart**

```dart
import 'dart:async';
import 'dart:math';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:alian_app_2_0/config/constants.dart';
import 'package:alian_app_2_0/config/character_data.dart';
import 'package:alian_app_2_0/global.dart';

class TransferService {
  static final TransferService instance = TransferService._();
  TransferService._();

  Timer? _randomTransferTimer;
  final Random _random = Random();

  /// App 启动时调用，启动随机转账定时器
  void startRandomTransferTimer() {
    _randomTransferTimer?.cancel();
    // 每 3 分钟检查一次是否有角色该转账
    _randomTransferTimer = Timer.periodic(const Duration(minutes: 3), (_) {
      _checkRandomTransfers();
    });
    debugPrint('💰 转账定时器已启动');
  }

  void stopRandomTransferTimer() {
    _randomTransferTimer?.cancel();
    _randomTransferTimer = null;
  }

  /// 检查所有角色是否该发随机转账
  Future<void> _checkRandomTransfers() async {
    if (currentUserId.isEmpty) return;

    for (final name in getAllCharacterNames()) {
      try {
        final shouldSend = await _shouldCharacterSend(name);
        if (shouldSend) {
          await _characterSendTransfer(name);
        }
      } catch (e) {
        debugPrint('转账检查失败($name): $e');
      }
    }
  }

  /// 判断某角色今天是否该发转账
  Future<bool> _shouldCharacterSend(String charName) async {
    final today = DateTime.now().toIso8601String().split('T')[0];

    // 检查今天是否已经转过
    final existing = await Supabase.instance.client
        .from(loveTransfers)
        .select('id')
        .eq('user_id', currentUserId)
        .eq('sender_name', charName)
        .eq('sender_type', 'ai')
        .gte('created_at', '${today}T00:00:00')
        .lte('created_at', '${today}T23:59:59')
        .maybeSingle();

    if (existing != null) return false; // 今天已转过

    // 5% 概率
    return _random.nextInt(100) < 5;
  }

  /// 角色发随机转账
  Future<void> _characterSendTransfer(String charName) async {
    final amount = _random.nextInt(20) + 1; // 1-20

    // 随机附言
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

  /// 发送转账（用户或角色调用）
  Future<Map<String, dynamic>?> sendTransfer({
    required String senderType,
    required String senderName,
    required int amount,
    String message = '',
  }) async {
    if (currentUserId.isEmpty) return null;
    if (amount <= 0 || amount > 20) return null;

    // 检查余额（用户转账时）
    if (senderType == 'user') {
      final user = await Supabase.instance.client
          .from(tableusers)
          .select('love')
          .eq('id', currentUserId)
          .single();
      final balance = user['love'] as int;
      if (balance < amount) return null;

      // 扣款
      await Supabase.instance.client.from(tableusers).update({
        'love': balance - amount,
      }).eq('id', currentUserId);

      // 记录交易
      await Supabase.instance.client.from(lovetransactions).insert({
        'user_id': currentUserId,
        'transaction_type': 'expense',
        'amount': -amount,
        'description': '转账给$senderName',
        'created_at': DateTime.now().toIso8601String(),
      });
    }

    // 写入 love_transfers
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

    // 写入聊天记录（特殊格式）
    final chatTable = senderType == 'ai'
        ? getChatTableByName(senderName)
        : getChatTableByName(senderName);

    await Supabase.instance.client.from(chatTable).insert({
      'sender': senderType,
      'message': '__TRANSFER__${transfer['id']}__${amount}__${message}__',
      'create_time': DateTime.now().toIso8601String(),
      'user_id': currentUserId,
    });

    return transfer;
  }

  /// 领取转账
  Future<bool> receiveTransfer(int transferId, int amount) async {
    try {
      // 更新转账状态
      await Supabase.instance.client.from(loveTransfers).update({
        'status': 'received',
        'received_at': DateTime.now().toIso8601String(),
      }).eq('id', transferId);

      // 加余额
      final user = await Supabase.instance.client
          .from(tableusers)
          .select('love')
          .eq('id', currentUserId)
          .single();
      final newBalance = (user['love'] as int) + amount;

      await Supabase.instance.client.from(tableusers).update({
        'love': newBalance,
      }).eq('id', currentUserId);

      // 记录交易
      await Supabase.instance.client.from(lovetransactions).insert({
        'user_id': currentUserId,
        'transaction_type': 'income',
        'amount': amount,
        'description': '收到转账',
        'created_at': DateTime.now().toIso8601String(),
      });

      return true;
    } catch (e) {
      debugPrint('领取转账失败: $e');
      return false;
    }
  }
}
```

- [ ] **Step 2: Verify**

Run `flutter analyze` — should have 0 new errors.

---

## Task 3: Transfer Card Widget

**Files:**
- Create: `D:\alian\alian_app\alian_app2.4\lib\pages\transfer_card.dart`

- [ ] **Step 1: Create transfer_card.dart**

```dart
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:alian_app_2_0/config/constants.dart';
import 'transfer_service.dart';

class TransferCard extends StatefulWidget {
  final int transferId;
  final int amount;
  final String message;
  final bool isFromUser; // true=用户发的, false=角色发的
  final String senderName;

  const TransferCard({
    super.key,
    required this.transferId,
    required this.amount,
    required this.message,
    required this.isFromUser,
    required this.senderName,
  });

  @override
  State<TransferCard> createState() => _TransferCardState();
}

class _TransferCardState extends State<TransferCard> {
  String _status = 'pending'; // pending / received
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    _loadStatus();
  }

  Future<void> _loadStatus() async {
    try {
      final data = await Supabase.instance.client
          .from(loveTransfers)
          .select('status')
          .eq('id', widget.transferId)
          .maybeSingle();
      if (data != null && mounted) {
        setState(() => _status = data['status']);
      }
    } catch (_) {}
  }

  Future<void> _onTap() async {
    if (_status == 'received') return; // 已领取
    if (widget.isFromUser) return; // 用户发的不需要领取
    if (_isLoading) return;

    setState(() => _isLoading = true);

    final success = await TransferService.instance.receiveTransfer(
      widget.transferId,
      widget.amount,
    );

    if (mounted) {
      setState(() {
        _isLoading = false;
        if (success) _status = 'received';
      });

      if (success) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('已领取 ${widget.amount} Love'),
            backgroundColor: Colors.green,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isReceived = _status == 'received';
    final canReceive = !widget.isFromUser && !isReceived;

    return GestureDetector(
      onTap: canReceive ? _onTap : null,
      child: Container(
        width: 200,
        padding: const EdgeInsets.all(0),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: isReceived
                ? [Colors.grey.shade300, Colors.grey.shade400]
                : const [Color(0xFFFF6B35), Color(0xFFFF8A50)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(12),
          boxShadow: [
            BoxShadow(
              color: (isReceived ? Colors.grey : const Color(0xFFFF6B35))
                  .withOpacity(0.3),
              blurRadius: 8,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 顶部：红包图标 + 标题
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 8),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.2),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(
                      Icons.account_balance_wallet,
                      color: Colors.white,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      widget.isFromUser
                          ? '我给${widget.senderName}的转账'
                          : '${widget.senderName}的转账',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
            // 分割线
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Divider(color: Colors.white.withOpacity(0.3), height: 1),
            ),
            // 金额
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
              child: Text(
                '¥ ${widget.amount}',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 28,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            // 留言
            if (widget.message.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 4),
                child: Text(
                  widget.message,
                  style: TextStyle(
                    color: Colors.white.withOpacity(0.85),
                    fontSize: 12,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            // 底部状态
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    isReceived ? '已领取' : (widget.isFromUser ? '已发送' : '待领取'),
                    style: TextStyle(
                      color: Colors.white.withOpacity(0.7),
                      fontSize: 11,
                    ),
                  ),
                  if (_isLoading)
                    const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  else if (canReceive)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.2),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Text(
                        '开',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
```

- [ ] **Step 2: Verify**

Run `flutter analyze` — should have 0 new errors.

---

## Task 4: Chat Page — Render Transfer Cards + Send Button

**Files:**
- Modify: `D:\alian\alian_app\alian_app2.4\lib\pages\chat_page.dart`

### Part A: Parse transfer messages in _loadChatHistory

- [ ] **Step 1: Add import**

At top of chat_page.dart, add after existing imports:

```dart
import 'package:alian_app_2_0/pages/transfer_card.dart';
import 'package:alian_app_2_0/pages/transfer_service.dart';
```

- [ ] **Step 2: Parse transfer messages in _loadChatHistory**

In the `_loadChatHistory` method, where messages are mapped (around line 205-218), modify the map to detect transfer messages:

Find:
```dart
            final map = {
              "id": e['id'],
              "role": e['sender'] ?? "",
              "text": parsed["text"] ?? msgText,
              "image": e['image_path'],
              "time": DateTime.parse(e['create_time']),
            };
```

Replace with:
```dart
            // 检测转账消息
            bool isTransfer = false;
            int? transferId;
            int? transferAmount;
            String? transferMsg;
            if (msgText.startsWith('__TRANSFER__') && msgText.endsWith('__')) {
              final parts = msgText.split('__');
              // __TRANSFER__{id}__{amount}__{message}__
              if (parts.length >= 4) {
                isTransfer = true;
                transferId = int.tryParse(parts[2]);
                transferAmount = int.tryParse(parts[3]);
                transferMsg = parts.length > 4 ? parts[4] : '';
              }
            }

            final map = {
              "id": e['id'],
              "role": e['sender'] ?? "",
              "text": isTransfer ? '' : (parsed["text"] ?? msgText),
              "image": e['image_path'],
              "time": DateTime.parse(e['create_time']),
              if (isTransfer) "type": "transfer",
              if (isTransfer) "transfer_id": transferId,
              if (isTransfer) "transfer_amount": transferAmount,
              if (isTransfer) "transfer_message": transferMsg ?? '',
            };
```

### Part B: Render transfer card in chat bubble

- [ ] **Step 3: Add transfer rendering in build method**

In the chat message `itemBuilder`, after the image check and before the text rendering, add a transfer card branch.

Find the section that renders message content (around the `hasImage` check). Look for the pattern where images are rendered with `Image.file`. Add before that block:

```dart
              // 转账卡片
              final isTransfer = msg["type"] == "transfer";
              if (isTransfer) ...[
                return _buildTransferBubble(msg, isUser, charName);
              ]
```

Actually, let me be more precise. Find the section in the itemBuilder where messages are rendered. Look for:

```dart
                    // 普通文字消息
```

Or find where `msg.containsKey("image")` is checked. The transfer check should go BEFORE the image check.

Add this helper method to the chat_page.dart class:

```dart
  Widget _buildTransferBubble(Map<String, dynamic> msg, bool isUser, String charName) {
    final transferId = msg["transfer_id"] as int?;
    final amount = msg["transfer_amount"] as int? ?? 0;
    final transferMsg = msg["transfer_message"] as String? ?? '';

    if (transferId == null) return const SizedBox.shrink();

    return Row(
      mainAxisAlignment: isUser ? MainAxisAlignment.end : MainAxisAlignment.start,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (!isUser) _buildAvatar(charName),
        if (!isUser) const SizedBox(width: 8),
        Flexible(
          child: TransferCard(
            transferId: transferId,
            amount: amount,
            message: transferMsg,
            isFromUser: isUser,
            senderName: isUser ? '我' : charName,
          ),
        ),
        if (isUser) const SizedBox(width: 8),
        if (isUser) _buildAvatar('我'),
      ],
    );
  }
```

Also add a check in the message rendering logic. Find where images/text are rendered inside the bubble `Container`. Add before the image check:

Find:
```dart
                        child: msg.containsKey("image") && msg["image"] != null
                            ? ...
```

Add before it:
```dart
                        child: msg["type"] == "transfer"
                            ? _buildTransferContent(msg, isUser, charName)
                            : msg.containsKey("image") && msg["image"] != null
```

And add this method:

```dart
  Widget _buildTransferContent(Map<String, dynamic> msg, bool isUser, String charName) {
    final transferId = msg["transfer_id"] as int?;
    final amount = msg["transfer_amount"] as int? ?? 0;
    final transferMsg = msg["transfer_message"] as String? ?? '';

    if (transferId == null) return const SizedBox.shrink();

    return TransferCard(
      transferId: transferId,
      amount: amount,
      message: transferMsg,
      isFromUser: isUser,
      senderName: isUser ? '我' : charName,
    );
  }
```

### Part C: Add send transfer button

- [ ] **Step 4: Add transfer button to input area**

In the chat input area (the bottom bar), add a transfer button next to the existing "+" button. Find the `+` button (ElevatedButton with `Icons.add`). Add a transfer button next to it:

Find the `+` button area. Add a transfer icon button before or after it. Look for:

```dart
                ElevatedButton(
                  onPressed: ... ,
                  child: Icon(Icons.add, ...),
                ),
```

Add before it:

```dart
                // 转账按钮
                GestureDetector(
                  onTap: () => _showSendTransferDialog(charName),
                  child: Container(
                    width: 36,
                    height: 36,
                    margin: const EdgeInsets.only(right: 6),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFF6B35),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: const Icon(
                      Icons.account_balance_wallet,
                      color: Colors.white,
                      size: 18,
                    ),
                  ),
                ),
```

- [ ] **Step 5: Add _showSendTransferDialog method**

Add this method to the chat_page.dart class:

```dart
  void _showSendTransferDialog(String charName) {
    final amountController = TextEditingController();
    final messageController = TextEditingController();

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('转账'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('给$charName转账', style: const TextStyle(fontSize: 14, color: Colors.grey)),
            const SizedBox(height: 16),
            TextField(
              controller: amountController,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: '金额',
                hintText: '1-20',
                prefixText: 'Love ',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: messageController,
              decoration: const InputDecoration(
                labelText: '留言（可选）',
                hintText: '说点什么...',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          ElevatedButton(
            onPressed: () async {
              final amount = int.tryParse(amountController.text) ?? 0;
              if (amount <= 0 || amount > 20) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('金额需在1-20之间')),
                );
                return;
              }

              Navigator.pop(context);

              final transfer = await TransferService.instance.sendTransfer(
                senderType: 'user',
                senderName: charName,
                amount: amount,
                message: messageController.text,
              );

              if (transfer != null && mounted) {
                // 刷新聊天记录
                _loadChatHistory();
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('转账成功！已扣除 $amount Love')),
                );
              }
            },
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFFF6B35)),
            child: const Text('转账', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }
```

- [ ] **Step 6: Verify**

Run `flutter analyze` — should have 0 new errors.

---

## Task 5: Global Timer Integration

**Files:**
- Modify: `D:\alian\alian_app\alian_app2.4\lib\main.dart`
- Modify: `D:\alian\alian_app\alian_app2.4\lib\global.dart`

- [ ] **Step 1: Add import to main.dart**

At top of main.dart, add:

```dart
import 'package:alian_app_2_0/pages/transfer_service.dart';
```

- [ ] **Step 2: Start timer in main.dart**

In the `_MyAppState` class, find where other global timers are initialized (around line 226-232 in `initState` or similar). Add:

After the existing timer initializations, add:

```dart
    // 启动随机转账定时器
    TransferService.instance.startRandomTransferTimer();
```

- [ ] **Step 3: Stop timer on dispose**

In the `disposeGlobalTimers()` function (around line 226), add:

```dart
    TransferService.instance.stopRandomTransferTimer();
```

- [ ] **Step 4: Verify**

Run `flutter analyze` — should have 0 new errors.

---

## Task 6: SQL Delivery

**Files:**
- Create: `D:\alian\alian_app\alian_app2.4\supabase\love_transfers.sql`

- [ ] **Step 1: Ensure SQL file exists with correct content**

The SQL was created in Task 1. Verify it's at:
`D:\alian\alian_app\alian_app2.4\supabase\love_transfers.sql`

---

## Self-Review Checklist

1. **Spec coverage:**
   - ✅ WeChat-style transfer card UI
   - ✅ Bidirectional (user ↔ character)
   - ✅ Database storage (love_transfers table)
   - ✅ Global timer after app launch
   - ✅ Random transfer: ≤20 Love, ≤5% chance, once per day per character
   - ✅ Click to receive (open button)

2. **Placeholder scan:** No TBD/TODO found. All code blocks are complete.

3. **Type consistency:**
   - `TransferService.instance` used everywhere (singleton pattern)
   - `loveTransfers` constant for table name
   - `currentUserId` for user ID
   - Transfer message format: `__TRANSFER__{id}__{amount}__{message}__`
