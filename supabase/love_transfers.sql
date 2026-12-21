CREATE TABLE IF NOT EXISTS love_transfers (
  id BIGSERIAL PRIMARY KEY,
  user_id TEXT NOT NULL,
  sender_type TEXT NOT NULL CHECK (sender_type IN ('user', 'ai')),
  sender_name TEXT NOT NULL,
  amount INTEGER NOT NULL CHECK (amount > 0 AND amount <= 20),
  message TEXT DEFAULT '',
  status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'received', 'accepted', 'returned')),
  created_at TIMESTAMPTZ DEFAULT NOW(),
  received_at TIMESTAMPTZ
);

-- 老库兼容：早期表只允许 pending / received，代码后来写 accepted / returned
-- 会报 23514。下面两句可以重复执行，跑完四种状态都能写。
ALTER TABLE love_transfers DROP CONSTRAINT IF EXISTS love_transfers_status_check;
ALTER TABLE love_transfers ADD CONSTRAINT love_transfers_status_check
  CHECK (status IN ('pending', 'received', 'accepted', 'returned'));

CREATE INDEX IF NOT EXISTS idx_love_transfers_user ON love_transfers(user_id);
CREATE INDEX IF NOT EXISTS idx_love_transfers_status ON love_transfers(status);
CREATE INDEX IF NOT EXISTS idx_love_transfers_created ON love_transfers(created_at);
