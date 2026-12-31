// Offline regression checks. No real users or network. Run: node tests/core.cjs
const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict');
const html=fs.readFileSync(__dirname+'/../client/index.html','utf8');
const scripts=[...html.matchAll(/<script[^>]*>([\s\S]*?)<\/script>/g)].map(m=>m[1]);
const ids=[...html.split('<script')[0].matchAll(/\sid="([^"]+)"/g)].map(m=>m[1]);
assert.equal(new Set(ids).size,ids.length);
function field(){
  const classes=new Set(),attributes=new Map();
  return {innerHTML:'',value:'',checked:false,disabled:false,dataset:{},children:[],
    replaceChildren(){this.innerHTML=''},addEventListener(){},appendChild(c){this.children.push(c)},
    querySelectorAll(){return []},querySelector(s){return ['.line-wire','.line-supplement'].includes(s)?field():null},checkValidity(){return true},
    focus(){},setAttribute(k,v){attributes.set(k,v)},getAttribute(k){return attributes.get(k)},
    classList:{contains:c=>classes.has(c),add:c=>classes.add(c),remove:c=>classes.delete(c),
      toggle(c,on){if(on)classes.add(c);else classes.delete(c)}}
  };
}
const nodes=Object.fromEntries([...ids,'completedSearch','completedResults'].map(i=>[i,field()]));
const document={body:field(),getElementById:i=>nodes[i],createElement:field,addEventListener(){},querySelectorAll(){return []},querySelector(){return null}};
class TestDate extends Date{constructor(...args){super(...(args.length?args:['2026-12-18T07:01:00Z']))}}
const context=vm.createContext({document,Date:TestDate,URLSearchParams,console,setTimeout(){},setInterval(){},clearTimeout(){}});
context.window=context; context.location={search:'?shop=shop-11111111111111111111'};
function fakeClient(){
  const book={name:'رياضة ١',price:25,stock:1,id:'b1'};
  const item={id:'i1',books:book,book_id:book.id,quantity:3,unit_price:25,allocated:2,delivered_qty:2,printed_qty:2,missing:1};
  const base={term:1,id:'o1',order_no:1,order_items:[item],customer_name:'عميل أ',paid:35,created_at:'2026-12-17T22:05:00Z'};
  const done={...base,term:2,id:'o2',order_no:2,paid:100,customer_name:'عميل ب',order_items:[{...item,id:'i2',allocated:3,delivered_qty:3,missing:0}]};
  const tables={books:[book],orders:[base,done],withdrawals:[{id:'w1',amount:10,created_at:base.created_at}]};
  const order={order_no:1,customer_name:'عميل أ',copies:3,total:75,delivered:50,net_paid:35,due:15,created_at:base.created_at};
  const day={work_date:'2026-12-18',order_count:2,orders:[order,{...order,customer_name:'عميل ب',order_no:2,delivered:75,net_paid:100,due:0}]};
  const person={user_id:'s1',role:'staff',email:'staff@example.test',days:[day]};
  const att={...person,monthly_salary:1500,hourly_rate:5,attendance_deduction_total:80,permission_deduction_total:0,manual_deduction_total:5,
    salary_history:[{effective_from:'2026-12-01',monthly_salary:2160},{effective_from:'2026-12-18',monthly_salary:1500}],
    days:[{work_date:'2026-12-17',monthly_salary_for_day:2160,attendance_deduction:80,status:'غياب',note:'ملاحظة محفوظة'}]};
  window.calls=[];window.alerts=[];window.alert=m=>alerts.push(m);window.confirm=()=>true;
  window.testRole='admin';
  let arrived=false,authCallback;
  const client={
    auth:{getSession:async()=>({data:{session:{access_token:'test'}}}),onAuthStateChange:f=>authCallback=f,signOut:async()=>authCallback('SIGNED_OUT'),signInWithPassword:async()=>({})},
    from(name){return {select(){return this},order(){return this},range:async()=>({data:tables[name],count:tables[name].length})}},
    channel(){return this},on(){return this},subscribe(){return this},removeChannel(){},
    async rpc(n,args){
      window.calls.push([n,args]);
      if(n==='mark_library_copy_printed')return {data:{pickup:window.pickupEvent}};
      if(n==='app_role')return {data:window.testRole};
      if(n==='public_meta')return {data:{name:'مطبعة اختبار',pricing_mode:'uniform',active:true,status:'active',expires_at:'2027-01-07T09:00:00Z'}};
      if(n==='trial_settings')return {data:{pricing_mode:'uniform',primary_price:91,prep_price:121,wire_price:7.5,supplement_price:4,expires_at:'2027-01-07T09:00:00Z'}};
      if(n==='v2_production')return {data:{machines:[{id:'m1',name:'ماكينة اختبار',enabled:true}],waste:[]}};
      if(n==='admin_v2_settings')return {data:{employees:[{id:'s1',email:'staff@example.test'}],rates:[{code:'primary',amount:35}],book_cost:[]}};
      if(n==='admin_v2_finance')return {data:{costs:[{id:'o2',amount:50,kind:'actual'}],payments:[{method:'cash',amount:135}],refunds:[],waste:0}};
      if(n==='admin_v2_clients')return {data:[{id:'sub1',name:'مطبعة اختبار',fee:10,expires_on:'2027-01-01'}]};
      if(n==='admin_order_activity_month')return {data:{employees:args.p_month==='2026-12-01'?[person,{email:'غير محدد',days:[{...day,work_date:'2026-12-17',orders:[{...order,order_no:4,due:0,net_paid:50}]}]}]:[]}};
      if(n==='employee_my_order_activity_month')return {data:person};
      if(n==='admin_attendance_month_with_deductions')return {data:{employees:[att]}};
      if(n==='employee_my_attendance_month')return {data:{days:arrived?[{work_date:'2026-12-18',check_in_at:'2026-12-18T07:00:00Z',status:'حاضر'}]:[]}};
      if(n==='employee_attendance_action')arrived=true;
      return {data:[]};
    }
  };
  window.mockClient=client;
}
const run=s=>vm.runInContext(s,context);
run('('+fakeClient.toString()+')()');
scripts.forEach(s=>run(s.replace("const db=createShopClient();","const db=window.mockClient;")));
const tick=()=>new Promise(resolve=>setImmediate(resolve));
const values=()=>[...nodes.orderActivitySummary.innerHTML.matchAll(/<b>(.*?)<\/b>/g)].map(m=>m[1]);
(async()=>{
 await tick();
 assert.equal(nodes.homeBalance.textContent,'125.00');
 assert.match(nodes.deliveryProgress.innerHTML,/50%/);
 assert.match(nodes.recentOrders.innerHTML,/عميل أ/);
 assert.match(nodes.v2TodayStats.innerHTML,/طلبات اليوم/);
 assert.match(nodes.v2Chart.innerHTML,/v2-chart-bar/);
 run("show('production')");await tick();assert.match(nodes.prodQueue.innerHTML,/عميل أ/);assert.match(nodes.machineList.textContent,/ماكينة اختبار/);
 run("show('smartStock')");await tick();assert.match(nodes.smartTable.innerHTML,/رياضة/);
 run("show('financeV2')");await tick();assert.match(nodes.finMetrics.innerHTML,/هامش الطلبات/);assert.match(nodes.finMethods.innerHTML,/135.00/);
 run("show('adminV2')");await tick();assert.match(nodes.v2Staff.innerHTML,/staff@example.test/);


 assert.equal(context.schoolPrice('كتاب ٢ب'),91);
 assert.equal(context.extraCost({wire_binding:true,supplement:true}),11.5);
 assert.equal(run("Catalog.plan([{name:'رياضة 3 ع',id:0}],[],2)[0].price"),121);
 run("trialRates.pricing_mode='custom'");
 assert.equal(context.schoolPrice('كتاب ٢ب'),null);
 assert.equal(run("Catalog.plan([{name:'رياضة 3 ع',id:0}],[],2)[0].state"),'check');
 assert.equal(run("Catalog.plan([{name:'رياضة 3 ع',id:0,manual:69.75}],[],2)[0].price"),69.75);
 assert.equal(run("Catalog.plan([{name:'رياضة 3 ع',id:0,manual:69.75}],[],2)[0].auto"),120);
 assert.match(nodes.trialExpiry.textContent,/التجربة حتى/);assert.equal(nodes.clientLoginName.textContent,'مطبعة اختبار');assert.equal(nodes.clientHomeName.textContent,'مطبعة اختبار');
 await context.logout();await tick();assert.equal(document.body.dataset.role,'');
 console.log('PASS: generic client branding, uniform/custom catalog pricing, expiry, separate account logout');
})().catch(e=>{console.error(e);process.exitCode=1});
