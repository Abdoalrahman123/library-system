// Node 22+ offline checks against the browser code and its bundled PDF reader.
const assert=require('node:assert/strict');
const fs=require('node:fs'),vm=require('node:vm'),path=require('node:path');
const {pathToFileURL}=require('node:url');
const root=path.resolve(__dirname,'..');
const html=fs.readFileSync(path.join(root,'index.html'),'utf8');
const code=html.split('const PrintDesk=')[1].split('async function submitOnce')[0];
function fakePdf(n){
 const objects=['<< /Type /Catalog /Pages 2 0 R >>','<< /Type /Pages /Count '+n+' /Kids ['+Array.from({length:n},(_,i)=>(i+3)+' 0 R').join(' ')+'] >>'];
 for(let i=0;i<n;i++)objects.push('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 592 842] /Resources << >> >>');
 let pdf='%PDF-1.7\n',xref='xref\n0 '+(objects.length+1)+'\n0000000000 65535 f \n';
 objects.forEach((o,i)=>{xref+=String(pdf.length).padStart(10,'0')+' 00000 n \n';pdf+=(i+1)+' 0 obj\n'+o+'\nendobj\n'});
 pdf+=xref+'trailer\n<< /Size '+(objects.length+1)+' /Root 1 0 R >>\nstartxref\n'+pdf.length+'\n%%EOF\n';
 return new File([pdf],'مراجعة.pdf',{type:'application/pdf'});
}
const nodes={},records=[],calls=[],rates=[];
function field(){return {value:'',textContent:'',innerHTML:'',contains:()=>false,replaceChildren(){},showModal(){},close(){}}}
const el=id=>nodes[id]??=field();
const db={
 from(n){assert.equal(n,'print_rates');return {select:async()=>({data:rates}),upsert:async e=>{rates.push(e);return {}}}},
 async rpc(n,params){
  assert.equal(n,'save_print_order');calls.push(params);
  const o={id:'uid',order_no:7,updated_at:'version',created_at:new Date(),paid:params.p_paid,customer_phone:params.p_phone,customer_name:params.p_customer_name,
    order_items:params.p_items.map((i,j)=>({id:'id'+j,print_spec:{...i.spec,position:j+1},unit_price:desk.quote({...i.spec,copies:i.copies}).unit/100,
    printed_qty:0,delivered_qty:0,quantity:i.copies}))};
  records.splice(0,1,o);return {data:{id:o.id,order_no:o.order_no,updated_at:o.updated_at}};
 }
};
const context=vm.createContext({document:{baseURI:pathToFileURL(path.join(root,'index.html')).href},console,URL,Uint8Array,
 db,orders:records,show:()=>{},isAdmin:()=>true,refreshAll:async()=>{},el,confirm:()=>true,
 esc:t=>String(t).replaceAll('<','&lt;').replaceAll('"','&quot;'),money:x=>Number(x).toFixed(2)});
