-- LayerCraft3D: prevent customers from editing or granting themselves Discount Points.
-- Run this in Supabase SQL Editor. It keeps automatic point awards and redemption working.

-- Only the admin workflow may change a customer's earned balance or item remainder.
create or replace function public.protect_customer_discount_points()
returns trigger
language plpgsql
security definer
set search_path = public
as $protect$
begin
  if not public.is_admin() then
    if new.loyalty_points is distinct from old.loyalty_points
       or new.loyalty_item_remainder is distinct from old.loyalty_item_remainder then
      raise exception 'Discount Points are calculated automatically and cannot be edited.';
    end if;
  end if;
  return new;
end;
$protect$;

drop trigger if exists protect_customer_discount_points on public.profiles;
create trigger protect_customer_discount_points
before update of loyalty_points, loyalty_item_remainder on public.profiles
for each row execute function public.protect_customer_discount_points();

-- Customers cannot edit order point-award records after creation.
-- Point awards are created only by admin_update_order() when an order becomes Delivered.
create or replace function public.protect_order_discount_point_records()
returns trigger
language plpgsql
security definer
set search_path = public
as $protect$
begin
  if tg_op = 'INSERT' then
    -- New orders never arrive with earned points already attached.
    new.points_earned := 0;
    new.loyalty_awarded_at := null;
    new.points_refunded_at := null;
    return new;
  end if;

  if not public.is_admin() then
    if new.points_earned is distinct from old.points_earned
       or new.loyalty_awarded_at is distinct from old.loyalty_awarded_at
       or new.points_refunded_at is distinct from old.points_refunded_at
       or new.points_redeemed is distinct from old.points_redeemed
       or new.discount_amount is distinct from old.discount_amount then
      raise exception 'Discount Point records are managed automatically.';
    end if;
  end if;

  return new;
end;
$protect$;

drop trigger if exists protect_order_discount_point_records on public.orders;
create trigger protect_order_discount_point_records
before insert or update on public.orders
for each row execute function public.protect_order_discount_point_records();

revoke all on function public.protect_customer_discount_points() from public, anon, authenticated;
revoke all on function public.protect_order_discount_point_records() from public, anon, authenticated;
