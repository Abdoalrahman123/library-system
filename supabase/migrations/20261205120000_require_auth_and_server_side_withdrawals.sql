-- شغّل الملف ده بعد ما تعمل مستخدم في Supabase (Authentication > Users)
-- وبعد ما ترفع index.html الجديد (فيه شاشة تسجيل الدخول).
-- بعد التشغيل: الـ anon key لوحده مبقاش يقدر يقرأ ولا يكتب أي حاجة.

-- 1) السحب: التحقق من الرصيد بيحصل في السيرفر (مع قفل عشان مفيش سحبين في نفس اللحظة)
create or replace function public.add_library_withdrawal(
  p_amount numeric,
  p_purpose text,
  p_withdrawn_by text
)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_paid numeric;
  v_returned numeric;
  v_withdrawn numeric;
  v_balance numeric;
  v_id text;
begin
  perform pg_advisory_xact_lock(hashtext('library_cash_balance'));

  if coalesce(p_amount, 0) <= 0 then
    raise exception 'اكتب مبلغ سحب صحيح';
  end if;
  if coalesce(btrim(p_purpose), '') = '' then
    raise exception 'اكتب الغرض من السحب';
  end if;
  if coalesce(btrim(p_withdrawn_by), '') = '' then
    raise exception 'اكتب اسم الشخص الذي قام بالسحب';
  end if;

  select coalesce(sum(paid), 0), coalesce(sum(balance_returned_amount), 0)
    into v_paid, v_returned
    from public.orders;
  select coalesce(sum(amount), 0) into v_withdrawn from public.withdrawals;

  v_balance := v_paid - v_withdrawn - v_returned;
  if p_amount > v_balance then
    raise exception 'المبلغ أكبر من الرصيد الحالي: %', round(v_balance, 2);
  end if;

  insert into public.withdrawals (amount, purpose, withdrawn_by)
  values (round(p_amount, 2), btrim(p_purpose), btrim(p_withdrawn_by))
  returning id::text into v_id;

  return jsonb_build_object(
    'id', v_id,
    'amount', round(p_amount, 2),
    'balance_after', round(v_balance - p_amount, 2)
  );
end;
$function$;

-- 2) دالة التسليم القديمة (set_library_delivery) كانت بتسمح بتعديل delivered_qty
--    من غير فحص الكمية المخصصة. الصفحة الجديدة بتستخدم deliver_library_copy بدلها.
do $$
declare r record;
begin
  for r in
    select p.oid::regprocedure as sig
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'set_library_delivery'
  loop
    execute format('drop function %s', r.sig);
  end loop;
end $$;

-- 3) كل الدوال: للمستخدمين المسجّلين بس (مش anon)
do $$
declare r record;
begin
  for r in
    select p.oid::regprocedure as sig
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and p.proname in (
        'save_library_order_v3', 'add_library_payment', 'delete_library_order',
        'mark_book_made', 'mark_library_copy_printed', 'deliver_library_copy',
        'return_library_balance', 'save_library_book', 'add_library_stock',
        'delete_library_book', 'add_library_withdrawal'
      )
  loop
    execute format('revoke all on function %s from public, anon', r.sig);
    execute format('grant execute on function %s to authenticated', r.sig);
  end loop;
end $$;

-- 4) الجداول: RLS شغّال، والوصول للمسجّلين بس.
--    السحب: قراءة فقط من الجدول، والكتابة بتعدّي على add_library_withdrawal.
--    ملاحظة: الـ policies القديمة على الجداول دي بتتشال وبتتبدّل بالجديدة.
do $$
declare
  t text;
  pol record;
begin
  foreach t in array array['books', 'orders', 'order_items', 'payments', 'withdrawals'] loop
    if to_regclass('public.' || t) is null then
      continue;
    end if;

    execute format('alter table public.%I enable row level security', t);
    for pol in select policyname from pg_policies where schemaname = 'public' and tablename = t loop
      execute format('drop policy %I on public.%I', pol.policyname, t);
    end loop;

    execute format('revoke all on table public.%I from anon', t);

    if t = 'withdrawals' then
      execute format('revoke insert, update, delete on table public.%I from authenticated', t);
      execute format('create policy %I on public.%I for select to authenticated using (true)', t || '_read', t);
    else
      execute format('create policy %I on public.%I for all to authenticated using (true) with check (true)', t || '_authenticated', t);
    end if;
  end loop;
end $$;