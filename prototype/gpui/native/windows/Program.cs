using System.IO;
using Capto.Update;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using System.Windows;
using System.Windows.Interop;
using Capto.Windows.Services;
using Forms = System.Windows.Forms;
using Drawing = System.Drawing;

record ExportOptions(bool jpeg, double quality, double[] background, string? path);
record Command(string action, bool audio, bool shadows, string? directory, string captureKey, string stopKey, string? dragPath, ExportOptions? export);

// Only the parent process owns the editor. Pipe messages never need an on-disk screenshot.
sealed class Host
{
#if CAPTO_INSTALLED
    const string Name = "Capto";
    UpdateCoordinator? updates;
    bool checking;
    static UpdateCoordinator CreateUpdater(AppPaths paths)
    {
#if CAPTO_UPDATE_FIXTURE
        var fixture = ReleaseUpdateSettingsLoader.Parse(File.ReadAllText(Path.Combine(paths.Data, "update-settings.json")));
        if (!fixture.Settings.LocalUnsignedTest) throw new InvalidDataException("CAPTO_FIXTURE_ONLY");
        return new UpdateCoordinator(fixture.Settings, paths.Data);
#else
        var asm = typeof(Host).Assembly;
        using var config = asm.GetManifestResourceStream("Capto.ReleaseUpdateSettings.json")!;
        using var key = asm.GetManifestResourceStream("Capto.ReleasePublicKey.pem")!;
        return new UpdateCoordinator(ReleaseUpdateSettingsLoader.Load(paths.Data,config,key).Settings,paths.Data);
#endif
    }
    static void Launch(string[] args)
    {
        Velopack.VelopackApp.Build().SetAutoApplyOnStartup(false).Run();
        var paths = AppPaths.Resolve();
        paths.EnsureWritable();
        using var instance = new SingleInstance(paths.Root);
        var files = args.Where(p => File.Exists(p) || Directory.Exists(p)).Select(Path.GetFullPath).ToArray();
        if (!instance.IsPrimary) { instance.ForwardAsync(files).GetAwaiter().GetResult(); return; }
        var info = new System.Diagnostics.ProcessStartInfo(Path.Combine(AppContext.BaseDirectory,"Capto.Editor.exe")) {
            UseShellExecute = false, RedirectStandardInput = true, StandardInputEncoding = new UTF8Encoding(false)
        };
        if (args.Contains("--background") && files.Length==0) info.Environment["CAPTO_BACKGROUND"]="1";
        foreach (var file in files) info.ArgumentList.Add(file);
        using var child = System.Diagnostics.Process.Start(info)!;
        instance.Listen(items => {
            child.StandardInput.WriteLine(JsonSerializer.Serialize(items));
            child.StandardInput.Flush();
        });
        child.WaitForExit();
        if (child.ExitCode!=0) MessageBox.Show($"編輯器意外結束（{child.ExitCode}）。請確認顯示卡支援 Direct3D 11，並更新驅動程式。",Name);
    }
    static void TraceUpdate(string message)
    {
        if(Environment.GetEnvironmentVariable("CAPTO_TEST_TRACE")!="1") return;
        try { File.AppendAllText(Path.Combine(AppPaths.Resolve().Data,"update-test.log"), message+Environment.NewLine); }
        catch(IOException) { }
    }
    async Task Check(bool manual)
    {
        if (checking || closing) return;
        checking = true;
        try {
            var paths = AppPaths.Resolve();
            if (!File.Exists(Path.Combine(paths.Root,"Update.exe"))) {
                if (manual) MessageBox.Show("此版本未安裝可攜版更新器。",Name);
                return;
            }
            updates ??= CreateUpdater(paths);
            if (updates.Status.Phase == UpdatePhase.Ready) { Emit("prepareUpdate"); return; }
            var result = await updates.CheckAsync();
            TraceUpdate($"phase={result.Phase}, version={result.Version}, visible={IsWindowVisible(editor)}, busy={busy}, current={Velopack.Locators.VelopackLocator.Current.CurrentlyInstalledVersion}");
            if (closing) return;
            if (result.Phase == UpdatePhase.Available) {
                if (!manual && (!IsWindowVisible(editor) || busy || movie!=null)) {
                    tray.ShowBalloonTip(4000,Name,$"版本 {result.Version} 可用，請從通知區選擇「檢查或繼續更新」。",Forms.ToolTipIcon.Info);
                    return;
                }
                if (MessageBox.Show($"下載並安裝 Capto {result.Version}？",Name,MessageBoxButton.YesNo) != MessageBoxResult.Yes) return;
                result = await updates.DownloadAsync();
                TraceUpdate($"download={result.Phase}");
                if (result.Phase == UpdatePhase.Ready) { Emit("prepareUpdate"); return; }
                manual = true;
            }
            if (manual) MessageBox.Show(result.Error ?? (result.Phase == UpdatePhase.Idle ? "已是最新版本" : "目前無法更新"),Name);
        } catch (Exception e) {
            TraceUpdate(e.ToString());
            if (manual) MessageBox.Show(e.Message,Name);
        }
        finally { checking = false; }
    }
#else
    const string Name = "Capto Lab";
#endif
    readonly Application app = new() { ShutdownMode = ShutdownMode.OnExplicitShutdown };
    readonly Window owner = new() { ShowInTaskbar = false, Width = 1, Height = 1, WindowStyle = WindowStyle.None };
    Drawing.Icon appIcon = Drawing.SystemIcons.Application;
    readonly Forms.NotifyIcon tray = new() { Icon = Drawing.SystemIcons.Application, Text = Name };
    readonly WindowsCaptureService capture = new();
    readonly BinaryWriter output = new(Console.OpenStandardOutput());
    readonly nint editor;
    GlobalHotkeys? keys;
    string[] letters = ["", ""];
    Movie? movie;
    bool busy, closing, restoreEditor;
    [DllImport("user32.dll")] static extern bool ShowWindowAsync(nint hwnd, int cmd);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(nint hwnd);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(nint hwnd, out uint pid);

