create table shop_private.v2_cost_rates(code text primary key,amount numeric(12,2) not null check(amount>=0),updated_at timestamptz not null default now());

create table shop_private.v2_book_cost(book_id uuid primary key references public.books(id) on delete cascade,amount numeric(12,2) not null check(amount>=0));

create table shop_private.v2_order_cost(order_id uuid primary key references public.orders(id) on delete cascade,amount numeric(14,2) not null check(amount>=0),kind text not null check(kind in('estimated','actual')),recorded_at timestamptz not null default now());

alter table public.payments add column method text not null default 'unknown' check(method in('unknown','cash','vodafone','instapay','other')),add column received_by uuid;

alter table public.withdrawals add column expense_kind text not null default 'unknown' check(expense_kind in('unknown','operating','salary','owner','stock','other'));

create table shop_private.v2_refunds(id bigint generated always as identity primary key,order_id uuid,amount numeric(14,2) not null,method text not null,created_at timestamptz not null default now(),actor uuid);

create table shop_private.v2_machines(id uuid primary key default gen_random_uuid(),name text not null unique,enabled boolean not null default true);

alter table public.orders add column machine_id uuid references shop_private.v2_machines(id),add column priority smallint not null default 0 check(priority in(0,1,2)),add column production_due date;

create table shop_private.v2_waste(id uuid primary key default gen_random_uuid(),order_id uuid references public.orders(id) on delete set null, machine_id uuid references shop_private.v2_machines(id),sheets integer not null check(sheets between 1 and 1000000),reason text not null,actor uuid,created_at timestamptz not null default now());

create table shop_private.v2_permissions(user_id uuid primary key references public.app_users(user_id) on delete cascade,can_stock boolean not null default true,can_edit boolean not null default true,can_pay boolean not null default true,can_print boolean not null default true,can_deliver boolean not null default true);

create table shop_private.v2_audit(id bigint generated always as identity primary key,entity text not null,action text not null,actor uuid,at timestamptz not null default now(),before_row jsonb,after_row jsonb);

create index v2_audit_recent on shop_private.v2_audit(at desc,id desc);

create table shop_private.v2_daily(day date primary key,created_at timestamptz not null default now(),payload jsonb not null);

create table shop_private.v2_clients(id uuid primary key default gen_random_uuid(),name text not null,site text,contact text,fee numeric(12,2) not null check(fee>=0),period text not null check(period='month'),expires_on date not null,notes text,created_at timestamptz not null default now());

create function shop_private.v2_pay() returns trigger language plpgsql set search_path=pg_catalog,shop_private as $v$
begin new.method:=coalesce(nullif(current_setting('shop.payment_method',true),''),'unknown'); new.received_by:=shop_private.uid(); return new;end$v$;

create trigger v2_payment_method before insert on public.payments for each row execute function shop_private.v2_pay();

create function shop_private.v2_refund() returns trigger language plpgsql set search_path=pg_catalog,shop_private as $v$
begin if new.balance_returned_amount>old.balance_returned_amount then
 insert into shop_private.v2_refunds(order_id,amount,method,actor) values(new.id,new.balance_returned_amount-old.balance_returned_amount,coalesce(nullif(current_setting('shop.payment_method',true),''),'unknown'),shop_private.uid());
end if;return new;end$v$;

create trigger v2_refund after update of balance_returned_amount on public.orders for each row execute function shop_private.v2_refund();

create function shop_private.v2_audit_fn() returns trigger language plpgsql set search_path=pg_catalog,shop_private as $v$
begin
 if tg_op='UPDATE' and to_jsonb(old)=to_jsonb(new) then return new;end if;
 insert into shop_private.v2_audit(entity,action,actor,before_row,after_row)
 values(tg_table_name,tg_op,shop_private.uid(),case when tg_op<>'INSERT' then to_jsonb(old) end,case when tg_op<>'DELETE' then to_jsonb(new) end);
 if tg_op='DELETE' then return old;else return new;end if;
end$v$;

