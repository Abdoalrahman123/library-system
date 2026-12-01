create or replace function public.deliver_library_copy(p_order_item_id uuid)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_quantity integer;
  v_allocated integer;
  v_delivered integer;
begin
  select quantity, allocated, coalesce(delivered_qty, 0)
    into v_quantity, v_allocated, v_delivered
    from public.order_items
    where id = p_order_item_id
    for update;

  if not found then
    raise exception 'بند الطلب غير موجود';
  end if;
  if v_delivered >= v_quantity then
    raise exception 'تم تسليم كل النسخ المطلوبة';
  end if;
  if v_delivered >= coalesce(v_allocated, 0) then
    raise exception 'لا توجد نسخة جاهزة للتسليم';
  end if;

  update public.order_items
    set delivered_qty = v_delivered + 1
    where id = p_order_item_id;

  return jsonb_build_object(
    'item_id', p_order_item_id,
    'delivered_qty', v_delivered + 1,
    'remaining_qty', greatest(0, v_quantity - v_delivered - 1)
  );
end;
$function$;

revoke all on function public.deliver_library_copy(uuid) from public;
grant execute on function public.deliver_library_copy(uuid) to anon, authenticated;