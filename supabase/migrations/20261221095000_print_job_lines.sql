-- One print line represents a number of complete document copies.
-- Keep the same receipt, payment, delivery and employee reporting path as books.
alter table public.order_items add column print_spec jsonb;
alter table public.order_items alter column book_id drop not null;
alter table public.order_items add constraint order_item_source check (
 (book_id is not null and print_spec is null) or
 (book_id is null and print_spec is not null and jsonb_typeof(print_spec)='object'
    and allocated=quantity and missing=0)
);

create table public.print_rates (
  code text primary key check (code ~ '^(A3|A4|A5)-(bw|color)-(1|2)$'),
  basis text not null check (basis in ('face','sheet')),
  rate numeric(10,2) not null check (rate>0 and rate<100000000)
);
alter table public.print_rates enable row level security;
revoke all on public.print_rates from public,anon,authenticated;
grant select,insert,update on public.print_rates to authenticated;
create policy read_print_prices on public.print_rates for select to authenticated
  using ((select public.app_role()) in ('admin','staff'));
create policy insert_print_prices on public.print_rates for insert to authenticated
  with check ((select public.app_role())='admin');
create policy edit_print_prices on public.print_rates for update to authenticated
  using ((select public.app_role())='admin') with check ((select public.app_role())='admin');

-- Canonical page ranges are ascending and non-overlapping. Price one complete copy
-- before multiplying, so two odd-length duplex copies never share a sheet.
create function public.print_copy_price(p_spec jsonb)
returns numeric language plpgsql immutable security invoker set search_path='' as $$
declare
  n integer := (p_spec->>'pages')::integer;
  sides integer := (p_spec->>'sides')::integer;
  nup integer := (p_spec->>'nup')::integer;
  rate numeric := (p_spec->>'rate')::numeric;
  selected integer := 0;
  last_page integer := 0;
  first_page integer;
  segment text;
  faces integer;
begin
  if not coalesce(jsonb_typeof(p_spec)='object' and length(btrim(p_spec->>'label')) between 1 and 350
     and p_spec->>'kind' in ('pdf','image','folder') and n between 1 and 1000000
     and sides in (1,2) and nup in (1,2,4)
     and p_spec->>'size' in ('A3','A4','A5') and p_spec->>'color' in ('bw','color')
     and p_spec->>'basis' in ('face','sheet') and rate>0 and rate<100000000 and round(rate,2)=rate
     and length(p_spec->>'range')<=10000, false)
  then raise exception 'راجع اسم الملف والإعدادات والسعر'; end if;
  if p_spec->>'range'='' then selected:=n;
  else
    foreach segment in array string_to_array(p_spec->>'range',',') loop
      if segment !~ '^[0-9]+(-[0-9]+)?$' then raise exception 'نطاق صفحات غير صالح'; end if;
      first_page:=split_part(segment,'-',1)::int;
      if first_page<=last_page then raise exception 'نطاق متكرر أو غير مرتب'; end if;
      last_page:=coalesce(nullif(split_part(segment,'-',2),'')::int,first_page);
      if first_page>last_page or last_page>n then raise exception 'راجع أرقام الصفحات'; end if;
      selected:=selected+last_page-first_page+1;
    end loop;
  end if;
  faces:=(selected+nup-1)/nup;
  return rate * case when p_spec->>'basis'='face' then faces else (faces+sides-1)/sides end;
end;
$$;
revoke execute on function public.print_copy_price(jsonb) from public,anon;
grant execute on function public.print_copy_price(jsonb) to authenticated;

create function public.save_print_order(p_order_id uuid,p_customer_name text,p_paid numeric,p_notes text,
 p_items jsonb,p_expected_total numeric,p_version timestamptz)
returns jsonb language plpgsql security definer set search_path='' as $$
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
  delete from public.order_items where order_id=target.id and not(id=any(kept));
  if p_paid>old_paid then
    insert into public.payments(order_id,amount) values(target.id,p_paid-old_paid);
  end if;
  return jsonb_build_object('id',target.id,'order_no',target.order_no,'total',total,'updated_at',target.updated_at);
end;
$$;
revoke execute on function public.save_print_order(uuid,text,numeric,text,jsonb,numeric,timestamptz) from public,anon;
grant execute on function public.save_print_order(uuid,text,numeric,text,jsonb,numeric,timestamptz) to authenticated;
notify pgrst, 'reload schema';
