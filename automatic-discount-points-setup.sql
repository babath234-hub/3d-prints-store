-- LayerCraft3D: allow the trusted checkout Edge Function to redeem points automatically.
-- The Edge Function uses the Supabase service-role key only on the server.
-- Customers still cannot directly edit their Discount Points balance.

create or replace function public.protect_customer_discount_points()
returns trigger
language plpgsql
security definer
set search_path = public
as $protect$
begin
  if coalesce(auth.role(), '') <> 'service_role' and not public.is_admin() then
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

revoke all on function public.protect_customer_discount_points() from public, anon, authenticated;
