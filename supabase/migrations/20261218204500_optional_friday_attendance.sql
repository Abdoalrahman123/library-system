-- Fridays are optional. Only explicit attendance records appear in reports.
-- Keep the regular scheduled_days divisor for the whole month.
CREATE OR REPLACE FUNCTION public.employee_attendance_action(p_action text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
declare
  v_uid uuid := auth.uid();
  v_today date := (now() at time zone 'Africa/Cairo')::date;
  v_local_time time := (now() at time zone 'Africa/Cairo')::time;
  v_day public.attendance_days%rowtype;
  v_now timestamptz := now();
begin
  if v_uid is null then raise exception 'يجب تسجيل الدخول أولاً'; end if;
  if public.app_role() is distinct from 'staff' then raise exception 'الخدمة متاحة لحساب الموظف فقط'; end if;
  if not exists(select 1 from public.employee_salary where user_id=v_uid and effective_from<=v_today) then
    raise exception 'تاريخ بدء العمل غير صالح';
  end if;
  if p_action is null or p_action not in ('arrive','permission','return','close_day','overtime_start','overtime_end') then raise exception 'إجراء غير صحيح'; end if;
  if p_action='arrive' then
    select * into v_day from public.attendance_days where user_id=v_uid and work_date=v_today for update;
    if found and v_day.check_in_at is not null then raise exception 'تم تسجيل حضورك بالفعل اليوم'; end if;
    insert into public.attendance_days(user_id,work_date,status,check_in_at)
    values(v_uid,v_today,'present',v_now)
    on conflict(user_id,work_date) do update set check_in_at=excluded.check_in_at,status='present',updated_at=now()
    where attendance_days.check_in_at is null;
    if not found then raise exception 'تم تسجيل حضورك بالفعل اليوم'; end if;
  else
    select * into v_day from public.attendance_days where user_id=v_uid and work_date=v_today for update;
    if not found or v_day.check_in_at is null then raise exception 'سجل حضورك أولاً'; end if;
    if p_action='permission' then
      if v_day.shift_ended_at is not null then raise exception 'تم قفل يوم العمل'; end if;
      if exists(select 1 from public.attendance_permissions p where p.attendance_day_id=v_day.id and p.ended_at is null) then
        raise exception 'يوجد إذن مفتوح بالفعل';
      end if;
      insert into public.attendance_permissions(attendance_day_id,started_at) values(v_day.id,v_now);
    elsif p_action='return' then
      if v_day.shift_ended_at is not null then raise exception 'تم قفل يوم العمل'; end if;
      update public.attendance_permissions p set ended_at=v_now
      where p.attendance_day_id=v_day.id and p.ended_at is null;
      if not found then raise exception 'لا يوجد إذن مفتوح لتسجيل العودة'; end if;
    elsif p_action='close_day' then
      if v_local_time < time '21:00' then raise exception 'يمكن قفل يوم العمل بعد الساعة 9 مساءً'; end if;
      if v_day.shift_ended_at is not null then raise exception 'تم قفل يوم العمل بالفعل'; end if;
      if exists(select 1 from public.attendance_permissions p where p.attendance_day_id=v_day.id and p.ended_at is null) then raise exception 'سجل العودة من الإذن قبل قفل اليوم'; end if;
      update public.attendance_days set shift_ended_at=v_now,updated_at=now() where id=v_day.id;
    elsif p_action='overtime_start' then
      if v_local_time < time '21:00' then raise exception 'يبدأ الوقت الإضافي بعد الساعة 9 مساءً'; end if;
      if v_day.shift_ended_at is not null then raise exception 'تم قفل يوم العمل بالفعل'; end if;
      if exists(select 1 from public.attendance_permissions p where p.attendance_day_id=v_day.id and p.ended_at is null) then raise exception 'سجل العودة من الإذن قبل بدء الوقت الإضافي'; end if;
      update public.attendance_days set shift_ended_at=v_now,overtime_started_at=v_now,updated_at=now() where id=v_day.id;
    else
      if v_day.overtime_started_at is null then raise exception 'لم يبدأ الوقت الإضافي'; end if;
      if v_day.overtime_ended_at is not null then raise exception 'تم إنهاء الوقت الإضافي بالفعل'; end if;
      update public.attendance_days set overtime_ended_at=v_now,updated_at=now() where id=v_day.id;
    end if;
  end if;
  return jsonb_build_object('ok',true,'action',p_action,'work_date',v_today);
end
$function$;

CREATE OR REPLACE FUNCTION public.employee_my_attendance_month(p_month date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
declare
  v_uid uuid := auth.uid();
  v_month date := date_trunc('month',coalesce(p_month,(now() at time zone 'Africa/Cairo')::date))::date;
  v_today date := (now() at time zone 'Africa/Cairo')::date;
  v_start date;
  v_end date;
  v_data jsonb;
begin
  if v_uid is null then raise exception 'يجب تسجيل الدخول أولاً'; end if;
  if public.app_role() <> 'staff' then raise exception 'الخدمة متاحة لحساب الموظف فقط'; end if;
  select effective_from into v_start from public.employee_salary where user_id=v_uid;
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
    'note',ad.note
  ) order by d.day_date),'[]'::jsonb) into v_data
  from generate_series(greatest(v_month,v_start),v_end,interval '1 day') gs(day_date)
  cross join lateral (select gs.day_date::date as day_date) d
  left join public.attendance_days ad on ad.user_id=v_uid and ad.work_date=d.day_date
  where extract(isodow from d.day_date)<>5 or ad.id is not null;
  return jsonb_build_object('month',v_month,'days',v_data);
