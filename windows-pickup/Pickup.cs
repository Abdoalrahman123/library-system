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
 static string UserFolder(){
  string folder=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"ElMohandesPickup");
  Directory.CreateDirectory(folder);
  return folder;
 }
 static string StartupLink(string folder){
  if(String.IsNullOrEmpty(folder))throw new DirectoryNotFoundException();
  return Path.Combine(folder,"ElMohandes Pickup.lnk");
 }
 static bool LinkMatches(string folder,string target,bool write){
  string path=StartupLink(folder);
  if(!write&&!File.Exists(path))return false;
  dynamic shell=Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell",true));
  try{
   dynamic shortcut=shell.CreateShortcut(path);
   try{
    if(write){
     shortcut.TargetPath=target;
     shortcut.WorkingDirectory=Path.GetDirectoryName(target);
     shortcut.Description="مطبعة المهندس · إشعارات الاستلام";
     shortcut.Arguments="";
     shortcut.WindowStyle=1;
     shortcut.Save();
    }
    return String.Equals((string)shortcut.TargetPath,target,StringComparison.OrdinalIgnoreCase)
      &&String.IsNullOrEmpty((string)shortcut.Arguments);
   }finally{Marshal.FinalReleaseComObject(shortcut);}
  }finally{Marshal.FinalReleaseComObject(shell);}
 }
 static void SetStartup(string folder,string target,bool enabled){
  string path=StartupLink(folder);
  if(enabled){
   Directory.CreateDirectory(folder);
   LinkMatches(folder,target,true);
  }else if(File.Exists(path)){
   File.Delete(path);
  }
  if(File.Exists(path)!=enabled||(enabled&&!LinkMatches(folder,target,false)))throw new IOException();
 }
 static bool Remembered(string folder,string station){
  string path=Path.Combine(folder,"send-enabled.txt");
  return File.Exists(path)&&File.ReadAllText(path)==station;
 }
 static void Remember(string folder,string station,bool enabled){
  string path=Path.Combine(folder,"send-enabled.txt");
  if(enabled)File.WriteAllText(path,station);
  else if(File.Exists(path))File.Delete(path);
 }
 static bool CheckPreferences(){
  string folder=Path.Combine(Path.GetTempPath(),"Pickup test "+Guid.NewGuid().ToString("N"));
  Directory.CreateDirectory(folder);
  try{
   string target=Application.ExecutablePath;
   if(LinkMatches(folder,target,false)||Remembered(folder,"station"))return false;
   SetStartup(folder,target,true);SetStartup(folder,target,true);
   if(!LinkMatches(folder,target,false)||Directory.GetFiles(folder,"*.lnk").Length!=1)return false;
   Remember(folder,"station",true);
   if(!Remembered(folder,"station")||Remembered(folder,"other"))return false;
   SetStartup(folder,target,false);
   if(File.Exists(StartupLink(folder))||!Remembered(folder,"station"))return false;
   Remember(folder,"station",false);
   return !Remembered(folder,"station");
  }finally{Directory.Delete(folder,true);}
 }
 static string LoadKey(){
  string folder=UserFolder();
  string path=Path.Combine(folder,"station.bin");
  if(!File.Exists(path)){
   byte[] b=new byte[32];using(var rng=RandomNumberGenerator.Create()){rng.GetBytes(b);}
   File.WriteAllBytes(path, ProtectedData.Protect(b,null,DataProtectionScope.CurrentUser));
  }
  return Hex(ProtectedData.Unprotect(File.ReadAllBytes(path),null,DataProtectionScope.CurrentUser));
 }
 public Pickup(){
  key=LoadKey();using(var sha=SHA256.Create()){tag=Hex(sha.ComputeHash(Encoding.UTF8.GetBytes(key)));}
  Text="مطبعة المهندس  |  واتساب الاستلام  ·  3.1"; Width=590;Height=500;
  Font=new System.Drawing.Font("Segoe UI",11);
  RightToLeft=RightToLeft.Yes;RightToLeftLayout=true;
  FormBorderStyle=FormBorderStyle.FixedSingle;MaximizeBox=false;StartPosition=FormStartPosition.CenterScreen;
  Label intro=new Label{Text="١. افتح تطبيق WhatsApp بحساب المطبعة على هذا الكمبيوتر فقط.\r\n٢. انسخ كود الجهاز والصقه في الطلبات ← ربط جهاز من حساب المدير.",Left=15,Top=14,Width=540,Height=60};
  Button copy=new Button{Text="نسخ كود الجهاز",Left=15,Top=78,Width=180,Height=39};
  copy.Click+=delegate{try{Clipboard.SetText(tag);copy.Text="تم النسخ";}catch{MessageBox.Show("تعذّر النسخ، جرّب تاني.");}};
  Label id=new Label{Text="الجهاز  "+tag.Substring(0,8),Left=220,Top=87,Width=305,Height=30};
  var boot=new CheckBox();
  boot.SetBounds(15,125,535,34);boot.Text="فتح البرنامج تلقائيًا مع ويندوز";
  string bootFolder=Environment.GetFolderPath(Environment.SpecialFolder.Startup);
  bool changing=false;
  try{boot.Checked=LinkMatches(bootFolder,Application.ExecutablePath,false);}
  catch{boot.Enabled=false;boot.Text+=" (تعذّر قراءة إعداد ويندوز)";}
  boot.CheckedChanged+=delegate{
   if(changing)return;
   changing=true;
   try{
    SetStartup(bootFolder,Application.ExecutablePath,boot.Checked);
    ShowState(boot.Checked?"تم تفعيل الفتح مع ويندوز. سيب البرنامج في مكانه.":"تم إلغاء الفتح مع ويندوز.",true);
   }catch{
    boot.Checked=!boot.Checked;
    MessageBox.Show("تعذّر تعديل اختصار بدء التشغيل. فك الضغط في مجلد ثابت قابل للكتابة وحاول من جديد.");
   }finally{changing=false;}
  };
  start.SetBounds(15,160,535,34);start.Text="تشغيل فتح المحادثة والضغط على إرسال تلقائيًا";
  try{start.Checked=Remembered(UserFolder(),tag);}catch{start.Checked=false;}
  active=start.Checked;
  start.CheckedChanged+=delegate{
   if(changing)return;
   changing=true;
   try{
    if(start.Checked && MessageBox.Show("تأكد إن حساب المطبعة هو الوحيد المستخدم في واتساب. البرنامج هيفتكر اختيارك مع كل تشغيل وهيضغط إرسال عند تطابق الرقم والنص. الأتمتة غير الرسمية ممكن تعرّض الحساب للتقييد. تشغيل؟","تأكيد التشغيل",MessageBoxButtons.YesNo,MessageBoxIcon.Warning)!=DialogResult.Yes){start.Checked=false;return;}
    active=false;
    try{
     Remember(UserFolder(),tag,start.Checked);
     active=start.Checked;
    }catch{
     start.Checked=false;
     MessageBox.Show("تعذّر حفظ إعداد الإرسال. الإرسال متوقف حاليًا. راجع الإعداد عند إعادة الفتح.");
    }
    status.Text=active?"جارٍ الاتصال…":"متوقف";
   }finally{changing=false;}
  };
  status.SetBounds(15,201,535,35); status.Text=active?"جارٍ الاتصال…":"متوقف";
  log.SetBounds(15,237,540,126);
  Label help=new Label{Left=15,Top=374,Width=540,Height=76,Text="سيب ملف البرنامج في مكانه. كل اختيار بيتحفظ لوحده. لو عايز توقف الإرسال في المرات الجاية شيل علامة الإرسال. الضغط على إرسال لا يؤكد وصول الرسالة."};
  Controls.AddRange(new Control[]{intro,copy,id,boot,start,status,log,help});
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
 static string Clean(string text){
  string s=Regex.Replace((text??"").Normalize(NormalizationForm.FormC),@"[\u200b-\u200f\u202a-\u202e\u2066-\u2069\ufeff\u061c]","");
  return Regex.Replace(s,@"\s+"," ").Trim();
 }
 static string Digits(string text){
  var s=new StringBuilder();
  foreach(char c in text){if(c>='٠'&&c<='٩')s.Append((char)('0'+c-'٠'));else if(c>='۰'&&c<='۹')s.Append((char)('0'+c-'۰'));else s.Append(c);}
  return s.ToString();
 }
 static bool SamePhone(string text,string phone){
  var s=Regex.Replace(Digits(Clean(text)),@"[\s()\-\u2010-\u2015]","");
  return s=="+"+phone||s==phone||s=="00"+phone||(phone.StartsWith("20")&&s==phone.Substring(1));
 }
 static bool HeaderPhone(string label,string phone){
  var s=Digits(Clean(label));
  if(SamePhone(s,phone))return true;
  var m=Regex.Matches(s,@"(?<![0-9])(?:\+|00|0)?[0-9](?:[0-9 ()\-\u2010-\u2015]{6,23})[0-9](?![0-9])");
  if(m.Count!=1||!SamePhone(m[0].Value,phone))return false;
  return !Regex.IsMatch(s,@"group|مجموعة|participants|أعضاء",RegexOptions.IgnoreCase);
 }
 static bool IsSend(string text){
  string s=Clean(text).TrimEnd(':','…');
  return Regex.IsMatch(s,@"^(Send|Send message|Send the message|[إا]رسال( (رسالة|الرسالة|الرساله|رساله))?)(\s*(\((Enter|إدخال|Return)\)|\[Enter\]))?$",RegexOptions.IgnoreCase);
 }
 static bool Valid(string p,string n){return Regex.IsMatch(p,@"\A[1-9][0-9]{7,14}\z")&&Regex.IsMatch(n,@"\A[0-9]{1,18}\z");}
 static string TextFor(string n){return "أهلاً بحضرتك، طلبك رقم #"+n+" اتطبع بالكامل وجاهز للاستلام من مطبعة المهندس. شكرًا لتعاملك معانا.";}
 static string Cash(long cents){return (cents/100m).ToString("0.00",System.Globalization.CultureInfo.InvariantCulture)+" ج.م";}
 static string Notice(string n,long total,long paid,long refund){
  long net=Math.Max(0L,paid-refund);
  return TextFor(n).Replace(" شكرًا","\nإجمالي الطلب "+Cash(total)+"\nالمدفوع "+Cash(paid)+(refund>0?"\nاتردّ لك "+Cash(refund):"")+"\nالباقي عليك عند الاستلام "+Cash(Math.Max(0L,total-net))+"\nالباقي ليك "+Cash(Math.Max(0L,net-total))+"\nشكرًا");
 }
 static string Link(string phone,string no){return "whatsapp://send?phone="+phone+"&text="+Uri.EscapeDataString(TextFor(no));}
 [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
 [DllImport("user32.dll")] static extern bool IsIconic(IntPtr hwnd);
 [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr hwnd);
 static bool NativeApp(string name){
  return String.Equals(name,"WhatsApp",StringComparison.OrdinalIgnoreCase)||String.Equals(name,"WhatsApp.Root",StringComparison.OrdinalIgnoreCase);
 }
 static bool IsWindow(IntPtr hwnd){
  if(hwnd==IntPtr.Zero||IsIconic(hwnd)||!IsWindowVisible(hwnd))return false;
  try{using(var p=Process.GetProcessById(AE.FromHandle(hwnd).Current.ProcessId))return NativeApp(p.ProcessName);}catch{return false;}
 }
 static IntPtr ChatWindow(){
  var front=GetForegroundWindow();
  if(IsWindow(front))return front;
  // Windows can leave the print program in front even after the deep link opens.
  IntPtr only=IntPtr.Zero;
  foreach(string name in new[]{"WhatsApp","WhatsApp.Root"})
   foreach(Process p in Process.GetProcessesByName(name)){
    using(p){try{
      var h=p.MainWindowHandle;
      if(IsWindow(h)){if(only!=IntPtr.Zero&&only!=h)return IntPtr.Zero;only=h;}
    }catch(InvalidOperationException){}}
   }
  return only;
 }
 static bool ExactDraft(AE e,string expected){
  object v;
  if(e.TryGetCurrentPattern(ValuePattern.Pattern,out v)){
   string value=Clean(((ValuePattern)v).Current.Value);
   if(value.Length!=0)return value==expected;
  }
  if(e.TryGetCurrentPattern(TextPattern.Pattern,out v)){
   string value=Clean(((TextPattern)v).DocumentRange.GetText(600));
   if(value.Length!=0)return value==expected;
  }
  var text=e.FindAll(TreeScope.Descendants,new PropertyCondition(AE.ControlTypeProperty,CT.Text));
  if(text.Count>12)return false;
  StringBuilder parts=new StringBuilder();
  foreach(AE t in text)parts.Append(t.Current.Name);
  return Clean(parts.ToString())==expected;
 }
 static bool InChatList(AE e){
  var walker=TreeWalker.ControlViewWalker;
  for(int i=0;i<18;i++){
   e=walker.GetParent(e);
   if(e==null||e.Current.ControlType==CT.Window)break;
   var t=e.Current.ControlType;
   if(t==CT.ListItem||t==CT.DataItem||t==CT.List||t==CT.TreeItem||t==CT.Menu||t==CT.MenuItem)return true;
  }
  return false;
 }
 static bool HasPhone(AE e,string phone){
  var c=e.Current;
  return HeaderPhone(c.Name,phone)||HeaderPhone(c.HelpText,phone)||SamePhone(c.AutomationId,phone);
 }
 static bool SendButton(AE e){
  var c=e.Current;
  return c.IsEnabled&&!c.IsOffscreen&&(IsSend(c.Name)||(String.IsNullOrWhiteSpace(c.Name)&&IsSend(c.HelpText))||
      (String.IsNullOrWhiteSpace(c.Name)&&Regex.IsMatch(c.AutomationId??"","^(SendButton|send-message|send_message_button)$",RegexOptions.IgnoreCase)));
 }
 static bool Aligned(System.Windows.Rect b,System.Windows.Rect send,System.Windows.Rect h){
  if(b.IsEmpty||send.IsEmpty||h.IsEmpty||h.Bottom>b.Top||Math.Abs(send.Bottom-b.Bottom)>Math.Max(105,b.Height))return false;
  double left=Math.Min(b.Left,send.Left),right=Math.Max(b.Right,send.Right);
  return h.Left+h.Width/2>=left-85&&h.Left+h.Width/2<=right+85&&send.Left<b.Right+180&&send.Right>b.Left-180;
 }
 string lastIssue="تعذّر فتح واتساب";
 InvokePattern FindSend(IntPtr hwnd,string phone,string msg){
  if(!IsWindow(hwnd)){lastIssue="نافذة واتساب مش ظاهرة";return null;}
  var window=AE.FromHandle(hwnd);
  var w=window.Current.BoundingRectangle;
  if(w.IsEmpty||w.Width<300||w.Height<300){lastIssue="كبّر نافذة واتساب";return null;}
  var controls=window.FindAll(TreeScope.Descendants,new AndCondition(new PropertyCondition(AE.IsOffscreenProperty,false),
   new OrCondition(new PropertyCondition(AE.ControlTypeProperty,CT.Text),new PropertyCondition(AE.ControlTypeProperty,CT.Button),new PropertyCondition(AE.ControlTypeProperty,CT.Edit),new PropertyCondition(AE.ControlTypeProperty,CT.Document),new PropertyCondition(AE.ControlTypeProperty,CT.Hyperlink),new PropertyCondition(AE.ControlTypeProperty,CT.Group),new PropertyCondition(AE.ControlTypeProperty,CT.Custom))));
  AE button=null,box=null;var headers=new List<AE>();
  foreach(AE el in controls){
   var c=el.Current;var r=c.BoundingRectangle;
   if(r.IsEmpty||r.Height<2||r.Width<2)continue;
   if(r.Top<=w.Top+Math.Min(210,w.Height*.30)&&r.Height<=180&&r.Top>=w.Top-5&&HasPhone(el,phone)&&!InChatList(el))headers.Add(el);
   if(r.Bottom<w.Bottom-Math.Min(270,w.Height*.4)||!c.IsEnabled)continue;
   if(c.ControlType==CT.Button&&SendButton(el)&&!InChatList(el)){
    if(button!=null){lastIssue="أكتر من زر إرسال ظاهر";return null;}button=el;
   }
   if((c.ControlType==CT.Edit||c.ControlType==CT.Document)&&r.Height<w.Height*.55&&!InChatList(el)&&ExactDraft(el,msg)){
    if(box!=null){lastIssue="أكتر من خانة للرسالة";return null;}box=el;
   }
  }
  if(headers.Count==0){lastIssue="رقم المحادثة مش ظاهر أو مختلف";return null;}
  if(box==null){lastIssue="نص الرسالة مش مطابق أو مش ظاهر";return null;}
  if(button==null){lastIssue="زر الإرسال غير ظاهر";return null;}
  bool match=false;
  foreach(var h in headers)if(Aligned(box.Current.BoundingRectangle,button.Current.BoundingRectangle,h.Current.BoundingRectangle)&&HasPhone(h,phone))match=true;
  if(!match){lastIssue="تعذّر تأكيد رقم المحادثة";return null;}
  object inv;
  if(!button.TryGetCurrentPattern(InvokePattern.Pattern,out inv)){lastIssue="واتساب لا يتيح تشغيل زر الإرسال";return null;}
  if(!IsWindow(hwnd)||!ExactDraft(box,msg)||!SendButton(button)||box.Current.IsOffscreen){lastIssue="المحادثة اتغيّرت";return null;}
  return (InvokePattern)inv;
 }
 bool SendReady(Map job){
  lastIssue="تعذّر فتح تطبيق واتساب";
  string p=Get(job,"phone"),n=Get(job,"order_no");if(!Valid(p,n)||!active)return false;
  string msg=Notice(n,Convert.ToInt64(job["total_c"]),Convert.ToInt64(job["paid_c"]),Convert.ToInt64(job["refund_c"]));
  Process.Start(new ProcessStartInfo("whatsapp://send?phone="+p+"&text="+Uri.EscapeDataString(msg)){UseShellExecute=true});
  DateTime stop=DateTime.UtcNow.AddSeconds(40);
  while(active&&DateTime.UtcNow<stop){
   Thread.Sleep(1000);
   try{
    var hwnd=ChatWindow();
    if(FindSend(hwnd,p,msg)==null)continue;
    lastIssue="تعذّر تأكيد حالة الطلب";
    if(!Object.Equals(Call("pickup_verify",job)["ok"],true))return false;
    var send=FindSend(hwnd,p,msg);if(send==null)continue;
    if(!active||DateTime.UtcNow>=stop)return false;
    lastIssue="تعذّر تأكيد ضغطة الإرسال";
    try{send.Invoke();return true;}catch{return false;}
   }catch(ElementNotAvailableException){lastIssue="واجهة واتساب اتغيّرت";continue;}
    catch(InvalidOperationException){lastIssue="واتساب غير جاهز";continue;}
    catch(COMException){lastIssue="تعذّر قراءة واجهة واتساب";continue;}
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
     ShowState("طلب رقم "+Get(job,"order_no")+(clicked?" · تم الضغط على إرسال":" · "+lastIssue),true);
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
   try{if(!CheckPreferences())return 6;}catch{return 7;}
   if(!Notice("7",10000,7500,0).Contains("عند الاستلام 25.00")||!Notice("7",10000,15000,1250).Contains("ليك 37.50")||!Notice("7",10000,10000,0).Contains("ليك 0.00"))return 8;
   string phone="201000000000";
   if(!HeaderPhone("رقم الهاتف: +٢٠ ١٠٠ ٠٠٠ ٠٠٠٠، متصل",phone)||HeaderPhone("+20 100 000 0001",phone)||HeaderPhone("01200000000 / 01000000000",phone)||HeaderPhone("مجموعة 01000000000",phone))return 2;
   if(!IsSend("إرسال الرسالة (Enter)")||!IsSend("Send message")||IsSend("إرسال ملف")||NativeApp("chrome"))return 3;
   if(Clean("\u200f"+TextFor("12")+"\r\n")!=TextFor("12")||Clean(TextFor("13"))==TextFor("12"))return 4;
   var box=new System.Windows.Rect(390,600,550,60);var send=new System.Windows.Rect(950,610,50,50);
   if(!Aligned(box,send,new System.Windows.Rect(370,45,160,40))||Aligned(box,send,new System.Windows.Rect(10,35,110,40)))return 5;
   return Valid("201000000000","122")&&!Valid("2&text=x","1")&&SamePhone("+20 100 000 0000","201000000000")&&!SamePhone("+201000000001","201000000000")&&IsSend("إرسال")&&!IsSend("Forward")&&Link("201000000000","122").Contains("%23122")?0:1;
  }
  ServicePointManager.SecurityProtocol=SecurityProtocolType.Tls12;
  bool first;using(var only=new Mutex(true,"Local\\ElMohandesPickupV1",out first)){
   if(!first){MessageBox.Show("اقفل النسخة المفتوحة من برنامج الاستلام، وبعدين شغّل النسخة الجديدة.");return 0;}
   Application.EnableVisualStyles();Application.SetCompatibleTextRenderingDefault(false);
   try{Application.Run(new Pickup());}catch{MessageBox.Show("تعذّر تشغيل البرنامج. شغّله من حساب ويندوز الأصلي.");return 1;}
  }
  return 0;
 }
}
