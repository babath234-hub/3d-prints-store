-- LayerCraft3D: one-time 5-Discount-Point Surprise Gift
-- Run this once in Supabase SQL Editor after the matching index.html is deployed.
-- Customers can claim once after their balance reaches 5 points.
-- The assigned gift is randomly selected from the small, low-cost shop items.

alter table public.profiles
  add column if not exists first_gift_claimed_at timestamptz;

create table if not exists public.discount_points_gift_claims (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null unique references public.profiles(id) on delete cascade,
  gift_name text not null,
  claimed_at timestamptz not null default now()
);

alter table public.discount_points_gift_claims enable row level security;

drop policy if exists "Customers and admins can view surprise gift claims" on public.discount_points_gift_claims;
create policy "Customers and admins can view surprise gift claims"
on public.discount_points_gift_claims
for select
to authenticated
using (auth.uid() = user_id or public.is_admin());

revoke all on public.discount_points_gift_claims from anon, public;
grant select on public.discount_points_gift_claims to authenticated;

create or replace function public.claim_first_discount_points_gift()
returns text
language plpgsql
security definer
set search_path = public
as $gift$
declare
  v_user_id uuid := auth.uid();
  v_points integer;
  v_claimed_at timestamptz;
  v_gift_name text;
begin
  if v_user_id is null then
    raise exception 'Please log in before claiming your gift.';
  end if;

  select loyalty_points, first_gift_claimed_at
    into v_points, v_claimed_at
  from public.profiles
  where id = v_user_id
  for update;

  if not found then
    raise exception 'Your customer profile could not be found.';
  end if;

  if v_claimed_at is not null then
    raise exception 'You have already claimed your one-time surprise gift.';
  end if;

  if coalesce(v_points, 0) < 5 then
    raise exception 'You need at least 5 Discount Points to claim this gift.';
  end if;

  select gift_name into v_gift_name
  from (values
    ('Mini Fidget Spinner'),
    ('Mini Turtle'),
    ('Star Keychain'),
    ('Heart Keychain'),
    ('Clicky Fidget')
  ) as eligible_gifts(gift_name)
  order by random()
  limit 1;

  insert into public.discount_points_gift_claims(user_id, gift_name)
  values (v_user_id, v_gift_name);

  update public.profiles
  set first_gift_claimed_at = now()
  where id = v_user_id;

  return v_gift_name;
end;
$gift$;

revoke all on function public.claim_first_discount_points_gift() from public, anon;
grant execute on function public.claim_first_discount_points_gift() to authenticated;
