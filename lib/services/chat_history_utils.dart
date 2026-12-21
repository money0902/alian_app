// 聊天记录分页相关的纯函数。
//
// 单独抽出来有两个目的：
// 1. 页面里只负责发请求和 setState，合并/排序/游标逻辑可以离线测试；
// 2. 初次加载和历史分页共用同一套规则，避免两处行为不一致。

/// 每页拉取的消息条数。太小会让用户频繁上滑加载，太大又失去分页意义。
const int chatPageSize = 40;

/// 距离顶部多少像素时触发「加载更早的消息」。
const double chatLoadOlderThreshold = 80;

/// 解析一行聊天记录的创建时间，解析失败返回 null。
DateTime? chatRowTime(Map<String, dynamic> row) {
  final raw = row['create_time'];
  if (raw == null) return null;
  final parsed = DateTime.tryParse(raw.toString());
  return parsed;
}

/// 原始的时间字符串，用作分页游标。
///
/// 直接复用库里的字符串，避免 DateTime -> String 往返时丢掉精度。
String? chatRowTimeString(Map<String, dynamic> row) {
  final raw = row['create_time'];
  if (raw == null) return null;
  final text = raw.toString();
  return text.isEmpty ? null : text;
}

/// 合并多页数据：按 id 去重 -> 按时间升序 -> 可选只保留最新 N 条。
///
/// 分页时相邻两页可能因为时间戳相同而返回重复行，这里统一兜住。
List<Map<String, dynamic>> mergeChatRows(
  Iterable<Map<String, dynamic>> rows, {
  int? keepLatest,
}) {
  final seen = <String>{};
  final merged = <Map<String, dynamic>>[];
  for (final row in rows) {
    final key = _rowKey(row);
    if (!seen.add(key)) continue;
    merged.add(row);
  }

  merged.sort((a, b) {
    final ta = chatRowTime(a) ?? DateTime.fromMillisecondsSinceEpoch(0);
    final tb = chatRowTime(b) ?? DateTime.fromMillisecondsSinceEpoch(0);
    return ta.compareTo(tb);
  });

  if (keepLatest != null && merged.length > keepLatest) {
    return merged.sublist(merged.length - keepLatest);
  }
  return merged;
}

/// 这一批数据里最早的时间字符串，下一次分页从这里往前翻。
String? oldestChatRowTime(List<Map<String, dynamic>> rows) {
  for (final row in rows) {
    final time = chatRowTimeString(row);
    if (time != null) return time;
  }
  return null;
}

/// 记录没有 id 时的兜底去重键。
String _rowKey(Map<String, dynamic> row) {
  final id = row['id'];
  if (id != null) return 'id:$id';
  return 'raw:${row['create_time']}|${row['sender']}|${row['message']}';
}
