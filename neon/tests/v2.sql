do $t$
declare u uuid:=gen_random_uuid();token text:=repeat('c',64);o uuid;b uuid;i uuid;staff uuid:=gen_random_uuid();stafftoken text:=repeat('e',64);r jsonb;name text:='TEST-'||gen_random_uuid()::text;
begin
 begin
 insert into shop_private.members(id,email) values(u,name||'@example.invalid'),(staff,name||'s@example.invalid');
 insert into public.app_users(user_id,role) values(u,'admin'),(staff,'staff');
 insert into shop_private.sessions(hash,member,expires) values(sha256(convert_to(token,'UTF8')),u,now()+interval '10 minutes'),(sha256(convert_to(stafftoken,'UTF8')),staff,now()+interval '10 minutes');
 perform set_config('shop.uid',u::text,true);
 if shop_private.shop_request('admin_v2_settings','{}',stafftoken)->>'fault'<>'403' then raise exception 'staff cost access';end if;
 perform shop_private.shop_request('admin_v2_rate','{"code":"primary","amount":35}',token);
 perform shop_private.shop_request('admin_v2_rate','{"code":"wire","amount":5}',token);
 perform shop_private.shop_request('admin_v2_rate','{"code":"supplement","amount":8}',token);
 insert into public.books(name,term,stock,price) values(name||' ٢ب',2,5,100) returning id into b;
 r:=shop_private.shop_request('save_library_order_v3',jsonb_build_object('p_phone','201000000000','p_method','instapay','p_customer_name',name,'p_paid',50,'p_items',jsonb_build_array(jsonb_build_object('term',2,'book_id',b,'name',name||' ٢ب','quantity',2,'wire_binding',true,'supplement',true))),token);
 o:=(r->>'id')::uuid;
 if (select amount from shop_private.v2_order_cost where order_id=o) is distinct from 96::numeric then raise exception 'wrong cost';end if;
 if not exists(select from public.payments where order_id=o and method='instapay' and received_by=u and amount=50) then raise exception 'bad payment';end if;
 perform shop_private.shop_request('admin_v2_permissions',jsonb_build_object('id',staff,'stock',false,'edit',false,'pay',false,'print',false,'deliver',false),token);
 if shop_private.shop_request('add_library_payment',jsonb_build_object('p_order_id',o,'p_amount',10),stafftoken)->>'fault'<>'403' then raise exception 'staff payment';end if;
 if shop_private.shop_request('v2_queue_set',jsonb_build_object('id',o,'priority',2),stafftoken)->>'fault'<>'403' then raise exception 'staff queue';end if;
 perform shop_private.shop_request('admin_v2_machine',jsonb_build_object('name',name),token);
 perform shop_private.shop_request('v2_queue_set',jsonb_build_object('id',o,'priority',2,'machine',(select id from shop_private.v2_machines where v2_machines.name=(select split_part(email,'@',1) from shop_private.members where id=u) limit 1),'due','2027-01-03'),token);
 perform shop_private.shop_request('admin_v2_order_cost',jsonb_build_object('id',o,'amount',80),token);
 if not exists(select from shop_private.v2_order_cost where order_id=o and kind='actual' and amount=80) then raise exception 'actual cost';end if;

 perform shop_private.shop_request('save_library_order_v3',jsonb_build_object('p_order_id',o,'p_phone','201000000000','p_customer_name',name||' edited','p_paid',50,'p_items',jsonb_build_array(jsonb_build_object('term',2,'book_id',b,'name',name||' ٢ب','quantity',2,'wire_binding',true,'supplement',true))),token);
 if not exists(select from shop_private.v2_order_cost where order_id=o and kind='actual' and amount=80) then raise exception 'unchanged cost lost';end if;
 perform shop_private.shop_request('admin_v2_client_save',jsonb_build_object('name',name,'period','month','fee',100,'expires','2027-01-31'),token);
 if not exists(select from shop_private.v2_clients c where c.name=(select split_part(email,'@',1) from shop_private.members where id=u)) then raise exception 'subscription missing';end if;
 perform shop_private.shop_request('add_library_payment',jsonb_build_object('p_order_id',o,'p_amount',10,'p_method','cash'),token);
 if not exists(select from public.payments where order_id=o and method='cash' and amount=10) then raise exception 'cash';end if;
 r:=shop_private.shop_request('admin_v2_backup','{}',token);
 if r?'password' or r?'sessions' or not(r?'orders') or not(r?'staff') then raise exception 'bad backup';end if;
 if not exists(select from shop_private.v2_audit where entity='orders' and actor=u and action='INSERT' and after_row->>'id'=o::text) then raise exception 'no audit';end if;
 if shop_private.shop_request('admin_v2_audit','{}',stafftoken)->>'fault'<>'403' then raise exception 'staff audit';end if;
 perform shop_private.v2_daily_backup();
 if not exists(select from shop_private.v2_daily where day=(now() at time zone 'Africa/Cairo')::date) then raise exception 'missing backup';end if;
 raise exception sqlstate 'ZX101' using message='discard fixtures';
 exception when sqlstate 'ZX101' then null;end;
end$t$;
