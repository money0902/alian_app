-- ============================================================
-- 阿凉 2.4：多账号隔离 / 幂等 相关的数据库补丁（手工执行）
-- 在 Supabase SQL Editor 里执行；全部为幂等写法，重复执行安全。
-- ============================================================

-- 1) 剧情经历按账号隔离
--    代码已做兼容：列不存在时会退回旧查询，所以可以先发版再执行这里。
ALTER TABLE public.character_experiences
  ADD COLUMN IF NOT EXISTS user_id uuid;

CREATE INDEX IF NOT EXISTS idx_character_experiences_user_char
  ON public.character_experiences (user_id, character_id, id DESC);

-- 2) 角色人设按角色唯一，避免 `.single()` 因历史重复行直接抛异常
CREATE UNIQUE INDEX IF NOT EXISTS uq_character_settings_character_id
  ON public.character_settings (character_id);

-- 3) 签到幂等：同一账号同一天只能有一条签到记录
CREATE UNIQUE INDEX IF NOT EXISTS uq_user_checkin_user_date
  ON public.user_checkin (user_id, checkin_date);

-- 4) 长安打卡幂等（代码依赖该唯一键防重复）
CREATE UNIQUE INDEX IF NOT EXISTS uq_changan_checkins_user_tracker_date
  ON public.changan_checkins (user_id, tracker_id, check_date);

-- 5) 转账只允许被领取一次（状态机层面的兜底）
--    代码使用 update ... where status='pending' 的条件更新，索引用于加速。
CREATE INDEX IF NOT EXISTS idx_love_transfers_user_status
  ON public.love_transfers (user_id, status);

-- 6) 朋友圈按账号查询
CREATE INDEX IF NOT EXISTS idx_moments_user_created
  ON public.moments (user_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_moment_comments_moment
  ON public.moment_comments (moment_id);

CREATE INDEX IF NOT EXISTS idx_moment_likes_moment
  ON public.moment_likes (moment_id);

-- ============================================================
-- 关于 RLS / 密码（本文件不直接开启，必须先做迁移决策）
-- ============================================================
-- 当前 App 使用「自定义 users 表 + 明文密码」登录，不是 Supabase Auth。
-- 如果直接对 users / chat_logs_* / moments 等表开启 RLS：
--   1. anon key 将读不到任何数据，App 会整体白屏；
--   2. 没有 auth.uid()，无法按账号写 policy。
--
-- 正确顺序：
--   a. 迁移到 Supabase Auth（users.id 继续作为业务用户 id，
--      通过 profiles 表关联 auth.users.id），或
--   b. 保持自定义登录，但把所有读写收敛到 Supabase Edge Function /
--      自建后端，客户端只拿短期 token，不再直接暴露 anon key。
--   c. 密码改为 bcrypt/argon2 哈希（当前 users.password 是明文）。
--
-- 在完成 a/b 之前，任何拿到 APK 的人都能直接读写线上数据。
-- 这一项无法只靠客户端代码修复。
