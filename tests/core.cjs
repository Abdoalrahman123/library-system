// Offline regression checks. No real users or network. Run: node tests/core.cjs
const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict');
const html=fs.readFileSync(__dirname+'/../index.html','utf8');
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
const context=vm.createContext({document,Date:TestDate,console,setTimeout(){},setInterval(){},clearTimeout(){}});
context.window=context;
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
 context.toggleMenu(true);
 assert.equal(nodes.menuToggle.getAttribute('aria-expanded'),'true');
 context.browseOrders(true,2);
 assert.equal(nodes.menuToggle.getAttribute('aria-expanded'),'false');
 assert.equal(nodes.completedSearch.value,'#2');
 assert.equal(context.orderMatches({order_no:22},'#2'),false);
 assert.match(nodes.completedResults.innerHTML,/عميل ب/);
 context.browseOrders(true);
 context.chooseOrderSection(1);
 assert.match(nodes.ordersTable.innerHTML,/عميل أ/);
 assert.doesNotMatch(nodes.completedResults.innerHTML,/عميل ب/);
 assert.equal(nodes.ordersTerm1.getAttribute('aria-pressed'),'true');
 context.chooseOrderSection(2);
 assert.doesNotMatch(nodes.ordersTable.innerHTML,/عميل أ/);
 assert.match(nodes.completedResults.innerHTML,/عميل ب/);
 context.browseOrders(false,1);
 assert.match(nodes.ordersTable.innerHTML,/عميل أ/);
 context.browseOrders(false);
 context.chooseOrderSection(0);
 nodes.customerSearch.value='عميل ب';context.renderCustomers();
 assert.doesNotMatch(nodes.customersTable.innerHTML,/عميل أ/);
 nodes.customerSearch.value='';
 nodes.stockSearch.value='غير موجود';context.renderInventory();
 assert.doesNotMatch(nodes.inventoryTable.innerHTML,/رياضة/);
 nodes.stockSearch.value='';
 nodes.loginPassword.type='password';context.togglePassword();
 assert.equal(nodes.loginPassword.type,'text');
 context.togglePassword();assert.equal(nodes.loginPassword.type,'password');
 for(const id of ['orders','inventory','missing','customers','completed','withdrawals','home','orderActivity']){context.show(id);await tick()}
 for(const markup of [html.split('<script')[0],...Object.values(nodes).map(n=>n.innerHTML)]){
   for(const [,code] of markup.matchAll(/ on(?:click|input|change|submit|keydown|focus)="([^"]*)"/g))new Function('event',code);
 }
 assert.match(nodes.ordersTable.innerHTML,/عميل أ/);
 assert.match(nodes.completedResults.innerHTML,/عميل ب/);
 assert.deepEqual(values(),['3','9','225.00','15.00']);
 nodes.activityOwner.value='s1';context.drawActivity();
 assert.deepEqual(values(),['2','6','150.00','15.00']);
 assert.match(nodes.orderActivityTable.innerHTML,/عليه 15.00 جنيه/);
 assert.match(nodes.orderActivityTable.innerHTML,/باقي عند التسليم 25.00/);
 nodes.activityDue.checked=true;context.drawActivity();
 assert.deepEqual(values(),['1','3','75.00','15.00']);
 assert.doesNotMatch(nodes.orderActivityTable.innerHTML,/عميل ب/);
 nodes.activityDay.value='2026-12-17';context.drawActivity();
 assert.deepEqual(values(),['0','0','0.00','0.00']);
 nodes.activityDay.value='';nodes.orderActivityMonth.value='2026-11';
 await context.renderOrderActivity();
 assert.match(nodes.orderActivityTable.innerHTML,/مفيش/);
 await context.renderAttendance();
 assert.match(nodes.attendanceTable.innerHTML,/85.00/);
 assert.match(nodes.attendanceTable.innerHTML,/2160.00/);
 assert.match(nodes.attendanceTable.innerHTML,/data-note="ملاحظة محفوظة"/);
 assert.equal(context.orderFinancials({paid:.3,order_items:[{quantity:3,unit_price:.1,delivered_qty:3}]}).due,0);
 assert.equal(context.orderFinancials({paid:80,balance_returned_amount:30,order_items:[{quantity:3,unit_price:20,delivered_qty:3}]}).due,10);
 assert.equal(context.parseNum('١٬٢٣٤٫٥٠'),1234.5);
 assert.equal(context.findBook('رياضة 1').id,'b1');
 const opened=[];
 context.open=url=>opened.push(decodeURIComponent(url));
 nodes.shareDialog.showModal=()=>{nodes.shareDialog.open=true};
 nodes.shareDialog.close=()=>{nodes.shareDialog.open=false};
 await context.markItemPrinted('i1');
 assert.equal(opened.length,0);
 context.pickupEvent='queued';
 await context.markItemPrinted('i1');
 assert.equal(opened.length,0);
 context.pickupEvent='unlinked';
 await context.markItemPrinted('i1');
 assert.equal(opened.length,0);
 assert.match(context.alerts.at(-1),/بلّغ المدير/);
 assert.match(context.pickupLabel({pickup_state:'clicked'}),/الضغط/);
 assert.match(context.pickupLabel({pickup_state:'queued',ready_at:new Date().toISOString()}),/انتظار/);
 assert.match(context.pickupLabel({pickup_state:'opening',pickup_started_at:new Date(Date.now()-300000).toISOString()}),/راجع/);
 nodes.shareDialog.close();
 const entry={customer_phone:'201000000000',order_no:101,order_items:[{quantity:1,printed_qty:1},{quantity:2,printed_qty:1}]};
 assert(context.orderMatches(entry,'٠١٠٠٠٠٠٠٠٠٠'));
 assert.doesNotMatch(context.customerCell(entry),/واتساب الجاهزية/);
 entry.order_items[1].printed_qty++;
 assert.match(context.customerCell(entry),/واتساب الجاهزية/);
 assert.doesNotMatch(context.customerCell({...entry,pickup_state:'clicked'}),/واتساب الجاهزية/);
 entry.order_items.forEach(i=>i.delivered_qty=i.quantity);
 assert.doesNotMatch(context.customerCell(entry),/واتساب الجاهزية/);
 context.editOrder('o1');
 assert.equal(context.bookForLine({book_id:'b1'}).stock,3);
 context.newOrder();
 assert.equal(nodes.addOrderBook.disabled,true);
 await context.saveOrder();
 assert(!context.calls.some(([n])=>n==='save_library_order_v3'));
 context.chooseOrderTerm(1);
 assert.equal(nodes.orderPhone.required,false);
 assert.equal(context.orderMobile(''),null);
 assert.equal(context.orderMobile('+20 100-000-0000'),'201000000000');
 assert.equal(context.orderMobile('00201000000000'),'201000000000');
 assert.throws(()=>context.orderMobile('01312345678'));
 assert.throws(()=>context.orderMobile('0000'));
 context.chooseOrderTerm(2);
 assert.equal(nodes.orderPhone.required,true);
 nodes.customer.value='اختبار';
 nodes.lines.querySelectorAll=selector=>selector==='tr'?[{querySelector:s=>({value:s==='.line-book-input'?'مذكرة اختبار جديدة':'2'})}]:[];
 nodes.paid.checkValidity=()=>false;await context.saveOrder();
 assert(!context.calls.some(([n])=>n==='save_library_order_v3'));
 nodes.paid.checkValidity=()=>true;
 await context.saveOrder();
 nodes.orderPhone.value='12345678';
 await context.saveOrder();
 assert(!context.calls.some(([n])=>n==='save_library_order_v3'));
 nodes.orderPhone.value='٠١٠٠٠٠٠٠٠٠٠';
 await Promise.all([context.saveOrder(),context.saveOrder()]);
 assert.equal(context.calls.find(([n])=>n==='save_library_order_v3')[1].p_phone,'201000000000');
 assert.equal(nodes.orderPhone.value,'');
 assert.equal(context.calls.filter(([n])=>n==='save_library_order_v3').length,1);
