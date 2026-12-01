alter table public.order_items
  add column printed_qty integer not null default 0;
alter table public.order_items
  add constraint order_items_printed_qty_check
  check (printed_qty >= 0 and printed_qty <= quantity);

alter table public.orders
  add column balance_returned_amount numeric not null default 0;
alter table public.orders
  add column balance_returned_at timestamptz;
alter table public.orders
  add constraint orders_balance_returned_amount_check
  check (balance_returned_amount >= 0);

create or replace function public.mark_library_copy_printed(p_order_item_id uuid)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_item public.order_items%rowtype;
  v_production jsonb := null;
begin
  select * into v_item
  from public.order_items
  where id = p_order_item_id
  for update;

  if not found then
    raise exception 'بند الطلب غير موجود';
  end if;
  if coalesce(v_item.printed_qty, 0) >= coalesce(v_item.quantity, 0) then
    raise exception 'تم تسجيل طباعة كل النسخ المطلوبة';
  end if;

  if coalesce(v_item.missing, 0) > 0 then
    v_production := public.mark_book_made(p_order_item_id);
  end if;

  update public.order_items
    set printed_qty = coalesce(printed_qty, 0) + 1
    where id = p_order_item_id
    returning * into v_item;

  return jsonb_build_object(
    'item_id', v_item.id,
    'printed_qty', v_item.printed_qty,
    'quantity', v_item.quantity,
    'allocated', v_item.allocated,
    'missing', v_item.missing,
    'production', v_production
  );
end;
$function$;

create or replace function public.return_library_balance(p_order_id uuid)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_order_no bigint;
  v_paid numeric;
  v_already_returned numeric;
  v_delivered_value numeric;
  v_credit numeric;
  v_item_count integer;
  v_incomplete_count integer;
begin
  select order_no, coalesce(paid, 0), coalesce(balance_returned_amount, 0)
    into v_order_no, v_paid, v_already_returned
    from public.orders
    where id = p_order_id
    for update;

  if not found then
    raise exception 'الطلب غير موجود';
  end if;

  select count(*),
         count(*) filter (where coalesce(delivered_qty, 0) < coalesce(quantity, 0)),
         coalesce(sum(least(coalesce(delivered_qty, 0), coalesce(quantity, 0)) * coalesce(unit_price, 0)), 0)
    into v_item_count, v_incomplete_count, v_delivered_value
    from public.order_items
    where order_id = p_order_id;

  if v_item_count = 0 or v_incomplete_count > 0 then
    raise exception 'يمكن تسجيل استلام باقي المبلغ بعد تسليم كل النسخ';
  end if;

  v_credit := greatest(0, v_paid - v_already_returned - v_delivered_value);
  if v_credit <= 0 then
    raise exception 'لا يوجد مبلغ متبقٍ للعميل';
  end if;

  update public.orders
    set balance_returned_amount = coalesce(balance_returned_amount, 0) + v_credit,
        balance_returned_at = now(),
        updated_at = now()
    where id = p_order_id;

  return jsonb_build_object(
    'order_no', v_order_no,
    'returned_now', v_credit,
    'returned_total', v_already_returned + v_credit
  );
end;
$function$;

revoke all on function public.mark_library_copy_printed(uuid) from public;
grant execute on function public.mark_library_copy_printed(uuid) to anon, authenticated;
revoke all on function public.return_library_balance(uuid) from public;
grant execute on function public.return_library_balance(uuid) to anon, authenticated;