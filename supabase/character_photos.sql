-- 角色随手拍相册
create table if not exists public.character_photos (
  id bigserial primary key,
  user_id text,
  character_id int,
  character_name text,
  image_url text not null,
  scene text,
  prompt text,
  created_at timestamptz default now()
);

create index if not exists idx_character_photos_user_char on public.character_photos(user_id, character_name);
create index if not exists idx_character_photos_created_at on public.character_photos(created_at desc);
