import {randomBytes} from 'node:crypto';
const ORIGIN='https://abdoalrahman123.github.io';
const OWNER_API='https://br-snowy-art-bgywbvca-shop.compute.c-9.eu-central-1.aws.neon.tech/';
const HUB_HOST='ep-super-wind-bh38ta5l.c-10.eu-central-1.aws.neon.tech';
const MASTER='neondb', TEMPLATE='print_template';
const headers={'Access-Control-Allow-Origin':ORIGIN,'Access-Control-Allow-Headers':'content-type','Access-Control-Allow-Methods':'POST, OPTIONS','Cache-Control':'no-store','X-Content-Type-Options':'nosniff'};
const send=(data,status=200)=>Response.json(data,{headers,status});
class AppError extends Error{constructor(code,message,status=400){super(message);this.code=code;this.status=status}}
const fail=(code,msg,status)=>{throw new AppError(code,msg,status)};
const sidOK=s=>typeof s==='string'&&/^[a-f0-9]{64}$/.test(s);
const slugOK=s=>typeof s==='string'&&/^shop-[a-f0-9]{20}$/.test(s);
const dbOK=s=>typeof s==='string'&&/^shop_[a-f0-9]{20}$/.test(s);
const qid=s=>{if(!dbOK(s))throw new Error('invalid database id');return '"'+s+'"'};
const text=(x,max)=>typeof x==='string'&&x.trim().length<=max&&!/[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]/u.test(x)?x.trim():null;
const decimal=(v,required=false,positive=false)=>{
 if(v==null||v===''){if(required)fail('input','حدد السعر المطلوب');return null}
 if(typeof v!=='number'&&typeof v!=='string')fail('input','راجع المبلغ');
 const n=Number(v);
 if(!Number.isFinite(n)||n<0||(positive&&n<=0)||n>=1e10||Math.round(n*100)/100!==n)fail('input','راجع السعر واكتب مبلغ صحيح بالجنيه');
 return n;
};
const numDays=v=>{let n=Number(v);if(!Number.isInteger(n)||n<1||n>90)fail('input','مدة التجربة من يوم إلى 90 يوم');return n};
const safeName=n=>n.startsWith('مطبعة')?n:'مطبعة '+n;
const emailOK=s=>typeof s==='string'&&s.length<=254&&/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(s);
function newPass(){return 'PR-'+randomBytes(15).toString('base64url')}
async function query(db,query,params=[],direct=false){
 if(db!==MASTER&&!dbOK(db))throw Error('unapproved target');
 const url=new URL(direct?(process.env.DATABASE_URL_UNPOOLED||process.env.DATABASE_URL):process.env.DATABASE_URL);
 if(url.hostname!==HUB_HOST&&url.hostname!==HUB_HOST.replace(/^([^.]+)/,'$1-pooler'))throw Error('unexpected database host');
 url.pathname='/'+db;
 const result=await fetch('https://'+url.hostname.replace(/^[^.]+/,'api')+'/sql',{method:'POST',redirect:'error',headers:{'Content-Type':'application/json','Neon-Connection-String':url.toString(),'Neon-Raw-Text-Output':'true','Neon-Array-Mode':'true'},body:JSON.stringify({query,params}),signal:AbortSignal.timeout(90000)});
 const v=await result.json();
 if(!result.ok){let e=new Error(v.message||'database failure');e.code=v.code;throw e}
 return v.rows||[];
}
async function json(db,sql,args=[],direct=false){const rows=await query(db,sql,args,direct);return rows.length&&rows[0][0]!=null?JSON.parse(rows[0][0]):null}
async function owner(sid){
 if(!sidOK(sid))fail('auth','سجّل الدخول بحساب المدير أولاً',401);
 let r;
 try{r=await fetch(OWNER_API,{method:'POST',redirect:'error',headers:{'Origin':ORIGIN,'Content-Type':'application/json'},body:JSON.stringify({op:'app_role',a:{},sid}),signal:AbortSignal.timeout(15000)})}catch{fail('owner_unavailable','تعذر التحقق من حساب المدير، حاول مرة أخرى',503)}
 if(!r.ok)fail('auth','سجّل الدخول بحساب المدير الأساسي',403);
 const v=await r.json();
 if(v.data!=='admin')fail('forbidden','إنشاء المطابع وتجديدها للمدير فقط',403);
}
const selectTenant='select to_jsonb(t)::text from provider.tenants t where slug=$1';
async function getTenant(slug){
 if(!slugOK(slug))fail('not_found','الرابط غير صحيح',404);
 let r=await json(MASTER,selectTenant,[slug]);
 if(!r||!dbOK(r.db_name))fail('not_found','المطبعة غير موجودة',404);
 return r;
}
const link=slug=>ORIGIN+'/library-system/client/?shop='+slug;
function safeTenant(r){return {slug:r.slug,name:r.name,admin_email:r.admin_email,pricing_mode:r.pricing_mode,monthly_fee:r.monthly_fee,status:r.status,subscription_kind:r.subscription_kind,trial_days:r.trial_days,expires_at:r.expires_at,created_at:r.created_at,link:link(r.slug)}}
function creationInput(a){
 let name=text(a.name,100);if(!name)fail('input','اكتب اسم المطبعة');
 name=safeName(name);if(name.length>100)fail('input','اسم المطبعة طويل');
 if(!['custom','uniform'].includes(a.pricing_mode))fail('input','اختار نظام التسعير');
 const mode=a.pricing_mode,hex=randomBytes(10).toString('hex'),slug='shop-'+hex,db='shop_'+hex;
 if(typeof a.request_id!=='string'||!(/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(a.request_id)))fail('input','أعد فتح نموذج الإنشاء');
 let email=text(a.admin_email??'',254);
 if(email===null)fail('input','راجع إيميل المدير');
 email=email?email.toLowerCase():slug+'@trial.example';
 if(!emailOK(email))fail('input','راجع إيميل المدير');
 return {slug,db_name:db,request_id:a.request_id,name,admin_email:email,pricing_mode:mode,trial_days:numDays(a.trial_days),primary_price:mode==='uniform'?decimal(a.primary_price,true,true):null,prep_price:mode==='uniform'?decimal(a.prep_price,true,true):null,wire_price:decimal(a.wire_price),supplement_price:decimal(a.supplement_price),monthly_fee:decimal(a.monthly_fee)};
}
async function seed(r,password){
 // Only a fresh database cloned from the data-free, sealed template is accepted.
 const counts=await json(r.db_name,"select jsonb_build_object('members',(select count(*) from shop_private.members),'books',(select count(*) from public.books),'orders',(select count(*) from public.orders))::text",[],true);
 if(counts?.members!==0||counts?.books!==0||counts?.orders!==0)throw Error('template not empty');
 const inserted=await json(r.db_name,`with settings as (
 update shop_private.trial_config set shop_name=$1,expires_at=$2::timestamptz,pricing_mode=$3,primary_price=$4::numeric,prep_price=$5::numeric,wire_price=$6::numeric,supplement_price=$7::numeric where single returning 1
 ), member as (
 insert into shop_private.members(id,email,pass,activated) select gen_random_uuid(),$8,shop_private.crypt($9,shop_private.gen_salt('bf',11)),false from settings returning id
 ), role as (insert into public.app_users(user_id,role) select id,'admin' from member returning user_id)
 select jsonb_build_object('ok',exists(select 1 from role))::text`,[r.name,r.expires_at,r.pricing_mode,r.primary_price,r.prep_price,r.wire_price,r.supplement_price,r.admin_email,password],true);
 if(!inserted?.ok)throw Error('account setup failed');
}
async function create(a){
 const input=creationInput(a);
 let r;
 try{r=await json(MASTER,'select provider.reserve($1::jsonb)::text',[JSON.stringify(input)])}
 catch(e){if(e.message.includes('TRIAL_LIMIT'))fail('limit','وصلت للحد التجريبي 12 مطبعة. تواصل لتوسيع النظام.',409);throw e}
 if(r?.duplicate)fail('duplicate','سبق طلب إنشاء النسخة. حدّث القائمة؛ لو نسيت كلمة المرور استخدم إعادة تعيينها.',409);
 if(!r||!dbOK(r.db_name))throw Error('reservation failed');
 const password=newPass();
 try{
  await query(MASTER,'CREATE DATABASE '+qid(r.db_name)+' TEMPLATE '+TEMPLATE+' ALLOW_CONNECTIONS true',[],true);
  await query(MASTER,'REVOKE CONNECT ON DATABASE '+qid(r.db_name)+' FROM PUBLIC',[],true);
  await seed(r,password);
  const active=await json(MASTER,"update provider.tenants t set status='active',updated_at=now() where slug=$1 and status='provisioning' returning to_jsonb(t)::text",[r.slug]);
  if(!active)throw Error('could not activate');
  return {...safeTenant(active),temporary_password:password};
 }catch(e){
  // Do not delete a database on uncertain provisioning. Never show raw SQL errors or passwords.
  console.error('create failed:',r.slug,e.code||e.name);
  try{await query(MASTER,"update provider.tenants set status='failed',updated_at=now() where slug=$1 and status='provisioning'",[r.slug])}catch{}
  fail('provision_failed','تعذر إنشاء النسخة بالكامل. راجع الحالة في القائمة ولا تكرر التسجيل قبل المراجعة.',503)
 }
}
async function reset(a){
 const r=await getTenant(a.slug);
 if(!['active','paused'].includes(r.status))fail('not_ready','النسخة ليست جاهزة');
 const password=newPass();
 const result=await json(r.db_name,`with member as (update shop_private.members m set pass=shop_private.crypt($2,shop_private.gen_salt('bf',11)),activated=false,attempts=0,blocked_until=null where m.email=$1 and exists(select 1 from public.app_users u where u.user_id=m.id and u.role='admin') returning m.id), revoked as (delete from shop_private.sessions s where s.member in(select id from member) returning 1) select jsonb_build_object('ok',exists(select 1 from member))::text`,[r.admin_email,password]);
 if(!result?.ok)fail('not_found','لم يتم العثور على حساب المدير',404);
 return {...safeTenant(r),temporary_password:password};
}
async function renew(a,monthly){
 const r=await getTenant(a.slug);
 if(!['active','paused'].includes(r.status))fail('not_ready','المطبعة ليست جاهزة');
 const days=monthly?null:numDays(a.days);
 const fee=monthly?decimal(a.monthly_fee):r.monthly_fee;
 const expiry=(await query(MASTER,monthly?"select (greatest(now(),$1::timestamptz)+interval '1 month')::text":"select (greatest(now(),$1::timestamptz)+make_interval(days=>$2::int))::text",monthly?[r.expires_at]:[r.expires_at,days]))[0][0];
 // Gateway registry controls access; the tenant expiry is a second check.
 const res=await json(r.db_name,"update shop_private.trial_config set expires_at=$1::timestamptz where single returning jsonb_build_object('ok',true)::text",[expiry]);
 if(!res?.ok)fail('renew_failed','تعذر تمديد النسخة، حاول مرة أخرى',503);
 const updated=await json(MASTER,`update provider.tenants t set expires_at=$2::timestamptz,subscription_kind=$3,monthly_fee=$4::numeric,status='active',updated_at=now() where slug=$1 and updated_at=$5::timestamptz returning to_jsonb(t)::text`,[r.slug,expiry,monthly?'monthly':r.subscription_kind,fee,r.updated_at]);
 if(!updated)fail('concurrent','تم تغيير البيانات من جهاز آخر. حدّث القائمة وراجع التاريخ.',409);
 return safeTenant(updated);
}
async function provider(op,a,sid){
 await owner(sid);
 if(op==='provider_list'){
  const rows=await json(MASTER,"select coalesce(jsonb_agg(to_jsonb(t) order by created_at desc),'[]')::text from provider.tenants t");
  return {tenants:rows.map(safeTenant),limit:12};
 }
 if(op==='provider_create')return create(a);
 if(op==='provider_reset')return reset(a);
 if(op==='provider_extend')return renew(a,false);
 if(op==='provider_renew')return renew(a,true);
 if(op==='provider_pause'||op==='provider_resume'){
  const r=await getTenant(a.slug);
  if(!['active','paused'].includes(r.status))fail('not_ready','المطبعة ليست جاهزة');
  if(op==='provider_resume'&&Date.parse(r.expires_at)<=Date.now())fail('expired','مدّد الاشتراك أو التجربة أولاً');
  const res=await json(MASTER,"update provider.tenants t set status=$2,updated_at=now() where slug=$1 and status in('active','paused') returning to_jsonb(t)::text",[r.slug,op==='provider_pause'?'paused':'active']);
  return safeTenant(res);
 }
 fail('unknown','طلب غير معروف',404);
}
async function tenant(op,a,sid,slug){
 const r=await getTenant(slug);
 if(!['active','paused'].includes(r.status))fail('not_ready','النسخة لسه مش جاهزة',409);
 const expired=Date.parse(r.expires_at)<=Date.now(),paused=r.status==='paused';
 if(op==='public_meta')return {name:r.name,expires_at:r.expires_at,pricing_mode:r.pricing_mode,active:!expired&&!paused,status:paused?'paused':expired?'expired':'active'};
 if(expired||paused)fail(paused?'trial_paused':'trial_expired',paused?'تم إيقاف النسخة من إدارة الاشتراكات. تواصل مع مزود النظام.':'انتهت الفترة المتاحة. تواصل مع مزود النظام للتجديد.',403);
 if(op!=='login'&&!sidOK(sid))fail('auth','سجّل الدخول أولاً',401);
 if(op==='login'&&(typeof a.email!=='string'||typeof a.password!=='string'||a.email.length>254||a.password.length>200))fail('input','راجع بيانات الدخول');
 const data=await json(r.db_name,'select shop_private.shop_request($1,$2::jsonb,$3)::text',[op,JSON.stringify(a),sid]);
 if(data?.trial_expired)fail('trial_expired','انتهت الفترة المتاحة. تواصل مع مزود النظام للتجديد.',403);
 if(data?.fault)fail(data.fault===401?'auth':data.fault===429?'locked':op==='login'?'invalid_credentials':'forbidden',data.fault===429?'محاولات كثيرة، حاول بعد دقائق.':op==='login'?'الإيميل أو كلمة المرور غير صحيح':'غير مصرح بالعملية',data.fault);
 return data;
}
export default {async fetch(req){
 if(req.method==='OPTIONS')return new Response(null,{status:204,headers});
 const health=req.method==='GET'&&new URL(req.url).pathname==='/health';
 if(!health&&(req.method!=='POST'||req.headers.get('origin')!==ORIGIN||req.headers.get('content-type')?.split(';')[0]!=='application/json'))return send({error:'غير مصرح'},403);
 try{
  if(health){await query(MASTER,'select 1 from provider.tenants limit 1');return send({ready:true})}
  const raw=await req.text();if(raw.length>1000000)fail('size','الطلب أكبر من الحد المسموح',413);
  let body;try{body=JSON.parse(raw)}catch{fail('json','طلب غير صحيح')}
  const {op,a={},sid='',tenant:slug}=body||{};
  if(typeof op!=='string'||op.length>100||!a||Array.isArray(a)||typeof a!=='object'||typeof sid!=='string'||sid.length>64)fail('input','طلب غير صحيح');
  if(op.startsWith('provider_'))return send({data:await provider(op,a,sid)});
  return send({data:await tenant(op,a,sid,slug)});
 }catch(e){
  if(e instanceof AppError)return send({code:e.code,error:e.message},e.status);
  if(e.code==='P0001'&&/[ء-ي]/.test(e.message))return send({error:e.message,code:e.code},400);
  console.error('hub operation failed',e.code||e.name);return send({error:'تعذر الاتصال بالخدمة مؤقتًا. حاول مرة أخرى.',code:'service_error'},503)
 }
}};
export {creationInput,safeTenant,create,tenant,provider,query,json,owner};
