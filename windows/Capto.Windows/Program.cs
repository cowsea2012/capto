using System.Windows;
using System.Diagnostics;
using Capto.Update;
using Velopack;
using Capto.Windows.Services;
using System.Windows.Interop;
using System.Windows.Media;

namespace Capto.Windows;

public static class Program
{
    [STAThread]
    public static void Main(string[] args)
    {
        VelopackApp.Build().SetAutoApplyOnStartup(false).Run();
        if(!OperatingSystem.IsWindowsVersionAtLeast(10,0,19045)){
            MessageBox.Show("Capto 需要 Windows 10 22H2（build 19045）或更新的 Windows 11 x64。","Capto",MessageBoxButton.OK,MessageBoxImage.Error);return;
        }
        if(args.Length>=2&&args[0]=="--restart-wait"&&int.TryParse(args[1],out var previousPid)){
            try { if(!Process.GetProcessById(previousPid).WaitForExit(30000)){MessageBox.Show("舊版 Capto 尚未正常結束；已取消此次重啟。","Capto");return;} } catch(ArgumentException) { }
            args=args.Length>=3?[args[2]]:[];
        }
        var updateSmoke=args.Length==1&&args[0]=="--update-smoke";if(updateSmoke)args=[];
        var background=args.Length==1&&args[0]=="--background";
        // Apply before constructing Application, any controls, or the NotifyIcon.
        // Some drivers keep WPF's entire client area white while native chrome works.
        RenderOptions.ProcessRenderMode=StartupDiagnostics.UseSoftwareRendering(Environment.GetEnvironmentVariable("CAPTO_RENDER_MODE"))
            ?RenderMode.SoftwareOnly:RenderMode.Default;
        var app=new Application{ShutdownMode=ShutdownMode.OnExplicitShutdown};
        AppPaths paths;
        try { paths=AppPaths.Resolve();paths.EnsureWritable(); }
        catch(Exception error){MessageBox.Show("Capto portable 資料目錄不可寫："+error.Message,"Capto",MessageBoxButton.OK,MessageBoxImage.Error);return;}
        using var single=new SingleInstance(paths.Root);
        if(!single.IsPrimary){try{single.ForwardAsync(args).GetAwaiter().GetResult();}catch(Exception ex){MessageBox.Show("無法交給已開啟的 Capto："+ex.Message,"Capto");}return;}
        var diagnostics=new StartupDiagnostics(paths.Data);
        diagnostics.Write($"start version={typeof(Program).Assembly.GetName().Version} os={Environment.OSVersion.Version} renderer={RenderOptions.ProcessRenderMode} background={background}");
        app.DispatcherUnhandledException+=(_,e)=>diagnostics.Write("dispatcher-unhandled",e.Exception);
        AppDomain.CurrentDomain.UnhandledException+=(_,e)=>diagnostics.Write("process-unhandled",e.ExceptionObject as Exception);
        app.Exit+=(_,_)=>diagnostics.Write("exit");
        MainWindow window;
        try { window=new MainWindow(paths,updateSmoke,background,diagnostics);app.MainWindow=window;diagnostics.Write("window-built"); }
        catch(Exception ex){diagnostics.Write("window-construction-failed",ex);MessageBox.Show("Capto 設定無法載入："+ex.Message,"Capto",MessageBoxButton.OK,MessageBoxImage.Error);return;}
        window.SourceInitialized+=(_,_)=>diagnostics.Write("window-handle-ready");
        window.ContentRendered+=(_,_)=>diagnostics.Write("content-rendered");
        single.Listen(paths=>app.Dispatcher.Invoke(()=>window.ReceiveForwarded(paths)),error=>app.Dispatcher.Invoke(()=>MessageBox.Show(window,error.Message,"Capto 單一實例")));
        diagnostics.Write(background?"initialize-background":"show-window");
        if(background)window.InitializeBackground();else window.Show();
        if(args.Length>0&&!background)window.Open(args[0]);diagnostics.Write("dispatcher-run");app.Run();
    }
}