    [STAThread]
    static void Main(string[] args)
    {
#if CAPTO_INSTALLED
        // Read-only check for the extracted portable. Never download or apply an update here.
        if (args is ["--check-update-source"]) {
            try {
                Velopack.VelopackApp.Build().SetAutoApplyOnStartup(false).Run();
                using var client=CreateUpdater(AppPaths.Resolve());
                var result=client.CheckAsync().GetAwaiter().GetResult();
                Console.WriteLine($"Update check: {result.Phase} {result.Version}");
                Environment.ExitCode=result.Phase switch {UpdatePhase.Idle=>0,UpdatePhase.Available=>2,_=>3};
            } catch(Exception ex) { Console.Error.WriteLine(ex); Environment.ExitCode=1; }
            return;
        }
        if (args.FirstOrDefault() != "--bridge") {
            try { Launch(args); } catch (Exception e) { MessageBox.Show(e.Message,Name); }
            return;
        }
        // The bridge is a separate process. It owns the UpdateManager and must
        // initialize its own Velopack locator before checking or applying.
        Velopack.VelopackApp.Build().SetAutoApplyOnStartup(false).Run();
        args = args[1..];
#endif
        if (args.Length != 2 || !nint.TryParse(args[0], out var handle) || !uint.TryParse(args[1], out var pid)) return;
        GetWindowThreadProcessId(handle, out uint actual);
        if (pid != actual || actual == 0) return;
        new Host(handle).Run();
    }
    Host(nint handle) => editor = handle;
    void Emit(string kind, string value = "") => Packet(kind, Encoding.UTF8.GetBytes(value));
    void Packet(string kind, byte[] data)
    {
        if (closing) return;
        try {
            var key = Encoding.ASCII.GetBytes(kind);
            output.Write((byte)key.Length);
            output.Write(key);
            output.Write(data.Length);
            output.Write(data);
            output.Flush();
        } catch (IOException) { Shutdown(); }
    }
    void Shutdown()
    {
        if (closing) return;
        closing = true;
        if (movie != null) movie.Stop();
        else app.Shutdown();
    }
    void Menu(bool active)
    {
        var old = tray.ContextMenuStrip;
        var menu = new Forms.ContextMenuStrip();
        void Add(string name,string action) => menu.Items.Add(name,null,(_,_)=>Emit("request",action));
        Add("開啟 " + Name, "show");
        if (active) Add("停止錄影", "stop");
        else {
            Add("框選並複製", "region");
            Add("全螢幕並複製", "display");
            Add("視窗並複製", "window");
            Add("區域錄影", "record");
        }
#if CAPTO_INSTALLED
        var login = new Forms.ToolStripMenuItem("登入時啟動");
        menu.Opening += (_,_) => {
            try { login.Checked=LaunchAtLogin.IsApplied(AppPaths.Resolve()); }
            catch { login.Enabled=false; }
        };
        login.Click += (_,_) => {
            try { LaunchAtLogin.Set(AppPaths.Resolve(),!login.Checked); }
            catch (Exception e) { MessageBox.Show(e.Message,Name); }
        };
        menu.Items.Add(login);
        menu.Items.Add("檢查或繼續更新…",null,async (_,_)=>await Check(true));
#endif
        Add("結束 " + Name, "quit");
        tray.Text = active ? Name + " · 錄影中" : Name;
        tray.Icon = active ? Drawing.SystemIcons.Error : appIcon;
        tray.ContextMenuStrip = menu;
        old?.Dispose();
    }
    void Run()
    {
        app.Startup += (_,_) => {
            new WindowInteropHelper(owner).EnsureHandle();
            keys = new GlobalHotkeys(owner, id => Emit("hotkey", letters[id-1]));
            var icon=Drawing.Icon.ExtractAssociatedIcon(Environment.ProcessPath!);
            if(icon!=null) { appIcon=icon; app.Exit+=(_,_)=>icon.Dispose(); }
            Menu(false);
            tray.DoubleClick += (_,_) => Emit("request","show");
            tray.Visible = true;
            Emit("ready");
#if CAPTO_INSTALLED
            app.Exit += (_,_) => updates?.Dispose();
            if (Environment.GetEnvironmentVariable("CAPTO_BACKGROUND")=="1") ShowWindowAsync(editor,0);
            _ = Check(false);
#endif
            _ = Task.Run(async () => {
                using var input = new StreamReader(Console.OpenStandardInput(), Encoding.UTF8);
                try {
                    while (await input.ReadLineAsync() is { } line) {
                        var cmd = JsonSerializer.Deserialize<Command>(line);
                        if (cmd != null) await app.Dispatcher.InvokeAsync(() => Handle(cmd)).Task.Unwrap();
                    }
                } finally { await app.Dispatcher.InvokeAsync(Shutdown); }
            });
        };
        app.Exit += (_,_) => { keys?.Dispose(); tray.Visible=false; tray.Dispose(); };
        app.Run();
    }
    void Restore()
    {
        if (restoreEditor) ShowWindowAsync(editor, 8);
        restoreEditor=false;
    }
    static HotkeyBinding ParseShortcut(int id,string label)
    {
        // Old single-letter preferences implied Ctrl+Alt+Shift.
        var parts=label.Split('+');
        if(parts[^1].Length!=1 || !char.IsAsciiLetterOrDigit(parts[^1][0])) throw new InvalidDataException("無效的全域快捷鍵");
        var flags=label.Length==1 ? HotkeyModifiers.Control|HotkeyModifiers.Alt|HotkeyModifiers.Shift :
            string.Join("+",parts[..^1]) switch {
                "Ctrl+Alt"=>HotkeyModifiers.Control|HotkeyModifiers.Alt,
                "Ctrl+Shift"=>HotkeyModifiers.Control|HotkeyModifiers.Shift,
                "Alt+Shift"=>HotkeyModifiers.Alt|HotkeyModifiers.Shift,
                "Ctrl+Alt+Shift"=>HotkeyModifiers.Control|HotkeyModifiers.Alt|HotkeyModifiers.Shift,
                _=>throw new InvalidDataException("無效的全域快捷鍵")
            };
        return new HotkeyBinding(id,parts[^1][0],flags);
    }
    async Task Handle(Command cmd)
    {
        try {
            switch (cmd.action) {
#if CAPTO_INSTALLED
                case "installUpdate":
                    try {
                        if (!busy && movie == null && updates != null &&
                            await updates.ApplyAsync(_=>Task.FromResult(true),()=>Emit("updateExit"))) return;
                    } catch (Exception e) { MessageBox.Show(e.Message,Name); }
                    Emit("updateAborted");
                    return;
#endif
                case "export":
                    try {
                        if(cmd.export is not {} options) throw new InvalidDataException();
                        if(options.jpeg) {
                            using var panel=new JpegOptions(options);
                            if(panel.ShowDialog(new EditorOwner(editor))!=Forms.DialogResult.OK) { Emit("exportCancel"); return; }
                            options=panel.Result;
                        }
                        var ext=options.jpeg?"jpg":"png";
                        using var save=new Forms.SaveFileDialog {
                            Title="匯出圖片", DefaultExt=ext, AddExtension=true, OverwritePrompt=true,
                            Filter=options.jpeg?"JPEG|*.jpg;*.jpeg":"PNG|*.png",
                            FileName=$"Capto_{DateTime.Now:yyyy_MM_dd_HH_mm_ss}.{ext}"
                        };
                        if(save.ShowDialog(new EditorOwner(editor))!=Forms.DialogResult.OK) { Emit("exportCancel"); return; }
                        var suffix=Path.GetExtension(save.FileName).ToLowerInvariant();
                        if(!(options.jpeg ? suffix is ".jpg" or ".jpeg" : suffix==".png")) throw new IOException("請使用選定格式的副檔名");
                        Emit("exportReady",JsonSerializer.Serialize(options with {path=save.FileName}));
                    } catch(Exception e) { Emit("exportFailed"); MessageBox.Show(e.Message,Name); }
                    return;
                case "show": ShowWindowAsync(editor,9); return;
                case "hide": ShowWindowAsync(editor,0); return;
                case "sound": System.Media.SystemSounds.Asterisk.Play(); return;
                case "drag":
                    if (cmd.dragPath is not { } file || !File.Exists(file) || Path.GetFileName(file)!=Name + ".png" ||
                        !Path.GetFullPath(file).StartsWith(Path.GetFullPath(Path.GetTempPath()),StringComparison.OrdinalIgnoreCase))
                        throw new IOException("無效拖出檔案");
                    if (!Forms.Control.MouseButtons.HasFlag(Forms.MouseButtons.Left)) { Emit("dragCancel"); return; }
                    var payload=new DataObject();
                    payload.SetData(DataFormats.FileDrop,new string[]{file});
                    payload.SetImage(WindowsCaptureService.Decode(File.ReadAllBytes(file)));
                    Emit(DragDrop.DoDragDrop(owner,payload,DragDropEffects.Copy)==DragDropEffects.None?"dragCancel":"dragged");
                    return;
                case "keys":
                    var next = new[] { cmd.captureKey,cmd.stopKey };
                    var bindings = next.Select((k,i) => (k,i)).Where(x=>x.k.Length>0)
                      .Select(x=>ParseShortcut(x.i+1,x.k));
                    keys!.Replace(bindings);
                    letters=next;
                    Emit("keys");
                    return;
                case "stop": movie?.Stop(); return;
                case "record": case "region": case "display": case "window": break;
                default: throw new InvalidOperationException("不支援的操作");
            }
            if (busy || movie != null) throw new InvalidOperationException("已有擷取進行中");
            busy = true;
            restoreEditor = IsWindowVisible(editor);
            if (restoreEditor) ShowWindowAsync(editor,0);
            await Task.Delay(200);
            if (IsWindowVisible(editor)) throw new InvalidOperationException("無法隱藏編輯器，未開始擷取");
            if (cmd.action=="record") {
                using var selector = new RegionForm();
                if (selector.ShowDialog()!=Forms.DialogResult.OK) { Emit("cancel");return; }
                var bounds=selector.Area;
                var device=selector.Display.DeviceName;
                selector.Hide();
                await Task.Delay(180);
                if (closing) return;
                var recording = new Movie(device,bounds,cmd.directory,cmd.audio);
                movie=recording;
                Menu(true);
                try {
                    recording.Start((kind,data)=>app.Dispatcher.BeginInvoke(() => {
                        if (movie != recording) return;
                        if (kind=="started") { Emit(kind); return; }
                        movie=null; recording.Dispose(); Restore(); Menu(false);
                        Emit(kind,data);
                        if(closing) app.Shutdown();
                    }));
                } catch { movie=null;recording.Dispose();Menu(false);throw; }
            } else {
                var mode=cmd.action switch { "window"=>CaptureMode.Window,"display"=>CaptureMode.FullScreen,_=>CaptureMode.Crosshair };
                var bytes=await capture.CaptureAsync(mode,owner);
                if (bytes==null) Emit("cancel"); else Packet("png",bytes);
            }
        } catch (Exception ex) { Emit(cmd.action=="keys"?"conflict":"error",ex.Message); }
        finally { busy=false; if (movie==null) Restore(); }
    }
}