context.window=context;
const financials='function orderFinancials'+html.split('function orderFinancials')[1].split('function bookIcon')[0];
const mobile='function orderMobile'+html.split('function orderMobile')[1].split('function readyText')[0];
const desk=vm.runInContext(financials+mobile+'\nconst PrintDesk='+code+'\nPrintDesk',context,{
 filename:path.join(root,'printing.js'),importModuleDynamically:vm.constants.USE_MAIN_CONTEXT_DEFAULT_LOADER
});
(async()=>{
 const file=fakePdf(5);
 assert.equal(await desk.countPages({kind:'pdf',files:[file]}),5);
 assert.equal(await desk.countPages({kind:'pdf',files:[fakePdf(101)]}),101);
 await assert.rejects(desk.countPages({kind:'pdf',files:[new File(['invalid'],'bad.pdf')]}));
 const files=['d/10.JPG','d/2.png','d/1.webp','d/a/3.jpeg','d/a/scan.pdf','d/a/ignore.txt'].map(p=>({name:p.split('/').pop(),webkitRelativePath:p}));
 const grouped=desk.groupFiles(files,true);
 assert.equal(grouped.groups.length,3);
 assert.equal(grouped.groups[0].files.map(f=>f.name).join(','),'1.webp,2.png,10.JPG');
 assert.equal(grouped.skipped.length,1);
 assert.equal(desk.groupFiles(files,false).groups.length,5);
 const r={label:'ملف',kind:'pdf',pages:5,nup:1,sides:2,basis:'sheet',copies:'٢',color:'bw',size:'A4',range:'',rate:'٠٫٧٠'};
 assert.equal(desk.quote(r).total,420);
 assert.equal(desk.quote({...r,basis:'face'}).total,700);
 assert.equal(desk.quote({...r,range:'١ - ٣،٥',nup:2}).total,140);
 for(const range of ['1-7','3-1','0','1-3,3','1,','x'])assert.throws(()=>desk.quote({...r,range}));
 for(const rate of ['','0',-1,'1.111'])assert.throws(()=>desk.quote({...r,rate}));
 assert.equal(desk.phoneNumber('٠١٠ ١٢٣٤ ٥٦٧٨'),'201012345678');
 assert.equal(desk.phoneNumber('+20 1012345678'),'201012345678');
 assert.throws(()=>desk.phoneNumber('01012345'));
 for(const [k,v] of Object.entries({Size:'A4',Color:'bw',Sides:'1',Basis:'sheet'}))el('jobRate'+k).value=v;
 await desk.load();
 await desk.add({files:[file,fakePdf(3)]},false);
 assert.equal(desk.update().valid,false);
 // Choose the single-sided black-and-white rate being tested for both PDFs.
 for(const id of [1,2]){desk.change(id,'color','bw');desk.change(id,'sides','1')}
 el('jobRate').value='0.70';
 await desk.saveRate();
 assert.equal(desk.update().total,560);
 desk.change(1,'sides','2');
 assert.equal(desk.update().valid,false);
 desk.change(1,'rate','1.2');desk.change(1,'copies','2');
 assert.equal(desk.update().total,930);
 assert.equal(desk.update().valid,true);
 el('jobCustomer').value='تجربة';el('jobPaid').value='2.30';el('jobPhone').value='01012345678';
 desk.share();assert.match(el('shareText').value,/عرض سعر/);
 assert.match(el('shareText').value,/باقي قيمة الطلب 7\.00/);
 await Promise.all([desk.save(),desk.save()]);
 assert.equal(calls.length,1);
 assert.equal(calls[0].p_expected_total,9.30);
 assert.equal(calls[0].p_phone,'201012345678');assert.equal(el('jobPhone').value,'01012345678');
 assert(!JSON.stringify(calls).includes('files'));
 desk.share();assert.match(el('shareText').value,/فاتورة طلب رقم 7/);
 assert.match(el('shareText').value,/باقي قيمة الطلب 7.00/);
 let link='';
 context.open=url=>{link=url};desk.whatsapp();
 assert.equal(new URL(link).pathname,'/201012345678');
 assert.equal(new URL(link).searchParams.get('text'),el('shareText').value);
 for(const [,js] of el('jobRows').innerHTML.matchAll(/ on(?:click|input|change)="([^"]*)"/g))new Function('event',js);
 desk.edit(records[0]);
 await desk.attach(5,{files:[fakePdf(3)]});
 assert.match(el('jobStatus').textContent,/مختلف/);
 await desk.attach(5,{files:[file]});
 assert.match(el('jobStatus').textContent,/متطابقين/);
 rates[0]={...rates[0],rate:1.5};
 await desk.load(true);
 assert.equal(desk.update().total,930);
 await desk.add({files:[file]},false);
 desk.change(7,'color','bw');desk.change(7,'sides','1');
 assert.equal(desk.update().total,1680);
 rates[0]={...rates[0],rate:1};
 await desk.load(true);
 assert.equal(desk.update().total,1430);
 desk.change(7,'rate','2');
 await desk.load(true);
 assert.equal(desk.update().total,1930);
 context.refreshAll=async()=>{records[0].updated_at='newer'};
 await desk.save();assert.equal(el('jobSave').disabled,true);
 await desk.save();assert.equal(calls.length,2);
 desk.signOut();assert.equal(el('jobCustomer').value,'');
 console.log('PASS: PDF parsing, grouping, page selection, price matrix, desk validation, atomic save payload, invoice, WhatsApp, reset');
})().catch(e=>{console.error(e);process.exitCode=1});

// Verify that the installer uses our scope, works when the native prompt is
// deferred, and the offline handler never intercepts database or asset requests.
async function desktopChecks(){
 const read=file=>fs.readFileSync(path.join(root,file),'utf8');
 const manifest=JSON.parse(read('app.webmanifest'));
 assert.equal(manifest.display,'standalone');
 assert.equal(manifest.scope,'./');
 assert.equal(manifest.start_url,'./');
 assert.match(html,/rel="manifest" href="\.\/app.webmanifest"/);
 for(const icon of manifest.icons){
  const image=fs.readFileSync(path.join(root,icon.src));
  assert.equal(icon.sizes,image.readUInt32BE(16)+'x'+image.readUInt32BE(20));
 }
 const handlers={},button={hidden:false};
 let opened=0,prompted=0,registration;
 const browser={addEventListener:(k,f)=>handlers[k]=f,navigator:{serviceWorker:{register:async(url,config)=>{registration={url,scope:config.scope}}}},
  document:{querySelectorAll:()=>[button],getElementById:()=>({showModal(){opened++}})}};
 browser.window=browser;
 const install=[...html.matchAll(/<script>([\s\S]*?)<\/script>/g)].find(m=>m[1].includes('beforeinstallprompt'))[1];
 vm.runInNewContext(install,browser);
 assert.deepEqual(registration,{url:'./sw.js',scope:'./'});
 await browser.installApp();
 assert.equal(opened,1);
 handlers.beforeinstallprompt({preventDefault(){},prompt:async()=>prompted++,userChoice:Promise.resolve({outcome:'accepted'})});
 await browser.installApp();
 assert(button.hidden&&prompted===1);
 const origin='https://example.test',scope=origin+'/library-system/';
 const self={location:{origin},registration:{scope},addEventListener:browser.addEventListener};
 vm.runInNewContext(read('sw.js'),{self,URL,Response,fetch:async()=>{throw Error('offline')}});
 let reply;
 const visit=(url,mode='navigate')=>handlers.fetch({request:{mode,method:'GET',url},respondWith:r=>reply=r});
 visit('https://example.invalid/rest/v1/orders');visit(scope+'index.html','cors');visit(origin+'/different/');
 assert.equal(reply,undefined);
 visit(scope);
 assert.equal((await reply).status,503);
 assert.match(await (await reply).text(),/محتاج اتصال/);
 console.log('PASS: desktop manifest and icons, install prompt and offline handling');
}
desktopChecks().catch(e=>{console.error(e);process.exitCode=1});
