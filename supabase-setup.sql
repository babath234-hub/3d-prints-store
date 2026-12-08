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