do $v$declare t text;begin
 foreach t in array array['books','orders','order_items','payments','withdrawals','attendance_days','attendance_permissions','employee_deductions','employee_salary','employee_salary_history','app_users'] loop
 execute format('create trigger v2_audit after insert or update or delete on public.%I for each row execute function shop_private.v2_audit_fn()',t);
 end loop;
 foreach t in array array['v2_cost_rates','v2_book_cost','v2_order_cost','v2_machines','v2_waste','v2_permissions','v2_clients'] loop
 execute format('create trigger v2_audit after insert or update or delete on shop_private.%I for each row execute function shop_private.v2_audit_fn()',t);
 end loop;
end$v$;

create function shop_private.v2_backup() returns jsonb language sql stable set search_path=pg_catalog,public,shop_private as $v$
 select jsonb_build_object('format','elmohandes-business-v2','captured',now(),
 'orders',(select coalesce(jsonb_agg(o),'[]') from public.orders o),
 'order_items',(select coalesce(jsonb_agg(i),'[]') from public.order_items i),
 'books',(select coalesce(jsonb_agg(b),'[]') from public.books b),
 'payments',(select coalesce(jsonb_agg(p),'[]') from public.payments p),
 'withdrawals',(select coalesce(jsonb_agg(w),'[]') from public.withdrawals w),
 'staff',(select coalesce(jsonb_agg(jsonb_build_object('id',m.id,'email',m.email,'role',a.role)),'[]') from shop_private.members m join public.app_users a on a.user_id=m.id),
 'attendance',(select coalesce(jsonb_agg(d),'[]') from public.attendance_days d),
 'permissions',(select coalesce(jsonb_agg(p),'[]') from public.attendance_permissions p),
 'deductions',(select coalesce(jsonb_agg(d),'[]') from public.employee_deductions d),
 'salary',(select coalesce(jsonb_agg(s),'[]') from public.employee_salary s),
 'salary_history',(select coalesce(jsonb_agg(s),'[]') from public.employee_salary_history s),
 'print_rates',(select coalesce(jsonb_agg(r),'[]') from public.print_rates r),
 'cost_rates',(select coalesce(jsonb_agg(r),'[]') from shop_private.v2_cost_rates r),
 'book_cost',(select coalesce(jsonb_agg(r),'[]') from shop_private.v2_book_cost r),
 'order_cost',(select coalesce(jsonb_agg(r),'[]') from shop_private.v2_order_cost r),
 'refunds',(select coalesce(jsonb_agg(r),'[]') from shop_private.v2_refunds r),
 'machines',(select coalesce(jsonb_agg(r),'[]') from shop_private.v2_machines r),
 'waste',(select coalesce(jsonb_agg(r),'[]') from shop_private.v2_waste r),
 'staff_permissions',(select coalesce(jsonb_agg(r),'[]') from shop_private.v2_permissions r),
 'subscriptions',(select coalesce(jsonb_agg(r),'[]') from shop_private.v2_clients r))
$v$;

create function shop_private.v2_daily_backup() returns void language plpgsql set search_path=pg_catalog,shop_private as $v$
declare d date:=(now() at time zone 'Africa/Cairo')::date;
begin
 if exists(select 1 from shop_private.v2_daily where day=d) then return;end if;
 if not pg_try_advisory_xact_lock(7943137) then return;end if;
 if not exists(select 1 from shop_private.v2_daily where day=d) then
  insert into shop_private.v2_daily(day,payload) values(d,shop_private.v2_backup());
  delete from shop_private.v2_daily where day<d-6;
 end if;
end$v$;