assert.equal(context.calls.find(([n])=>n==='save_library_order_v3')[1].p_items[0].reserve,true);
 run("books=[{id:'future',name:'اسم محجوز',term:2,stock:0,price:0,awaiting_price:true},{id:'free',name:'صنف قديم',term:2,price:0,stock:0}]");
 context.chooseTerm(2);
 assert.equal(context.schoolPrice('كتاب_١ب_ترم ثاني'),100);
 assert.equal(context.schoolPrice('علوم 3 ع'),120);
 assert.equal(context.schoolPrice('رياضة ابتدائي'),100);
 assert.equal(context.schoolPrice('الصف الأول الإعدادي'),120);
 assert.equal(context.schoolPrice('رياضة كي جي 2'),null);
 assert.equal(context.schoolPrice('الفائز 1ث'),null);
 assert.equal(context.extraCost({wire_binding:true,supplement:true}),35);
 assert.match(nodes.pendingChoice.innerHTML,/اسم محجوز/);
 assert.doesNotMatch(nodes.pendingChoice.innerHTML,/صنف قديم/);
 context.pickReservation('future');
 assert.equal(nodes.invName.value,'اسم محجوز');
 assert.equal(nodes.invPrice.value,'');
 context.pickPrintReservation('future');
 assert.equal(nodes.stockLabel.value,'اسم محجوز');
 context.chooseOrderTerm(2);assert.equal(context.bookForLine({book_id:'future',wire_binding:true}).price,0);
 assert.equal(context.bookForLine({name:'علوم ٣ع',supplement:true,wire_binding:true}).price,155);
 assert.equal(context.bookForLine({name:'علوم ٤ب',supplement:true}).price,120);
 assert.equal(context.bookForLine({name:'علوم ٤ب',supplement:false}).price,100);
 assert.match(run("PrintDesk.name({books:{name:'اختبار'},supplement:true})"),/ملحق/);
 context.clearInventoryForm();
 // Use fake data only. Test identical titles in separate terms and a quoted print line.
 run("books=[{id:'o',name:'عربي',term:1,stock:8,price:20},{id:'n',name:'عربي',term:2,stock:2,price:40}]");
 assert.equal(context.calls.find(([n])=>n==='save_library_order_v3')[1].p_items[0].term,2);
 context.newOrder();
 nodes.customer.value='اختبار';
 context.chooseOrderTerm(1);
 assert.equal(context.bookForLine({name:'عربي'}).price,20);
 assert.equal(context.bookForLine({name:'عربي'}).stock,8);
 assert.equal(context.bestBookMatch('عربي').id,'o');
 context.lineBook(0,'عربي');
 await context.commitMissingLine(0);
 assert.equal(run('lines[0].book_id'),'o');
 nodes.lines.querySelectorAll=selector=>selector==='tr'?[{querySelector:s=>({value:s==='.line-book-input'?'عربي':'2'})}]:[];
 assert.equal(context.mergedDraft()[0].book_id,'o');
 context.confirm=()=>false;
 context.chooseOrderTerm(2);
 assert.equal(run('orderTerm'),1);
 assert.equal(run('lines[0].book_id'),'o');
 context.confirm=()=>true;
 context.chooseOrderTerm(2);
 assert.equal(run('lines[0].name'),'');
 assert.equal(nodes.customer.value,'اختبار');
 assert.equal(context.mergedDraft()[0].book_id,'n');
 assert.equal(context.bookForLine({name:'عربي'}).stock,2);
 context.chooseTerm(1);
 assert.match(nodes.inventoryTable.innerHTML,/20\.00/);
 assert.doesNotMatch(nodes.inventoryTable.innerHTML,/40\.00/);
 assert.match(nodes.inventoryTable.innerHTML,/deleteBook/);
 context.chooseTerm(2);
 assert.match(nodes.inventoryTable.innerHTML,/40\.00/);
 assert.equal(context.findBook('عربي'),null);
 assert.equal(context.bookForLine({book_id:'n'}).price,40);
 const charges=[{email:'example',manual_deductions:[{id:'d1',work_date:'2026-12-17',amount:30,reason:'sample',revision:2}]}];
 context.listCharges(charges);
 assert.match(nodes.employeeDeductionsTable.innerHTML,/removeCharge/);
 nodes.chargeEditor.showModal=()=>{};
 context.openCharge('d1');
 nodes.chargeAmount.value='25';
 await context.changeCharge();
 const editCall=context.calls.find(([n])=>n==='admin_change_employee_deduction');
 assert.equal(editCall[1].p_amount,25);
 assert.equal(editCall[1].p_revision,2);
 context.listCharges(charges);
 await context.removeCharge('d1');
 assert(context.calls.some(([n,p])=>n==='admin_change_employee_deduction'&&p.p_delete));
 assert.match(context.employeeSummary({attendance_deduction_total:40,manual_deduction_total:12.5,permission_deduction_total:2}),/54\.50/);
 const desk=run('PrintDesk');
 nodes.stockDialog.showModal=()=>{};
 desk.edit({id:'p',order_no:55,customer_name:'example',paid:0,order_items:[{id:'item',quantity:4,print_spec:{kind:'pdf',label:'file.pdf',range:'',pages:5,nup:1,color:'bw',size:'A4',sides:2,basis:'sheet',rate:2}}]});
 assert.match(nodes.jobRows.innerHTML,/إضافة للمخزن/);
 desk.prepareBook(1);
 assert.equal(nodes.stockLabel.value,'file');
 nodes.stockCopies.value='7';
 await desk.storeBook();
 const add=context.calls.find(([n])=>n==='save_library_book');
 assert.equal(add[1].p_stock,7);
 assert.equal(add[1].p_price,6);
 await context.logout();context.testRole='staff';await context.startApp();
 context.show('inventory');context.show('orders');
 assert.doesNotMatch(nodes.inventoryTable.innerHTML,/deleteBook/);
 assert.doesNotMatch(nodes.ordersTable.innerHTML,/deleteOrder/);
 const before=context.calls.length;
 await context.deleteBook('b1');await context.deleteOrder('o1');await context.removeCharge('d1');
 assert.equal(context.calls.length,before);
 assert.equal(nodes.attendanceTable.innerHTML,'');
 nodes.orderActivityMonth.value='2026-12';nodes.activityOwner.value='';
 await context.renderOrderActivity();
 assert.deepEqual(values(),['2','6','150.00','15.00']);
 await context.renderAttendance();
 assert.match(nodes.employeeAttendanceActions.innerHTML,/action="arrive"/);
 await context.attendanceAction('arrive');
 assert.match(nodes.employeeAttendanceActions.innerHTML,/action="permission"/);
 assert.match(nodes.attendanceTable.innerHTML,/حاضر/);
 nodes.attendanceMonth.value='2026-11';await context.renderAttendance();
 assert.doesNotMatch(nodes.employeeAttendanceActions.innerHTML,/data-attendance-action/);
 await context.logout();
 nodes.loginBtn.querySelector=()=>({textContent:''});
 const login=()=>context.doLogin({preventDefault(){}});
 const locked=()=>!nodes.loginOverlay.classList.contains('hidden');
 const roleCalls=()=>context.calls.filter(([n])=>n==='app_role').length;
 // Login is still possible in a tab when storage throws or silently ignores writes.
 for(const mode of ['throw','ignored','normal']){
   const entries=new Map();
   context.localStorage={
     getItem:k=>entries.get(k)??null,
     setItem(k,v){if(mode==='throw')throw Error('blocked');if(mode==='normal')entries.set(k,v)},
     removeItem:k=>entries.delete(k)
   };
   const store=run('sessionStorageAdapter()');
   store.setItem('test','value');
   assert.equal(store.getItem('test'),'value');
   assert.equal(entries.size,mode==='normal'?1:0);
   store.removeItem('test');
   assert.equal(store.getItem('test'),null);
 }
 const auth=run('db.auth');
 const session={access_token:'test',refresh_token:'test-refresh',user:{id:'example'}};
 let count=0,saved=session;
 const real=run('createShopClient()');
 context.fetch=async(url,opts)=>{
   const {op,a,sid}=JSON.parse(opts.body);
   if(op==='login')return {ok:true,json:async()=>({data:a.replacement?{id:'example',token:'test'}:{activate:true}})};
   assert.equal(sid,'test');
   return {ok:true,json:async()=>({data:op==='books'?[{id:1}]:'staff'})}
 };
 assert.equal((await real.auth.signInWithPassword({})).error.code,'activation');
 assert.equal((await real.auth.signInWithPassword({replacement:'fake-example'})).data.session.user.id,'example');
 assert.equal((await real.rpc('app_role')).data,'staff');
 assert.equal((await real.from('books').select().order().range()).count,1);
 auth.signInWithPassword=async()=>{count++;return {data:{session}}};
 auth.getSession=async()=>({data:{session:saved}});

 let baseline=roleCalls();
 await Promise.all([login(),login()]);
 assert.equal(count,1);
 assert.equal(roleCalls(),baseline+1);assert(!locked());
 assert.equal(document.body.dataset.role,'staff');
 await context.logout();
 saved=session;
 await login();
 assert(!locked());
 await context.logout();
 baseline=roleCalls();
 auth.signInWithPassword=async()=>({error:{code:'invalid_credentials'}});
 await login();
 assert(locked());assert.match(nodes.loginError.textContent,/غلط/);
 auth.signInWithPassword=async()=>({data:{session:null}});
 await login();
 assert(locked());assert.match(nodes.loginError.textContent,/جلسة/);
 auth.signInWithPassword=async()=>({data:{session}});
 saved={...session,user:{id:'another'}};
 await login();assert(locked());
 saved=null;
 await login();
 assert(locked());assert.match(nodes.loginError.textContent,/جلسة/);
 assert.equal(roleCalls(),baseline);
 saved=session;
 const client=run('db'),rpc=client.rpc;
 client.rpc=async()=>({error:{code:'42501',message:'permission denied'}});
 await login();assert(locked());assert.equal(document.body.dataset.role,'');
 client.rpc=async()=>({data:null});
 await login();assert(locked());assert.match(nodes.loginError.textContent,/مفعّل/);
 client.rpc=async()=>{await context.logout();return {data:'admin'}};
 await login();assert(locked());assert.equal(document.body.dataset.role,'');
 client.rpc=rpc;
 console.log('PASS: login, lost and blocked storage, stale session, rejected account, logout during role check');
 console.log('PASS: page renderers, totals, staff, filters, salary, Friday, receipts, duplicate saves');
})().catch(e=>{console.error(e);process.exitCode=1});
