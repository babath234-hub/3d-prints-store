-- LayerCraft 3D: Supabase setup
-- Run this whole file in Supabase Dashboard > SQL Editor > New query.

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  username text not null unique,
  apartment_number text,
  role text not null default 'customer' check (role in ('customer','admin')),
  created_at timestamptz not null default now()
);

create table if not exists public.orders (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete restrict,
  customer_username text not null,
  apartment_number text not null,
  items jsonb not null,
  total numeric(10,2) not null check (total >= 0),
  status text not null default 'New'
    check (status in ('New','Accepted','Printing','Ready','Delivered','Cancelled')),
  cancellation_status text not null default 'none'
    check (cancellation_status in ('none','requested','approved','denied')),
  cancellation_note text,
  admin_note text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.order_status_history (
  id bigint generated always as identity primary key,
  order_id uuid not null references public.orders(id) on delete cascade,
  status text not null,
  note text,
  changed_by uuid references auth.users(id),
  created_at timestamptz not null default now()
);

create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.profiles
    where id = auth.uid() and role = 'admin'
  );
$$;

create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  chosen_username text;
begin
  chosen_username := lower(trim(coalesce(new.raw_user_meta_data->>'username', split_part(new.email, '@', 1))));
  insert into public.profiles (id, username)
  values (new.id, chosen_username);
  return new;
end;
$$;

drop trigger if exists on_auth_user_created_layercraft on auth.users;
create trigger on_auth_user_created_layercraft
after insert on auth.users
for each row execute procedure public.handle_new_user();

alter table public.profiles enable row level security;
alter table public.orders enable row level security;
alter table public.order_status_history enable row level security;

drop policy if exists "Profiles visible to owner or admin" on public.profiles;
create policy "Profiles visible to owner or admin"
on public.profiles for select to authenticated
using (id = auth.uid() or public.is_admin());

drop policy if exists "Customer updates own profile" on public.profiles;
create policy "Customer updates own profile"
on public.profiles for update to authenticated
using (id = auth.uid())
with check (id = auth.uid());

drop policy if exists "Customer creates own order" on public.orders;
create policy "Customer creates own order"
on public.orders for insert to authenticated
with check (user_id = auth.uid());

drop policy if exists "Owner or admin reads orders" on public.orders;
create policy "Owner or admin reads orders"
on public.orders for select to authenticated
using (user_id = auth.uid() or public.is_admin());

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

drop policy if exists "Admin manages orders" on public.orders;
create policy "Admin manages orders"
on public.orders for all to authenticated
using (public.is_admin())
with check (public.is_admin());

-- Admin-only function for changing order status or deciding cancellation.
create or replace function public.admin_update_order(
  p_order_id uuid,
  p_status text default null,
  p_cancellation_status text default null
)
returns void
language plpgsql
security definer
set search_path = public
as $func$
begin
  if not public.is_admin() then
    raise exception 'Admin access required';
  end if;
  update public.orders
  set status = coalesce(p_status, status),
      cancellation_status = coalesce(p_cancellation_status, cancellation_status),
      updated_at = now()
  where id = p_order_id;
end;
$func$;
revoke all on function public.admin_update_order(uuid,text,text) from public, anon;
grant execute on function public.admin_update_order(uuid,text,text) to authenticated;

drop policy if exists "Owner or admin reads status history" on public.order_status_history;
create policy "Owner or admin reads status history"
on public.order_status_history for select to authenticated
using (
  public.is_admin() or exists (
    select 1 from public.orders o
    where o.id = order_id and o.user_id = auth.uid()
  )
);

drop policy if exists "Admin adds status history" on public.order_status_history;
create policy "Admin adds status history"
on public.order_status_history for insert to authenticated
with check (public.is_admin());

grant usage on schema public to authenticated;
grant select on public.profiles to authenticated;
grant update (apartment_number) on public.profiles to authenticated;
grant select, insert on public.orders to authenticated;
grant update (cancellation_status) on public.orders to authenticated;
grant select, insert on public.order_status_history to authenticated;

-- In Supabase Authentication > Sign In / Providers > Email, disable
-- "Confirm email" because this simple username-only site uses an internal
-- placeholder email address and does not collect customer email addresses.
--
-- After creating your own account on the website, run this separately
-- (replace the username with your exact username):
-- update public.profiles set role = 'admin' where username = 'YOUR_USERNAME';


