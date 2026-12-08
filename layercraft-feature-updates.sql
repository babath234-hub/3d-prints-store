-- LayerCraft 3D feature updates: offline payment, 24-hour cancellation, and restricted chat.
-- Run this entire file in Supabase Dashboard > SQL Editor > New query.

-- Offline payment at delivery or collection.
alter table public.orders
  add column if not exists payment_method text not null default 'unknown';
alter table public.orders
  add column if not exists payment_status text not null default 'unpaid';
alter table public.orders
  add column if not exists moyasar_payment_id text;

alter table public.orders drop constraint if exists orders_payment_method_check;
alter table public.orders add constraint orders_payment_method_check
  check (payment_method in ('unknown','moyasar','bank_transfer','cash_on_delivery'));

-- Customers may request cancellation only during the first 24 hours.
drop policy if exists "Customer requests cancellation" on public.orders;
create policy "Customer requests cancellation"
on public.orders for update to authenticated
using (
  user_id = auth.uid()
  and status not in ('Delivered','Cancelled')
  and created_at > now() - interval '24 hours'
  and cancellation_status = 'none'
)
with check (
  user_id = auth.uid()
  and cancellation_status = 'requested'
  and status not in ('Delivered','Cancelled')
  and created_at > now() - interval '24 hours'
);

-- Admin-controlled chat restrictions.
create table if not exists public.chat_restrictions (
  user_id uuid primary key references auth.users(id) on delete cascade,
  restricted boolean not null default true,
  updated_by uuid references auth.users(id),
  updated_at timestamptz not null default now()
);
alter table public.chat_restrictions enable row level security;

drop policy if exists "Users read own chat restriction" on public.chat_restrictions;
create policy "Users read own chat restriction"
on public.chat_restrictions for select to authenticated
using (user_id = auth.uid() or public.is_admin());

drop policy if exists "Admins create chat restrictions" on public.chat_restrictions;
create policy "Admins create chat restrictions"
on public.chat_restrictions for insert to authenticated
with check (public.is_admin() and updated_by = auth.uid());

drop policy if exists "Admins update chat restrictions" on public.chat_restrictions;
create policy "Admins update chat restrictions"
on public.chat_restrictions for update to authenticated
using (public.is_admin())
with check (public.is_admin() and updated_by = auth.uid());

grant select, insert, update on public.chat_restrictions to authenticated;

-- A restricted user's private replies must point to an incoming message.
alter table public.chat_messages
  add column if not exists reply_to_id bigint references public.chat_messages(id) on delete set null;

create or replace function public.enforce_restricted_chat()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  sender_is_restricted boolean := false;
  target_role text;
  is_valid_reply boolean := false;
begin
  select coalesce((
    select r.restricted from public.chat_restrictions r where r.user_id = new.sender_id
  ), false) into sender_is_restricted;

  if not sender_is_restricted or public.is_admin() then
    return new;
  end if;

  -- Restricted users may always contact the admin privately.
  if new.recipient_id is not null then
    select p.role into target_role
    from public.profiles p
    where p.id = new.recipient_id;

    if target_role = 'admin' then
      return new;
    end if;
  else
    raise exception 'Restricted accounts cannot post in Global Chat';
  end if;

  if new.reply_to_id is null then
    raise exception 'Restricted accounts can only reply to an incoming private message';
  end if;

  if new.body not in (
    'ok','yes','no','maybe','I don''t know','I know',
    'Thanks','Please explain','Can you help?','I agree','I disagree',
    'I understand','Not sure','What do you mean?','Can you repeat that?',
    'I will check','No problem','Sorry','Please wait','Good idea',
    'That''s correct','I have a question'
  ) then
    raise exception 'Choose one of the preset replies';
  end if;

  select exists (
    select 1
    from public.chat_messages parent
    where parent.id = new.reply_to_id
      and parent.sender_id = new.recipient_id
      and parent.recipient_id = new.sender_id
  ) into is_valid_reply;

  if not is_valid_reply then
    raise exception 'You can only reply to a message sent to you by this user';
  end if;

  return new;
end;
$$;

drop trigger if exists chat_enforce_restriction_before_insert on public.chat_messages;
create trigger chat_enforce_restriction_before_insert
before insert on public.chat_messages
for each row execute function public.enforce_restricted_chat();

-- Keep message deletion admin-only.
drop policy if exists "Authors or admins delete chat messages" on public.chat_messages;
drop policy if exists "Admins only delete chat messages" on public.chat_messages;
create policy "Admins only delete chat messages"
on public.chat_messages for delete to authenticated
using (public.is_admin());

