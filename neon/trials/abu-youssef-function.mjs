const origin='https://abdoalrahman123.github.io';
const dbHost="ep-solitary-moon-bg06grqs.c-9.eu-central-1.aws.neon.tech";
const headers={'Access-Control-Allow-Origin':origin,'Access-Control-Allow-Headers':'content-type','Access-Control-Allow-Methods':'POST, OPTIONS','Cache-Control':'no-store','X-Content-Type-Options':'nosniff'};
const send=(data,status=200)=>Response.json(data,{headers,status});
export default {async fetch(req){
 if(req.method==='OPTIONS')return new Response(null,{status:204,headers});
 const health=req.method==='GET'&&new URL(req.url).pathname==='/health';
 if(!health&&(req.method!=='POST'||req.headers.get('origin')!==origin||req.headers.get('content-type')?.split(';')[0]!=='application/json'))return send({},403);
 try{
 const raw=health?'{}':await req.text();
 if(raw.length>1000000)return send({},413);
 const {op='',a={},sid=''}=JSON.parse(raw);
 if(!health&&(typeof op!=='string'||typeof sid!=='string'||!a||Array.isArray(a)||typeof a!=='object'||op.length>80||sid.length>64))return send({},400);
 if(!health&&op!=='login'&&!/^[a-f0-9]{64}$/.test(sid))return send({error:'سجل الدخول أولاً'},401);
 if(op==='login'&&(typeof a.email!=='string'||typeof a.password!=='string'||raw.length>1500))return send({},400);
 const db=process.env.DATABASE_URL,host=new URL(db).hostname;
 if(host!==dbHost&&host!==dbHost.replace(/^([^.]+)/,'$1-pooler'))return send({error:'configuration'},503);
 const r=await fetch('https://'+host.replace(/^[^.]+/,'api')+'/sql',{method:'POST',redirect:'error',headers:{'Content-Type':'application/json','Neon-Connection-String':db,'Neon-Raw-Text-Output':'true','Neon-Array-Mode':'true'},body:JSON.stringify({query:'select shop_private.shop_request($1,$2::jsonb,$3)::text',params:[op,JSON.stringify(a),sid]})});
 const v=await r.json();
 if(!r.ok)return send({error:v.code==='P0001'&&/[ء-ي]/.test(v.message)?v.message:'تعذر تنفيذ العملية',code:v.code},400);
 const data=JSON.parse(v.rows[0][0]);
 if(health)return send({ready:data?.fault===401||data?.trial_expired===true});
 if(data?.trial_expired)return send({code:'trial_expired',error:'انتهت الفترة التجريبية لمطبعة أبو يوسف. تواصل مع مزود النظام للتجديد.'},403);
 return send({data},data?.fault||200);
 }catch{return send({error:'الخدمة غير متاحة مؤقتًا'},503)}
}};