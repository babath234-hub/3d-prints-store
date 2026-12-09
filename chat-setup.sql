-- LayerCraft3D chat setup
-- Run this once in Supabase Dashboard > SQL Editor > New query.
-- Adds public global chat, private one-to-one messages, user directory, and reports.

create table if not exists public.chat_messages (
  id bigint generated always as identity primary key,
  sender_id uuid not null references auth.users(id) on delete cascade,
  recipient_id uuid references auth.users(id) on delete cascade,
  sender_username text not null default '',
  sender_fake_email text not null default '',
  body text not null default '' check (char_length(body) between 0 and 1000),
  attachment_path text,
  attachment_name text,
  attachment_mime text,
  attachment_size bigint,
  created_at timestamptz not null default now(),
  constraint chat_no_self_dm check (recipient_id is null or recipient_id <> sender_id)
);

-- Attachment support (safe to run on an existing chat table).
alter table public.chat_messages add column if not exists attachment_path text;
alter table public.chat_messages add column if not exists attachment_name text;
alter table public.chat_messages add column if not exists attachment_mime text;
alter table public.chat_messages add column if not exists attachment_size bigint;
alter table public.chat_messages alter column body set default '';
alter table public.chat_messages drop constraint if exists chat_messages_body_check;
alter table public.chat_messages add constraint chat_messages_body_check
  check (char_length(body) between 0 and 1000);
alter table public.chat_messages drop constraint if exists chat_messages_body_or_attachment_check;
alter table public.chat_messages add constraint chat_messages_body_or_attachment_check
  check (char_length(btrim(body)) > 0 or attachment_path is not null);

-- Private bucket for chat attachments. Maximum individual upload: 25 MB.
insert into storage.buckets (id, name, public, file_size_limit)
values ('chat-attachments', 'chat-attachments', false, 26214400)
on conflict (id) do update set public = false, file_size_limit = 26214400;

drop policy if exists "Chat participants upload attachments" on storage.objects;
create policy "Chat participants upload attachments"
on storage.objects for insert to authenticated
with check (
  bucket_id = 'chat-attachments'
  and (
    ((storage.foldername(name))[1] = 'global'
      and (storage.foldername(name))[2] = auth.uid()::text)
    or
    ((storage.foldername(name))[1] = 'private'
      and auth.uid()::text in ((storage.foldername(name))[2], (storage.foldername(name))[3]))
  )
);

drop policy if exists "Chat participants read attachments" on storage.objects;
create policy "Chat participants read attachments"
on storage.objects for select to authenticated
using (
  bucket_id = 'chat-attachments'
  and (
    ((storage.foldername(name))[1] = 'global')
    or
    (public.is_admin() and (storage.foldername(name))[1] = 'private')
    or
    ((storage.foldername(name))[1] = 'private'
      and auth.uid()::text in ((storage.foldername(name))[2], (storage.foldername(name))[3]))
  )
);

create index if not exists chat_messages_global_created_idx
  on public.chat_messages(created_at) where recipient_id is null;
create index if not exists chat_messages_dm_created_idx
  on public.chat_messages(sender_id, recipient_id, created_at);

create or replace function public.set_chat_sender_identity()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  p public.profiles%rowtype;
  display_name text;
