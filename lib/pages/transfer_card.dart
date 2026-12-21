import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:alian_app_2_0/global.dart';
import 'transfer_service.dart';

/// 转账卡片。
///
/// 状态只有三种会展示出来：待领取 / 已领取 / 已退回。
/// 任何「不是 pending」的状态都不会再显示成可点的「待领取」，
/// 避免出现「已经领过了但卡片还一直让你点、点了就失败」。
class TransferCard extends StatefulWidget {
  final int transferId;
  final bool isFromUser;
  final String senderName;
  final int? amount;
  final String? message;

  const TransferCard({
    super.key,
    required this.transferId,
    required this.isFromUser,
    required this.senderName,
    this.amount,
    this.message,
  });

  @override
  State<TransferCard> createState() => _TransferCardState();
}

class _TransferCardState extends State<TransferCard> {
  /// pending / accepted / returned
  String _state = 'pending';
  int _amount = 0;
  String _message = '';
  bool _isLoading = false;
  bool _loaded = false;
  bool _loadFailed = false;
  bool _loadingStatus = false;

  @override
  void initState() {
    super.initState();
    // 优先用聊天消息里传入的金额
    _amount = widget.amount ?? 0;
    _message = widget.message ?? '';
    _loadTransferData();
    globalTransferTick.addListener(_onTransferTick);
  }

  @override
  void dispose() {
    globalTransferTick.removeListener(_onTransferTick);
    super.dispose();
  }

  void _onTransferTick() {
    _refreshStatus();
  }

  /// 数据库状态 → 界面状态。
  ///
  /// - `received` / `accepted`：已领取（线上表只允许 received，旧代码写的是 accepted）
  /// - `returned`：已退回
  /// - `pending` + `received_at`：退回时留下的标记（线上约束不允许 returned 时用）
  /// - 其他未知状态：一律按已处理，绝不给领取入口
  String _stateFromRow(Map<String, dynamic>? row) {
    if (row == null) return 'accepted';
    final status = (row['status'] ?? 'pending').toString();
    final receivedAt = row['received_at'];
    if (status == 'pending') {
      return receivedAt == null ? 'pending' : 'returned';
    }
    if (status == 'returned') return 'returned';
    return 'accepted';
  }

  void _applyRow(Map<String, dynamic>? row) {
    _state = _stateFromRow(row);
    if (row == null) return;
    final dbAmount = (row['amount'] as num?)?.toInt() ?? 0;
    if (dbAmount > 0 && (widget.amount == null || widget.amount! <= 0)) {
      _amount = dbAmount;
    }
    final dbMessage = row['message']?.toString() ?? '';
    if (_message.isEmpty && dbMessage.isNotEmpty) {
      _message = dbMessage;
    }
  }

  Future<void> _refreshStatus() async {
    if (!mounted || _isLoading) return;
    try {
      final data = await Supabase.instance.client
          .from(loveTransfers)
          .select('status, received_at, amount, message')
          .eq('id', widget.transferId)
          .maybeSingle();
      if (!mounted) return;
      setState(() => _applyRow(data));
    } catch (e) {
      // 查询失败就保持当前状态，不要瞎猜成「已领取」或「待领取」
      debugPrint('刷新转账状态失败: $e');
    }
  }

  /// 读数据库里的真实状态。
  ///
  /// 关键点：**查询返回之前 `_loaded` 必须保持 false**，
  /// 否则卡片会先按 pending 渲染成一个可点的「待领取」。
  Future<void> _loadTransferData() async {
    if (_loadingStatus) return;
    _loadingStatus = true;
    // 优先用聊天消息里传入的金额
    if (widget.amount != null && widget.amount! > 0) {
      _amount = widget.amount!;
    }

    try {
      // 本机已经领过：直接显示已领取，不用再查
      if (await TransferService.instance.isAlreadyClaimed(widget.transferId)) {
        if (!mounted) return;
        setState(() {
          _state = 'accepted';
          _loaded = true;
          _loadFailed = false;
        });
        return;
      }

      if (_loadFailed && mounted) {
        setState(() => _loadFailed = false);
      }

      final data = await Supabase.instance.client
          .from(loveTransfers)
          .select('status, received_at, amount, message')
          .eq('id', widget.transferId)
          .maybeSingle();
      if (!mounted) return;
      setState(() {
        _applyRow(data);
        _loaded = true;
        _loadFailed = false;
      });
    } catch (e) {
      // 状态未知时绝不渲染成「待领取」，否则又会多出可领取入口
      debugPrint('加载转账状态失败: $e');
      if (!mounted) return;
      setState(() {
        _loaded = false;
        _loadFailed = true;
      });
    } finally {
      _loadingStatus = false;
    }
  }

