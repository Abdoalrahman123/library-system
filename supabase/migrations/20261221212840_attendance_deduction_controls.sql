set local lock_timeout='4s';
alter table public.employee_deductions
 add column revision integer not null default 1,
 add column cancelled_at timestamptz,
 add column permission_day_id uuid unique,
 add column adjusted_by uuid references auth.users(id),
 add column adjusted_at timestamptz;

create function public.admin_change_employee_deduction(p_id uuid,p_revision integer,p_delete boolean,p_work_date date,p_amount numeric,p_reason text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare item public.employee_deductions%rowtype;
begin
 if auth.uid() is null or public.is_admin() is not true then raise exception 'التعديل متاح للمدير فقط'; end if;
 select * into item from public.employee_deductions where id=p_id for update;
 if not found or item.cancelled_at is not null or item.revision is distinct from p_revision then
   raise exception 'الخصم اتغيّر أو اتمسح. افتح السجل من جديد';
 end if;
 if p_delete is null then raise exception 'اختر التعديل أو المسح'; end if;
 if p_delete then
   update public.employee_deductions set cancelled_at=now(),adjusted_at=now(),adjusted_by=auth.uid(),revision=revision+1 where id=item.id;
 else
   if not coalesce(p_amount>0 and p_amount<10000000000 and round(p_amount,2)=p_amount,false)
     or nullif(btrim(p_reason),'') is null then raise exception 'راجع المبلغ وسبب الخصم'; end if;
   if p_work_date is null or p_work_date>(now() at time zone 'Africa/Cairo')::date
      or not exists(select from public.employee_salary s join public.app_users u on s.user_id=u.user_id
        where s.user_id=item.user_id and u.role='staff' and s.effective_from<=p_work_date)
      then raise exception 'تاريخ الخصم غير صحيح'; end if;
   if item.permission_day_id is not null and p_work_date<>item.work_date then raise exception 'الخصم مرتبط بيوم الإذن'; end if;
   if p_work_date<>item.work_date and extract(isodow from p_work_date)=5 and not exists(
     select from public.attendance_days where user_id=item.user_id and work_date=p_work_date and check_in_at is not null
   ) then raise exception 'الجمعة إجازة ما لم يتم تسجيل الحضور'; end if;
   update public.employee_deductions set work_date=p_work_date,amount=p_amount,reason=btrim(p_reason),
     adjusted_by=auth.uid(),adjusted_at=now(),revision=revision+1 where id=item.id;
 end if;
 return jsonb_build_object('ok',true,'id',item.id);
end $$;
revoke execute on function public.admin_change_employee_deduction(uuid,integer,boolean,date,numeric,text) from public,anon;
grant execute on function public.admin_change_employee_deduction(uuid,integer,boolean,date,numeric,text) to authenticated;

create function public.sync_permission_charge(p_day_id uuid)
returns void language plpgsql security invoker set search_path='' as $$
declare
 day_row public.attendance_days%rowtype;
 seconds_away numeric;
 amount_due numeric:=0;
 first_day date;
 salary numeric;
 scheduled int;
begin
 select * into day_row from public.attendance_days where id=p_day_id for update;
 if not found then return; end if;
 if day_row.status<>'excused' and (day_row.status='absent' or (day_row.check_in_at at time zone 'Africa/Cairo')::time>time '09:30') then
   select coalesce(sum(extract(epoch from (ended_at-started_at))),0)
     into seconds_away from public.attendance_permissions where attendance_day_id=p_day_id and ended_at is not null;
   if seconds_away>7200 then
     first_day:=date_trunc('month',day_row.work_date::timestamp)::date;
     select count(*) into scheduled from generate_series(first_day::timestamp,first_day+interval '1 month - 1 day',interval '1 day') g(d) where extract(isodow from g.d)<>5;
     select coalesce((select h.monthly_salary from public.employee_salary_history h
         where h.user_id=s.user_id and h.effective_from<=day_row.work_date order by h.effective_from desc limit 1),s.monthly_salary)
       into salary from public.employee_salary s where s.user_id=day_row.user_id;
     amount_due:=round(salary/scheduled*seconds_away/43200,2);
   end if;
 end if;
 if amount_due>0 then
   insert into public.employee_deductions as c (user_id,work_date,amount,reason,created_by,permission_day_id)
   values(day_row.user_id,day_row.work_date,amount_due,'إذن في يوم مخصوم بالكامل · '||round(seconds_away/60,2)||' دقيقة خصم',coalesce(auth.uid(),day_row.user_id),p_day_id)
   on conflict(permission_day_id) do update set amount=excluded.amount,reason=excluded.reason,cancelled_at=null,revision=c.revision+1
     where c.adjusted_at is null and (c.cancelled_at is not null or c.amount<>excluded.amount or c.reason<>excluded.reason);
 else
   update public.employee_deductions set cancelled_at=now(),revision=revision+1
     where permission_day_id=p_day_id and cancelled_at is null;
 end if;
end $$;
revoke execute on function public.sync_permission_charge(uuid) from public,anon,authenticated;

create function public.permission_charge_changed()
returns trigger language plpgsql security invoker set search_path='' as $$
begin
 if tg_table_name='attendance_days' then
   perform public.sync_permission_charge(new.id);
 elsif tg_op='DELETE' then
   perform public.sync_permission_charge(old.attendance_day_id);
 else
   if tg_op='UPDATE' and old.attendance_day_id<>new.attendance_day_id then
     perform public.sync_permission_charge(old.attendance_day_id);
   end if;
   if tg_op='UPDATE' or new.ended_at is not null then perform public.sync_permission_charge(new.attendance_day_id); end if;
 end if;
 return null;
end $$;
revoke execute on function public.permission_charge_changed() from public,anon,authenticated;
create trigger sync_closed_permissions after insert or update or delete on public.attendance_permissions
for each row execute function public.permission_charge_changed();
create trigger sync_full_day_charge after update of status,check_in_at on public.attendance_days
for each row when (old.status is distinct from new.status or old.check_in_at is distinct from new.check_in_at)
execute function public.permission_charge_changed();
do $$
declare day_id uuid;
begin
 for day_id in select p.attendance_day_id from public.attendance_permissions p
    where ended_at is not null group by p.attendance_day_id
    having sum(extract(epoch from (p.ended_at-p.started_at)))>7200
 loop
   perform public.sync_permission_charge(day_id);
 end loop;
end $$;
create function public.attendance_charges_for_month(emp jsonb, first_day date)
 returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare
 last_day date:=least((now() at time zone 'Africa/Cairo')::date,(first_day+interval '1 month - 1 day')::date);
 details jsonb;
begin
    with rates as (
      select h.effective_from,h.monthly_salary
      from public.employee_salary_history h
      where h.user_id=(emp->>'user_id')::uuid and h.effective_from<=last_day
    ), closed as (
      select a.work_date,coalesce(sum(extract(epoch from (p.ended_at-p.started_at))),0) as seconds_away
      from public.attendance_days a join public.attendance_permissions p on p.attendance_day_id=a.id
      where a.user_id=(emp->>'user_id')::uuid and a.work_date between first_day and last_day and p.ended_at is not null
      group by a.work_date
    ), entries as (
      select m.* from public.employee_deductions m where m.user_id=(emp->>'user_id')::uuid
        and m.work_date between first_day and last_day and m.cancelled_at is null
    ), daily as (
      select d,coalesce((select seconds_away from closed where work_date=(d->>'work_date')::date),0) as seconds_away,
        coalesce((select sum(amount) from entries where work_date=(d->>'work_date')::date),0) as manual_day,
        coalesce((select monthly_salary from rates where effective_from<=(d->>'work_date')::date
        order by effective_from desc limit 1),(emp->>'monthly_salary')::numeric,0) as salary
      from jsonb_array_elements(emp->'days') as days(d)
    ), charges as (
      select d,seconds_away,manual_day,salary,salary/greatest((emp->>'scheduled_days')::numeric,1) as rate
      from daily
    ), days_with_amounts as (
      select *,round(rate*coalesce((d->>'deduction_days')::numeric,0),2) as attendance,
        case when d->>'status'='إذن معتمد' then 0
             when (d->>'deduction_days')::numeric=1 then
               case when seconds_away>7200 then 0
                    else round(rate*greatest((seconds_away/60)::int-60,0)/720,2) end
             else round(rate*greatest((d->>'permission_minutes')::numeric-60,0)/720,2) end as permission
      from charges
    ), totals as (
      select coalesce(jsonb_agg(d||jsonb_build_object(
        'monthly_salary_for_day',salary,'daily_rate',round(rate,4),
        'manual_deduction',manual_day,'attendance_deduction',attendance,'permission_deduction',permission
      ) order by d->>'work_date'),'[]'::jsonb) as days,
      coalesce(sum(attendance),0) as attendance_total,coalesce(sum(permission),0) as permission_total
      from days_with_amounts
    ), manual as (
      select coalesce(sum(m.amount),0) as total,
      coalesce(jsonb_agg(to_jsonb(m)-'user_id'-'created_by'-'adjusted_by'-'cancelled_at' order by m.work_date,m.created_at),'[]'::jsonb) as items
      from entries m
    ), latest as (
      select coalesce((select monthly_salary from rates order by effective_from desc limit 1),
        (emp->>'monthly_salary')::numeric,0) as salary
    )
    select jsonb_build_object(
      'monthly_salary',latest.salary,
      'salary_history',coalesce((select jsonb_agg(to_jsonb(r) order by effective_from) from rates r
        where effective_from>=first_day or effective_from=(select max(effective_from) from rates where effective_from<first_day)),'[]'::jsonb),
      'hourly_rate',round(latest.salary/greatest((emp->>'scheduled_days')::numeric,1)/12,4),
      'days',totals.days,'attendance_deduction_total',totals.attendance_total,
      'permission_deduction_total',totals.permission_total,
      'manual_deduction_total',manual.total,'manual_deductions',manual.items
    ) into details from totals,manual,latest;

 return details;
end $$;
revoke execute on function public.attendance_charges_for_month(jsonb,date) from public,anon,authenticated;
CREATE OR REPLACE FUNCTION public.admin_attendance_month_with_deductions(p_month date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  today date := (now() at time zone 'Africa/Cairo')::date;
  first_day date := date_trunc('month',coalesce(p_month,today)::timestamp)::date;
  emp jsonb;
  details jsonb;
  result jsonb := '[]'::jsonb;
begin
  if auth.uid() is null or public.is_admin() is not true then raise exception 'هذه البيانات للمدير فقط'; end if;
  for emp in select value from jsonb_array_elements(public.admin_attendance_month(first_day)->'employees')
  loop
    details:=public.attendance_charges_for_month(emp,first_day);
    result := result || jsonb_build_array(emp || details);
  end loop;
  return jsonb_build_object('month',first_day,'employees',result);
end;
$function$
;
CREATE OR REPLACE FUNCTION public.employee_my_attendance_month(p_month date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := auth.uid();
  v_month date := date_trunc('month',coalesce(p_month,(now() at time zone 'Africa/Cairo')::date))::date;
  v_today date := (now() at time zone 'Africa/Cairo')::date;
  v_start date;
  v_end date;
  v_data jsonb;
  details jsonb;
  v_salary numeric;
begin
  if v_uid is null then raise exception 'يجب تسجيل الدخول أولاً'; end if;
  if public.app_role() is distinct from 'staff' then raise exception 'الخدمة متاحة لحساب الموظف فقط'; end if;
  select effective_from,monthly_salary into v_start,v_salary from public.employee_salary where user_id=v_uid;
  if v_start is null then raise exception 'بيانات الموظف غير مكتملة'; end if;
  v_end := least((v_month + interval '1 month - 1 day')::date,v_today);
  select coalesce(jsonb_agg(jsonb_build_object(
    'work_date',d.day_date,
    'status',case when ad.status='excused' then 'إذن معتمد' when ad.status='absent' then 'غياب' when ad.check_in_at is not null then 'حاضر' when d.day_date<v_today then 'غياب' when (now() at time zone 'Africa/Cairo')::time>=time '09:30' then 'لم يسجل الحضور' when (now() at time zone 'Africa/Cairo')::time>time '09:15' then 'لم يسجل الحضور' else 'لم يسجل الحضور بعد' end,
    'check_in_at',ad.check_in_at,
    'shift_ended_at',ad.shift_ended_at,
    'overtime_started_at',ad.overtime_started_at,
    'overtime_ended_at',ad.overtime_ended_at,
    'overtime_minutes',coalesce((extract(epoch from (coalesce(ad.overtime_ended_at,case when d.day_date=v_today then now() else ad.overtime_started_at end)-ad.overtime_started_at))/60)::int,0),
    'permission_minutes',coalesce((select sum(extract(epoch from (coalesce(p.ended_at,case when d.day_date=v_today then now() else p.started_at end)-p.started_at))/60)::int from public.attendance_permissions p where p.attendance_day_id=ad.id),0),
    'permission_open',exists(select 1 from public.attendance_permissions p where p.attendance_day_id=ad.id and p.ended_at is null),
      'deduction_days',case when ad.status='excused' then 0 when ad.status='absent' then 1 when ad.check_in_at is not null and (ad.check_in_at at time zone 'Africa/Cairo')::time>time '09:30' then 1 when ad.check_in_at is not null and (ad.check_in_at at time zone 'Africa/Cairo')::time>time '09:15' then 0.5 when ad.check_in_at is null and d.day_date<v_today then 1 when ad.check_in_at is null and d.day_date=v_today and (now() at time zone 'Africa/Cairo')::time>time '09:30' then 1 when ad.check_in_at is null and d.day_date=v_today and (now() at time zone 'Africa/Cairo')::time>time '09:15' then 0.5 else 0 end,
    'note',ad.note
  ) order by d.day_date),'[]'::jsonb) into v_data
  from generate_series(greatest(v_month,v_start),v_end,interval '1 day') gs(day_date)
  cross join lateral (select gs.day_date::date as day_date) d
  left join public.attendance_days ad on ad.user_id=v_uid and ad.work_date=d.day_date
  where extract(isodow from d.day_date)<>5 or ad.id is not null;
  details:=public.attendance_charges_for_month(jsonb_build_object(
    'user_id',v_uid,'days',v_data,'monthly_salary',v_salary,
    'scheduled_days',(select count(*) from generate_series(v_month::timestamp,v_month+interval '1 month - 1 day',interval '1 day') g(d) where extract(isodow from g.d)<>5)
  ),v_month);
  return jsonb_build_object('month',v_month,'today',v_today,
    'local_time',to_char(now() at time zone 'Africa/Cairo','HH24:MI'),
    'attendance_deduction_total',details->'attendance_deduction_total',
    'permission_deduction_total',details->'permission_deduction_total',
    'manual_deduction_total',details->'manual_deduction_total',
    'days',(select coalesce(jsonb_agg(v-'daily_rate'-'monthly_salary_for_day' order by v->>'work_date'),'[]'::jsonb)
      from jsonb_array_elements(details->'days') t(v)));
end
$function$
;
notify pgrst,'reload schema';
