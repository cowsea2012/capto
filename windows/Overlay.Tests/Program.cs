using System.Windows;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Capture = Capto.Windows.Services.WindowsCaptureService;
using ScreenRect = System.Drawing.Rectangle;

static class Program
{
    [STAThread]
    static int Main(string[] args)
    {
        var app=new Application { ShutdownMode=ShutdownMode.OnExplicitShutdown };
        app.Startup+=async (_,_)=>{
            try {
                if (args is ["--bridge", var host]) await RecordingBridge.Exercise(host);
                else await Exercise(app);
                app.Shutdown(0);
            }
            catch(Exception ex) { Console.Error.WriteLine(ex); app.Shutdown(1); }
        };
        return app.Run();
    }
    static async Task Exercise(Application app)
    {
        if (Capture.MoveThumbnail(1, 5, 3, Key.Down) != 4 ||
            Capture.MoveThumbnail(4, 5, 2, Key.Up) != 2 ||
            Capture.MoveThumbnail(0, 1, 3, Key.Left) != 0 ||
            Capture.MoveThumbnail(-1, 0, 3, Key.Right) != -1)
            throw new Exception("Window thumbnail navigation failed");
        using (var stop = new CancellationTokenSource())
        {
            var before = app.Windows.Count;
            var pending = Capture.SelectDisplay(System.Windows.Forms.Screen.AllScreens, stop.Token);
            if (app.Windows.Count <= before) throw new Exception("Display picker did not open");
            stop.Cancel();
            if (await pending != null || app.Windows.Count != before)
                throw new Exception("Cancelled display picker left an overlay");
        }
        Console.WriteLine("Window thumbnail navigation and display overlay cancellation passed");
        ScreenRect[] screens=[new(0,0,320,240),new(-400,-80,400,300)];
        Capture.RegionOverlay[] Visible()=>app.Windows.OfType<Capture.RegionOverlay>().Where(w=>w.IsVisible).ToArray();
        BitmapSource Frame(ScreenRect rect)
        {
            if (Visible().Length!=0) throw new Exception("Snapshot includes another overlay");
            var bytes=Enumerable.Repeat((byte)(rect.Left<0 ? 77 : 22),rect.Width*rect.Height*4).ToArray();
            return BitmapSource.Create(rect.Width,rect.Height,96,96,PixelFormats.Bgr32,null,bytes,rect.Width*4);
        }
        var result=Capture.SelectRegion(screens,Frame,CancellationToken.None);
        await Task.Yield();
        var layers=Visible();
        if(layers.Length!=2 || layers.Any(w=>!w.IsEnabled || w.Cursor!=Cursors.Cross)) throw new Exception("Missing crosshair layer");
        var a=layers.Single(w=>w.Snapshot.PixelWidth==320);
        a.Begin(a.Local(10,20)); a.End(a.Local(10,20));
        var b=layers.Single(w=>w!=a);
        b.Begin(b.Local(-300,20)); b.End(b.Local(-370,-50));
        var image=Capture.Decode(await result ?? throw new Exception("Selection failed"));
        var pixel=new byte[4];
        image.CopyPixels(new Int32Rect(0,0,1,1),pixel,4,0);
        if(image.PixelWidth!=70 || image.PixelHeight!=70 || pixel[0]!=77 || Visible().Length!=0)
            throw new Exception("Incorrect monitor or crop");
        var cancel=Capture.SelectRegion(screens,Frame,CancellationToken.None);
        Visible().Last().Close();
        if(await cancel!=null || Visible().Length!=0) throw new Exception("Cancel left overlays");
        var pick=Capture.SelectOverlay(screens,Frame,CancellationToken.None,recording:true);
        var second=Visible().Single(w=>w.DisplayBounds.Left<0);
        second.Begin(second.Local(-395,-75)); second.End(second.Local(-298,6));
        var chosen=await pick;
        if(chosen!=second || chosen.RecordingArea!=new ScreenRect(5,5,96,80) || Visible().Length!=0)
            throw new Exception("Recording crop must be display-local and even");
        using var cancelPick=new CancellationTokenSource();
        var abandoned=Capture.SelectOverlay(screens,Frame,cancelPick.Token,recording:true);
        cancelPick.Cancel();
        if(await abandoned!=null || Visible().Length!=0) throw new Exception("Reopen left a recording overlay");
        Console.WriteLine("Recording on secondary display and cancellation on reopen passed");
        var display=System.Windows.Forms.Screen.PrimaryScreen!;
        foreach(bool chinese in new[]{false,true}) {
            var clicks=0;
            using var panel=new RecordingControls(chinese,()=>clicks++);
            ScreenRect local=new(80,90,200,140);
            if(!panel.Prepare(display.DeviceName,local,"Ctrl+Shift+L")) throw new Exception("Recording controls unavailable");
            local.Offset(display.Bounds.Location);
            if(!panel.Visible || panel.Bounds.IntersectsWith(local)) throw new Exception("Stop control overlaps the frame");
            var button=panel.Controls.OfType<System.Windows.Forms.Button>().Single();
            if(!button.Text.Contains(chinese?"停止錄影":"Stop")) throw new Exception("Stop language mismatch");
            panel.Started();
            button.PerformClick();
            panel.Saving();
            if(button.Enabled || clicks!=1) throw new Exception("Stop control failed");
        }
        Console.WriteLine("English and Chinese floating controls outside recording region passed");
        Console.WriteLine("Two WPF overlays, secondary crop with negative origin, and cancellation passed");
    }
}
