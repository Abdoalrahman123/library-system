set local lock_timeout='4s';
CREATE OR REPLACE FUNCTION public.save_library_order_v3(p_order_id uuid, p_customer_name text, p_paid numeric, p_notes text, p_items jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_term smallint;
  v_order_id uuid;
  v_order_no bigint;
  v_item jsonb;
  v_book public.books%rowtype;
  v_book_id uuid;
  v_qty integer;
  v_old_paid numeric:=0;
  v_new_paid numeric:=0;
  v_delta numeric:=0;
  v_old record;
  v_input record;
  v_reserved integer;
  v_allocated integer;
  v_missing integer;
  v_old_delivered integer:=0;
  v_old_printed integer:=0;
  v_old_price numeric;
  v_name text;
  v_matched_name text;
begin
  if auth.uid() is null or coalesce(public.app_role(),'') not in ('staff','admin') then raise exception 'الحساب غير مفعّل'; end if;

  if trim(coalesce(p_customer_name,''))='' then raise exception 'اسم العميل مطلوب'; end if;
  if coalesce(p_paid,0)<0 then raise exception 'المدفوع غير صحيح'; end if;
  if p_items is null or jsonb_typeof(p_items)<>'array' then
    raise exception 'قائمة الكتب غير صحيحة';
  end if;
  if p_order_id is null and jsonb_array_length(p_items)=0 then
    raise exception 'أضف كتابًا واحدًا على الأقل';
  end if;

  create temp table if not exists _library_input_v4(
    book_id uuid primary key,
    name text not null,
    qty integer not null
  ) on commit drop;
  truncate _library_input_v4;

  create temp table if not exists _library_old_v4(
    book_id uuid primary key,
    delivered_qty integer not null,
    printed_qty integer not null,
    allocated integer not null,
    unit_price numeric
  ) on commit drop;
  truncate _library_old_v4;

  if p_order_id is not null then
    select id,order_no,coalesce(paid,0)
      into v_order_id,v_order_no,v_old_paid
    from public.orders where id=p_order_id for update;

    if v_order_id is null then raise exception 'الطلب غير موجود'; end if;

    insert into _library_old_v4(book_id,delivered_qty,printed_qty,allocated,unit_price)
      select book_id,coalesce(delivered_qty,0),coalesce(printed_qty,0),
             coalesce(allocated,0),unit_price
      from public.order_items
      where order_id=v_order_id;

    -- Validate paid and delivered quantities before mutating anything.
    v_new_paid:=coalesce(p_paid,0);
    v_delta:=v_new_paid-v_old_paid;
    if v_delta<0 then
      raise exception 'لا يمكن تقليل المدفوع من تعديل الطلب. استخدم إضافة دفعة أو عملية رد منفصلة.';
    end if;
  else
    v_new_paid:=coalesce(p_paid,0);
  end if;

  -- Normalize duplicate book lines and create missing catalog books.
  for v_item in select value from jsonb_array_elements(p_items) loop
    v_name:=trim(coalesce(v_item->>'name',''));
    if v_name='' and nullif(v_item->>'book_id','') is null then
      raise exception 'اسم الكتاب مطلوب';
    end if;

    v_book_id:=nullif(v_item->>'book_id','')::uuid;

    if v_book_id is null then
      select id,name into v_book_id,v_matched_name
      from public.books
      where lower(trim(name))=lower(v_name)
        and (select count(*) from public.books where lower(trim(name))=lower(v_name))=1
      limit 1;

      if v_book_id is null then
        raise exception 'الكتاب «%» غير موجود في المخزن. أضفه وحدد سعره قبل حفظ الطلب.',v_name;
      else
        v_name:=v_matched_name;
      end if;
    else
      select id,name into v_book_id,v_name
      from public.books where id=v_book_id for update;
      if v_book_id is null then raise exception 'الكتاب غير موجود'; end if;
    end if;

    v_qty:=greatest(coalesce((v_item->>'quantity')::integer,1),1);

    if p_order_id is not null then
      select delivered_qty into v_old_delivered
      from _library_old_v4 where book_id=v_book_id;

    end if;

    insert into _library_input_v4(book_id,name,qty)
    values(v_book_id,v_name,v_qty)
    on conflict(book_id) do update set qty=_library_input_v4.qty+excluded.qty;
  end loop;


  if p_order_id is null then
    -- Older clients omit the term. Always verify against actual catalog IDs.
    select min(b.term) into v_term
    from _library_input_v4 i join public.books b on b.id=i.book_id
    having count(distinct b.term)=1;
    if v_term is null or exists (
      select 1 from jsonb_array_elements(p_items) as j(item)
      where j.item ? 'term' and (j.item->>'term') is distinct from v_term::text
    ) then
      raise exception 'اختار كتب من نفس ترم الطلب فقط';
    end if;
    insert into public.orders(customer_name,paid,notes,term)
    values(trim(p_customer_name),v_new_paid,p_notes,v_term)
    returning id,order_no into v_order_id,v_order_no;

    if v_new_paid>0 then
      insert into public.payments(order_id,amount) values(v_order_id,v_new_paid);
    end if;
  else
    if not public.is_admin() and exists(
      select from _library_old_v4 old where not exists(select from _library_input_v4 i where i.book_id=old.book_id)
    ) then raise exception 'حذف بند محفوظ للمدير فقط'; end if;
    -- Return all not-yet-delivered allocations to free stock.
    for v_old in
      select book_id,greatest(allocated-delivered_qty,0) return_qty
      from _library_old_v4
    loop
      if v_old.return_qty>0 then
        update public.books
        set stock=coalesce(stock,0)+v_old.return_qty,updated_at=now()
        where id=v_old.book_id;
      end if;
    end loop;

    if v_delta>0 then
      insert into public.payments(order_id,amount) values(v_order_id,v_delta);
    end if;

    delete from public.order_items where order_id=v_order_id;

    update public.orders
    set customer_name=trim(p_customer_name),
        paid=v_new_paid,
        notes=p_notes,
        updated_at=now()
    where id=v_order_id;
  end if;

  -- Recreate each normalized line using the current free stock.
  for v_input in select * from _library_input_v4 order by name loop
    select * into v_book from public.books where id=v_input.book_id for update;

    select coalesce(delivered_qty,0),coalesce(printed_qty,0),unit_price
      into v_old_delivered,v_old_printed,v_old_price
    from _library_old_v4
    where book_id=v_input.book_id;

    v_old_delivered:=least(coalesce(v_old_delivered,0),v_input.qty);
    v_old_printed:=least(coalesce(v_old_printed,0),v_input.qty);

    v_reserved:=least(
      greatest(coalesce(v_book.stock,0),0),
      greatest(v_input.qty-v_old_delivered,0)
    );
    v_allocated:=v_old_delivered+v_reserved;
    v_missing:=greatest(v_input.qty-v_allocated,0);

    if v_reserved>0 then
      update public.books
      set stock=greatest(coalesce(stock,0)-v_reserved,0),updated_at=now()
      where id=v_input.book_id;
    end if;

    insert into public.order_items(
      order_id,book_id,quantity,unit_price,allocated,missing,delivered_qty,printed_qty
    )
    values(
      v_order_id,
      v_input.book_id,
      v_input.qty,
      case when v_old_delivered>0 then coalesce(v_old_price,v_book.price,0)
           else coalesce(v_book.price,0) end,
      v_allocated,
      v_missing,
      least(v_old_delivered,v_input.qty),
      least(v_old_printed,v_input.qty)
    );
  end loop;

  return jsonb_build_object(
    'id',v_order_id,
    'order_no',v_order_no,
    'paid',v_new_paid
  );
end;
$function$
;