// Per-monitor V2. All coordinates sent to the encoder are display-local physical pixels.
sealed class RegionForm : Forms.Form
{
    public readonly Forms.Screen Display=Forms.Screen.FromPoint(Forms.Cursor.Position);
    public Drawing.Rectangle Area {get; private set;}
    Drawing.Point? start;
    public RegionForm()
    {
        FormBorderStyle=Forms.FormBorderStyle.None;ShowInTaskbar=false;TopMost=true;
        AutoScaleMode=Forms.AutoScaleMode.None;StartPosition=Forms.FormStartPosition.Manual;
        Bounds=Display.Bounds;BackColor=Drawing.Color.Black;Opacity=0.45;
        Cursor=Forms.Cursors.Cross;DoubleBuffered=true;
        KeyDown+=(_,e)=> { if(e.KeyCode==Forms.Keys.Escape) DialogResult=Forms.DialogResult.Cancel; };
        MouseDown+=(_,e)=> {if(e.Button==Forms.MouseButtons.Left){start=e.Location;Capture=true;}};
        MouseMove+=(_,e)=>UpdateArea(e.Location);
        MouseUp+=(_,e)=> {
            if (start==null || e.Button!=Forms.MouseButtons.Left) return;
            UpdateArea(e.Location);Capture=false;start=null;
            if (Area.Width>=2 && Area.Height>=2) DialogResult=Forms.DialogResult.OK;
        };
        Paint+=(_,e)=> {
            e.Graphics.DrawRectangle(Drawing.Pens.White,Area);
            e.Graphics.DrawString($"拖曳框選錄影    {Area.Width} × {Area.Height} px    Esc 取消",Font,Drawing.Brushes.White,12,12);
        };
    }
    void UpdateArea(Drawing.Point point)
    {
        if (start is not { } a) return;
        int x=Math.Clamp(point.X,0,ClientSize.Width), y=Math.Clamp(point.Y,0,ClientSize.Height);
        Area=new(Math.Min(a.X,x),Math.Min(a.Y,y),Math.Abs(a.X-x)&~1,Math.Abs(a.Y-y)&~1);
        Invalidate();
    }
}

