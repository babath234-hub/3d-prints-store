-- LayerCraft3D chat setup
-- Run this once in Supabase Dashboard > SQL Editor > New query.
-- Adds public global chat, private one-to-one messages, user directory, and reports.

create table if not exists public.chat_messages (
  id bigint generated always as identity primary key,
  sender_id uuid not null references auth.users(id) on delete cascade,
  recipient_id uuid references auth.users(id) on delete cascade,
  sender_username text not null default '',
  sender_fake_email text not null default '',
  body text not null check (char_length(body) between 1 and 1000),
  created_at timestamptz not null default now(),
  constraint chat_no_self_dm check (recipient_id is null or recipient_id <> sender_id)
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
  new.body := btrim(new.body);
  if char_length(new.body) < 1 or char_length(new.body) > 1000 then
    raise exception 'Messages must be between 1 and 1000 characters';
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
