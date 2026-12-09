-- LayerCraft3D Discount Points system.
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
