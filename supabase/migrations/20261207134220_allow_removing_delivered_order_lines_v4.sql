-- Allow reducing or removing order lines, including those with delivered copies.
-- Only allocated-but-undelivered copies are returned to stock; payments are preserved.
do $migration$
declare v_def text;
begin
  select pg_get_functiondef('public.save_library_order_v3(uuid,text,numeric,text,jsonb)'::regprocedure) into v_def;
  if position($g$  if p_items is null or jsonb_typeof(p_items)<>'array' or jsonb_array_length(p_items)=0 then
    raise exception 'أضف كتابًا واحدًا على الأقل';
  end if;
$g$ in v_def)=0 then raise exception 'Expected input guard not found'; end if;
  v_def:=replace(v_def,$g$  if p_items is null or jsonb_typeof(p_items)<>'array' or jsonb_array_length(p_items)=0 then
    raise exception 'أضف كتابًا واحدًا على الأقل';
  end if;
$g$,$g$  if p_items is null or jsonb_typeof(p_items)<>'array' then
    raise exception 'قائمة الكتب غير صحيحة';
  end if;
  if p_order_id is null and jsonb_array_length(p_items)=0 then
    raise exception 'أضف كتابًا واحدًا على الأقل';
  end if;
$g$);
  if position($g$      if v_old_delivered is not null and v_qty < v_old_delivered then
        raise exception 'لا يمكن تقليل كمية «%» إلى % لأنها تحتوي على % نسخة تم تسليمها بالفعل',
          v_name,v_qty,v_old_delivered;
      end if;
$g$ in v_def)=0 then raise exception 'Expected delivered quantity guard not found'; end if;
  v_def:=replace(v_def,$g$      if v_old_delivered is not null and v_qty < v_old_delivered then
        raise exception 'لا يمكن تقليل كمية «%» إلى % لأنها تحتوي على % نسخة تم تسليمها بالفعل',
          v_name,v_qty,v_old_delivered;
      end if;
$g$,'');
  if position($g$  -- A delivered item cannot be removed from the order.
  if p_order_id is not null then
    for v_old in select o.book_id,o.delivered_qty from _library_old_v4 o loop
      if v_old.delivered_qty>0 and not exists(
        select 1 from _library_input_v4 i where i.book_id=v_old.book_id
      ) then
        raise exception 'لا يمكن حذف «%» من الطلب لأنه تم تسليم % نسخة منه',
          (select name from public.books where id=v_old.book_id),v_old.delivered_qty;
      end if;
    end loop;
  end if;
$g$ in v_def)=0 then raise exception 'Expected delivered line deletion guard not found'; end if;
  v_def:=replace(v_def,$g$  -- A delivered item cannot be removed from the order.
  if p_order_id is not null then
    for v_old in select o.book_id,o.delivered_qty from _library_old_v4 o loop
      if v_old.delivered_qty>0 and not exists(
        select 1 from _library_input_v4 i where i.book_id=v_old.book_id
      ) then
        raise exception 'لا يمكن حذف «%» من الطلب لأنه تم تسليم % نسخة منه',
          (select name from public.books where id=v_old.book_id),v_old.delivered_qty;
      end if;
    end loop;
  end if;
$g$,'');
  if position($g$    v_old_delivered:=coalesce(v_old_delivered,0);
    v_old_printed:=coalesce(v_old_printed,0);
$g$ in v_def)=0 then raise exception 'Expected delivery counters not found'; end if;
  v_def:=replace(v_def,$g$    v_old_delivered:=coalesce(v_old_delivered,0);
    v_old_printed:=coalesce(v_old_printed,0);
$g$,$g$    v_old_delivered:=least(coalesce(v_old_delivered,0),v_input.qty);
    v_old_printed:=least(coalesce(v_old_printed,0),v_input.qty);
$g$);
  execute v_def;
end
$migration$;