end
$function$;

CREATE OR REPLACE FUNCTION public.admin_attendance_month(p_month date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
declare
  v_month date := date_trunc('month',coalesce(p_month,(now() at time zone 'Africa/Cairo')::date))::date;
  v_today date := (now() at time zone 'Africa/Cairo')::date;
  v_employees jsonb;
begin
  if auth.uid() is null or not public.is_admin() then raise exception 'هذه البيانات للمدير فقط'; end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'user_id',u.user_id,'email',au.email,'monthly_salary',s.monthly_salary,'effective_from',s.effective_from,
    'scheduled_days',(select count(*) from generate_series(v_month,v_month+interval '1 month - 1 day',interval '1 day') g(d) where extract(isodow from g.d)<>5),
    'days',(select coalesce(jsonb_agg(jsonb_build_object(
      'work_date',g.d::date,
      'status',case when ad.status='excused' then 'إذن معتمد' when ad.status='absent' then 'غياب' when ad.check_in_at is not null then 'حاضر' when g.d::date<v_today then 'غياب' when (now() at time zone 'Africa/Cairo')::time>time '09:30' then 'غياب' when (now() at time zone 'Africa/Cairo')::time>time '09:15' then 'نصف يوم' else 'لم يسجل بعد' end,
      'check_in_at',ad.check_in_at,'shift_ended_at',ad.shift_ended_at,
      'overtime_started_at',ad.overtime_started_at,'overtime_ended_at',ad.overtime_ended_at,
      'overtime_minutes',coalesce((extract(epoch from (coalesce(ad.overtime_ended_at,case when g.d::date=v_today then now() else ad.overtime_started_at end)-ad.overtime_started_at))/60)::int,0),
      'deduction_days',case when ad.status='excused' then 0 when ad.status='absent' then 1 when ad.check_in_at is not null and (ad.check_in_at at time zone 'Africa/Cairo')::time>time '09:30' then 1 when ad.check_in_at is not null and (ad.check_in_at at time zone 'Africa/Cairo')::time>time '09:15' then 0.5 when ad.check_in_at is null and g.d::date<v_today then 1 when ad.check_in_at is null and g.d::date=v_today and (now() at time zone 'Africa/Cairo')::time>time '09:30' then 1 when ad.check_in_at is null and g.d::date=v_today and (now() at time zone 'Africa/Cairo')::time>time '09:15' then 0.5 else 0 end,
      'permission_minutes',coalesce((select sum(extract(epoch from (coalesce(p.ended_at,case when g.d::date=v_today then now() else p.started_at end)-p.started_at))/60)::int from public.attendance_permissions p where p.attendance_day_id=ad.id),0),
      'note',ad.note
    ) order by g.d),'[]'::jsonb)
     from generate_series(greatest(v_month,s.effective_from),least(v_month+interval '1 month - 1 day',v_today),interval '1 day') g(d)
     left join public.attendance_days ad on ad.user_id=u.user_id and ad.work_date=g.d::date
     where extract(isodow from g.d)<>5 or ad.id is not null)
  ) order by au.email),'[]'::jsonb) into v_employees
  from public.app_users u join auth.users au on au.id=u.user_id join public.employee_salary s on s.user_id=u.user_id
  where u.role='staff';
  return jsonb_build_object('month',v_month,'employees',v_employees);
end
$function$;