begin
  if new.sender_id <> auth.uid() and not public.is_admin() then
    raise exception 'You can only send messages as yourself';
  end if;
  select * into p from public.profiles where id = new.sender_id;
  if p.id is null then
    raise exception 'Profile not found';
  end if;
  display_name := p.username;
  new.sender_username := display_name;
  new.sender_fake_email := case when p.role = 'admin' then 'Admin' else '' end ||
    display_name ||
    case when p.role = 'admin' then '.473' else '.333' end ||
    '@LCgmail.sa.com';
  new.body := btrim(coalesce(new.body, ''));
  if char_length(new.body) > 1000 then
    raise exception 'Messages must be 1000 characters or less';
  end if;
  if char_length(new.body) = 0 and new.attachment_path is null then
    raise exception 'Write a message or attach a file';
  end if;
  if new.attachment_path is not null then
    if new.attachment_name is null or new.attachment_mime is null or new.attachment_size is null
       or new.attachment_size < 1 or new.attachment_size > 26214400 then
      raise exception 'Invalid attachment details or file is larger than 25 MB';
    end if;
    if new.recipient_id is null then
      if split_part(new.attachment_path, '/', 1) <> 'global'
         or split_part(new.attachment_path, '/', 2) <> new.sender_id::text then
        raise exception 'Invalid global attachment path';
      end if;
    else
      if split_part(new.attachment_path, '/', 1) <> 'private'
         or split_part(new.attachment_path, '/', 2) <> new.sender_id::text
         or split_part(new.attachment_path, '/', 3) <> new.recipient_id::text then
        raise exception 'Invalid private attachment path';
      end if;
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists chat_sender_identity_before_insert on public.chat_messages;
create trigger chat_sender_identity_before_insert
before insert on public.chat_messages
for each row execute function public.set_chat_sender_identity();

alter table public.chat_messages enable row level security;

drop policy if exists "Anyone can read global chat" on public.chat_messages;
create policy "Anyone can read global chat"
on public.chat_messages for select to anon, authenticated
using (recipient_id is null);

drop policy if exists "Admins read all chat messages" on public.chat_messages;
create policy "Admins read all chat messages"
on public.chat_messages for select to authenticated
using (public.is_admin());

drop policy if exists "Participants read private messages" on public.chat_messages;
create policy "Participants read private messages"
on public.chat_messages for select to authenticated
using (
  recipient_id is not null
  and (sender_id = auth.uid() or recipient_id = auth.uid())
);

drop policy if exists "Signed in users send chat messages" on public.chat_messages;
create policy "Signed in users send chat messages"
on public.chat_messages for insert to authenticated
with check (
  sender_id = auth.uid()
  and (recipient_id is null or (
    recipient_id <> auth.uid()
    and exists (select 1 from public.profiles p where p.id = recipient_id)
  ))
);

drop policy if exists "Authors or admins delete chat messages" on public.chat_messages;
create policy "Authors or admins delete chat messages"
on public.chat_messages for delete to authenticated
using (sender_id = auth.uid() or public.is_admin());

grant select on public.chat_messages to anon, authenticated;
grant insert, delete on public.chat_messages to authenticated;
grant usage, select on sequence public.chat_messages_id_seq to authenticated;

-- Return only public directory fields; apartment numbers are never exposed.
create or replace function public.list_chat_users()
returns table(id uuid, username text, role text, fake_email text)
language sql
stable
security definer
set search_path = public
as $$
  select p.id, p.username, p.role,
    (case when p.role = 'admin' then 'Admin' else '' end) || p.username ||
      case when p.role = 'admin' then '.473' else '.333' end ||
      '@LCgmail.sa.com'
  from public.profiles p
  where auth.uid() is not null and p.id <> auth.uid()
  order by (p.role = 'admin') desc, p.username;
$$;
revoke all on function public.list_chat_users() from public, anon;
grant execute on function public.list_chat_users() to authenticated;

create table if not exists public.chat_reports (
  id bigint generated always as identity primary key,
  message_id bigint not null references public.chat_messages(id) on delete cascade,
  reporter_id uuid not null references auth.users(id) on delete cascade,
  reason text not null check (char_length(reason) between 3 and 500),
  created_at timestamptz not null default now(),
  unique(message_id, reporter_id)
);
alter table public.chat_reports enable row level security;

drop policy if exists "Users report chat messages" on public.chat_reports;
create policy "Users report chat messages"
on public.chat_reports for insert to authenticated
with check (reporter_id = auth.uid());

drop policy if exists "Admins review chat reports" on public.chat_reports;
create policy "Admins review chat reports"
on public.chat_reports for select to authenticated
using (public.is_admin());

grant insert on public.chat_reports to authenticated;
grant select on public.chat_reports to authenticated;
grant usage, select on sequence public.chat_reports_id_seq to authenticated;

-- Enable live updates for the chat table.
do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'chat_messages'
  ) then
    alter publication supabase_realtime add table public.chat_messages;
  end if;
end;
$$;