sealed record EditorOwner(nint Handle) : Forms.IWin32Window;
sealed class JpegOptions : Forms.Form
{
    readonly Forms.NumericUpDown quality = new(){Minimum=1,Maximum=100,Width=70};
    readonly Forms.Button color = new(){Text="透明區底色",AutoSize=true};
    public ExportOptions Result {
        get {
            var c=color.BackColor;
            return new(true,(double)quality.Value/100,[c.R/255d,c.G/255d,c.B/255d],null);
        }
    }
    public JpegOptions(ExportOptions options) {
        Text="JPEG 匯出設定"; AutoScaleMode=Forms.AutoScaleMode.Dpi;
        FormBorderStyle=Forms.FormBorderStyle.FixedDialog; StartPosition=Forms.FormStartPosition.CenterParent;
        AutoSize=true; AutoSizeMode=Forms.AutoSizeMode.GrowAndShrink; MaximizeBox=MinimizeBox=false;
        quality.Value=Math.Clamp((decimal)Math.Round(options.quality*100),1,100);
        void SetColor(Drawing.Color c) {
            color.BackColor=c;
            color.ForeColor=c.GetBrightness()>.5 ? Drawing.Color.Black : Drawing.Color.White;
        }
        var rgb=options.background.Select(x=>(int)Math.Round(x*255)).ToArray();
        SetColor(Drawing.Color.FromArgb(rgb[0],rgb[1],rgb[2]));
        color.Click+=(_,_)=>{
            using var picker=new Forms.ColorDialog{Color=color.BackColor,FullOpen=true};
            if(picker.ShowDialog(this)==Forms.DialogResult.OK) SetColor(picker.Color);
        };
        var row=new Forms.FlowLayoutPanel{AutoSize=true,WrapContents=false,Padding=new Forms.Padding(12)};
        var next=new Forms.Button{Text="繼續",DialogResult=Forms.DialogResult.OK};
        var cancel=new Forms.Button{Text="取消",DialogResult=Forms.DialogResult.Cancel};
        row.Controls.AddRange([new Forms.Label{Text="品質 (%)",AutoSize=true,Padding=new Forms.Padding(0,5,0,0)},quality,color,next,cancel]);
        Controls.Add(row); AcceptButton=next; CancelButton=cancel;
    }
}
