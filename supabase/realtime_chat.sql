-- 可选：把聊天表加入 Realtime 发布，实现"另一端/其他设备写入也能弹通知"
-- 不执行也能用：App 自己在写入角色消息时会直接发通知。
do $$
declare
  t text;
begin
  foreach t in array array[
    'chat_logs_test',
    'chat_logs_1',
    'chat_logs_2',
    'chat_logs_3',
    'chat_logs_4',
    'chat_logs_5',
    'chat_logs_6',
    'chat_logs_group'
  ]
  loop
    begin
      execute format('alter publication supabase_realtime add table public.%I', t);
    exception
      when duplicate_object then null;
      when undefined_object then
        execute 'create publication supabase_realtime for all tables';
        execute format('alter publication supabase_realtime add table public.%I', t);
    end;
  end loop;
end $$;
