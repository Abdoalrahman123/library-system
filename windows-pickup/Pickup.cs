using System;
using System.Text;
using System.Net;
using System.Security.Cryptography;
using System.Collections.Generic;
using System.Windows.Forms;
using System.Windows.Automation;
using System.Threading;
using System.Web.Script.Serialization;
using System.IO;
using System.Diagnostics;
using System.Text.RegularExpressions;
using System.Runtime.InteropServices;
using Map = System.Collections.Generic.Dictionary<string,object>;
using AE = System.Windows.Automation.AutomationElement;
using CT = System.Windows.Automation.ControlType;

class Pickup : Form {
 const string Server="https://br-snowy-art-bgywbvca-shop.compute.c-9.eu-central-1.aws.neon.tech/";
 readonly Label status=new Label();
 readonly ListBox log=new ListBox();
 readonly CheckBox start=new CheckBox();
 volatile bool active=false;
 string key,tag;
 static string Hex(byte[] bytes){return BitConverter.ToString(bytes).Replace("-","").ToLowerInvariant();}
 static string LoadKey(){
  string folder=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"ElMohandesPickup");
  Directory.CreateDirectory(folder);
  string path=Path.Combine(folder,"station.bin");
  if(!File.Exists(path)){
   byte[] b=new byte[32];using(var rng=RandomNumberGenerator.Create()){rng.GetBytes(b);}
   File.WriteAllBytes(path, ProtectedData.Protect(b,null,DataProtectionScope.CurrentUser));
  }
  return Hex(ProtectedData.Unprotect(File.ReadAllBytes(path),null,DataProtectionScope.CurrentUser));
 }
 public Pickup(){
  key=LoadKey();using(var sha=SHA256.Create()){tag=Hex(sha.ComputeHash(Encoding.UTF8.GetBytes(key)));}
  Text="مطبعة المهندس  |  واتساب الاستلام"; Width=590;Height=440;
  Font=new System.Drawing.Font("Segoe UI",11);
  RightToLeft=RightToLeft.Yes;RightToLeftLayout=true;
  FormBorderStyle=FormBorderStyle.FixedSingle;MaximizeBox=false;StartPosition=FormStartPosition.CenterScreen;
  Label intro=new Label{Text="١. افتح تطبيق WhatsApp بحساب المطبعة على هذا الكمبيوتر فقط.\r\n٢. انسخ كود الجهاز والصقه في الطلبات ← ربط جهاز من حساب المدير.",Left=15,Top=14,Width=540,Height=60};
  Button copy=new Button{Text="نسخ كود الجهاز",Left=15,Top=78,Width=180,Height=39};
  copy.Click+=delegate{try{Clipboard.SetText(tag);copy.Text="تم النسخ";}catch{MessageBox.Show("تعذّر النسخ، جرّب تاني.");}};
  Label id=new Label{Text="الجهاز  "+tag.Substring(0,8),Left=220,Top=87,Width=305,Height=30};
  start.SetBounds(15,126,535,34);start.Text="تشغيل فتح المحادثة والضغط على إرسال تلقائيًا";
  start.CheckedChanged+=delegate{
   if(start.Checked && MessageBox.Show("تأكد إن واتساب المطبعة وحده مفتوح ومفيش حسابات أخرى. البرنامج هيضغط إرسال تلقائيًا عند تطابق الرقم والنص. الأتمتة غير الرسمية ممكن تعرّض الحساب للتقييد. تشغيل؟","تأكيد التشغيل",MessageBoxButtons.YesNo,MessageBoxIcon.Warning)!=DialogResult.Yes){start.Checked=false;return;}
   active=start.Checked;
   status.Text=active?"جارٍ الاتصال…":"متوقف";
  };
  status.SetBounds(15,168,535,35); status.Text="متوقف";
  log.SetBounds(15,205,540,121);
  Label help=new Label{Left=15,Top=331,Width=540,Height=55,Text="سيب البرنامج مفتوح والجهاز غير مقفول. لو ظهرت «راجع يدويًا» تأكد من المحادثة قبل الإرسال. الضغط على إرسال لا يؤكد وصول الرسالة."};
  Controls.AddRange(new Control[]{intro,copy,id,start,status,log,help});
  Shown+=delegate{var t=new Thread(Loop);t.IsBackground=true;t.SetApartmentState(ApartmentState.MTA);t.Start();};
  FormClosing+=delegate{active=false;};
 }
 void ShowState(string msg,bool record){
  try{BeginInvoke((Action)delegate{if(active)status.Text=msg;if(record){log.Items.Insert(0,DateTime.Now.ToString("HH:mm")+"  "+msg);if(log.Items.Count>25)log.Items.RemoveAt(25);}});}catch(InvalidOperationException){}
 }
 static string Get(Map d,string k){return d!=null&&d.ContainsKey(k)?Convert.ToString(d[k]):"";}
 Map Call(string op,object a){
  var j=new JavaScriptSerializer();
  var r=(HttpWebRequest)WebRequest.Create(Server);
  r.Method="POST";r.AllowAutoRedirect=false;r.ContentType="application/json";r.Headers["Origin"]="https://abdoalrahman123.github.io";
  r.Timeout=12000;r.ReadWriteTimeout=12000;
  byte[] bytes=Encoding.UTF8.GetBytes(j.Serialize(new{op=op,a=a,sid=key}));r.ContentLength=bytes.Length;
  using(var st=r.GetRequestStream()){st.Write(bytes,0,bytes.Length);}
  using(var response=(HttpWebResponse)r.GetResponse()){
   if(response.StatusCode!=HttpStatusCode.OK)throw new InvalidDataException();
   using(var rd=new StreamReader(response.GetResponseStream(),Encoding.UTF8)){
    return (Map)j.Deserialize<Map>(rd.ReadToEnd())["data"];
   }
  }
 }
 static bool SamePhone(string text,string phone){
  var s=Regex.Replace(text??"", @"[\s\u200e\u200f\u202a-\u202e\u2066-\u2069()\-]","");
  return s=="+"+phone||s==phone||s=="00"+phone||(phone.StartsWith("20")&&s==phone.Substring(1));
 }
 static string Clean(string text){return Regex.Replace(text??"", @"[\u200e\u200f\u202a-\u202e\u2066-\u2069]","").Trim();}
 static bool IsSend(string text){return Regex.IsMatch(Clean(text),@"^(Send|Send message|إرسال|ارسال|إرسال رسالة|إرسال الرسالة)(\s*\((Enter|إدخال)\))?$",RegexOptions.IgnoreCase);}
 static bool Valid(string p,string n){return Regex.IsMatch(p,@"\A[1-9][0-9]{7,14}\z")&&Regex.IsMatch(n,@"\A[0-9]{1,18}\z");}
 static string TextFor(string n){return "أهلاً بحضرتك، طلبك رقم #"+n+" اتطبع بالكامل وجاهز للاستلام من مطبعة المهندس. شكرًا لتعاملك معانا.";}
 static string Link(string phone,string no){return "whatsapp://send?phone="+phone+"&text="+Uri.EscapeDataString(TextFor(no));}
 [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
 static string Content(AE e){
  object v;
  if(e.TryGetCurrentPattern(ValuePattern.Pattern,out v))return ((ValuePattern)v).Current.Value;
  if(e.TryGetCurrentPattern(TextPattern.Pattern,out v))return ((TextPattern)v).DocumentRange.GetText(350);
  return "";
 }
 // Inspect only the foreground WhatsApp window. Do not simulate Enter or click by coordinates.
 static bool InChatList(AE e){
  var walker=TreeWalker.ControlViewWalker;
  for(int i=0;i<15;i++){
   e=walker.GetParent(e);
   if(e==null||e.Current.ControlType==CT.Window)break;
   var t=e.Current.ControlType;
   if(t==CT.ListItem||t==CT.DataItem||t==CT.List||t==CT.TreeItem)return true;
  }
  return false;
 }
 static InvokePattern FindSend(string phone,string msg){
  var hwnd=GetForegroundWindow(); if(hwnd==IntPtr.Zero)return null;
  var window=AE.FromHandle(hwnd);
  string process=Process.GetProcessById(window.Current.ProcessId).ProcessName;
  if(!String.Equals(process,"WhatsApp",StringComparison.OrdinalIgnoreCase)&&!String.Equals(process,"WhatsApp.Root",StringComparison.OrdinalIgnoreCase))return null;
  var w=window.Current.BoundingRectangle;
  if(w.IsEmpty||w.Width<400||w.Height<310)return null;
  var controls=window.FindAll(TreeScope.Descendants,new AndCondition(new PropertyCondition(AE.IsOffscreenProperty,false),
   new OrCondition(new PropertyCondition(AE.ControlTypeProperty,CT.Text),new PropertyCondition(AE.ControlTypeProperty,CT.Button),new PropertyCondition(AE.ControlTypeProperty,CT.Edit),new PropertyCondition(AE.ControlTypeProperty,CT.Document),new PropertyCondition(AE.ControlTypeProperty,CT.Hyperlink))));
  AE button=null,box=null;var headers=new List<AE>();
  foreach(AE el in controls){
   var c=el.Current;var r=c.BoundingRectangle;
   if(r.IsEmpty||!c.IsEnabled)continue;
   if(r.Top<=w.Top+Math.Min(160,w.Height*.27)&&r.Height<=120&&SamePhone(c.Name,phone)&&!InChatList(el))headers.Add(el);
   if(r.Bottom<w.Bottom-160)continue;
   if(c.ControlType==CT.Button&&IsSend(c.Name)){
    if(button!=null)return null;button=el;
   }
   if((c.ControlType==CT.Edit||c.ControlType==CT.Document)&&c.HasKeyboardFocus&&Clean(Content(el))==msg){
    if(box!=null)return null;box=el;
   }
  }
  if(button==null||box==null||headers.Count==0||hwnd!=GetForegroundWindow())return null;
  var b=box.Current.BoundingRectangle;var send=button.Current.BoundingRectangle;
  bool match=false;
  foreach(var header in headers){
   var h=header.Current.BoundingRectangle;
   if(h.Left+h.Width/2>=b.Left-45&&h.Left+h.Width/2<=b.Right+45&&SamePhone(header.Current.Name,phone))match=true;
  }
  object inv;
  if(!match||Math.Abs(send.Bottom-b.Bottom)>90||!box.Current.HasKeyboardFocus||Clean(Content(box))!=msg||!IsSend(button.Current.Name)||!button.TryGetCurrentPattern(InvokePattern.Pattern,out inv)||hwnd!=GetForegroundWindow())return null;
  return (InvokePattern)inv;
 }
 bool SendReady(Map job){
  string p=Get(job,"phone"),n=Get(job,"order_no");if(!Valid(p,n)||!active)return false;
  Process.Start(new ProcessStartInfo(Link(p,n)){UseShellExecute=true});
  DateTime stop=DateTime.UtcNow.AddSeconds(25);
  while(active&&DateTime.UtcNow<stop){
   Thread.Sleep(850);
   try{
    if(FindSend(p,TextFor(n))==null)continue;
    if(!Object.Equals(Call("pickup_verify",job)["ok"],true))return false;
    var send=FindSend(p,TextFor(n));if(send==null||!active)return false;
    try{send.Invoke();return true;}catch{return false;}
   }catch(ElementNotAvailableException){continue;}
  }
  return false;
 }
 void Loop(){
  while(true){
   if(!active){Thread.Sleep(450);continue;}
   try{
    var job=Call("pickup_next",new{});
    if(Get(job,"id")!=""){
     bool clicked=false;
     ShowState("جارٍ فتح طلب رقم "+Get(job,"order_no"),false);
     try{clicked=SendReady(job);}catch{clicked=false;}
     ShowState("طلب رقم "+Get(job,"order_no")+(clicked?" · تم الضغط على إرسال":" · راجع يدويًا"),true);
     job["status"]=clicked?"clicked":"review";Call("pickup_finish",job);
    }else ShowState("متصل  ·  في انتظار اكتمال الطباعة",false);
   }catch(WebException e){
    var r=e.Response as HttpWebResponse;bool denied=r!=null&&r.StatusCode==HttpStatusCode.Unauthorized;
    if(r!=null)r.Close();ShowState(denied?"الجهاز غير مربوط. راجع كود الجهاز عند المدير.":"تعذّر الاتصال. هنعيد المحاولة.",false);
   }catch{ShowState("تعذّر الاتصال. راجع حالة الطلب على الموقع.",false);}
   Thread.Sleep(15000);
  }
 }
 [STAThread] public static int Main(string[] args){
  if(args.Length==1&&args[0]=="--test"){
   return Valid("201000000000","122")&&!Valid("2&text=x","1")&&SamePhone("+20 100 000 0000","201000000000")&&!SamePhone("+201000000001","201000000000")&&IsSend("إرسال")&&!IsSend("Forward")&&Link("201000000000","122").Contains("%23122")?0:1;
  }
  ServicePointManager.SecurityProtocol=SecurityProtocolType.Tls12;
  bool first;using(var only=new Mutex(true,"Local\\ElMohandesPickupV1",out first)){
   if(!first){MessageBox.Show("البرنامج مفتوح بالفعل.");return 0;}
   Application.EnableVisualStyles();Application.SetCompatibleTextRenderingDefault(false);
   try{Application.Run(new Pickup());}catch{MessageBox.Show("تعذّر تشغيل البرنامج. شغّله من حساب ويندوز الأصلي.");return 1;}
  }
  return 0;
 }
}