  void _retryLoad() {
    if (!mounted) return;
    _loadTransferData();
  }

  Future<void> _onTap() async {
    if (_state != 'pending') return;
    if (widget.isFromUser) return;
    if (_isLoading) return;

    // 点下去先锁成「已领取」，网络回来之前不会再发第二次请求
    setState(() {
      _isLoading = true;
      _state = 'accepted';
    });

    final result = await TransferService.instance.receiveTransfer(
      widget.transferId,
    );

    if (!mounted) return;
    if (result.ok) {
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('已领取 $_amount Love'),
          backgroundColor: Colors.green,
        ),
      );
      return;
    }

    if (result.alreadyClaimed) {
      // 已经领过：以数据库为准把卡片切成正确的样式，不再允许点击
      await _refreshStatus();
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _state = 'accepted';
      });
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(result.message)));
      return;
    }

    // 真失败：先把状态拉回数据库的真实值（可能其实已经被领走/退回）
    await _refreshStatus();
    if (!mounted) return;
    setState(() => _isLoading = false);
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(result.message)));
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) {
      return GestureDetector(
        onTap: _loadFailed ? _retryLoad : null,
        child: Container(
          width: 200,
          height: 100,
          decoration: BoxDecoration(
            color: Colors.grey.shade300,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Center(
            child: _loadFailed
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.refresh,
                        size: 20,
                        color: Colors.grey.shade700,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '加载失败，点击重试',
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.grey.shade700,
                        ),
                      ),
                    ],
                  )
                : const CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }

    Color startColor, endColor, shadowColor;
    String statusText;
    bool showOpenButton;

    switch (_state) {
      case 'accepted':
        startColor = const Color(0xFF7BC98B);
        endColor = const Color(0xFF9AD9A6);
        shadowColor = const Color(0xFF7BC98B);
        statusText = widget.isFromUser ? '已收' : '已领取';
        showOpenButton = false;
        break;
      case 'returned':
        startColor = Colors.grey.shade400;
        endColor = Colors.grey.shade500;
        shadowColor = Colors.grey;
        statusText = '已退回';
        showOpenButton = false;
        break;
      default:
        startColor = const Color(0xFFFF6B35);
        endColor = const Color(0xFFFF8A50);
        shadowColor = const Color(0xFFFF6B35);
        statusText = widget.isFromUser ? '已发送' : '待领取';
        showOpenButton = !widget.isFromUser;
    }

    final canTap = showOpenButton && !_isLoading && _state == 'pending';

    return GestureDetector(
      onTap: canTap ? _onTap : null,
      child: Container(
        width: 200,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [startColor, endColor],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(12),
          boxShadow: [
            BoxShadow(
              color: shadowColor.withValues(alpha: 0.3),
              blurRadius: 8,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 8),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(
                      _state == 'accepted'
                          ? Icons.check_circle
                          : _state == 'returned'
                          ? Icons.replay
                          : Icons.account_balance_wallet,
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
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Divider(
                color: Colors.white.withValues(alpha: 0.3),
                height: 1,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
              child: Text(
                '¥ $_amount',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 28,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            if (_message.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 4),
                child: Text(
                  _message,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.85),
                    fontSize: 12,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    statusText,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.85),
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
                  else if (showOpenButton)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.2),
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
                    )
                  else if (_state == 'accepted')
                    Icon(
                      Icons.check_rounded,
                      size: 15,
                      color: Colors.white.withValues(alpha: 0.9),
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
