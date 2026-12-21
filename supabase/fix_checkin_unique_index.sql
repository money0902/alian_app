-- ============================================================
-- 签到 / 点赞 唯一索引补齐
--
-- 背景：
--   * user_checkin 没有唯一索引时，连点签到、两台设备同时签到、重复补签
--     都可能插入多行 -> 重复扣 Love；App 用 maybeSingle() 读状态会直接报错，
--     整个签到区永久显示「加载失败」。
--   * moment_likes 没有唯一索引时，快速连点可能给同一条动态插两条点赞，
--     点赞数会重复 +1。
--
-- 在 Supabase Dashboard -> SQL Editor 里整段执行即可，可重复运行。
-- ============================================================

-- ---------- 1. 签到表 ----------

-- 1.1 先检查有没有重复数据（有输出 = 需要先清理，否则第 3 步会失败）
SELECT user_id, checkin_date, count(*) AS cnt
FROM public.user_checkin
GROUP BY user_id, checkin_date
HAVING count(*) > 1
ORDER BY cnt DESC;

-- 1.2 清理重复：同一 user_id + checkin_date 只保留最新插入的一行
--     （想保留最早的一行就把 a.ctid < b.ctid 改成 a.ctid > b.ctid）
DELETE FROM public.user_checkin a
USING public.user_checkin b
WHERE a.user_id = b.user_id
  AND a.checkin_date = b.checkin_date
  AND a.ctid < b.ctid;

-- 1.3 建唯一索引（与 supabase/fix_multi_account.sql 保持一致）
CREATE UNIQUE INDEX IF NOT EXISTS uq_user_checkin_user_date
  ON public.user_checkin (user_id, checkin_date);

-- 1.4 确认索引已存在（应返回一行）
SELECT indexname
FROM pg_indexes
WHERE schemaname = 'public'
  AND tablename = 'user_checkin'
  AND indexname = 'uq_user_checkin_user_date';


-- ---------- 2. 朋友圈点赞表（可选，但建议一起做） ----------

-- 2.1 检查重复点赞
SELECT moment_id, user_id, count(*) AS cnt
FROM public.moment_likes
GROUP BY moment_id, user_id
HAVING count(*) > 1
ORDER BY cnt DESC;

-- 2.2 清理重复：同一动态同一用户只保留最新一条
DELETE FROM public.moment_likes a
USING public.moment_likes b
WHERE a.moment_id = b.moment_id
  AND a.user_id = b.user_id
  AND a.ctid < b.ctid;

-- 2.3 建唯一索引
CREATE UNIQUE INDEX IF NOT EXISTS uq_moment_likes_moment_user
  ON public.moment_likes (moment_id, user_id);

-- 2.4 确认索引已存在（应返回一行）
SELECT indexname
FROM pg_indexes
WHERE schemaname = 'public'
  AND tablename = 'moment_likes'
  AND indexname = 'uq_moment_likes_moment_user';
