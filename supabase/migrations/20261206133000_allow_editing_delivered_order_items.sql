-- Permit removing or reducing order lines after delivery.
-- Only un-delivered allocations are returned to stock; paid/payment history remains attached to the order.
do $migration$
declare
  v_def text;
begin
  select pg_get_functiondef('public.save_library_order_v3(uuid,text,numeric,text,jsonb)'::regprocedure) into v_def;

  if position($guard$    for old_item in select oi.book_id,coalesce(oi.delivered_qty,0) delivered_qty,b.name from public.order_items oi join public.books b on b.id=oi.book_id where oi.order_id=v_order_id and coalesce(oi.delivered_qty,0)>0 loop
      v_seen:=false; v_qty:=0;
      for v_item in select value from jsonb_array_elements(p_items) loop
        v_book_id:=nullif(v_item->>'book_id','')::uuid;
        if v_book_id=old_item.book_id then
          v_seen:=true; v_qty:=greatest(coalesce((v_item->>'quantity')::integer,1),1); exit;
        elsif v_book_id is null and lower(trim(coalesce(v_item->>'name','')))=lower(trim(old_item.name)) then
          v_seen:=true; v_qty:=greatest(coalesce((v_item->>'quantity')::integer,1),1); exit;
        end if;
      end loop;
      if not v_seen or v_qty<old_item.delivered_qty then
        raise exception 'لا يمكن حذف أو تقليل كتاب تم تسليمه. الكتاب يجب أن يظل في الطلب بكمية لا تقل عن الكمية المسلّمة: %',old_item.name;
      end if;
    end loop;
$guard$ in v_def)=0 then
    raise exception 'Expected delivered-item guard was not found';
  end if;
  v_def:=replace(v_def,$guard$    for old_item in select oi.book_id,coalesce(oi.delivered_qty,0) delivered_qty,b.name from public.order_items oi join public.books b on b.id=oi.book_id where oi.order_id=v_order_id and coalesce(oi.delivered_qty,0)>0 loop
      v_seen:=false; v_qty:=0;
      for v_item in select value from jsonb_array_elements(p_items) loop
        v_book_id:=nullif(v_item->>'book_id','')::uuid;
        if v_book_id=old_item.book_id then
          v_seen:=true; v_qty:=greatest(coalesce((v_item->>'quantity')::integer,1),1); exit;
        elsif v_book_id is null and lower(trim(coalesce(v_item->>'name','')))=lower(trim(old_item.name)) then
          v_seen:=true; v_qty:=greatest(coalesce((v_item->>'quantity')::integer,1),1); exit;
        end if;
      end loop;
      if not v_seen or v_qty<old_item.delivered_qty then
        raise exception 'لا يمكن حذف أو تقليل كتاب تم تسليمه. الكتاب يجب أن يظل في الطلب بكمية لا تقل عن الكمية المسلّمة: %',old_item.name;
      end if;
    end loop;
$guard$,'');

  if position($guard$  if jsonb_array_length(p_items)=0 and exists(select 1 from _library_old_delivery_v3 where delivered_qty>0) then raise exception 'يجب الإبقاء على النسخ التي تم تسليمها بالفعل'; end if;
$guard$ in v_def)=0 then
    raise exception 'Expected empty-order guard was not found';
  end if;
  v_def:=replace(v_def,$guard$  if jsonb_array_length(p_items)=0 and exists(select 1 from _library_old_delivery_v3 where delivered_qty>0) then raise exception 'يجب الإبقاء على النسخ التي تم تسليمها بالفعل'; end if;
$guard$,'');

  if position($guard$    if v_qty<v_old_delivered then raise exception 'كمية الكتاب أقل من الكمية التي تم تسليمها بالفعل'; end if;
$guard$ in v_def)=0 then
    raise exception 'Expected quantity guard was not found';
  end if;
  v_def:=replace(v_def,$guard$    if v_qty<v_old_delivered then raise exception 'كمية الكتاب أقل من الكمية التي تم تسليمها بالفعل'; end if;
$guard$,$replacement$
    v_old_delivered:=least(v_old_delivered,v_qty);
    v_old_printed:=least(v_old_printed,v_qty);
$replacement$);

  execute v_def;
end
$migration$;