CREATE OR REPLACE FUNCTION public.admin_set_attendance_full(p_user_id uuid, p_work_date date, p_status text, p_check_in_time time without time zone DEFAULT NULL::time without time zone, p_note text DEFAULT NULL::text, p_shift_end_time time without time zone DEFAULT NULL::time without time zone, p_overtime_start_time time without time zone DEFAULT NULL::time without time zone, p_overtime_end_time time without time zone DEFAULT NULL::time without time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
declare
  v_checkin timestamptz;
  v_shift_end timestamptz;
  v_overtime_start timestamptz;
  v_overtime_end timestamptz;
  v_today date := (now() at time zone 'Africa/Cairo')::date;
  v_now_local time := (now() at time zone 'Africa/Cairo')::time;
begin
  if auth.uid() is null or not public.is_admin() then raise exception 'التعديل للمدير فقط'; end if;
  if p_status not in ('present','absent','excused') then raise exception 'الحالة غير صحيحة'; end if;
  if p_work_date > v_today then raise exception 'لا يمكن تعديل يوم في المستقبل'; end if;
  if not exists(select 1 from public.employee_salary where user_id=p_user_id and effective_from<=p_work_date) then raise exception 'تاريخ الموظف غير صحيح'; end if;
  if p_status='present' then
    if p_check_in_time is null then raise exception 'أدخل وقت الحضور'; end if;
    if p_work_date=v_today and p_check_in_time>(now() at time zone 'Africa/Cairo')::time then raise exception 'وقت الحضور لا يمكن أن يكون في المستقبل'; end if;
    v_checkin := (p_work_date + p_check_in_time) at time zone 'Africa/Cairo';
  elsif p_check_in_time is not null then
    raise exception 'وقت الحضور متاح لحالة حاضر فقط';
  end if;
  if p_status<>'present' and (p_shift_end_time is not null or p_overtime_start_time is not null or p_overtime_end_time is not null) then
    raise exception 'أوقات الشفت والإضافي تتطلب حالة حاضر';
  end if;
  if p_shift_end_time is not null then
    if p_shift_end_time < p_check_in_time then raise exception 'انتهاء الشفت يسبق الحضور'; end if;
    if p_shift_end_time < time '21:00' then raise exception 'انتهاء الشفت يكون الساعة 9 مساءً أو بعدها'; end if;
    if p_work_date=v_today and p_shift_end_time>v_now_local then raise exception 'وقت انتهاء الشفت لا يمكن أن يكون في المستقبل'; end if;
    v_shift_end := (p_work_date + p_shift_end_time) at time zone 'Africa/Cairo';
  end if;
  if p_overtime_start_time is not null then
    if p_shift_end_time is null then raise exception 'أدخل وقت انتهاء الشفت قبل الوقت الإضافي'; end if;
    if p_overtime_start_time < time '21:00' or p_overtime_start_time<p_shift_end_time then raise exception 'وقت الإضافي يجب أن يكون بعد نهاية الشفت'; end if;
    if p_work_date=v_today and p_overtime_start_time>v_now_local then raise exception 'وقت الإضافي لا يمكن أن يكون في المستقبل'; end if;
    v_overtime_start := (p_work_date + p_overtime_start_time) at time zone 'Africa/Cairo';
  elsif p_overtime_end_time is not null then
    raise exception 'أدخل بداية الوقت الإضافي أولاً';
  end if;
  if p_overtime_end_time is not null then
    if p_overtime_end_time<p_overtime_start_time then raise exception 'نهاية الوقت الإضافي تسبق بدايته'; end if;
    if p_work_date=v_today and p_overtime_end_time>v_now_local then raise exception 'نهاية الوقت الإضافي لا يمكن أن تكون في المستقبل'; end if;
    v_overtime_end := (p_work_date + p_overtime_end_time) at time zone 'Africa/Cairo';
  end if;
  insert into public.attendance_days(user_id,work_date,status,check_in_at,note,shift_ended_at,overtime_started_at,overtime_ended_at)
  values(p_user_id,p_work_date,p_status,v_checkin,nullif(btrim(p_note),''),v_shift_end,v_overtime_start,v_overtime_end)
  on conflict(user_id,work_date) do update set status=excluded.status,check_in_at=excluded.check_in_at,note=excluded.note,
    shift_ended_at=excluded.shift_ended_at,overtime_started_at=excluded.overtime_started_at,overtime_ended_at=excluded.overtime_ended_at,updated_at=now();
  return jsonb_build_object('ok',true);
end
$function$;

CREATE OR REPLACE FUNCTION public.admin_set_attendance(p_user_id uuid, p_work_date date, p_status text, p_check_in_time time without time zone DEFAULT NULL::time without time zone, p_note text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
declare v_checkin timestamptz;
begin
  if auth.uid() is null or not public.is_admin() then raise exception 'التعديل للمدير فقط'; end if;
  if p_status not in ('present','absent','excused') then raise exception 'الحالة غير صحيحة'; end if;
  if p_work_date > (now() at time zone 'Africa/Cairo')::date then raise exception 'لا يمكن تعديل يوم في المستقبل'; end if;
  if not exists(select 1 from public.employee_salary where user_id=p_user_id and effective_from<=p_work_date) then raise exception 'تاريخ الموظف غير صحيح'; end if;
  if p_status='present' then
    if p_check_in_time is null then raise exception 'أدخل وقت الحضور'; end if;
    if p_work_date=v_today and p_check_in_time>(now() at time zone 'Africa/Cairo')::time then raise exception 'وقت الحضور لا يمكن أن يكون في المستقبل'; end if;
    v_checkin := (p_work_date + p_check_in_time) at time zone 'Africa/Cairo';
  else
    v_checkin := null;
  end if;
  insert into public.attendance_days(user_id,work_date,status,check_in_at,note)
  values(p_user_id,p_work_date,p_status,v_checkin,nullif(btrim(p_note),''))
  on conflict(user_id,work_date) do update set status=excluded.status,check_in_at=excluded.check_in_at,note=excluded.note,updated_at=now();
  return jsonb_build_object('ok',true);
end
$function$;

CREATE OR REPLACE FUNCTION public.admin_save_attendance_permission(p_interval_id uuid, p_user_id uuid, p_work_date date, p_started_time time without time zone, p_ended_time time without time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
declare
 v_day_id uuid; v_start timestamptz; v_end timestamptz; v_id uuid; v_today date:=(now() at time zone 'Africa/Cairo')::date;
begin
 if auth.uid() is null or not public.is_admin() then raise exception 'تعديل أوقات الإذن للمدير فقط'; end if;
 if p_work_date>v_today then raise exception 'تاريخ اليوم غير صالح'; end if;
 if p_started_time is null or p_ended_time is null or p_ended_time<=p_started_time then raise exception 'أدخل وقت خروج وعودة صحيحين في نفس اليوم'; end if;
 if p_work_date=v_today and p_ended_time>(now() at time zone 'Africa/Cairo')::time then raise exception 'وقت العودة لا يمكن أن يكون في المستقبل'; end if;
 if not exists(select 1 from public.employee_salary s join public.app_users a on a.user_id=s.user_id where s.user_id=p_user_id and a.role='staff' and s.effective_from<=p_work_date) then raise exception 'الموظف أو التاريخ غير صحيح'; end if;
 select id into v_day_id from public.attendance_days where user_id=p_user_id and work_date=p_work_date and check_in_at is not null for update;
 if v_day_id is null then raise exception 'سجل حضور الموظف في هذا اليوم أولاً'; end if;
 v_start:=(p_work_date+p_started_time) at time zone 'Africa/Cairo';
 v_end:=(p_work_date+p_ended_time) at time zone 'Africa/Cairo';
 if exists(select 1 from public.attendance_permissions p where p.attendance_day_id=v_day_id and p.id is distinct from p_interval_id and tstzrange(p.started_at,coalesce(p.ended_at,'infinity'::timestamptz),'[)') && tstzrange(v_start,v_end,'[)')) then
   raise exception 'وقت الإذن يتداخل مع فترة إذن أخرى';
 end if;
 if p_interval_id is null then
   insert into public.attendance_permissions(attendance_day_id,started_at,ended_at) values(v_day_id,v_start,v_end) returning id into v_id;
 else
   update public.attendance_permissions p set started_at=v_start,ended_at=v_end
   where p.id=p_interval_id and p.attendance_day_id=v_day_id returning p.id into v_id;
   if v_id is null then raise exception 'فترة الإذن غير موجودة في هذا اليوم'; end if;
 end if;
 return jsonb_build_object('ok',true,'id',v_id);
end
$function$;

CREATE OR REPLACE FUNCTION public.admin_add_employee_deduction(p_user_id uuid, p_work_date date, p_amount numeric, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
declare v_id uuid;
begin
 if auth.uid() is null or not public.is_admin() then raise exception 'تسجيل الخصم للمدير فقط'; end if;
 if p_amount is null or p_amount<=0 then raise exception 'أدخل قيمة خصم صحيحة أكبر من صفر'; end if;
 if coalesce(btrim(p_reason),'')='' then raise exception 'اكتب سبب الخصم'; end if;
 if p_work_date>(now() at time zone 'Africa/Cairo')::date then raise exception 'لا يمكن تسجيل خصم بتاريخ مستقبلي'; end if;
 if not exists(select 1 from public.employee_salary s join public.app_users a on a.user_id=s.user_id where s.user_id=p_user_id and a.role='staff' and s.effective_from<=p_work_date) then raise exception 'الموظف أو تاريخ الخصم غير صحيح'; end if;
 if extract(isodow from p_work_date)=5 and not exists (
   select 1 from public.attendance_days where user_id=p_user_id and work_date=p_work_date and check_in_at is not null
 ) then raise exception 'الجمعة إجازة ما لم يتم تسجيل الحضور'; end if;
 insert into public.employee_deductions(user_id,work_date,amount,reason,created_by)
 values(p_user_id,p_work_date,round(p_amount,2),btrim(p_reason),auth.uid())
 returning id into v_id;
 return jsonb_build_object('ok',true,'id',v_id);
end
$function$;
