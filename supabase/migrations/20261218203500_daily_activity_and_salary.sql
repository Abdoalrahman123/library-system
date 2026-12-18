-- Keep existing access checks, grants, signatures and legacy response fields.
create or replace function public.admin_order_activity_month(p_month date default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  today date := (now() at time zone 'Africa/Cairo')::date;
  first_day date := date_trunc('month',coalesce(p_month,today)::timestamp)::date;
  result jsonb;
begin
  if auth.uid() is null or not public.is_admin() then raise exception 'متابعة تسجيل الطلبات للمدير فقط'; end if;
  with per_order as (
    select o.created_by, o.order_no, o.customer_name, o.created_at,
      (o.created_at at time zone 'Africa/Cairo')::date as work_date,
      greatest(0,coalesce(o.paid,0)-coalesce(o.balance_returned_amount,0)) as net_paid,
      coalesce(sum(i.quantity),0) as copies,
      coalesce(sum(i.quantity*i.unit_price),0) as total,
      coalesce(sum(least(i.quantity,coalesce(i.delivered_qty,0))*i.unit_price),0) as delivered
    from public.orders o left join public.order_items i on i.order_id=o.id
    where o.created_at >= (first_day::timestamp at time zone 'Africa/Cairo')
      and o.created_at < ((least(today+1,(first_day+interval '1 month')::date))::timestamp at time zone 'Africa/Cairo')
    group by o.id
  ), per_day as (
    select created_by, work_date, count(*) as order_count,
      jsonb_agg(order_no order by created_at,order_no) as order_numbers,
      jsonb_agg(jsonb_build_object(
        'order_no',order_no,'customer_name',customer_name,'created_at',created_at,
        'copies',copies,'total',total,'delivered',delivered,'net_paid',net_paid,
        'due',greatest(delivered-net_paid,0)
      ) order by created_at,order_no) as orders
    from per_order group by created_by,work_date
  ), activity as (
  select d.created_by as owner_id, sum(d.order_count)::bigint as monthly_total,
    jsonb_agg(to_jsonb(d)-'created_by' order by d.work_date desc) as days
  from per_day d group by d.created_by), roster as (
    select a.user_id,u.email,a.role from public.app_users a
    join auth.users u on u.id=a.user_id where a.role in ('staff','admin')
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'user_id',coalesce(r.user_id,x.owner_id),'role',r.role,
    'email',coalesce(r.email,case when x.owner_id is null then 'غير محدد' else 'حساب سابق' end),
    'monthly_total',coalesce(x.monthly_total,0),'days',coalesce(x.days,'[]'::jsonb)
  ) order by case r.role when 'staff' then 1 when 'admin' then 2 else 3 end,r.email,x.owner_id),'[]'::jsonb)
  into result from roster r full join activity x on x.owner_id=r.user_id
  where r.role='staff' or x.monthly_total>0;
  return jsonb_build_object('month',first_day,'employees',result);
end;
$$;

create or replace function public.employee_my_order_activity_month(p_month date default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  today date := (now() at time zone 'Africa/Cairo')::date;
  first_day date := date_trunc('month',coalesce(p_month,today)::timestamp)::date;
  uid uuid := auth.uid();
  result jsonb;
begin
  if uid is null or public.app_role() is distinct from 'staff' then
    raise exception 'متابعة الطلبات متاحة لحساب الموظف فقط';
  end if;
  with per_order as (
    select o.created_by, o.order_no, o.customer_name, o.created_at,
      (o.created_at at time zone 'Africa/Cairo')::date as work_date,
      greatest(0,coalesce(o.paid,0)-coalesce(o.balance_returned_amount,0)) as net_paid,
      coalesce(sum(i.quantity),0) as copies,
      coalesce(sum(i.quantity*i.unit_price),0) as total,
      coalesce(sum(least(i.quantity,coalesce(i.delivered_qty,0))*i.unit_price),0) as delivered
    from public.orders o left join public.order_items i on i.order_id=o.id
    where o.created_by=uid
      and o.created_at >= (first_day::timestamp at time zone 'Africa/Cairo')
      and o.created_at < ((least(today+1,(first_day+interval '1 month')::date))::timestamp at time zone 'Africa/Cairo')
    group by o.id
  ), per_day as (
    select created_by, work_date, count(*) as order_count,
      jsonb_agg(order_no order by created_at,order_no) as order_numbers,
      jsonb_agg(jsonb_build_object(
        'order_no',order_no,'customer_name',customer_name,'created_at',created_at,
        'copies',copies,'total',total,'delivered',delivered,'net_paid',net_paid,
        'due',greatest(delivered-net_paid,0)
      ) order by created_at,order_no) as orders
    from per_order group by created_by,work_date
  ), activity as (
  select d.created_by as owner_id, sum(d.order_count)::bigint as monthly_total,
    jsonb_agg(to_jsonb(d)-'created_by' order by d.work_date desc) as days
  from per_day d group by d.created_by)
  select jsonb_build_object('monthly_total',x.monthly_total,'days',x.days) into result
    from activity x;
  return jsonb_build_object('month',first_day) ||
    coalesce(result,jsonb_build_object('monthly_total',0,'days','[]'::jsonb));
end;
$$;

-- employee_salary.effective_from is the first working day. Keep it intact.
create or replace function public.admin_attendance_month_with_deductions(p_month date default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  today date := (now() at time zone 'Africa/Cairo')::date;
  first_day date := date_trunc('month',coalesce(p_month,today)::timestamp)::date;
  last_day date := least(today,(first_day+interval '1 month - 1 day')::date);
  emp jsonb;
  details jsonb;
  result jsonb := '[]'::jsonb;
begin
  if auth.uid() is null or not public.is_admin() then raise exception 'هذه البيانات للمدير فقط'; end if;
  for emp in select value from jsonb_array_elements(public.admin_attendance_month(first_day)->'employees')
  loop
    with rates as (
      select h.effective_from,h.monthly_salary
      from public.employee_salary_history h
      where h.user_id=(emp->>'user_id')::uuid and h.effective_from<=last_day
    ), daily as (
      select d,coalesce((select monthly_salary from rates where effective_from<=(d->>'work_date')::date
        order by effective_from desc limit 1),(emp->>'monthly_salary')::numeric,0) as salary
      from jsonb_array_elements(emp->'days') as days(d)
    ), charges as (
      select d,salary,salary/greatest((emp->>'scheduled_days')::numeric,1) as rate
      from daily
    ), days_with_amounts as (
      select *,round(rate*coalesce((d->>'deduction_days')::numeric,0),2) as attendance,
        case when d->>'status'='إذن معتمد' then 0
             else round(rate*greatest((d->>'permission_minutes')::numeric-60,0)/720,2) end as permission
      from charges
    ), totals as (
      select coalesce(jsonb_agg(d||jsonb_build_object(
        'monthly_salary_for_day',salary,'daily_rate',round(rate,4),
        'attendance_deduction',attendance,'permission_deduction',permission
      ) order by d->>'work_date'),'[]'::jsonb) as days,
      coalesce(sum(attendance),0) as attendance_total,coalesce(sum(permission),0) as permission_total
      from days_with_amounts
    ), manual as (
      select coalesce(sum(m.amount),0) as total,
      coalesce(jsonb_agg(to_jsonb(m)-'user_id'-'created_by' order by m.work_date,m.created_at),'[]'::jsonb) as items
      from public.employee_deductions m where m.user_id=(emp->>'user_id')::uuid
      and m.work_date between first_day and last_day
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
    result := result || jsonb_build_array(emp || details);
  end loop;
  return jsonb_build_object('month',first_day,'employees',result);
end;
$$;