-- Private storage and custom design requests.
create table if not exists public.custom_design_requests (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  customer_username text not null,
  design_name text not null check (char_length(design_name) between 1 and 70),
  description text not null check (char_length(description) between 1 and 1200),
  preferred_color text,
  image_path text,
  model_path text,
  status text not null default 'Pending'
    check (status in ('Pending','Accepted','Declined','Printing','Ready')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.custom_design_requests enable row level security;

drop policy if exists "Customers create own custom requests" on public.custom_design_requests;
create policy "Customers create own custom requests"
on public.custom_design_requests for insert to authenticated
with check (
  user_id = auth.uid()
  and customer_username = (select username from public.profiles where id = auth.uid())
);

drop policy if exists "Customers and admin read custom requests" on public.custom_design_requests;
create policy "Customers and admin read custom requests"
on public.custom_design_requests for select to authenticated
using (user_id = auth.uid() or public.is_admin());

drop policy if exists "Admin updates custom requests" on public.custom_design_requests;
create policy "Admin updates custom requests"
on public.custom_design_requests for update to authenticated
using (public.is_admin()) with check (public.is_admin());

grant select, insert on public.custom_design_requests to authenticated;
grant update (status, updated_at) on public.custom_design_requests to authenticated;

insert into storage.buckets (id, name, public, file_size_limit)
values ('custom-design-files', 'custom-design-files', false, 26214400)
on conflict (id) do update set public = false, file_size_limit = 26214400;

drop policy if exists "Users upload own custom design files" on storage.objects;
create policy "Users upload own custom design files"
on storage.objects for insert to authenticated
with check (
  bucket_id = 'custom-design-files'
  and (storage.foldername(name))[1] = auth.uid()::text
);

drop policy if exists "Owners and admins read custom design files" on storage.objects;
create policy "Owners and admins read custom design files"
on storage.objects for select to authenticated
using (
  bucket_id = 'custom-design-files'
  and (
    (storage.foldername(name))[1] = auth.uid()::text
    or public.is_admin()
  )
);


-- LayerCraft3D loyalty points system.
-- 10 points = SAR 1 discount. One point per 2 purchased items.
-- Mystery Boxes count as 3 items. Points are earned only on first delivery.
alter table public.profiles
  add column if not exists loyalty_points integer not null default 0 check (loyalty_points >= 0),
  add column if not exists loyalty_item_remainder integer not null default 0 check (loyalty_item_remainder in (0,1));

alter table public.orders
  add column if not exists points_redeemed integer not null default 0 check (points_redeemed >= 0),
  add column if not exists discount_amount numeric(10,2) not null default 0 check (discount_amount >= 0),
  add column if not exists points_earned integer not null default 0 check (points_earned >= 0),
  add column if not exists loyalty_awarded_at timestamptz,
  add column if not exists points_refunded_at timestamptz;

create or replace function public.apply_loyalty_redemption()
returns trigger language plpgsql security definer set search_path = public
as $loyalty$
declare available_points integer; discount numeric(10,2);
begin
  if coalesce(new.points_redeemed,0)=0 then new.points_redeemed:=0; new.discount_amount:=0; return new; end if;
  if new.points_redeemed<0 or mod(new.points_redeemed,10)<>0 then raise exception 'Points must be redeemed in multiples of 10.'; end if;
  select loyalty_points into available_points from public.profiles where id=new.user_id for update;
  if available_points is null or new.points_redeemed>available_points then raise exception 'You do not have enough loyalty points.'; end if;
  discount:=new.points_redeemed/10.0;
  if discount>new.total then raise exception 'You cannot redeem more points than the order total allows.'; end if;
  update public.profiles set loyalty_points=loyalty_points-new.points_redeemed where id=new.user_id;
  new.discount_amount:=discount; new.total:=new.total-discount;
  return new;
end;
$loyalty$;

drop trigger if exists apply_loyalty_redemption_before_order on public.orders;
create trigger apply_loyalty_redemption_before_order before insert on public.orders
for each row execute function public.apply_loyalty_redemption();

create or replace function public.admin_update_order(
  p_order_id uuid, p_status text default null, p_cancellation_status text default null
)
returns void language plpgsql security definer set search_path = public
as $func$
declare
  v_order public.orders%rowtype;
  v_item_count integer:=0;
  v_old_remainder integer:=0;
  v_new_points integer:=0;
begin
  if not public.is_admin() then raise exception 'Admin access required'; end if;
  select * into v_order from public.orders where id=p_order_id for update;
  if not found then raise exception 'Order not found.'; end if;

  update public.orders set status=coalesce(p_status,status),
    cancellation_status=coalesce(p_cancellation_status,cancellation_status),updated_at=now()
  where id=p_order_id;

  if coalesce(p_status,v_order.status)='Cancelled' and v_order.points_redeemed>0 and v_order.points_refunded_at is null then
    update public.profiles set loyalty_points=loyalty_points+v_order.points_redeemed where id=v_order.user_id;
    update public.orders set points_refunded_at=now() where id=p_order_id;
  end if;

  if coalesce(p_status,v_order.status)='Delivered' and v_order.loyalty_awarded_at is null then
    select coalesce(sum(greatest(coalesce((item->>'qty')::integer,0),0)
      * case when coalesce((item->>'id')::integer,0)=10 then 3 else 1 end),0)::integer
    into v_item_count from jsonb_array_elements(v_order.items) as item;
    select loyalty_item_remainder into v_old_remainder from public.profiles where id=v_order.user_id for update;
    v_new_points:=floor((coalesce(v_old_remainder,0)+v_item_count)::numeric/2)::integer;
    update public.profiles set loyalty_points=loyalty_points+v_new_points,
      loyalty_item_remainder=mod(coalesce(v_old_remainder,0)+v_item_count,2)
    where id=v_order.user_id;
    update public.orders set points_earned=v_new_points,loyalty_awarded_at=now() where id=p_order_id;
  end if;
end;
$func$;

revoke all on function public.admin_update_order(uuid,text,text) from public,anon;
grant execute on function public.admin_update_order(uuid,text,text) to authenticated;
revoke all on function public.apply_loyalty_redemption() from public,anon,authenticated;