create function shop_private.v2_estimate(id uuid) returns numeric language plpgsql stable set search_path=pg_catalog,shop_private,public as $v$
declare i public.order_items%rowtype; total numeric:=0; unit numeric; paper numeric; ink numeric; wire numeric; supp numeric; n integer; part text; fs integer; sh integer; spec jsonb;
begin
 for i in select * from public.order_items where order_id=$1 loop
  if i.print_spec is null then
   select amount into unit from shop_private.v2_book_cost where book_id=i.book_id;
   if unit is null then
    select r.amount into unit from public.books b join shop_private.v2_cost_rates r on r.code=case shop_private.school_price(b.name,2) when 100 then 'primary' when 120 then 'prep' when 20 then 'supplement' end where b.id=i.book_id;
   end if;
   if i.wire_binding then select amount into wire from shop_private.v2_cost_rates where code='wire';if wire is null then return null;end if;else wire:=0;end if;
   if i.supplement then select amount into supp from shop_private.v2_cost_rates where code='supplement';if supp is null then return null;end if;else supp:=0;end if;
   unit:=unit+wire+supp;
  else
   spec:=i.print_spec;
   select amount into paper from shop_private.v2_cost_rates where code='paper_'||lower(spec->>'size');
   select amount into ink from shop_private.v2_cost_rates where code='ink_'||(spec->>'color');
   if paper is null or ink is null then return null;end if;
   if coalesce(spec->>'range','')='' then n:=(spec->>'pages')::integer;
   else n:=0;foreach part in array string_to_array(spec->>'range',',') loop
    n:=n+case when strpos(part,'-')>0 then split_part(part,'-',2)::integer-split_part(part,'-',1)::integer+1 else 1 end;
   end loop;end if;
   fs:=ceil(n::numeric/(spec->>'nup')::integer);sh:=ceil(fs::numeric/(spec->>'sides')::integer);
   unit:=paper*sh+ink*fs;
  end if;
  if unit is null then return null;end if;total:=total+unit*i.quantity;
 end loop;
 return total;
end$v$;

revoke execute on function shop_private.v2_backup(),shop_private.v2_daily_backup(),shop_private.v2_estimate(uuid),shop_private.v2_audit_fn(),shop_private.v2_pay(),shop_private.v2_refund() from public;

