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
record Command(string action, bool audio, bool shadows, string? directory, string captureKey, string stopKey, string? dragPath, ExportOptions? export, bool chinese = false);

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
                if (manual) MessageBox.Show(T("Portable updater not installed.","此版本未安裝可攜版更新器。"),Name);
                return;
            }
            updates ??= CreateUpdater(paths);
            if (updates.Status.Phase == UpdatePhase.Ready) { Emit("prepareUpdate"); return; }
            var result = await updates.CheckAsync();
            TraceUpdate($"phase={result.Phase}, version={result.Version}, visible={IsWindowVisible(editor)}, busy={busy}, current={Velopack.Locators.VelopackLocator.Current.CurrentlyInstalledVersion}");
            if (closing) return;
            if (result.Phase == UpdatePhase.Available) {
                if (!manual && (!IsWindowVisible(editor) || busy || movie!=null)) {
                    tray.ShowBalloonTip(4000,Name,T($"Capto {result.Version} is available. Select Check or resume update.",$"版本 {result.Version} 可用，請從通知區選擇「檢查或繼續更新」。"),Forms.ToolTipIcon.Info);
                    return;
                }
                if (MessageBox.Show(T($"Download and install Capto {result.Version}?",$"下載並安裝 Capto {result.Version}？"),Name,MessageBoxButton.YesNo) != MessageBoxResult.Yes) return;
                result = await updates.DownloadAsync();
                TraceUpdate($"download={result.Phase}");
                if (result.Phase == UpdatePhase.Ready) { Emit("prepareUpdate"); return; }
                manual = true;
            }
            if (manual) MessageBox.Show(result.Error ?? (result.Phase == UpdatePhase.Idle ? T("You’re up to date","已是最新版本") : T("Update unavailable","目前無法更新")),Name);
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
    RecordingControls? controls;
    bool chinese;
    string T(string english, string traditional) => chinese ? traditional : english;
    readonly CaptureVisibility visibility;
    bool busy, closing;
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
    Host(nint handle)
    {
        editor = handle;
        visibility = new(mode => ShowWindowAsync(editor, mode switch {
            CaptureVisibility.Mode.Hide => 0,                  // SW_HIDE
            CaptureVisibility.Mode.ShowWithoutActivation => 4, // SW_SHOWNOACTIVATE
            CaptureVisibility.Mode.Minimize => 7,              // SW_SHOWMINNOACTIVE
            CaptureVisibility.Mode.Restore => 9,               // SW_RESTORE
            _ => throw new ArgumentOutOfRangeException(nameof(mode))
        }));
    }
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
        visibility.CancelSelection();
        if (movie != null) movie.Stop();
        else app.Shutdown();
    }
    void Menu(bool active)
    {
        var old = tray.ContextMenuStrip;
        var menu = new Forms.ContextMenuStrip();
        void Add(string name,string action) => menu.Items.Add(name,null,(_,_)=>Emit("request",action));
        menu.Items.Add(T("Open ","開啟 ") + Name, null, (_,_) => visibility.Reopen());
        if (!active) {
            Add(T("Copy region","框選並複製"), "region");
            Add(T("Copy screen","全螢幕並複製"), "display");
            Add(T("Copy window","視窗並複製"), "window");
            Add(T("Record area","區域錄影"), "record");
        }
#if CAPTO_INSTALLED
        var login = new Forms.ToolStripMenuItem(T("Launch at login","登入時啟動"));
        menu.Opening += (_,_) => {
            try { login.Checked=LaunchAtLogin.IsApplied(AppPaths.Resolve()); }
            catch { login.Enabled=false; }
        };
        login.Click += (_,_) => {
            try { LaunchAtLogin.Set(AppPaths.Resolve(),!login.Checked); }
            catch (Exception e) { MessageBox.Show(e.Message,Name); }
        };
        menu.Items.Add(login);
        menu.Items.Add(T("Check or resume update…","檢查或繼續更新…"),null,async (_,_)=>await Check(true));
#endif
        void OpenPage(string page) { visibility.Reopen(); Emit("request",page); }
        if (!active) {
            menu.Items.Add(T("Settings","設定"),null,(_,_)=>OpenPage("settings"));
            menu.Items.Add(T("About Capto","關於 Capto"),null,(_,_)=>OpenPage("about"));
        }
        Add(T("Quit ","結束 ") + Name, "quit");
        tray.Text = active ? Name + T(" · Recording"," · 錄影中") : Name;
        tray.Icon = appIcon;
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
            tray.DoubleClick += (_,_) => visibility.Reopen();
            tray.Visible = true;
            var version=typeof(Host).Assembly.GetName().Version;
            Emit("version",version?.ToString(3) ?? Name);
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
                        if (cmd == null) continue;
                        // Keep receiving reopen/stop while the user picks a recording region.
                        var task = await app.Dispatcher.InvokeAsync<Task>(() => Handle(cmd));
                        if (cmd.action != "record") await task;
                    }
                } finally { await app.Dispatcher.InvokeAsync(Shutdown); }
            });
        };
        app.Exit += (_,_) => { keys?.Dispose(); tray.Visible=false; tray.Dispose(); };
        app.Run();
    }
    void StopRecording()
    {
        if (movie is not { } active) return;
        try {
            if (active.Stop()) { controls?.Saving(); Emit("stopping"); }
        } catch (Exception e) {
            visibility.Reopen();
            Emit("stopFailed", e.Message);
        }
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
        bool ownsCapture = false;
        var selection = CancellationToken.None;
        try {
            switch (cmd.action) {
#if CAPTO_INSTALLED
                case "updates": await Check(true); return;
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
                            using var panel=new JpegOptions(options,chinese);
                            if(panel.ShowDialog(new EditorOwner(editor))!=Forms.DialogResult.OK) { Emit("exportCancel"); return; }
                            options=panel.Result;
                        }
                        var ext=options.jpeg?"jpg":"png";
                        using var save=new Forms.SaveFileDialog {
                            Title=T("Export image","匯出圖片"), DefaultExt=ext, AddExtension=true, OverwritePrompt=true,
                            InitialDirectory=cmd.directory ?? Environment.GetFolderPath(Environment.SpecialFolder.MyPictures),
                            RestoreDirectory=true,
                            Filter=options.jpeg?"JPEG|*.jpg;*.jpeg":"PNG|*.png",
                            FileName=$"Capto_{DateTime.Now:yyyy_MM_dd_HH_mm_ss}.{ext}"
                        };
                        if(save.ShowDialog(new EditorOwner(editor))!=Forms.DialogResult.OK) { Emit("exportCancel"); return; }
                        var suffix=Path.GetExtension(save.FileName).ToLowerInvariant();
                        if(!(options.jpeg ? suffix is ".jpg" or ".jpeg" : suffix==".png")) throw new IOException("請使用選定格式的副檔名");
                        Emit("exportReady",JsonSerializer.Serialize(options with {path=save.FileName}));
                    } catch(Exception e) { Emit("exportFailed"); MessageBox.Show(e.Message,Name); }
                    return;
                case "language":
                    chinese=cmd.chinese;
                    WindowsCaptureService.Chinese=chinese;
                    Menu(movie!=null);
                    return;
                case "show": visibility.Reopen(); return;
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
                case "stop": StopRecording(); return;
                case "record": case "region": case "display": case "window": break;
                default: throw new InvalidOperationException("不支援的操作");
            }
            if (busy || movie != null) throw new InvalidOperationException("已有擷取進行中");
            busy = ownsCapture = true;
            selection = visibility.Begin(IsWindowVisible(editor), cmd.action == "record");
            await Task.Delay(200, selection);
            if (IsWindowVisible(editor)) throw new InvalidOperationException("無法隱藏編輯器，未開始擷取");
            if (cmd.action=="record") {
                var selected = await WindowsCaptureService.SelectRecordingRegion(selection);
                if (selected is not { } region) { Emit("cancel"); return; }
                await Task.Delay(180, selection);
                if (closing) return;
                controls = new RecordingControls(chinese,StopRecording);
                if (!controls.Prepare(region.Device,region.Area,letters[1])) { Emit("cancel");return; }
                await Task.Delay(160,selection);
                if (closing) return;
                visibility.BeforeEncoderStart();
                Emit("starting");
                var recording = new Movie(region.Device,region.Area,cmd.directory,cmd.audio);
                movie=recording;
                Menu(true);
                try {
                    recording.Start((kind,data)=>app.Dispatcher.BeginInvoke(() => {
                        if (movie != recording) return;
                        if (kind=="started") { controls?.Started(); Emit(kind); return; }
                        movie=null;
                        controls?.Dispose();controls=null;
                        visibility.Finish();
                        Menu(false);
                        try { recording.Dispose(); }
                        finally { Emit(kind,data); }
                        if(closing) app.Shutdown();
                    }));
                } catch { movie=null;recording.Dispose();Menu(false);throw; }
            } else {
                var mode=cmd.action switch { "window"=>CaptureMode.Window,"display"=>CaptureMode.FullScreen,_=>CaptureMode.Crosshair };
                var bytes=await capture.CaptureAsync(mode,owner);
                if (bytes==null) Emit("cancel"); else Packet("png",bytes);
            }
        } catch (OperationCanceledException) when (selection.IsCancellationRequested) {
            Emit("cancel");
        } catch (Exception ex) { Emit(cmd.action=="keys"?"conflict":"error",ex.Message); }
        finally {
            if (ownsCapture) {
                busy=false;
                if (movie==null) { controls?.Dispose(); controls=null; visibility.Finish(); }
            }
        }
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
    public JpegOptions(ExportOptions options,bool chinese) {
        color.Text=chinese?"透明區底色":"Background"; Text=chinese?"JPEG 匯出設定":"JPEG export"; AutoScaleMode=Forms.AutoScaleMode.Dpi;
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
        var next=new Forms.Button{Text=chinese?"繼續":"Continue",DialogResult=Forms.DialogResult.OK};
        var cancel=new Forms.Button{Text=chinese?"取消":"Cancel",DialogResult=Forms.DialogResult.Cancel};
        row.Controls.AddRange([new Forms.Label{Text=chinese?"品質 (%)":"Quality (%)",AutoSize=true,Padding=new Forms.Padding(0,5,0,0)},quality,color,next,cancel]);
        Controls.Add(row); AcceptButton=next; CancelButton=cancel;
    }
}
