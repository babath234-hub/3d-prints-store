-- LayerCraft 3D: Moyasar payment fields
-- Run this once in Supabase Dashboard > SQL Editor.
-- Existing orders are marked unpaid/unknown; this does not falsely mark old orders as paid.

alter table public.orders
  add column if not exists payment_method text not null default 'unknown';

alter table public.orders
  add column if not exists payment_status text not null default 'unpaid';

alter table public.orders
  add column if not exists moyasar_payment_id text;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'orders_payment_method_check'
      and conrelid = 'public.orders'::regclass
  ) then
    alter table public.orders
      add constraint orders_payment_method_check
      check (payment_method in ('unknown', 'moyasar', 'bank_transfer', 'cash_on_delivery'));
  end if;

  if not exists (
    select 1 from pg_constraint
    where conname = 'orders_payment_status_check'
      and conrelid = 'public.orders'::regclass
  ) then
    alter table public.orders
      add constraint orders_payment_status_check
      check (payment_status in ('unpaid', 'pending', 'paid', 'failed', 'refunded'));
  end if;
end $$;

create unique index if not exists orders_moyasar_payment_id_unique
  on public.orders (moyasar_payment_id)
  where moyasar_payment_id is not null;
