set local lock_timeout='4s';
alter table public.books add column term smallint not null default 1 check(term in (1,2));
alter table public.books alter column term set default 2;
create unique index books_term_name_normalized on public.books(term,lower(trim(name)));
alter table public.books drop constraint books_name_key;
drop index public.ux_books_name_normalized;
alter table public.books add constraint books_term_name_key unique(term,name);
create policy new_books_second_term on public.books as restrictive for insert to authenticated with check (term=2);
CREATE OR REPLACE FUNCTION public.delete_library_order(p_order_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  old_item record;
  v_restore integer;
begin
  if auth.uid() is null or not public.is_admin() then raise exception 'الحذف للمدير فقط'; end if;

  if not exists(select 1 from public.orders where id=p_order_id) then
    raise exception 'الطلب غير موجود';
  end if;

  if exists(
    select 1 from public.order_items
    where order_id=p_order_id and coalesce(delivered_qty,0)>0
  ) then
    raise exception 'لا يمكن حذف طلب تم تسليم أي نسخة منه. استخدم التعديل لتصحيح الكميات.';
  end if;

  for old_item in
    select allocated,book_id
    from public.order_items
    where order_id=p_order_id
    for update
  loop
    v_restore:=greatest(coalesce(old_item.allocated,0),0);
    if v_restore>0 then
      update public.books
      set stock=coalesce(stock,0)+v_restore,updated_at=now()
      where id=old_item.book_id;
    end if;
  end loop;

  delete from public.orders where id=p_order_id;
end;
$function$
;
CREATE OR REPLACE FUNCTION public.delete_library_book(p_book_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_name text;
  v_item_count integer;
begin
  if auth.uid() is null or not public.is_admin() then raise exception 'الحذف للمدير فقط'; end if;

  select name into v_name from public.books where id=p_book_id for update;
  if v_name is null then raise exception 'الكتاب غير موجود'; end if;
  select count(*) into v_item_count from public.order_items where book_id=p_book_id;
  if v_item_count > 0 then
    raise exception 'لا يمكن مسح الكتاب لأنه مرتبط بطلبات محفوظة';
  end if;
  delete from public.books where id=p_book_id;
end;
$function$
;
CREATE OR REPLACE FUNCTION public.save_library_book(p_book_id uuid, p_name text, p_stock integer, p_price numeric)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_id uuid; old_stock integer; delta integer; available integer; used_total integer := 0; take integer; x record;
begin
  if auth.uid() is null or coalesce(public.app_role(),'') not in ('staff','admin') then raise exception 'الحساب غير مفعّل'; end if;
  if trim(coalesce(p_name,''))='' then raise exception 'اسم الكتاب مطلوب'; end if;
  if coalesce(p_stock,0)<0 then raise exception 'الكمية غير صحيحة'; end if;
  if coalesce(p_price,0)<0 then raise exception 'السعر غير صحيح'; end if;
  if p_book_id is null then
    if not public.is_admin() then raise exception 'إضافة كتاب جديد للمدير فقط'; end if;
    insert into public.books(name,stock,price) values(trim(p_name),p_stock,p_price) returning id into v_id;
    return v_id;
  end if;
  select id,stock into v_id,old_stock from public.books where id=p_book_id for update;
  if v_id is null then raise exception 'الكتاب غير موجود'; end if;
  update public.books set name=trim(p_name),stock=p_stock,price=p_price,updated_at=now() where id=v_id;
  delta := p_stock-old_stock;
  if delta>0 then
    available := delta;
    for x in select id,missing from public.order_items where book_id=v_id and missing>0 order by created_at asc for update loop
      exit when available<=0;
      take := least(available,x.missing);
      update public.order_items set allocated=allocated+take,missing=missing-take where id=x.id;
      available := available-take;
      used_total := used_total+take;
    end loop;
    if used_total>0 then update public.books set stock=greatest(stock-used_total,0),updated_at=now() where id=v_id; end if;
  end if;
  return v_id;
end;
$function$
;
CREATE OR REPLACE FUNCTION public.save_library_order_v3(p_order_id uuid, p_customer_name text, p_paid numeric, p_notes text, p_items jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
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
    insert into public.orders(customer_name,paid,notes)
    values(trim(p_customer_name),v_new_paid,p_notes)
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
CREATE OR REPLACE FUNCTION public.save_print_order(p_order_id uuid, p_customer_name text, p_paid numeric, p_notes text, p_items jsonb, p_expected_total numeric, p_version timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target public.orders%rowtype;
  existing public.order_items%rowtype;
  old_paid numeric:=0;
  line jsonb;
  spec jsonb;
  unit numeric(12,2);
  qty int;
  total numeric:=0;
  line_id uuid;
  kept uuid[]:='{}';
  position_no integer:=0;
begin
  if auth.uid() is null or coalesce(public.app_role(),'') not in ('staff','admin') then raise exception 'الحساب غير مفعّل'; end if;
  if nullif(btrim(p_customer_name),'') is null or p_paid is null or p_paid<0 or p_paid>=10000000000 or round(p_paid,2)<>p_paid
    then raise exception 'راجع اسم العميل والمدفوع'; end if;
  if p_items is null or jsonb_typeof(p_items)<>'array' or jsonb_array_length(p_items) not between 1 and 500
    then raise exception 'عدد البنود المسموح من ١ إلى ٥٠٠'; end if;
  if p_order_id is null then
    insert into public.orders(customer_name,paid,notes,created_by)
      values(btrim(p_customer_name),p_paid,p_notes,auth.uid()) returning * into target;
  else
    select * into target from public.orders where id=p_order_id for update;
    if not found then raise exception 'الطلب غير موجود'; end if;
    if p_version is distinct from target.updated_at then raise exception 'تم تحديث الطلب. افتحه مرة أخرى قبل التعديل'; end if;
    if p_paid<target.paid then raise exception 'لا يمكن تخفيض المدفوع من تعديل الطلب'; end if;
    old_paid:=target.paid;
    perform 1 from public.order_items where order_id=target.id order by id for update;
    if not found or exists(select from public.order_items where order_id=target.id and print_spec is null)
       then raise exception 'هذا ليس طلب طباعة ملفات'; end if;
    update public.orders set customer_name=btrim(p_customer_name),paid=p_paid,notes=p_notes,updated_at=now()
      where id=target.id returning * into target;
  end if;
  for line in select value from jsonb_array_elements(p_items) loop
    position_no:=position_no+1;
    qty:=(line->>'copies')::int;
    if qty is null or qty not between 1 and 100000 then raise exception 'عدد النسخ غير صحيح'; end if;
    spec:=line->'spec';
    unit:=public.print_copy_price(spec);
    spec:=jsonb_build_object('label',spec->>'label','kind',spec->>'kind','pages',(spec->>'pages')::int,
      'range',spec->>'range','size',spec->>'size','color',spec->>'color','sides',(spec->>'sides')::int,
      'nup',(spec->>'nup')::int,'basis',spec->>'basis','rate',(spec->>'rate')::numeric,'position',position_no);
    total:=total+qty*unit;
    line_id:=(line->>'id')::uuid;
    if line_id is null then
      insert into public.order_items(order_id,quantity,unit_price,allocated,missing,printed_qty,delivered_qty,print_spec)
        values(target.id,qty,unit,qty,0,0,0,spec) returning id into line_id;
    else
      select * into existing from public.order_items where order_id=target.id and id=line_id and print_spec is not null;
      if not found or line_id=any(kept) then raise exception 'بند غير صالح أو مكرر'; end if;
      if greatest(existing.delivered_qty,existing.printed_qty)>0 and
         (greatest(existing.delivered_qty,existing.printed_qty)>qty or (existing.print_spec-'position')<>(spec-'position'))
        then raise exception 'لا يمكن تغيير إعدادات نسخة تمت طباعتها أو تسليمها'; end if;
      update public.order_items set print_spec=spec,quantity=qty,allocated=qty,unit_price=unit where id=line_id;
    end if;
    kept:=array_append(kept,line_id);
  end loop;
  if total is distinct from p_expected_total or total>=10000000000 then raise exception 'راجع الإجمالي قبل الحفظ'; end if;
  if exists(select from public.order_items where order_id=target.id and not(id=any(kept)) and greatest(delivered_qty,printed_qty)>0)
    then raise exception 'لا يمكن حذف بند تمت طباعته أو تسليمه'; end if;
  if not public.is_admin() and exists(select from public.order_items where order_id=target.id and not(id=any(kept)))
    then raise exception 'حذف بند محفوظ للمدير فقط'; end if;
  delete from public.order_items where order_id=target.id and not(id=any(kept));
  if p_paid>old_paid then
    insert into public.payments(order_id,amount) values(target.id,p_paid-old_paid);
  end if;
  return jsonb_build_object('id',target.id,'order_no',target.order_no,'total',total,'updated_at',target.updated_at);
end;
$function$
;
revoke execute on function public.delete_library_book(uuid),public.delete_library_order(uuid),public.save_library_book(uuid,text,integer,numeric),public.save_library_order_v3(uuid,text,numeric,text,jsonb) from public,anon;
grant execute on function public.delete_library_book(uuid),public.delete_library_order(uuid),public.save_library_book(uuid,text,integer,numeric),public.save_library_order_v3(uuid,text,numeric,text,jsonb) to authenticated;