CREATE OR REPLACE FUNCTION shop_private.shop_request(op text, a jsonb, sid text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'shop_private', 'public'
AS $function$
declare u shop_private.members%rowtype; k text; actor uuid; result jsonb; phone text; prior_phone text; existing_notes text; active_term smallint; job public.orders%rowtype; device bytea; method text; estimate numeric; oid uuid; caps shop_private.v2_permissions%rowtype; d1 date; d2 date; old_cost_sig jsonb; new_cost_sig jsonb;
begin
 if op='login' then
  select * into u from shop_private.members where email=lower(trim(a->>'email')) for update;
  if u.blocked_until>now() then return '{"fault":429}';end if;
  if u.pass is null or octet_length(a->>'password')>72 or shop_private.crypt(a->>'password',u.pass) is distinct from u.pass then
   update shop_private.members set attempts=(attempts+1)%6,blocked_until=case when attempts>=5 then now()+interval '5 minutes' end where id=u.id;
   return '{"fault":403}';
  end if;
  if not u.activated then
   if coalesce(length(a->>'replacement'),0)<10 or octet_length(a->>'replacement')>72 or a->>'replacement'=a->>'password' then return '{"activate":true}';end if;
   update shop_private.members set activated=true,pass=shop_private.crypt(a->>'replacement',shop_private.gen_salt('bf',11)) where id=u.id;
  end if;
  update shop_private.members set attempts=0,blocked_until=null where id=u.id;
  delete from shop_private.sessions where expires<now();
  k:=encode(shop_private.gen_random_bytes(32),'hex');
  insert into shop_private.sessions values(sha256(convert_to(k,'UTF8')),u.id,now()+interval '16 hours');
  return jsonb_build_object('id',u.id,'token',k);
 end if;
 -- The station key can only claim and acknowledge pickup notices.
 if op in ('pickup_next','pickup_verify','pickup_finish') then
   select key_hash into device from shop_private.pickup_station where single for update;
   if device is null or sid!~'^[a-f0-9]{64}$' or device is distinct from sha256(convert_to(sid,'UTF8')) then return '{"fault":401}';end if;
   if op='pickup_next' then
     update shop_private.pickup_station set seen=clock_timestamp() where single and (seen is null or seen<now()-interval '40 seconds');
     select * into job from public.orders where pickup_state='queued' order by ready_at,id limit 1 for update skip locked;
     if not found then return '{}';end if;
   else
     select * into job from public.orders where id=(a->>'id')::uuid and pickup_state='opening' for update;
     if not found or job.customer_phone is distinct from a->>'phone' then return '{"ok":false}';end if;
     if op='pickup_finish' then
       update public.orders set pickup_state=case when a->>'status'='clicked' then 'clicked' else 'review' end where id=job.id;
       return '{"ok":true}';
     end if;
   end if;
   if job.customer_phone is null or job.ready_at<now()-interval '12 hours'
      or exists(select from public.order_items where order_id=job.id and coalesce(printed_qty,0)<quantity)
      or not exists(select from public.order_items where order_id=job.id and coalesce(delivered_qty,0)<quantity) then
     update public.orders set pickup_state='review' where id=job.id;
     return '{"ok":false}';
   end if;
   select jsonb_build_object('total_c',coalesce(sum(round(i.unit_price*100)*i.quantity),0)::bigint,'paid_c',round(coalesce(job.paid,0)*100)::bigint,'refund_c',round(coalesce(job.balance_returned_amount,0)*100)::bigint) into result from public.order_items i where order_id=job.id;
   if op='pickup_verify' then return jsonb_build_object('ok',a @> result);end if;
   update public.orders set pickup_state='opening',pickup_started_at=clock_timestamp() where id=job.id;
   return result||jsonb_build_object('id',job.id,'phone',job.customer_phone,'order_no',job.order_no);
 end if;
 select member into actor from shop_private.sessions where hash=sha256(convert_to(sid,'UTF8')) and expires>now();
 if actor is null then return '{"fault":401}';end if;
 perform set_config('shop.uid',actor::text,true);
 perform public.require_member();
 method:=coalesce(a->>'p_method','unknown');
 if method not in ('cash','vodafone','instapay','other','unknown') then raise exception 'طريقة الدفع غير صحيحة';end if;
 perform set_config('shop.payment_method',method,true);
 if not public.is_admin() then
  select * into caps from shop_private.v2_permissions where user_id=actor;
  if (op in ('add_library_stock','save_library_book') and caps.can_stock=false)
    or (op in ('save_library_order_v3','save_print_order') and a->>'p_order_id' is not null and caps.can_edit=false)
    or (op in ('add_library_payment','return_library_balance') and caps.can_pay=false)
    or (op in ('mark_library_copy_printed','v2_queue_set','v2_waste') and caps.can_print=false)
    or (op='deliver_library_copy' and caps.can_deliver=false) then return '{"fault":403}';end if;
  if caps.can_pay=false and op in ('save_library_order_v3','save_print_order') and coalesce((a->>'p_paid')::numeric,0)<>coalesce((select paid from public.orders where id=(a->>'p_order_id')::uuid),0) then raise exception 'ليس لديك صلاحية تسجيل مدفوعات';end if;
 end if;
 if op='version' or op='app_role' then
  begin perform shop_private.v2_daily_backup();exception when others then null;end;
 end if;
 if (op like 'admin%' or op like 'delete%' or op in ('add_library_withdrawal','rate','new_book')) and not public.is_admin() then return '{"fault":403}';end if;
 case op
 when 'v2_production' then
  return jsonb_build_object('machines',(select coalesce(jsonb_agg(m order by m.name),'[]') from shop_private.v2_machines m),
  'permissions',(select to_jsonb(p)-'user_id' from shop_private.v2_permissions p where p.user_id=actor),
  'waste',(select coalesce(jsonb_agg(x),'[]') from (select w.id,w.order_id,w.machine_id,w.sheets,w.reason,w.created_at from shop_private.v2_waste w order by created_at desc limit 100)x));
 when 'v2_queue_set' then
  oid:=(a->>'id')::uuid;
  if not exists(select from public.orders where id=oid) or (a->>'machine' is not null and not exists(select from shop_private.v2_machines where id=(a->>'machine')::uuid and enabled)) then raise exception 'راجع الطلب والماكينة';end if;
  update public.orders set machine_id=(a->>'machine')::uuid,priority=coalesce((a->>'priority')::smallint,0),production_due=(a->>'due')::date where id=oid;
  return '{"ok":true}';
 when 'v2_waste' then
  if nullif(trim(a->>'reason'),'') is null or length(a->>'reason')>240 then raise exception 'اكتب سبب التالف';end if;
  insert into shop_private.v2_waste(order_id,machine_id,sheets,reason,actor) values((a->>'order_id')::uuid,(a->>'machine')::uuid,(a->>'sheets')::int,trim(a->>'reason'),actor);
  return '{"ok":true}';
 when 'admin_v2_machine' then
  if nullif(trim(a->>'name'),'') is null or length(a->>'name')>80 then raise exception 'اكتب اسم الماكينة';end if;
  insert into shop_private.v2_machines(name) values(trim(a->>'name')) on conflict(name) do update set enabled=true;
  return '{"ok":true}';
 when 'admin_v2_rate' then
  if a->>'code' not in ('primary','prep','supplement','wire','paper_a3','paper_a4','paper_a5','paper_letter','ink_bw','ink_color') then raise exception 'بند التكلفة غير معروف';end if;
  if a->>'amount' is null then delete from shop_private.v2_cost_rates where code=a->>'code';
  else insert into shop_private.v2_cost_rates(code,amount) values(a->>'code',(a->>'amount')::numeric) on conflict(code) do update set amount=excluded.amount,updated_at=now();end if;
  return '{"ok":true}';
 when 'admin_v2_book_cost' then
  if a->>'amount' is null then delete from shop_private.v2_book_cost where book_id=(a->>'id')::uuid;
  else insert into shop_private.v2_book_cost(book_id,amount) values((a->>'id')::uuid,(a->>'amount')::numeric) on conflict(book_id) do update set amount=excluded.amount;end if;
  return '{"ok":true}';
 when 'admin_v2_order_cost' then
  if a->>'amount' is null then delete from shop_private.v2_order_cost where order_id=(a->>'id')::uuid;
  else insert into shop_private.v2_order_cost(order_id,amount,kind) values((a->>'id')::uuid,(a->>'amount')::numeric,'actual') on conflict(order_id) do update set amount=excluded.amount,kind='actual',recorded_at=now();end if;
  return '{"ok":true}';
 when 'admin_v2_expense' then
  update public.withdrawals set expense_kind=a->>'kind' where id=(a->>'id')::uuid;
  if not found then raise exception 'السحب غير موجود';end if;return '{"ok":true}';
 when 'admin_v2_permissions' then
  if not exists(select from public.app_users where user_id=(a->>'id')::uuid and role='staff') then raise exception 'اختار موظف';end if;
  insert into shop_private.v2_permissions(user_id,can_stock,can_edit,can_pay,can_print,can_deliver)
  values((a->>'id')::uuid,(a->>'stock')::boolean,(a->>'edit')::boolean,(a->>'pay')::boolean,(a->>'print')::boolean,(a->>'deliver')::boolean)
  on conflict(user_id) do update set can_stock=excluded.can_stock,can_edit=excluded.can_edit,can_pay=excluded.can_pay,can_print=excluded.can_print,can_deliver=excluded.can_deliver;
  return '{"ok":true}';
 when 'admin_v2_settings' then
  return jsonb_build_object('rates',(select coalesce(jsonb_agg(r),'[]') from shop_private.v2_cost_rates r),
   'book_cost',(select coalesce(jsonb_agg(r),'[]') from shop_private.v2_book_cost r),
   'employees',(select coalesce(jsonb_agg(jsonb_build_object('id',m.id,'email',m.email,'permissions',to_jsonb(p)-'user_id')),'[]') from shop_private.members m join public.app_users a on a.user_id=m.id left join shop_private.v2_permissions p on p.user_id=m.id where a.role='staff'));
 when 'admin_v2_finance' then
  d1:=(a->>'from')::date;d2:=(a->>'to')::date;
  if d1 is null or d2 is null or d2<d1 or d2-d1>366 then raise exception 'اختار فترة صحيحة حتى سنة';end if;
  return jsonb_build_object(
   'costs',(select coalesce(jsonb_agg(jsonb_build_object('id',o.id,'amount',c.amount,'kind',c.kind)),'[]') from public.orders o join shop_private.v2_order_cost c on c.order_id=o.id where (o.created_at at time zone 'Africa/Cairo')::date between d1 and d2),
   'payments',(select coalesce(jsonb_agg(x),'[]') from (select method,sum(amount) amount,count(*) n from public.payments where (created_at at time zone 'Africa/Cairo')::date between d1 and d2 group by method)x),
   'refunds',(select coalesce(jsonb_agg(x),'[]') from (select method,sum(amount) amount from shop_private.v2_refunds where (created_at at time zone 'Africa/Cairo')::date between d1 and d2 group by method)x),
   'waste',(select coalesce(sum(sheets),0) from shop_private.v2_waste where (created_at at time zone 'Africa/Cairo')::date between d1 and d2));
 when 'admin_v2_audit' then
  return (select coalesce(jsonb_agg(x),'[]') from (select l.id,l.at,l.action,l.entity,m.email,l.before_row,l.after_row from shop_private.v2_audit l left join shop_private.members m on m.id=l.actor where (nullif(a->>'entity','') is null or l.entity=a->>'entity') and (a->>'before' is null or l.id<(a->>'before')::bigint) order by l.id desc limit 50)x);
 when 'admin_v2_backups' then
  perform shop_private.v2_daily_backup();
  return (select coalesce(jsonb_agg(jsonb_build_object('day',day,'created_at',created_at) order by day desc),'[]') from shop_private.v2_daily);
 when 'admin_v2_backup' then
  if a->>'day' is null then return shop_private.v2_backup();end if;
  return (select payload from shop_private.v2_daily where day=(a->>'day')::date);
 when 'admin_v2_clients' then
  return (select coalesce(jsonb_agg(c order by expires_on),'[]') from shop_private.v2_clients c);
 when 'admin_v2_client_save' then
  if a->>'period' is distinct from 'month' then raise exception 'الاشتراك شهري فقط';end if;
  if nullif(trim(a->>'name'),'') is null or length(a->>'name')>100 or length(coalesce(a->>'contact',''))>120 or length(coalesce(a->>'notes',''))>400 or (nullif(a->>'site','') is not null and (a->>'site' not like 'https://%' or length(a->>'site')>500)) then raise exception 'راجع بيانات المطبعة';end if;
  insert into shop_private.v2_clients(id,name,site,contact,fee,period,expires_on,notes)
   values(coalesce((a->>'id')::uuid,gen_random_uuid()),trim(a->>'name'),nullif(a->>'site',''),a->>'contact',(a->>'fee')::numeric,a->>'period',(a->>'expires')::date,a->>'notes')
   on conflict(id) do update set name=excluded.name,site=excluded.site,contact=excluded.contact,fee=excluded.fee,period=excluded.period,expires_on=excluded.expires_on,notes=excluded.notes;
  return '{"ok":true}';
 when 'admin_pdf_import' then
   if a->>'term' is distinct from '2' or jsonb_typeof(a->'rows') is distinct from 'array' then raise exception 'الاستيراد للمخزن في الترم الثاني فقط';end if;
   if jsonb_array_length(a->'rows') not between 1 and 200 or exists(
     select from jsonb_to_recordset(a->'rows') x(name text,price numeric)
     where nullif(trim(x.name),'') is null or length(x.name)>300 or x.name~'[[:cntrl:]]'
     or x.price is null or x.price not in(20,100,120)
     or (x.price=20 and not shop_private.is_supplement(x.name))
     or shop_private.school_price(x.name,2)<>x.price
   ) then raise exception 'راجع أسماء الملفات والأسعار قبل الاستيراد';end if;
   with incoming as (
     select trim(x.name) title,x.price,lower(trim(x.name)) k
     from jsonb_to_recordset(a->'rows') x(name text,price numeric)
   ),added as (
     insert into public.books(name,price,stock,term)
     select distinct on(incoming.k) title,price,0,2 from incoming order by incoming.k
     on conflict (term,lower(trim(name))) do nothing returning id
   ) select jsonb_build_object('added',count(*)) into result from added;
   return result;
 when 'admin_pickup_status' then
   return (select jsonb_build_object('linked',key_hash is not null,'online',coalesce(seen>now()-interval '100 seconds',false),'tag',left(encode(key_hash,'hex'),8)) from shop_private.pickup_station where single);
 when 'admin_pickup_set' then
   if a->>'device' is null or (a->>'device'<>'' and a->>'device'!~'^[a-f0-9]{64}$') then raise exception 'كود الجهاز غير صحيح'; end if;
   select key_hash into device from shop_private.pickup_station where single for update;
   if device is distinct from decode(nullif(a->>'device',''),'hex') then
     update shop_private.pickup_station set key_hash=decode(nullif(a->>'device',''),'hex'),seen=null where single;
     update public.orders set pickup_state='review' where pickup_state in ('queued','opening');
   end if;
   return '{"ok":true}';
 when 'logout' then delete from shop_private.sessions where hash=sha256(convert_to(sid,'UTF8'));return 'true';
 when 'version' then return (select to_jsonb(rev) from shop_private.version);
 when 'books' then return (select coalesce(jsonb_agg(b order by name,id),'[]') from public.books b);
 when 'orders' then return (select coalesce(jsonb_agg((to_jsonb(o)-'created_by')||jsonb_build_object('order_items',(select coalesce(jsonb_agg(to_jsonb(i)||jsonb_build_object('books',to_jsonb(b)) order by i.created_at,i.id),'[]') from public.order_items i left join public.books b on b.id=i.book_id where i.order_id=o.id)) order by o.order_no desc),'[]') from public.orders o);
 when 'withdrawals' then return (select coalesce(jsonb_agg(w order by created_at desc,id),'[]') from public.withdrawals w);
 when 'print_rates' then return (select coalesce(jsonb_agg(p),'[]') from public.print_rates p);
 when 'rate' then insert into public.print_rates(code,basis,rate) values(a->>'code',a->>'basis',(a->>'rate')::numeric) on conflict(code) do update set basis=excluded.basis,rate=excluded.rate;return 'true';
 when 'new_book' then insert into public.books(name,term) values(trim(a->>'name'),2) returning to_jsonb(books) into result;return result;
 when 'add_library_payment' then return to_jsonb(public.add_library_payment((a->>'p_order_id')::uuid,(a->>'p_amount')::numeric));
when 'add_library_stock' then return to_jsonb(public.add_library_stock((a->>'p_book_id')::uuid,(a->>'p_amount')::integer,(a->>'p_price')::numeric));
when 'add_library_withdrawal' then return to_jsonb(public.add_library_withdrawal((a->>'p_amount')::numeric,(a->>'p_purpose')::text,(a->>'p_withdrawn_by')::text));
when 'admin_add_employee_deduction' then return to_jsonb(public.admin_add_employee_deduction((a->>'p_user_id')::uuid,(a->>'p_work_date')::date,(a->>'p_amount')::numeric,(a->>'p_reason')::text));
when 'admin_attendance_month_with_deductions' then return to_jsonb(public.admin_attendance_month_with_deductions((a->>'p_month')::date));
when 'admin_change_employee_deduction' then return to_jsonb(public.admin_change_employee_deduction((a->>'p_id')::uuid,(a->>'p_revision')::integer,(a->>'p_delete')::boolean,(a->>'p_work_date')::date,(a->>'p_amount')::numeric,(a->>'p_reason')::text));
when 'admin_get_attendance_permissions' then return to_jsonb(public.admin_get_attendance_permissions((a->>'p_user_id')::uuid,(a->>'p_work_date')::date));
when 'admin_order_activity_month' then return to_jsonb(public.admin_order_activity_month((a->>'p_month')::date));
when 'admin_save_attendance_permission' then return to_jsonb(public.admin_save_attendance_permission((a->>'p_interval_id')::uuid,(a->>'p_user_id')::uuid,(a->>'p_work_date')::date,(a->>'p_started_time')::time without time zone,(a->>'p_ended_time')::time without time zone));
when 'admin_set_attendance_full' then return to_jsonb(public.admin_set_attendance_full((a->>'p_user_id')::uuid,(a->>'p_work_date')::date,(a->>'p_status')::text,(a->>'p_check_in_time')::time without time zone,(a->>'p_note')::text,(a->>'p_shift_end_time')::time without time zone,(a->>'p_overtime_start_time')::time without time zone,(a->>'p_overtime_end_time')::time without time zone));
when 'app_role' then return to_jsonb(public.app_role());
when 'delete_library_book' then perform public.delete_library_book((a->>'p_book_id')::uuid);return 'true'::jsonb;
when 'delete_library_order' then perform public.delete_library_order((a->>'p_order_id')::uuid);return 'true'::jsonb;
when 'deliver_library_copy' then return to_jsonb(public.deliver_library_copy((a->>'p_order_item_id')::uuid));
when 'employee_attendance_action' then return to_jsonb(public.employee_attendance_action((a->>'p_action')::text));
when 'employee_my_attendance_month' then return to_jsonb(public.employee_my_attendance_month((a->>'p_month')::date));
when 'employee_my_order_activity_month' then return to_jsonb(public.employee_my_order_activity_month((a->>'p_month')::date));
when 'mark_library_copy_printed' then
  perform 1 from shop_private.pickup_station where single for share;
  result:=public.mark_library_copy_printed((a->>'p_order_item_id')::uuid);
  if result->>'ready' is not null then
    if exists(select from shop_private.pickup_station where single and key_hash is not null) then
      update public.orders set pickup_state='queued' where id=(result->'ready'->>'id')::uuid;
      return (result-'ready')||jsonb_build_object('pickup','queued');
    end if;
    return (result-'ready')||jsonb_build_object('pickup','unlinked');
  end if;
  return result;
when 'return_library_balance' then return to_jsonb(public.return_library_balance((a->>'p_order_id')::uuid));
when 'save_library_book' then return to_jsonb(public.save_library_book((a->>'p_book_id')::uuid,(a->>'p_name')::text,(a->>'p_stock')::integer,(a->>'p_price')::numeric));
when 'save_library_order_v3','save_print_order' then
  if a->>'p_order_id' is not null then
    select o.customer_phone,o.notes,o.term into prior_phone,existing_notes,active_term
    from public.orders o where id=(a->>'p_order_id')::uuid for update;
    if not found then raise exception 'الطلب غير موجود';end if;
    select coalesce(jsonb_agg(jsonb_build_object('book',book_id,'qty',quantity,'spec',print_spec,'wire',wire_binding,'supp',supplement) order by book_id,print_spec::text,quantity,wire_binding,supplement),'[]') into old_cost_sig from public.order_items where order_id=(a->>'p_order_id')::uuid;
  end if;
  phone:=case when a?'p_phone' then nullif(trim(a->>'p_phone'),'') else prior_phone end;
  if phone is not null and (phone !~ '^[1-9][0-9]{7,14}$' or (phone like '20%' and phone !~ '^201[0125][0-9]{8}$')) then
    raise exception 'راجع رقم موبايل العميل';
  end if;
  if op='save_library_order_v3' then
    if phone is null and ((a->>'p_order_id' is null and a->'p_items'->0->>'term'='2')
        or (active_term=2 and prior_phone is not null)) then
      raise exception 'رقم الموبايل مطلوب للترم الثاني، حدّث الصفحة وأدخل الرقم';
    end if;
    result:=to_jsonb(public.save_library_order_v3((a->>'p_order_id')::uuid,(a->>'p_customer_name')::text,(a->>'p_paid')::numeric,existing_notes,(a->'p_items')));
    if phone is null and a->>'p_order_id' is null and exists(select from public.orders where id=(result->>'id')::uuid and term=2) then
      raise exception 'رقم الموبايل مطلوب للترم الثاني، حدّث الصفحة وأدخل الرقم';
    end if;
  else
    result:=to_jsonb(public.save_print_order((a->>'p_order_id')::uuid,(a->>'p_customer_name')::text,(a->>'p_paid')::numeric,(a->>'p_notes')::text,(a->'p_items'),(a->>'p_expected_total')::numeric,(a->>'p_version')::timestamp with time zone));
  end if;
  if phone is distinct from prior_phone then
    update public.orders set customer_phone=phone,pickup_state=case when pickup_state in ('queued','opening') then 'review' else pickup_state end where id=(result->>'id')::uuid;
  end if;
  if a->>'p_order_id' is null then
    begin
      estimate:=shop_private.v2_estimate((result->>'id')::uuid);
      if estimate is not null then insert into shop_private.v2_order_cost(order_id,amount,kind) values((result->>'id')::uuid,estimate,'estimated') on conflict do nothing;end if;
    exception when numeric_value_out_of_range then null;end;
  else
    select coalesce(jsonb_agg(jsonb_build_object('book',book_id,'qty',quantity,'spec',print_spec,'wire',wire_binding,'supp',supplement) order by book_id,print_spec::text,quantity,wire_binding,supplement),'[]') into new_cost_sig from public.order_items where order_id=(result->>'id')::uuid;
    if new_cost_sig is distinct from old_cost_sig then delete from shop_private.v2_order_cost where order_id=(result->>'id')::uuid;end if;
  end if;
  return result;
 else return '{"fault":403}';end case;
end$function$;
