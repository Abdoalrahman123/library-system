using System;
using System.Threading;
using System.Windows.Forms;
using System.Windows.Automation;
using System.Drawing;

partial class Pickup {
 static IntPtr testWindow;
 static int clicks=0;
 static int result=1;
 static void Stop(string message){Console.WriteLine(message); Environment.Exit(1);}
 [STAThread] public static int Main(){
  Application.EnableVisualStyles();
  using(var app=new Pickup())
  using(var f=new Form{Width=800,Height=540,StartPosition=FormStartPosition.Manual,Left=10,Top=10,Text="Local pickup test - no network"}){
   var header=new Label{Text="+20 100 000 0000",Left=230,Top=30,Width=280,Height=28};
   var draft=new TextBox{Text=TextFor("122"),Left=230,Top=410,Width=412,Height=48,Multiline=true};
   var send=new Button{Text="إرسال",Left=660,Top=413,Width=100,Height=42};
   var other=new Button{Text="Other",Left=10,Top=115,Width=110};
   send.Click+=delegate{Interlocked.Increment(ref clicks);};
   f.Controls.AddRange(new Control[]{other,header,draft,send});
   f.Shown+=delegate{
    testWindow=f.Handle;
    other.Focus();
    var t=new Thread(delegate(){
     try{
      Thread.Sleep(1000);
      if(app.FindSend(testWindow,"201000000001",TextFor("122"))!=null)Stop("Wrong phone allowed");
      if(app.FindSend(testWindow,"201000000000",TextFor("123"))!=null)Stop("Different draft allowed");
      var button=app.FindSend(testWindow,"201000000000",TextFor("122"));
      if(button==null)Stop("Missing control: "+app.lastIssue);
      button.Invoke();
      for(int i=0;i<30&&clicks==0;i++)Thread.Sleep(100);
      if(clicks!=1)Stop("Incorrect invocation count");
      Console.WriteLine("PASS: one UI Automation click without editor focus; wrong number and text blocked");
      result=0;
     }catch(Exception ex){Console.WriteLine(ex.ToString());}
     f.BeginInvoke((Action)delegate{f.Close();});
    });
    t.SetApartmentState(ApartmentState.MTA);t.IsBackground=true;t.Start();
   };
   Application.Run(f);
  }
  return result;
 }
}
