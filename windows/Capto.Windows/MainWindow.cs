using System.IO;
using System.Diagnostics;
using System.Text.Json;
using System.Security.Cryptography;
using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Interop;
using Microsoft.Win32;
using Capto.Core;
using Capto.Windows.Services;
using CaptureMode = Capto.Windows.Services.CaptureMode;
using Capto.Update;
using Forms = System.Windows.Forms;

namespace Capto.Windows;

public sealed class MainWindow : Window
{
    private readonly AppPaths paths;
    private readonly StartupDiagnostics? diagnostics;
    private readonly ProjectStore store=new();
    private readonly RecoveryStore recovery;
    private readonly ICaptureService capture=new WindowsCaptureService();
    private readonly UpdateCoordinator updater;
    private readonly Preferences preferences;
    private readonly ScaleTransform chromeScale=new();
    private ColumnDefinition? sidebarColumn;
    private readonly string? startupWarning;
    private bool closing;
    private readonly Queue<string[]> pendingOpens = new();
    private readonly bool updateSmoke;
    private readonly bool startBackground;
    private Forms.NotifyIcon? tray;
    private bool explicitExit;
    private bool suppressTextFocusCommit;
    private bool pendingRecoveryNotice;
    private readonly AnnotationPasteSequence annotationPastes=new();
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    private static extern uint GetClipboardSequenceNumber();
    private bool initialized;
    private bool smokeRunActive;
    private readonly bool smokeAllowed;
    private readonly string? manualDownloadUrl;
    private GlobalHotkeys? globalHotkeys;
    private Button? captureButton;
    private MenuItem? undoMenu;
    private MenuItem? redoMenu;
    private bool restarting;
    private bool restoreFailed;
    private DocumentHistory? history;
    private byte[]? source;
    private string? projectPath;
    private bool dirty;
    private bool busy;
    private ToolKind previousTool=ToolKind.Arrow;
    private CaptureMode captureMode=CaptureMode.Crosshair;
    private readonly EditorCanvas canvas=new();
    private readonly ScrollViewer scroll=new();
    private readonly Canvas layer=new();
    private TextBox? textEditor;
    private double textEditorWidth;
    private double compositionCaretX;
    private bool textCompositionActive;
    private Annotation? editingObject;
    private readonly TextBlock status=new(){Text="準備就緒",Foreground=Brushes.LightGray};
    private readonly TextBlock dimensions=new(){Foreground=Brushes.LightGray};
    private readonly TextBlock updateStatus=new(){Foreground=Brushes.LightGray};
    private readonly ComboBox zoom=new(){Width=96};
    private readonly ComboBox format=new(){Width=70};
    private Button? undoButton;
    private Button? redoButton;
    private Button? copyButton;
    private Button? exportButton;
    private Button? dragButton;
    private readonly StackPanel sidebar=new(){Orientation=Orientation.Vertical};
    private readonly StackPanel cropBar=new(){Orientation=Orientation.Horizontal,VerticalAlignment=VerticalAlignment.Center};
    private readonly TextBox cropWidth=new(){Width=70};
    private readonly TextBox cropHeight=new(){Width=70};
    private readonly Dictionary<ToolKind,Button> tiles=[];
    private readonly TextBlock styleName=new(){FontSize=14,FontWeight=FontWeights.SemiBold,Foreground=Brushes.White};
    private readonly Slider size=new(){Minimum=1,Maximum=64,Value=6};
    private readonly TextBlock sizeValue=new(){Foreground=Brushes.LightGray};
    private readonly CheckBox fill=new(){Content="填色",Foreground=Brushes.White};
    private readonly Button colorButton=new(){Width=30,Height=30,ToolTip="套用顏色",Margin=new Thickness(0,0,8,0)};
    private readonly TextBox colorHex=new(){Text="#FF296E",Width=90};
    private readonly System.Windows.Threading.DispatcherTimer recoveryTimer=new(){Interval=TimeSpan.FromMilliseconds(800)};
    private readonly string[] imageExtensions=[".png",".jpg",".jpeg",".bmp",".tif",".tiff",".gif",".webp"];
    private readonly string[] toolNames=["選取","箭頭","文字","矩形","圓角矩形","橢圓形","直線","標記","反白工具","圖章","像素化","裁剪"];
    public MainWindow(AppPaths appPaths,bool updateSmoke=false,bool startBackground=false,StartupDiagnostics? diagnostics=null)
    {
        this.diagnostics=diagnostics;
        this.updateSmoke=updateSmoke;this.startBackground=startBackground;paths=appPaths;recovery=new RecoveryStore(paths.Recovery);
        try{preferences=Preferences.Load(paths.SettingsFile);}catch(Exception ex){preferences=new Preferences();startupWarning="偏好設定未載入："+ex.Message;}
        canvas.CurrentStyle=preferences.Style;
        try{var configuration=LoadUpdateSettings(paths);var settings=configuration.Settings;updater=new UpdateCoordinator(settings,paths.Data);smokeAllowed=settings.LocalUnsignedTest&&Uri.TryCreate(settings.SourceUrl,UriKind.Absolute,out var testUri)&&testUri.IsLoopback;manualDownloadUrl=configuration.ManualDownloadUrl;}
        catch(Exception ex){updater=new UpdateCoordinator(new UpdateSettings(""),paths.Data);startupWarning="更新設定無效，已停用更新："+ex.Message;}
        updater.StatusChanged+=s=>Dispatcher.BeginInvoke(()=>updateStatus.Text=s.Error??(s.Phase switch
        {
            UpdatePhase.Checking=>"正在檢查更新…",UpdatePhase.Available=>$"新版本 {s.Version} 可下載",
            UpdatePhase.Downloading=>$"下載更新 {s.Percent}%",UpdatePhase.Ready=>$"{s.Version} 已下載，可套用更新",
            UpdatePhase.Applying=>"正在套用更新…",UpdatePhase.Disabled=>"更新已停用",_=>""
        }));
        Title="Capto";Width=1200;Height=800;MinWidth=900;MinHeight=620;
        Background=Brush("#1D2228");Foreground=Brush("#EDF2F7");FontFamily=new FontFamily("Segoe UI, Microsoft JhengHei UI");FontSize=12;
        UseLayoutRounding=true;SnapsToDevicePixels=true;
        Resources.MergedDictionaries.Add(new ResourceDictionary{Source=new Uri("/Capto;component/Themes/EditorTheme.xaml",UriKind.Relative)});
        SourceInitialized+=(_,_)=>WindowAppearance.UseDarkTitleBar(this);
        Build();ApplyUiScale(preferences.UiScale);Bind();SetupTray();
        recoveryTimer.Tick+=(_,_)=>{recoveryTimer.Stop();TryCheckpoint(true);};
        Closing+=(_,e)=>{
            if(!explicitExit&&!restarting&&!smokeRunActive){e.Cancel=true;if(busy)return;if(!SaveAllAndCheckpoint())return;Hide();return;}
            if(restarting){closing=true;return;} // A durable snapshot was required before requesting shutdown.
            if(busy){e.Cancel=true;status.Text="請先完成目前速拍或更新操作。";return;}
            if(!FinishText(true)||!TryCheckpoint(false)){e.Cancel=true;return;}
            closing=true;
            if((!restoreFailed||Document!=null)&&File.Exists(RestartMarker)){
                try{File.Delete(RestartMarker);}catch(Exception ex){closing=false;e.Cancel=true;Error(ex);}
            }
        };
        Loaded+=(_,_)=>InitializeOnce();
        Closed+=(_,_)=>{tray?.Dispose();globalHotkeys?.Dispose();updater.Dispose();if(smokeRunActive)Application.Current.Shutdown();};
        Application.Current.SessionEnding+=(_,e)=>{if(!SaveAllAndCheckpoint()){e.Cancel=true;return;}explicitExit=true;};
    }
    public void InitializeBackground(){new WindowInteropHelper(this).EnsureHandle();Dispatcher.BeginInvoke(InitializeOnce);}
    private void InitializeOnce()
    {
        if(initialized)return;initialized=true;
        diagnostics?.Write("initialize-start");
        Fit();try{globalHotkeys=new GlobalHotkeys(this,id=>{_ = Capture(CaptureMode.Crosshair);});ConfigureGlobalHotkey();}catch(Exception ex){status.Text="全域快捷鍵未啟用："+ex.Message;}
        smokeRunActive=updateSmoke||(smokeAllowed&&File.Exists(SmokeMarker));
        if(!smokeRunActive){try{var warning=LaunchAtLogin.Reconcile(paths,preferences);preferences.Save(paths.SettingsFile);if(warning!=null)status.Text=warning;}catch(Exception ex){status.Text="登入啟動設定未套用："+ex.Message;}}
        diagnostics?.Write("hotkeys-and-login-ready");
        var resumed=ResumeAfterRestart();LoadPendingOpens();if(smokeRunActive){_ = RunUpdateSmoke(resumed);return;}
        pendingRecoveryNotice=!resumed&&pendingOpens.Count==0&&startBackground;
        if(!resumed&&pendingOpens.Count==0&&!startBackground)CheckRecoveryOnStartup();
        DrainPendingOpens();if(startupWarning!=null)status.Text=startupWarning;_ = AutoUpdate();
        diagnostics?.Write("initialize-complete");
    }
    private void SetupTray()
    {
        tray=new Forms.NotifyIcon{Icon=System.Drawing.Icon.ExtractAssociatedIcon(Environment.ProcessPath!)!,Text="Capto",Visible=true};
        var menu=new Forms.ContextMenuStrip();
        menu.Items.Add("顯示編輯器",null,(_,_)=>ShowEditor());
        menu.Items.Add("十字框選",null,(_,_)=>{_ = Capture(CaptureMode.Crosshair);});
        menu.Items.Add("設定",null,(_,_)=>ShowSettings());
        menu.Items.Add("結束",null,(_,_)=>Quit());
        tray.ContextMenuStrip=menu;tray.DoubleClick+=(_,_)=>ShowEditor();
    }
    private void ShowEditor(){Show();if(WindowState==WindowState.Minimized)WindowState=WindowState.Normal;Activate();if(pendingRecoveryNotice){pendingRecoveryNotice=false;CheckRecoveryOnStartup();}}
    private void ShowSettings()
    {
        if(busy)return;ShowEditor();var dialog=SettingsDialog("設定",460);Action? next=null;
        var body=new StackPanel{Margin=new Thickness(22)};body.Children.Add(SettingsHeading("Capto 設定"));
        body.Children.Add(SettingsNote("調整介面、快捷鍵與登入啟動。"));
        foreach(var (icon,title,action) in new (string,string,Action)[]{(EditorIcons.Settings,"介面尺寸",SetUiScale),(EditorIcons.Keyboard,"全域速拍快捷鍵",SetGlobalHotkey),(EditorIcons.ForTool(ToolKind.Select),"工具快捷鍵",SetToolKeys),(EditorIcons.Refresh,"登入啟動",SetLaunchAtLogin)})
        {
            var button=IconButton(icon,title,title,()=>{next=action;dialog.DialogResult=true;});
            button.HorizontalContentAlignment=HorizontalAlignment.Left;button.Padding=new Thickness(14,12,14,12);button.Margin=new Thickness(0,5,0,5);body.Children.Add(button);
        }
        dialog.Content=body;dialog.ShowDialog();next?.Invoke();
    }
    private Window SettingsDialog(string title,double width,double? height=null)
    {
        var dialog=new Window{Owner=this,Title=title,Width=width,WindowStartupLocation=WindowStartupLocation.CenterOwner,
            ResizeMode=ResizeMode.NoResize,Background=Brush("#1D2228"),Foreground=Brush("#EDF2F7"),FontFamily=FontFamily,FontSize=12,
            UseLayoutRounding=true,SnapsToDevicePixels=true,MaxHeight=Math.Max(400,SystemParameters.WorkArea.Height-48)};
        if(height is { } h)dialog.Height=h;else dialog.SizeToContent=SizeToContent.Height;
        dialog.Resources.MergedDictionaries.Add(new ResourceDictionary{Source=new Uri("/Capto;component/Themes/EditorTheme.xaml",UriKind.Relative)});
        dialog.SourceInitialized+=(_,_)=>WindowAppearance.UseDarkTitleBar(dialog);return dialog;
    }
    private static TextBlock SettingsHeading(string title)=>new(){Text=title,FontSize=20,FontWeight=FontWeights.SemiBold,Margin=new Thickness(0,0,0,8)};
    private static TextBlock SettingsNote(string text)=>new(){Text=text,Foreground=Brush("#AAB6C5"),FontSize=12,TextWrapping=TextWrapping.Wrap,Margin=new Thickness(0,0,0,16)};
    private void ApplyUiScale(double scale)
    {
        chromeScale.ScaleX=scale;chromeScale.ScaleY=scale;
        if(sidebarColumn!=null)sidebarColumn.Width=new GridLength(206*scale);
        MinWidth=Math.Max(640,900*scale);MinHeight=Math.Max(440,620*scale);
    }
    private void SetUiScale()
    {
        if(busy)return;
        var original=preferences.UiScale;
        var dialog=SettingsDialog("介面尺寸",460);
        var value=new TextBlock{Margin=new Thickness(3,12,3,12),FontSize=28,FontWeight=FontWeights.SemiBold,Foreground=Brush("#73B3FF")};
        var slider=new Slider{Minimum=60,Maximum=125,Value=Math.Round(original*100),TickFrequency=5,IsSnapToTickEnabled=true,Margin=new Thickness(3,8,3,8)};
        void Preview(){value.Text=$"介面尺寸：{Math.Round(slider.Value)}%";ApplyUiScale(slider.Value/100);}
        slider.ValueChanged+=(_,_)=>Preview();
        var panel=new StackPanel{Margin=new Thickness(22)};
        panel.Children.Add(SettingsHeading("介面尺寸"));panel.Children.Add(SettingsNote("調整工具列、側欄及按鈕大小。圖片尺寸與畫布倍率保持原樣。"));
        panel.Children.Add(value);panel.Children.Add(slider);
        var buttons=Row(Btn("預設 85%",()=>slider.Value=85),Btn("套用",()=>dialog.DialogResult=true),Btn("取消",()=>dialog.DialogResult=false));
        ((Button)buttons.Children[1]).IsDefault=true;((Button)buttons.Children[2]).IsCancel=true;
        panel.Children.Add(buttons);dialog.Content=panel;Preview();
        try
        {
            if(dialog.ShowDialog()!=true){ApplyUiScale(original);return;}
            preferences.UiScale=slider.Value/100;preferences.Save(paths.SettingsFile);
        }
        catch(Exception ex){preferences.UiScale=original;ApplyUiScale(original);Error(ex);}
    }
    private void Quit(){if(!CanRestartOrUpdate()||!SaveAllAndCheckpoint())return;explicitExit=true;Application.Current.Shutdown();}
    private static ReleaseUpdateConfiguration LoadUpdateSettings(AppPaths paths)
    {
        var assembly=typeof(MainWindow).Assembly;
        using var settings=assembly.GetManifestResourceStream("Capto.ReleaseUpdateSettings.json")
            ?? throw new InvalidDataException("找不到內建更新設定。");
        using var publicKey=assembly.GetManifestResourceStream("Capto.ReleasePublicKey.pem")
            ?? throw new InvalidDataException("找不到內建更新公鑰。");
        return ReleaseUpdateSettingsLoader.Load(paths.Data,settings,publicKey);
    }
    private static Brush Brush(string hex)=>new SolidColorBrush((Color)ColorConverter.ConvertFromString(hex));
    private static Button Btn(string title,Action action){var b=new Button{Content=title,Margin=new Thickness(3),Padding=new Thickness(12,7,12,7),MinHeight=34};b.Click+=(_,_)=>action();return b;}
    private static Button IconButton(string icon,string title,string hint,Action action)
    {
        var button=Btn(title,action);button.Content=EditorIcons.Content(icon,title);button.ToolTip=hint;
        System.Windows.Automation.AutomationProperties.SetName(button,hint);
        return button;
    }
    private static Border PanelBorder(UIElement content)=>new(){Child=content,Background=Brush("#252A30"),BorderBrush=Brush("#3A424C"),BorderThickness=new Thickness(0,0,0,1)};
    private static string CommandIcon(string title)=>title switch
    {
        "檔案" or "開啟圖片" or "開啟專案"=>EditorIcons.Open,
        "編輯"=>EditorIcons.ForTool(ToolKind.Select),
        "圖片" or "實際尺寸" or "調整圖片尺寸"=>EditorIcons.Drag,
        "擷取" or "十字框選到編輯器" or "十字框選並複製" or "全螢幕" or "視窗"=>EditorIcons.Capture,
        "儲存專案" or "另存專案"=>EditorIcons.Save,
        "複製成品圖片" or "複製標註"=>EditorIcons.Copy,
        "貼上圖片" or "貼上內容"=>EditorIcons.Paste,
        "匯出圖片" or "移到最前" or "移到最後"=>EditorIcons.Export,
        "復原" or "向左旋轉"=>EditorIcons.Undo,
        "重做" or "向右旋轉"=>EditorIcons.Redo,
        "裁剪"=>EditorIcons.ForTool(ToolKind.Crop),
        "刪除標註" or "清除畫布" or "結束 Capto"=>EditorIcons.Close,
        "全域速拍快捷鍵" or "工具快捷鍵"=>EditorIcons.Keyboard,
        "設定" or "介面尺寸" or "登入啟動" or "Windows 登入應用程式設定"=>EditorIcons.Settings,
        _=>EditorIcons.Refresh
    };
    private string CaptureTitle=>captureMode switch {CaptureMode.FullScreen=>"全螢幕",CaptureMode.Window=>"視窗",_=>"十字框選"};
    private void UpdateCaptureButton(){if(captureButton!=null)captureButton.Content=EditorIcons.Content(EditorIcons.Capture,CaptureTitle);}
    private void ShowCaptureChoices(Button anchor)
    {
        var menu=new ContextMenu{PlacementTarget=anchor,Placement=System.Windows.Controls.Primitives.PlacementMode.Bottom};
        foreach(var (title,mode) in new[]{("十字框選",CaptureMode.Crosshair),("全螢幕",CaptureMode.FullScreen),("視窗",CaptureMode.Window)})
        {
            var item=new MenuItem{Header=(captureMode==mode?"✓  ":"    ")+title};
            item.Click+=(_,_)=>{captureMode=mode;UpdateCaptureButton();};menu.Items.Add(item);
        }
        menu.Items.Add(new Separator());var copy=new MenuItem{Header=EditorIcons.Content(EditorIcons.Copy,"十字框選並複製")};
        copy.Click+=(_,_)=>_ = Capture(CaptureMode.Crosshair);menu.Items.Add(copy);
        anchor.ContextMenu=menu;menu.IsOpen=true;
    }
    private static TextBlock Label(string text)=>new(){Text=text,Foreground=Brush("#AAB6C5"),FontSize=11,Margin=new Thickness(3,11,3,7)};
    private static StackPanel Row(params UIElement[] children){var p=new StackPanel{Orientation=Orientation.Horizontal,VerticalAlignment=VerticalAlignment.Center};foreach(var c in children)p.Children.Add(c);return p;}
    private void Build()
    {
        cropBar.LayoutTransform=chromeScale;
        var root=new DockPanel();Content=root;
        var menu=new ContextMenu();menu.Resources.MergedDictionaries.Add(new ResourceDictionary{Source=new Uri("/Capto;component/Themes/EditorTheme.xaml",UriKind.Relative)});
        MenuItem AddMenu(string name,params (string,Action)[] items){var m=new MenuItem{Header=EditorIcons.Content(CommandIcon(name),name)};foreach(var (n,a) in items){var x=new MenuItem{Header=EditorIcons.Content(CommandIcon(n),n)};x.Click+=(_,_)=>a();m.Items.Add(x);}menu.Items.Add(m);return m;}
        AddMenu("檔案",("開啟圖片",OpenDialog),("開啟專案",OpenProjectFolder),("儲存專案",()=>Save(false)),("另存專案",()=>Save(true)),("匯出圖片",Export),("複製成品圖片",CopyImage),("貼上內容",PasteContent),("貼上圖片",PasteImage),("恢復工作",RestoreDialog),("清除畫布",ClearDocument),("重新啟動",Restart),("結束 Capto",Quit));
        var editMenu=AddMenu("編輯",("復原",Undo),("重做",Redo),("刪除標註",DeleteSelected),("複製標註",DuplicateSelected),("移到最前",()=>Reorder(true)),("移到最後",()=>Reorder(false)));
        undoMenu=(MenuItem)editMenu.Items[0];redoMenu=(MenuItem)editMenu.Items[1];editMenu.SubmenuOpened+=(_,_)=>UpdateHistoryMenu();
        AddMenu("圖片",("向右旋轉",()=>Rotate(1)),("向左旋轉",()=>Rotate(-1)),("旋轉 180°",()=>Rotate(2)),("實際尺寸",()=>SetZoom(1)),("調整圖片尺寸",ResizeImage),("裁剪",()=>ChooseTool(ToolKind.Crop)));
        AddMenu("擷取",("十字框選到編輯器",()=>_ = Capture(CaptureMode.Crosshair,true)),("十字框選並複製",()=>_ = Capture(CaptureMode.Crosshair)),("全螢幕",()=>_ = Capture(CaptureMode.FullScreen,true)),("視窗",()=>_ = Capture(CaptureMode.Window,true)));
        AddMenu("更新",("檢查更新",()=>_ = CheckUpdate()),("下載更新",()=>_ = DownloadUpdate()),("套用更新",()=>_ = ApplyUpdate()),("手動下載",ManualDownload));
        AddMenu("設定",("介面尺寸",SetUiScale),("全域速拍快捷鍵",SetGlobalHotkey),("工具快捷鍵",SetToolKeys),("登入啟動",SetLaunchAtLogin),("Windows 登入應用程式設定",OpenStartupSettings));
        var top=new Grid{Height=64,Margin=new Thickness(14,0,14,0)};
        top.ColumnDefinitions.Add(new ColumnDefinition{Width=GridLength.Auto});top.ColumnDefinitions.Add(new ColumnDefinition());top.ColumnDefinitions.Add(new ColumnDefinition{Width=GridLength.Auto});top.ColumnDefinitions.Add(new ColumnDefinition());top.ColumnDefinitions.Add(new ColumnDefinition{Width=GridLength.Auto});
        var header=PanelBorder(top);header.LayoutTransform=chromeScale;DockPanel.SetDock(header,Dock.Top);root.Children.Add(header);
        var more=IconButton(EditorIcons.More,"","功能選單",()=>{});more.ContextMenu=menu;
        more.Click+=(_,_)=>{UpdateHistoryMenu();menu.PlacementTarget=more;menu.Placement=System.Windows.Controls.Primitives.PlacementMode.Bottom;menu.IsOpen=true;};
        var left=Row(more,IconButton(EditorIcons.Open,"開啟","開啟圖片 · Ctrl+O",OpenDialog),IconButton(EditorIcons.Paste,"貼上","貼上內容 · Ctrl+V",PasteContent));left.HorizontalAlignment=HorizontalAlignment.Left;top.Children.Add(left);
        undoButton=IconButton(EditorIcons.Undo,"","復原 · Ctrl+Z",Undo);redoButton=IconButton(EditorIcons.Redo,"","重做 · Ctrl+Y",Redo);
        copyButton=IconButton(EditorIcons.Copy,"複製成品","複製成品圖片 · Ctrl+Shift+C",CopyImage);copyButton.Background=Brush("#73B3FF");copyButton.Foreground=Brush("#111B27");copyButton.BorderBrush=Brush("#A5D0FF");copyButton.FontWeight=FontWeights.SemiBold;
        exportButton=IconButton(EditorIcons.Export,"匯出","匯出圖片",Export);
        var right=Row(undoButton,redoButton,new Border{Width=1,Height=22,Background=Brush("#444A54"),Margin=new Thickness(8,0,8,0)},copyButton,exportButton,IconButton(EditorIcons.Settings,"","設定",ShowSettings));right.HorizontalAlignment=HorizontalAlignment.Right;Grid.SetColumn(right,4);top.Children.Add(right);
        captureButton=IconButton(EditorIcons.Capture,CaptureTitle,"速拍後載入編輯器",()=>_ = Capture(captureMode,true));captureButton.MinWidth=122;
        var captureArrow=IconButton(EditorIcons.Chevron,"","選擇速拍模式",()=>{});captureArrow.Width=30;captureArrow.Padding=new Thickness(4);captureArrow.Click+=(_,_)=>ShowCaptureChoices(captureArrow);
        var center=new Border{Child=Row(captureButton,captureArrow),Background=Brush("#252A30"),CornerRadius=new CornerRadius(9),VerticalAlignment=VerticalAlignment.Center};Grid.SetColumn(center,2);top.Children.Add(center);
        var bottom=new DockPanel{Background=Brush("#23272D"),LayoutTransform=chromeScale};DockPanel.SetDock(bottom,Dock.Bottom);root.Children.Add(bottom);
        var statusRow=new Grid{Height=27,Margin=new Thickness(13,0,13,0)};statusRow.ColumnDefinitions.Add(new ColumnDefinition());statusRow.ColumnDefinitions.Add(new ColumnDefinition{Width=GridLength.Auto});
        status.FontSize=11;status.Foreground=Brush("#AAB6C5");status.VerticalAlignment=VerticalAlignment.Center;status.TextTrimming=TextTrimming.CharacterEllipsis;statusRow.Children.Add(status);
        updateStatus.FontSize=11;updateStatus.Foreground=Brush("#AAB6C5");updateStatus.VerticalAlignment=VerticalAlignment.Center;updateStatus.Margin=new Thickness(12,0,0,0);Grid.SetColumn(updateStatus,1);statusRow.Children.Add(updateStatus);DockPanel.SetDock(statusRow,Dock.Bottom);bottom.Children.Add(statusRow);
        var footer=new Grid{Height=54,Margin=new Thickness(14,0,14,0)};footer.ColumnDefinitions.Add(new ColumnDefinition());footer.ColumnDefinitions.Add(new ColumnDefinition{Width=GridLength.Auto});footer.ColumnDefinitions.Add(new ColumnDefinition());bottom.Children.Add(PanelBorder(footer));
        var viewing=Row(zoom,new TextBlock{Text="  ·  ",Foreground=Brush("#737785")},format);viewing.HorizontalAlignment=HorizontalAlignment.Left;footer.Children.Add(viewing);
        dragButton=IconButton(EditorIcons.Drag,"拖出圖片","拖曳成品圖片到其他 App",DragOutput);dragButton.Padding=new Thickness(16,7,16,7);dragButton.PreviewMouseMove+=(_,e)=>{if(e.LeftButton==MouseButtonState.Pressed)DragOutput();};Grid.SetColumn(dragButton,1);dragButton.VerticalAlignment=VerticalAlignment.Center;footer.Children.Add(dragButton);
        dimensions.FontSize=11;dimensions.Foreground=Brush("#AAB6C5");dimensions.VerticalAlignment=VerticalAlignment.Center;dimensions.HorizontalAlignment=HorizontalAlignment.Right;Grid.SetColumn(dimensions,2);footer.Children.Add(dimensions);
        zoom.ToolTip="畫布觀看倍率";format.ToolTip="匯出格式";
        var main=new Grid();sidebarColumn=new ColumnDefinition{Width=new GridLength(206)};main.ColumnDefinitions.Add(sidebarColumn);main.ColumnDefinitions.Add(new ColumnDefinition());root.Children.Add(main);
        var sideScroll=new ScrollViewer{LayoutTransform=chromeScale,VerticalScrollBarVisibility=ScrollBarVisibility.Auto,HorizontalScrollBarVisibility=ScrollBarVisibility.Disabled,Content=sidebar};
        var sideBorder=new Border{Child=sideScroll,Background=Brush("#252A30"),BorderBrush=Brush("#3A424C"),BorderThickness=new Thickness(0,0,1,0)};Grid.SetColumn(sideBorder,0);main.Children.Add(sideBorder);BuildSidebar();
        var work=new DockPanel();Grid.SetColumn(work,1);main.Children.Add(work);
        cropBar.Background=Brush("#28313B");cropBar.Height=48;cropBar.Visibility=Visibility.Collapsed;DockPanel.SetDock(cropBar,Dock.Top);work.Children.Add(cropBar);cropBar.Children.Add(Label("裁剪"));cropBar.Children.Add(Label("寬"));cropBar.Children.Add(cropWidth);cropBar.Children.Add(Label("高"));cropBar.Children.Add(cropHeight);cropBar.Children.Add(Label("px"));cropBar.Children.Add(Btn("取消",()=>canvas.CancelCrop()));cropBar.Children.Add(Btn("套用",ApplyCrop));
        foreach(var field in new[]{cropWidth,cropHeight})field.KeyDown+=(_,e)=>{if(e.Key==Key.Enter){SetCropInputs();Keyboard.Focus(canvas);e.Handled=true;}else if(e.Key==Key.Escape){canvas.CancelCrop();e.Handled=true;}};
        scroll.HorizontalScrollBarVisibility=ScrollBarVisibility.Auto;scroll.VerticalScrollBarVisibility=ScrollBarVisibility.Auto;scroll.Background=new SolidColorBrush(Color.FromRgb(27,28,32));scroll.Content=layer;work.Children.Add(scroll);layer.Children.Add(canvas);
        layer.SizeChanged+=(_,_)=>{canvas.Width=Math.Max(scroll.ViewportWidth,Document?.OutputWidth*canvas.Zoom+40??800);canvas.Height=Math.Max(scroll.ViewportHeight,Document?.OutputHeight*canvas.Zoom+40??600);};
        scroll.SizeChanged+=(_,_)=>ResizeCanvas();
        zoom.ItemsSource=new[]{"符合視窗","25%","50%","100%","150%","200%","400%"};zoom.SelectedIndex=0;zoom.SelectionChanged+=(_,_)=>{if(zoom.SelectedIndex==0)Fit();else SetZoom(new[]{.25,.5,1,1.5,2,4}[zoom.SelectedIndex-1]);};format.ItemsSource=new[]{"PNG","JPEG"};format.SelectedIndex=0;UpdateHistoryMenu();
    }
    private void BuildSidebar()
    {
        sidebar.Margin=new Thickness(12,10,12,14);sidebar.Children.Add(Label("標註工具"));
        var tools=new[]{ToolKind.Select,ToolKind.Arrow,ToolKind.Text,ToolKind.Line,ToolKind.Rectangle,ToolKind.RoundedRectangle,ToolKind.Ellipse,ToolKind.Pen,ToolKind.Highlight,ToolKind.Pixelate,ToolKind.Crop};
        for(var i=0;i<tools.Length;i+=2)
        {
            var row=new Grid();row.ColumnDefinitions.Add(new ColumnDefinition());row.ColumnDefinitions.Add(new ColumnDefinition());
            for(var j=0;j<2&&i+j<tools.Length;j++)
            {
                var tool=tools[i+j];var title=tool switch{ToolKind.RoundedRectangle=>"圓角",ToolKind.Highlight=>"反白",ToolKind.Ellipse=>"橢圓",_=>toolNames[(int)tool]};
                var b=IconButton(EditorIcons.ForTool(tool),title,toolNames[(int)tool],()=>ChooseTool(tool));
                b.Padding=new Thickness(7,8,7,8);b.MinHeight=44;b.Tag=tool;b.FontSize=11;
                if(preferences.ToolKeys.TryGetValue(tool,out var key))b.ToolTip=$"{toolNames[(int)tool]} · Ctrl+Alt+{key}";
                Grid.SetColumn(b,j);row.Children.Add(b);tiles[tool]=b;
            }
            sidebar.Children.Add(row);
        }
        sidebar.Children.Add(new Separator{Margin=new Thickness(3,14,3,12)});sidebar.Children.Add(styleName);
        sidebar.Children.Add(Label("顏色"));sidebar.Children.Add(Row(colorButton,colorHex));colorButton.Click+=(_,_)=>ApplyColor();colorHex.KeyDown+=(_,e)=>{if(e.Key==Key.Enter)ApplyColor();};
        var swatches=new StackPanel{Orientation=Orientation.Horizontal,Margin=new Thickness(0,8,0,1)};
        foreach(var hex in new[]{"#FF296E","#FFB938","#52CF96","#5EA7FF","#FFFFFF","#24252B"})
        {
            var swatch=Btn("",()=>{colorHex.Text=hex;ApplyColor();});swatch.Width=22;swatch.Height=22;swatch.MinHeight=22;swatch.Padding=new Thickness(0);swatch.Margin=new Thickness(2);swatch.Background=Brush(hex);swatch.BorderBrush=Brush("#737785");swatch.ToolTip="使用 "+hex;
            System.Windows.Automation.AutomationProperties.SetName(swatch,"使用顏色 "+hex);swatches.Children.Add(swatch);
        }
        sidebar.Children.Add(swatches);
        sidebar.Children.Add(Label("線寬／字級／強度"));sidebar.Children.Add(Row(size,sizeValue));size.Width=110;sizeValue.FontSize=11;sizeValue.Margin=new Thickness(6,0,0,0);sizeValue.VerticalAlignment=VerticalAlignment.Center;size.TickFrequency=1;size.IsSnapToTickEnabled=true;size.ValueChanged+=(_,_)=>{sizeValue.Text=$"{Math.Round(size.Value)} px";};size.PreviewMouseLeftButtonUp+=(_,_)=>ApplyStyle();size.KeyUp+=(_,_)=>ApplyStyle();
        sidebar.Children.Add(fill);fill.Click+=(_,_)=>ApplyStyle();UpdateSidebar();
    }
    private void Bind()
    {
        canvas.Commit+=(name,d)=>Edit(name,d);canvas.SelectionChanged+=_=>UpdateSidebar();canvas.CropChanged+=r=>{cropBar.Visibility=r==null?Visibility.Collapsed:Visibility.Visible;if(r is { } v){cropWidth.Text=((int)v.Width).ToString();cropHeight.Text=((int)v.Height).ToString();}};canvas.CropDone+=()=>{ChooseTool(previousTool);};canvas.Pan+=(x,y)=>{scroll.ScrollToHorizontalOffset(scroll.HorizontalOffset-x);scroll.ScrollToVerticalOffset(scroll.VerticalOffset-y);};canvas.EditText+=(id,p)=>BeginText(id,p);
        canvas.AllowDrop=true;canvas.DragOver+=(s,e)=>{e.Effects=e.Data.GetDataPresent(DataFormats.FileDrop)||e.Data.GetDataPresent(DataFormats.Bitmap)?DragDropEffects.Copy:DragDropEffects.None;e.Handled=true;};canvas.Drop+=(s,e)=>{try{if(e.Data.GetData(DataFormats.FileDrop) is string[] files&&files.Length>0)Open(files[0]);else if(e.Data.GetData(DataFormats.Bitmap) is BitmapSource bitmap)ImportDroppedBitmap(bitmap);}catch(Exception ex){Error(ex);}e.Handled=true;};
        PreviewKeyDown+=(_,e)=>{if(textEditor!=null){if(textCompositionActive)return;if(e.Key==Key.Enter&&Keyboard.Modifiers.HasFlag(ModifierKeys.Control)){FinishText(true);e.Handled=true;}else if(e.Key==Key.Escape){FinishText(false);e.Handled=true;}return;}if(Keyboard.FocusedElement is TextBox)return;
            if(Keyboard.Modifiers== (ModifierKeys.Control|ModifierKeys.Alt)){var key=KeyInterop.VirtualKeyFromKey(e.Key);var letter=key>=65&&key<=90?((char)key).ToString():"";var entry=preferences.ToolKeys.FirstOrDefault(x=>x.Value.Equals(letter,StringComparison.OrdinalIgnoreCase));if(!entry.Equals(default(KeyValuePair<ToolKind,string>))){ChooseTool(entry.Key);e.Handled=true;return;}}
            if(e.Key==Key.O&&Keyboard.Modifiers.HasFlag(ModifierKeys.Control)){OpenDialog();e.Handled=true;}else if(e.Key==Key.Y&&Keyboard.Modifiers.HasFlag(ModifierKeys.Control)){Redo();e.Handled=true;}else if(e.Key==Key.D&&Keyboard.Modifiers.HasFlag(ModifierKeys.Control)){DuplicateSelected();e.Handled=true;}else if(e.Key==Key.Escape&&canvas.CropRect!=null){canvas.CancelCrop();e.Handled=true;}else if(e.Key==Key.Escape){canvas.CancelDraft();e.Handled=true;}else if(e.Key==Key.Enter&&canvas.CropRect!=null){ApplyCrop();e.Handled=true;}else if(e.Key==Key.Delete){DeleteSelected();e.Handled=true;}else if(e.Key==Key.Z&&Keyboard.Modifiers.HasFlag(ModifierKeys.Control)){if(Keyboard.Modifiers.HasFlag(ModifierKeys.Shift))Redo();else Undo();e.Handled=true;}else if(e.Key==Key.V&&Keyboard.Modifiers.HasFlag(ModifierKeys.Control)){if(Keyboard.Modifiers.HasFlag(ModifierKeys.Shift))PasteImage();else PasteContent();e.Handled=true;}else if(e.Key==Key.C&&Keyboard.Modifiers.HasFlag(ModifierKeys.Control)){if(Keyboard.Modifiers.HasFlag(ModifierKeys.Shift))CopyImage();else CopyContent();e.Handled=true;}else if(e.Key==Key.S&&Keyboard.Modifiers.HasFlag(ModifierKeys.Control)){Save(Keyboard.Modifiers.HasFlag(ModifierKeys.Shift));e.Handled=true;}else if(e.Key==Key.Space)canvas.Cursor=Cursors.Hand;};PreviewKeyUp+=(_,e)=>{if(e.Key==Key.Space)canvas.RestoreToolCursor();};
    }
    private CaptoDocument? Document=>history?.Document;
    private void Error(Exception ex){status.Text="操作未完成";MessageBox.Show(this,ex.Message,"Capto",MessageBoxButton.OK,MessageBoxImage.Error);}
    public void ReceiveForwarded(string[] args)
    {
        if(args.Length==1&&args[0]=="--background")return;
        if(busy&&!closing){pendingOpens.Enqueue(args);PersistPendingOpens();status.Text="已收到開啟要求，待目前操作完成後開啟。";return;}
        if(closing&&restarting){pendingOpens.Enqueue(args);PersistPendingOpens();return;}
        if(closing){var exe=Environment.ProcessPath??throw new IOException("找不到程式路徑。");var start=new ProcessStartInfo(exe){UseShellExecute=false};start.ArgumentList.Add("--restart-wait");start.ArgumentList.Add(Environment.ProcessId.ToString());foreach(var arg in args)start.ArgumentList.Add(arg);Process.Start(start);return;}
        ShowEditor();if(args.Length>0)Open(args[0]);
    }
    private void DrainPendingOpens()
    {
        if(busy||closing)return;
        while(pendingOpens.Count>0){var args=pendingOpens.Dequeue();ShowEditor();var okay=args.Length==0||Open(args[0]);PersistPendingOpens();if(!okay)break;}
    }
    private string PendingOpensFile=>Path.Combine(paths.Data,"pending-opens.json");
    private void PersistPendingOpens()
    {
        if(pendingOpens.Count==0){if(File.Exists(PendingOpensFile))File.Delete(PendingOpensFile);return;}
        var temp=PendingOpensFile+".tmp-"+Guid.NewGuid().ToString("N");
        File.WriteAllText(temp,JsonSerializer.Serialize(pendingOpens.ToArray()));File.Move(temp,PendingOpensFile,true);
    }
    private void LoadPendingOpens()
    {
        if(!File.Exists(PendingOpensFile))return;
        try{var values=JsonSerializer.Deserialize<string[][]>(File.ReadAllText(PendingOpensFile))??[];foreach(var value in values)if(value is not null&&value.All(x=>x is not null))pendingOpens.Enqueue(value);}
        catch(Exception ex){Error(new IOException("無法讀取待開啟檔案清單；原檔保留："+ex.Message,ex));}
    }
    private bool TryCheckpoint(bool quiet,bool force=false){if(Document==null||source==null||(!force&&!dirty&&projectPath!=null&&textEditor==null))return true;try{
            var snapshot=Document;
            if(textEditor!=null&&editingObject!=null){snapshot=snapshot.Clone();var item=snapshot.Objects.FirstOrDefault(x=>x.Id==editingObject.Id);if(item==null){item=editingObject;snapshot.Objects.Add(item);}item.Text=textEditor.Text;TextLayout.Fit(item);if(item.Text.Length==0)snapshot.Objects.Remove(item);else WindowsRenderer.ExpandCanvas(snapshot,item);}
            recovery.Checkpoint(new StoredProject(snapshot,source));return true;}catch(Exception ex){recoveryTimer.Stop();if(!quiet)Error(new IOException("無法保存本機恢復資料："+ex.Message,ex));else status.Text="恢復資料保存失敗："+ex.Message;return false;}}
    public bool SaveAllAndCheckpoint(){if(!FinishText(true))return false;return TryCheckpoint(false);}
    private void ScheduleRecovery(){recoveryTimer.Stop();recoveryTimer.Start();}
    private bool Edit(string name,CaptoDocument next){if(history==null)return false;try{history.Commit(name,next);dirty=true;canvas.Refresh(history.Document);ResizeCanvas();ScheduleRecovery();return true;}catch(Exception ex){Error(ex);return false;}}
    private void SetDocument(CaptoDocument document,byte[] png,string? path=null,bool unsaved=true){document.Validate();var decoded=WindowsRenderer.Decode(png);if(decoded.PixelWidth!=document.SourceWidth||decoded.PixelHeight!=document.SourceHeight)throw new InvalidDataException("原圖尺寸與專案不一致。");annotationPastes.Reset();history=new DocumentHistory(document);source=png;projectPath=path;dirty=unsaved;canvas.SetDocument(history.Document,png);Fit();UpdateStatus();if(unsaved)ScheduleRecovery();}
    private void UpdateHistoryMenu(){if(undoButton!=null)undoButton.IsEnabled=history?.UndoName!=null;if(redoButton!=null)redoButton.IsEnabled=history?.RedoName!=null;foreach(var button in new[]{copyButton,exportButton,dragButton})if(button!=null)button.IsEnabled=Document!=null;if(undoMenu!=null){undoMenu.Header=EditorIcons.Content(EditorIcons.Undo,history?.UndoName is { } name?"復原「"+name+"」":"復原");undoMenu.IsEnabled=history?.UndoName!=null;}if(redoMenu!=null){redoMenu.Header=EditorIcons.Content(EditorIcons.Redo,history?.RedoName is { } name?"重做「"+name+"」":"重做");redoMenu.IsEnabled=history?.RedoName!=null;}}
    private void UpdateStatus(){UpdateHistoryMenu();var d=Document;Title="Capto"+(d==null?"":" — "+d.Name+(dirty?" ●":""));dimensions.Text=d==null?"":$"{d.OutputWidth} × {d.OutputHeight} px · {Math.Round(canvas.Zoom*100)}%";UpdateSidebar();}
    private void ResizeCanvas(){var d=Document;canvas.Width=Math.Max(scroll.ViewportWidth,(d?.OutputWidth??0)*canvas.Zoom+40);canvas.Height=Math.Max(scroll.ViewportHeight,(d?.OutputHeight??0)*canvas.Zoom+40);layer.Width=canvas.Width;layer.Height=canvas.Height;canvas.InvalidateVisual();UpdateStatus();}
    private void SetZoom(double value){canvas.Zoom=Math.Clamp(value,.05,8);ResizeCanvas();}
    private void Fit(){var d=Document;if(d==null){ResizeCanvas();return;}var value=Math.Min(1,Math.Max(.05,Math.Min((scroll.ViewportWidth-48)/d.OutputWidth,(scroll.ViewportHeight-48)/d.OutputHeight)));SetZoom(value);}
    private void ChooseTool(ToolKind tool){if(!FinishText(true))return;if(tool==ToolKind.Crop&&canvas.Tool!=ToolKind.Crop)previousTool=canvas.Tool;canvas.SetTool(tool);UpdateSidebar();Keyboard.Focus(canvas);}
    private void UpdateSidebar()
    {
        var selected=Document?.Objects.FirstOrDefault(o=>o.Id==canvas.Selected);var tool=selected?.Tool??canvas.Tool;
        styleName.Text=selected==null?toolNames[(int)tool]:"已選取"+toolNames[(int)tool];
        foreach(var (kind,b) in tiles){var active=kind==canvas.Tool;b.Background=Brush(active?"#294560":"#30363E");b.BorderBrush=Brush(active?"#73B3FF":"#3D4650");b.Foreground=Brush(active?"#D5E9FF":"#DEE4EC");b.FontWeight=active?FontWeights.SemiBold:FontWeights.Normal;b.ToolTip=preferences.ToolKeys.TryGetValue(kind,out var shortcut)?$"{toolNames[(int)kind]} · Ctrl+Alt+{shortcut}":toolNames[(int)kind];}
        var style=selected?.Style??canvas.CurrentStyle;
        size.Minimum=tool==ToolKind.Text?.1:tool==ToolKind.Highlight?4:1;
        size.Maximum=tool==ToolKind.Text?512:tool==ToolKind.Highlight?1024:256;
        size.IsSnapToTickEnabled=tool!=ToolKind.Text;
        size.Value=tool==ToolKind.Text?style.FontSize:tool==ToolKind.Highlight?style.Width*4:style.Width;
        sizeValue.Text=$"{Math.Round(size.Value)} px";
        fill.IsChecked=style.Filled;fill.Visibility=tool is ToolKind.Rectangle or ToolKind.RoundedRectangle or ToolKind.Ellipse?Visibility.Visible:Visibility.Collapsed;
        size.Visibility=sizeValue.Visibility=tool is ToolKind.Select or ToolKind.Crop?Visibility.Collapsed:Visibility.Visible;
        colorHex.Text=$"#{(int)Math.Round(style.Color.R*255):X2}{(int)Math.Round(style.Color.G*255):X2}{(int)Math.Round(style.Color.B*255):X2}";
        colorButton.Background=new SolidColorBrush(WindowsRenderer.ColorOf(style.Color));
    }
    private void ApplyStyle()
    {
        var document=Document;var selected=document?.Objects.FirstOrDefault(o=>o.Id==canvas.Selected);var tool=selected?.Tool??canvas.Tool;
        var old=selected?.Style??canvas.CurrentStyle;
        var style=new AnnotationStyle{Color=old.Color,Width=old.Width,FontSize=old.FontSize,Filled=fill.IsChecked==true};
        if(tool==ToolKind.Text)style.FontSize=Math.Clamp(size.Value,.1,512);
        else if(tool==ToolKind.Highlight)style.Width=Math.Clamp(Math.Round(size.Value/4),1,256);
        else if(tool!=ToolKind.Select&&tool!=ToolKind.Crop)style.Width=Math.Clamp(Math.Round(size.Value),1,256);
        if(selected!=null&&document!=null)
        {
            var next=document.Clone();var annotation=next.Objects.First(x=>x.Id==selected.Id);
            if(annotation.TextBox is { } box&&annotation.Style.FontSize>0&&style.FontSize!=annotation.Style.FontSize)
            {
                var factor=style.FontSize/annotation.Style.FontSize;
                var width=Math.Clamp(box.Width*factor,8,16000);var height=Math.Clamp(box.Height*factor,8,16000);
                annotation.Points=[new(box.X,box.Y),new(box.X+width,box.Y+height)];
            }
            annotation.Style=style;if(annotation.TextBox!=null)TextLayout.Fit(annotation);WindowsRenderer.ExpandCanvas(next,annotation);
            Edit("調整樣式",next);
        }
        else canvas.CurrentStyle=style;
        SavePreferences();
    }
    private void ApplyColor()
    {
        try{var hex=colorHex.Text.Trim().TrimStart('#');var c=System.Drawing.ColorTranslator.FromHtml("#"+hex);var selected=Document?.Objects.FirstOrDefault(o=>o.Id==canvas.Selected);var old=selected?.Style??canvas.CurrentStyle;var style=new AnnotationStyle{Color=new(c.R/255.0,c.G/255.0,c.B/255.0),Width=old.Width,FontSize=old.FontSize,Filled=old.Filled};
            if(selected!=null&&Document!=null){var d=Document.Clone();d.Objects.First(x=>x.Id==selected.Id).Style=style;Edit("調整顏色",d);}else canvas.CurrentStyle=style;
            SavePreferences();colorButton.Background=new SolidColorBrush(WindowsRenderer.ColorOf(style.Color));}catch(Exception ex){Error(ex);}
    }
    private void BeginText(Guid? id,PointD point)
    {
        if(Document==null)return;if(!FinishText(true))return;
        var document=Document;
        editingObject=id==null?new Annotation{Tool=ToolKind.Text,Points=[point],Style=new AnnotationStyle{Color=canvas.CurrentStyle.Color,FontSize=canvas.CurrentStyle.FontSize,Width=canvas.CurrentStyle.Width}}:document.Objects.First(x=>x.Id==id);
        var o=editingObject;
        textEditor=new TextBox{Style=null,Text=o.Text,AcceptsReturn=true,TextWrapping=TextWrapping.Wrap,Foreground=new SolidColorBrush(WindowsRenderer.ColorOf(o.Style.Color)),FontWeight=FontWeights.Bold,FontSize=o.Style.FontSize,Background=new SolidColorBrush(Color.FromArgb(235,255,255,255)),BorderBrush=Brush("#73B3FF"),MinWidth=80,MinHeight=40};
        var origin=o.Points[0];var output=document.OutputPoint(origin);var basisX=document.OutputPoint(new(origin.X+1,origin.Y));var basisY=document.OutputPoint(new(origin.X,origin.Y+1));var image=canvas.ImageRect;
        textEditorWidth=o.TextBox?.Width??Math.Max(160,Math.Min(360,document.SourceWidth-origin.X));
        textEditor.Width=textEditorWidth;
        textEditor.Height=o.TextBox?.Height??Math.Max(80,Math.Min(240,document.SourceHeight-origin.Y));
        textEditor.RenderTransform=new MatrixTransform((basisX.X-output.X)*canvas.Zoom,(basisX.Y-output.Y)*canvas.Zoom,(basisY.X-output.X)*canvas.Zoom,(basisY.Y-output.Y)*canvas.Zoom,image.X+output.X*canvas.Zoom,image.Y+output.Y*canvas.Zoom);
        Canvas.SetLeft(textEditor,0);Canvas.SetTop(textEditor,0);layer.Children.Add(textEditor);
        textEditor.AddHandler(TextCompositionManager.TextInputStartEvent,new TextCompositionEventHandler(TextCompositionStart),true);
        textEditor.AddHandler(TextCompositionManager.TextInputUpdateEvent,new TextCompositionEventHandler(TextCompositionUpdate),true);
        textEditor.AddHandler(TextCompositionManager.TextInputEvent,new TextCompositionEventHandler(TextCompositionCompleted),true);
        var editor=textEditor;
        // Creating a TextBox during MouseDown does not guarantee it is loaded or has keyboard focus.
        // Let layout and the original mouse event complete before giving the new editor focus.
        editor.Loaded+=(_,_)=>Dispatcher.BeginInvoke(System.Windows.Threading.DispatcherPriority.Input,()=>
        {
            if(!ReferenceEquals(textEditor,editor)||!editor.IsVisible||!IsActive)return;
            Keyboard.Focus(editor);editor.CaretIndex=editor.Text.Length;
        });
        editor.LostKeyboardFocus+=(_,_)=>{if(ReferenceEquals(textEditor,editor)&&!suppressTextFocusCommit)FinishText(true);};editor.TextChanged+=(_,_)=>ScheduleRecovery();
    }
    private void TextCompositionStart(object sender,TextCompositionEventArgs e)
    {
        if(!ReferenceEquals(sender,textEditor))return;
        textCompositionActive=true;
        compositionCaretX=Math.Max(0,textEditor.GetRectFromCharacterIndex(textEditor.CaretIndex).X);
        if(!string.IsNullOrEmpty(e.TextComposition.CompositionText))ExpandForComposition(e.TextComposition.CompositionText);
    }
    private void TextCompositionUpdate(object sender,TextCompositionEventArgs e)
    {
        if(!ReferenceEquals(sender,textEditor)||string.IsNullOrEmpty(e.TextComposition.CompositionText))return;
        if(!textCompositionActive)
        {
            textCompositionActive=true;
            compositionCaretX=Math.Max(0,textEditor.GetRectFromCharacterIndex(textEditor.CaretIndex).X);
        }
        ExpandForComposition(e.TextComposition.CompositionText);
    }
    private void ExpandForComposition(string preedit)
    {
        if(textEditor==null)return;
        var measured=new FormattedText(preedit,CultureInfo.CurrentUICulture,FlowDirection.LeftToRight,
            new Typeface(textEditor.FontFamily,textEditor.FontStyle,textEditor.FontWeight,textEditor.FontStretch),
            textEditor.FontSize,textEditor.Foreground,VisualTreeHelper.GetDpi(textEditor).PixelsPerDip);
        // Leave space for the caret and border before WPF lays out the uncommitted IME text.
        textEditor.Width=Math.Min(16000,Math.Max(textEditorWidth,compositionCaretX+measured.WidthIncludingTrailingWhitespace+24));
    }
    private void TextCompositionCompleted(object sender,TextCompositionEventArgs e)
    {
        if(!ReferenceEquals(sender,textEditor)||!textCompositionActive)return;
        var editor=textEditor;
        textCompositionActive=false;
        // TextInput is raised before the TextBox has finished applying the chosen candidate.
        Dispatcher.BeginInvoke(System.Windows.Threading.DispatcherPriority.Background,()=>
        {
            if(ReferenceEquals(textEditor,editor)&&!textCompositionActive)editor.Width=textEditorWidth;
        });
    }
    private bool FinishText(bool commit)
    {
        if(textEditor==null)return true;
        var editor=textEditor;var obj=editingObject!;
        if(commit&&Document!=null){var next=Document.Clone();var item=next.Objects.FirstOrDefault(x=>x.Id==obj.Id);
            if(item==null&&editor.Text.Length>0){item=obj;next.Objects.Add(item);}
            if(item!=null){item.Text=editor.Text;TextLayout.Fit(item);if(item.Text.Length==0)next.Objects.Remove(item);else WindowsRenderer.ExpandCanvas(next,item);if(!Edit("編輯文字",next))return false;}}
        textEditor=null;editingObject=null;textCompositionActive=false;layer.Children.Remove(editor);return true;
    }
    private void OpenProjectFolder(){var folder=new OpenFolderDialog{Title="開啟 Capto 專案資料夾"};if(folder.ShowDialog(this)==true)Open(folder.FolderName);}
    private void OpenDialog(){var f=new OpenFileDialog{Filter="圖片|*.png;*.jpg;*.jpeg;*.bmp;*.tif;*.tiff;*.gif;*.webp|Capto 專案 manifest|manifest.json|所有檔案|*.*"};if(f.ShowDialog(this)==true)Open(f.FileName);}
    public bool Open(string path){try{StoredProject project;string? projectName=null;if(Directory.Exists(path)||Path.GetFileName(path).Equals("manifest.json",StringComparison.OrdinalIgnoreCase)){var folder=Directory.Exists(path)?path:Path.GetDirectoryName(path)!;project=store.Load(folder);projectName=folder;}else{var raw=File.ReadAllBytes(path);var png=WindowsRenderer.Normalize(raw,out var w,out var h);project=new(new(Path.GetFileNameWithoutExtension(path),w,h),png);}if(!PrepareDocumentReplacement())return false;SetDocument(project.Document,project.Source,projectName,projectName==null);status.Text="已開啟 "+project.Document.Name;return true;}catch(Exception ex){Error(ex);return false;}}
    private void ImportDroppedBitmap(BitmapSource bitmap)
    {
        if(!PrepareDocumentReplacement())return;
        var encoder=new PngBitmapEncoder();encoder.Frames.Add(BitmapFrame.Create(bitmap));using var stream=new MemoryStream();encoder.Save(stream);
        var png=WindowsRenderer.Normalize(stream.ToArray(),out var width,out var height);SetDocument(new("拖入的影像",width,height),png);status.Text="已拖入圖片";
    }
    private void PasteImage(){try{var bitmap=Clipboard.GetImage()??throw new InvalidDataException("剪貼簿沒有圖片。");var encoder=new PngBitmapEncoder();encoder.Frames.Add(BitmapFrame.Create(bitmap));using var ms=new MemoryStream();encoder.Save(ms);var png=WindowsRenderer.Normalize(ms.ToArray(),out var w,out var h);if(!PrepareDocumentReplacement())return;SetDocument(new("貼上的影像",w,h),png);status.Text="已貼上圖片";}catch(Exception ex){Error(ex);}}
    private bool PrepareDocumentReplacement()
    {
        if(Document!=null&&MessageBox.Show(this,"取代目前整張畫布？Ctrl+Z 無法還原整圖取代。確認後會先保存目前工作（包含已儲存專案），可從「檔案 → 恢復工作」找回。","取代畫布",MessageBoxButton.OKCancel,MessageBoxImage.Warning,MessageBoxResult.Cancel)!=MessageBoxResult.OK)return false;
        return FinishText(true)&&TryCheckpoint(false,true);
    }
    private void CopyContent()
    {
        try
        {
            if(!FinishText(true))return;
            var annotation=Document?.Objects.FirstOrDefault(o=>o.Id==canvas.Selected);
            if(annotation==null){CopyImage();return;}
            var data=new DataObject();data.SetData(AnnotationClipboardCodec.Format,new MemoryStream(AnnotationClipboardCodec.Encode(annotation),false),false);
            Clipboard.SetDataObject(data,true);annotationPastes.Reset();status.Text="已複製可編輯標註";
        }
        catch(Exception ex){Error(ex);}
    }
    private void PasteContent()
    {
        try
        {
            var clipboardSequence=GetClipboardSequenceNumber();
            var data=Clipboard.GetDataObject();
            if(data?.GetDataPresent(AnnotationClipboardCodec.Format,false)!=true){PasteImage();return;}
            // A present but corrupt/private payload never falls back to replacing the raster.
            var value=data.GetData(AnnotationClipboardCodec.Format,false);
            byte[] bytes;
            if(value is byte[] raw)bytes=raw;
            else if(value is MemoryStream stream){if(stream.Length>AnnotationClipboardCodec.MaximumBytes)throw new InvalidDataException("標註剪貼簿過大。");bytes=stream.ToArray();}
            else throw new InvalidDataException("無效的標註剪貼簿。");
            if(clipboardSequence!=GetClipboardSequenceNumber())throw new InvalidDataException("剪貼簿已變更，請再次貼上。");
            var annotation=AnnotationClipboardCodec.Decode(bytes);
            if(!FinishText(true)||Document==null)throw new InvalidDataException("請先開啟圖片，再貼上標註。");
            var next=Document.Clone();var copy=AnnotationClipboardCodec.Duplicate(annotation,annotationPastes.NextOffset(next.Id,clipboardSequence));next.Objects.Add(copy);WindowsRenderer.ExpandCanvas(next,copy);
            if(Edit("貼上標註",next)){annotationPastes.Committed();canvas.Select(copy.Id);Keyboard.Focus(canvas);status.Text="已貼上可編輯標註";}
        }
        catch(Exception ex){Error(ex);}
    }
    private void CopyImage(){try{if(!FinishText(true)||Document==null||source==null)return;var png=WindowsRenderer.Render(Document,source);Clipboard.SetImage(WindowsRenderer.Decode(png));status.Text="已複製成品圖片";}catch(Exception ex){Error(ex);}}
    private void Save(bool forceNew){try{if(!FinishText(true)||Document==null||source==null)return;var path=forceNew?null:projectPath;if(path==null){var dialog=new SaveFileDialog{Filter="Capto 專案|*.capto",DefaultExt=".capto",FileName=Document.Name+".capto"};if(dialog.ShowDialog(this)!=true)return;path=dialog.FileName;}store.Save(new StoredProject(Document,source),path,WindowsRenderer.Render(Document,source));projectPath=path;dirty=false;recovery.Remove(Document.Id);UpdateStatus();status.Text="專案已儲存";}catch(Exception ex){Error(ex);}}
    private void Export()
    {
        try
        {
            if(!FinishText(true)||Document==null||source==null)return;
            var jpeg=format.SelectedIndex==1;var renderDocument=Document.Clone();
            if(jpeg)
            {
                var quality=new Slider{Minimum=.1,Maximum=1,Value=renderDocument.JpegQuality,Width=220};
                var background=new TextBox{Text=$"#{(int)(renderDocument.JpegBackground.R*255):X2}{(int)(renderDocument.JpegBackground.G*255):X2}{(int)(renderDocument.JpegBackground.B*255):X2}",Width=100};
                var dialog=new Window{Owner=this,Title="JPEG 品質與背景",Width=340,Height=185,WindowStartupLocation=WindowStartupLocation.CenterOwner,ResizeMode=ResizeMode.NoResize};
                var panel=new StackPanel{Margin=new Thickness(14)};panel.Children.Add(Row(Label("品質"),quality));panel.Children.Add(Row(Label("透明背景轉為"),background));panel.Children.Add(Btn("下一步",()=>dialog.DialogResult=true));dialog.Content=panel;
                if(dialog.ShowDialog()!=true)return;
                var color=System.Drawing.ColorTranslator.FromHtml(background.Text);
                renderDocument.JpegQuality=quality.Value;renderDocument.JpegBackground=new(color.R/255.0,color.G/255.0,color.B/255.0);
            }
            var save=new SaveFileDialog{Filter=jpeg?"JPEG|*.jpg":"PNG|*.png",DefaultExt=jpeg?".jpg":".png",FileName=Document.Name+(jpeg?".jpg":".png")};
            if(save.ShowDialog(this)!=true)return;
            var image=WindowsRenderer.Render(renderDocument,source,jpeg);var folder=Path.GetDirectoryName(save.FileName)!;var temp=Path.Combine(folder,".capto-export-"+Guid.NewGuid().ToString("N"));try{File.WriteAllBytes(temp,image);File.Move(temp,save.FileName,true);}finally{if(File.Exists(temp))File.Delete(temp);}status.Text="已匯出 "+Path.GetFileName(save.FileName);
        }
        catch(Exception ex){Error(ex);}
    }
    private void DragOutput(){try{if(!FinishText(true)||Document==null||source==null)return;var folder=Path.Combine(paths.Data,"Drag");Directory.CreateDirectory(folder);var path=Path.Combine(folder,Guid.NewGuid().ToString("N")+".png");File.WriteAllBytes(path,WindowsRenderer.Render(Document,source));var data=new DataObject();data.SetData(DataFormats.FileDrop,new[]{path});data.SetImage(WindowsRenderer.Decode(File.ReadAllBytes(path)));DragDrop.DoDragDrop(this,data,DragDropEffects.Copy);}catch(Exception ex){Error(ex);}}
    private void Undo(){if(!FinishText(true)||history?.UndoName==null)return;history.Undo();dirty=true;canvas.Refresh(history.Document);ResizeCanvas();ScheduleRecovery();}
    private void Redo(){if(!FinishText(true)||history?.RedoName==null)return;history.Redo();dirty=true;canvas.Refresh(history.Document);ResizeCanvas();ScheduleRecovery();}
    private void DeleteSelected(){if(!FinishText(true)||Document==null||canvas.Selected is not { } id)return;var d=Document.Clone();d.Objects.RemoveAll(x=>x.Id==id);Edit("刪除物件",d);}
    private void DuplicateSelected(){if(!FinishText(true)||Document==null||canvas.Selected is not { } id)return;var d=Document.Clone();var o=d.Objects.First(x=>x.Id==id);var clone=System.Text.Json.JsonSerializer.Deserialize<Annotation>(System.Text.Json.JsonSerializer.Serialize(o))!;clone.Id=Guid.NewGuid();clone.Move(new(20,20));d.Objects.Add(clone);WindowsRenderer.ExpandCanvas(d,clone);Edit("複製物件",d);}
    private void Reorder(bool front){if(!FinishText(true)||Document==null||canvas.Selected is not { } id)return;var d=Document.Clone();var i=d.Objects.FindIndex(o=>o.Id==id);if(i<0)return;var o=d.Objects[i];d.Objects.RemoveAt(i);d.Objects.Insert(front?d.Objects.Count:0,o);Edit(front?"移到最前":"移到最後",d);}
    private void Rotate(int turns){if(!FinishText(true)||Document==null)return;var d=Document.Clone();d.Rotate(turns);Edit("旋轉",d);Fit();}
    private void ResizeImage(){if(!FinishText(true)||Document==null)return;var d=Document;var dialog=new Window{Owner=this,Title="調整實際圖片尺寸",Width=360,Height=200,WindowStartupLocation=WindowStartupLocation.CenterOwner,ResizeMode=ResizeMode.NoResize};var w=new TextBox{Text=d.OutputWidth.ToString(),Width=80};var h=new TextBox{Text=d.OutputHeight.ToString(),Width=80};var keep=new CheckBox{Content="鎖定比例",IsChecked=true};var ok=Btn("套用",()=>dialog.DialogResult=true);var box=new StackPanel{Margin=new Thickness(15)};box.Children.Add(Row(Label("寬 px"),w));box.Children.Add(Row(Label("高 px"),h));box.Children.Add(keep);box.Children.Add(ok);dialog.Content=box;if(dialog.ShowDialog()!=true)return;try{if(!int.TryParse(w.Text,out var width)||!int.TryParse(h.Text,out var height))throw new InvalidDataException("請輸入有效尺寸。");if(keep.IsChecked==true)height=(int)Math.Round(width*(double)d.OutputHeight/d.OutputWidth);var next=d.Clone();next.OutputWidth=width;next.OutputHeight=height;Edit("調整圖片尺寸",next);Fit();}catch(Exception ex){Error(ex);}}
    private bool SetCropInputs(){if(double.TryParse(cropWidth.Text,out var w)&&double.TryParse(cropHeight.Text,out var h)&&double.IsFinite(w)&&double.IsFinite(h)&&w>=1&&h>=1){canvas.SetCropSize(w,h);return true;}Error(new InvalidDataException("裁剪寬高必須是正數。"));return false;}
    private void ApplyCrop(){if(!SetCropInputs())return;canvas.ApplyCrop();Fit();}
    private void ClearDocument(){if(Document==null)return;if(MessageBox.Show(this,"清除目前畫布？內容會先保存在本機恢復資料。","Capto",MessageBoxButton.OKCancel,MessageBoxImage.Warning,MessageBoxResult.Cancel)!=MessageBoxResult.OK)return;if(!FinishText(true)||!TryCheckpoint(false,true))return;annotationPastes.Reset();history=null;source=null;projectPath=null;dirty=false;canvas.SetDocument(null,null);UpdateStatus();}
    private void RestoreDialog(){try{var entries=recovery.Entries();if(entries.Count==0){MessageBox.Show(this,"目前沒有恢復資料。");return;}var dialog=new Window{Owner=this,Title="本機恢復資料",Width=500,Height=310,WindowStartupLocation=WindowStartupLocation.CenterOwner};var list=new ListBox{Margin=new Thickness(10)};foreach(var path in entries){try{var p=store.Load(path);list.Items.Add(new RecoveryItem(path,p.Document.Name+" · "+Directory.GetLastWriteTime(path)));}catch{list.Items.Add(new RecoveryItem(path,"損壞資料 · "+Path.GetFileName(path)));}}list.DisplayMemberPath="Title";list.SelectedIndex=0;var restore=Btn("開啟",()=>dialog.DialogResult=true);var remove=Btn("刪除此版本",()=>{if(list.SelectedItem is RecoveryItem item&&MessageBox.Show(dialog,"永久刪除此恢復版本？","Capto",MessageBoxButton.OKCancel)==MessageBoxResult.OK){Directory.Delete(item.Path,true);list.Items.Remove(item);}});var panel=new DockPanel();DockPanel.SetDock(restore,Dock.Bottom);DockPanel.SetDock(remove,Dock.Bottom);panel.Children.Add(restore);panel.Children.Add(remove);panel.Children.Add(list);dialog.Content=panel;if(dialog.ShowDialog()==true&&list.SelectedItem is RecoveryItem selected){if(Open(selected.Path)){projectPath=null;dirty=true;UpdateStatus();}}}catch(Exception ex){Error(ex);}}
    private sealed record RecoveryItem(string Path,string Title);
    private void CheckRecoveryOnStartup(){if(recovery.Entries().Count>0&&MessageBox.Show(this,"找到本機恢復工作。現在開啟恢復清單？","Capto",MessageBoxButton.YesNo)==MessageBoxResult.Yes)RestoreDialog();}
    private async Task Capture(CaptureMode mode,bool toEditor=false){if(busy||((toEditor&&!FinishText(true))||!TryCheckpoint(false)))return;busy=true;captureMode=mode;UpdateCaptureButton();var previousFocus=Keyboard.FocusedElement;var wasActive=IsActive;suppressTextFocusCommit=!toEditor;try{status.Text="準備速拍…";var png=await capture.CaptureAsync(mode,this);if(png==null){status.Text="已取消速拍";return;}png=WindowsRenderer.Normalize(png,out var w,out var h);if(toEditor){if(!PrepareDocumentReplacement())return;SetDocument(new("速拍 "+DateTime.Now.ToString("yyyy-MM-dd HH:mm"),w,h),png);ShowEditor();}else{Clipboard.SetImage(WindowsRenderer.Decode(png));PlayCaptureSound();}status.Text=toEditor?"速拍完成":"已複製速拍到剪貼簿";}catch(Exception ex){Error(ex);}finally{if(!toEditor&&wasActive&&previousFocus!=null)Keyboard.Focus(previousFocus);suppressTextFocusCommit=false;busy=false;DrainPendingOpens();}}
    private static void PlayCaptureSound()
    {
        try
        {
            var resource=Application.GetResourceStream(new Uri("pack://application:,,,/Resources/Capture.wav"));if(resource==null)return;
            using var stream=resource.Stream;using var buffer=new MemoryStream();stream.CopyTo(buffer);var wave=buffer.ToArray();
            _=Task.Run(()=>{try{using var input=new MemoryStream(wave);using var sound=new System.Media.SoundPlayer(input);sound.Load();sound.PlaySync();}catch{ /* Clipboard success stands even if audio is unavailable. */ }});
        }
        catch{ /* Clipboard success stands even if audio is unavailable. */ }
    }
    private void ManualDownload()
    {
        if(manualDownloadUrl==null){MessageBox.Show(this,"尚未設定手動下載網址。請向發行者取得完整的 portable ZIP。","Capto 更新");return;}
        try{Process.Start(new ProcessStartInfo(manualDownloadUrl){UseShellExecute=true});}catch(Exception ex){Error(ex);}
    }
    private bool CanRestartOrUpdate(){if(!busy&&!Application.Current.Windows.OfType<Window>().Any(w=>w!=this&&w.IsVisible))return true;status.Text="請先完成速拍或目前開啟的對話框，再重新啟動／套用更新。";return false;}
    private async Task AutoUpdate()
    {
        if(updater.Status.Phase==UpdatePhase.Disabled)return;
        try{var result=await updater.CheckAsync();if(result.Phase!=UpdatePhase.Available)return;result=await updater.DownloadAsync();if(result.Phase==UpdatePhase.Ready){if(!IsVisible||!CanRestartOrUpdate()){updateStatus.Text=$"版本 {result.Version} 已下載；稍後可在更新選單套用。";return;}if(MessageBox.Show(this,$"版本 {result.Version} 已下載。現在重新啟動並套用更新？","Capto 更新",MessageBoxButton.YesNo)==MessageBoxResult.Yes)await ApplyUpdate();}}
        catch(Exception ex){updateStatus.Text="更新檢查失敗："+ex.Message;}
    }
    private async Task CheckUpdate(){try{var result=await updater.CheckAsync();if(result.Phase==UpdatePhase.Available)status.Text="有新版本，請選「下載更新」。";else status.Text=result.Phase==UpdatePhase.Disabled?"更新來源未設定。":"目前沒有新版本。";}catch(Exception ex){Error(ex);}}
    private async Task DownloadUpdate(){try{var result=await updater.DownloadAsync();if(result.Phase==UpdatePhase.Ready){if(!CanRestartOrUpdate()){updateStatus.Text=$"版本 {result.Version} 已下載；稍後可在更新選單套用。";return;}if(MessageBox.Show(this,$"版本 {result.Version} 已下載。現在重新啟動並套用更新？","Capto 更新",MessageBoxButton.YesNo)==MessageBoxResult.Yes)await ApplyUpdate();}}catch(Exception ex){Error(ex);}}
    private async Task<bool> ApplyUpdate()
    {
        if(!CanRestartOrUpdate())return false;
        // Package verification awaits IO after checkpointing. Freeze the editor and queue
        // external opens for this entire interval, so no edit can outlive its snapshot.
        busy=true;IsEnabled=false;
        try {
            return await updater.ApplyAsync(_=>Task.FromResult(SaveAllAndCheckpoint()&&WriteRestartState()),()=>{
                restarting=true;closing=true;
                // Deferred opens are durable in Data; the restarted instance consumes them.
                Application.Current.Shutdown();
            });
        }
        catch(Exception ex){if(!restarting&&File.Exists(RestartMarker)){try{File.Delete(RestartMarker);}catch{}}Error(ex);return false;}
        finally{if(!restarting){busy=false;IsEnabled=true;DrainPendingOpens();}}
    }
    private string SmokeDirectory=>Path.Combine(paths.Data,"UpdateSmoke");
    private string SmokeMarker=>Path.Combine(SmokeDirectory,"pending.json");
    private string SmokeResult=>Path.Combine(SmokeDirectory,"result.json");
    private sealed record SmokeState(Guid DocumentId,string Name,int Width,int Height,string DocumentSha256,string SourceSha256,bool Dirty,string? ProjectPath);
    private async Task RunUpdateSmoke(bool resumed)
    {
        try
        {
            if(!smokeAllowed)throw new InvalidOperationException("更新煙霧測試只允許明確啟用的 localhost 測試來源。");
            Directory.CreateDirectory(SmokeDirectory);
            if(File.Exists(SmokeMarker))
            {
                var expected=JsonSerializer.Deserialize<SmokeState>(File.ReadAllText(SmokeMarker))??throw new InvalidDataException("更新煙霧測試標記無效。");
                var actual=Document??throw new InvalidDataException("更新後未恢復文件。");
                if(!resumed||actual.Id!=expected.DocumentId||actual.Name!=expected.Name||actual.OutputWidth!=expected.Width||actual.OutputHeight!=expected.Height||
                    Convert.ToHexString(SHA256.HashData(CaptoJson.WriteDocument(actual)))!=expected.DocumentSha256||
                    Convert.ToHexString(SHA256.HashData(source??[]))!=expected.SourceSha256||dirty!=expected.Dirty||projectPath!=expected.ProjectPath)
                    throw new InvalidDataException("更新後文件、標註、原圖或保存狀態不一致。");
                var version=typeof(MainWindow).Assembly.GetName().Version?.ToString()??"unknown";
                File.WriteAllText(SmokeResult,JsonSerializer.Serialize(new{result="pass",version,documentId=actual.Id,name=actual.Name,width=actual.OutputWidth,height=actual.OutputHeight,dirty,projectPath}));
                File.Delete(SmokeMarker);status.Text="更新煙霧測試通過";return;
            }
            var bitmap=new WriteableBitmap(32,24,96,96,PixelFormats.Bgra32,null);var pixels=new byte[32*24*4];for(var i=0;i<pixels.Length;i+=4){pixels[i]=72;pixels[i+1]=130;pixels[i+2]=210;pixels[i+3]=255;}bitmap.WritePixels(new Int32Rect(0,0,32,24),pixels,32*4,0);
            var encoder=new PngBitmapEncoder();encoder.Frames.Add(BitmapFrame.Create(bitmap));using var stream=new MemoryStream();encoder.Save(stream);
            var document=new CaptoDocument("Capto Update Smoke",32,24);SetDocument(document,stream.ToArray());
            var edited=Document!.Clone();edited.Objects.Add(new Annotation{Tool=ToolKind.Arrow,Points=[new(2,3),new(24,18)]});Edit("合成標註",edited);
            BeginText(null,new PointD(3,3));textEditor!.Text="更新前尚未提交的繁體中文";
            var expectedDocument=Document!.Clone();var pending=editingObject!;pending.Text=textEditor.Text;TextLayout.Fit(pending);expectedDocument.Objects.Add(pending);WindowsRenderer.ExpandCanvas(expectedDocument,pending);
            File.WriteAllText(SmokeMarker,JsonSerializer.Serialize(new SmokeState(expectedDocument.Id,expectedDocument.Name,expectedDocument.OutputWidth,expectedDocument.OutputHeight,
                Convert.ToHexString(SHA256.HashData(CaptoJson.WriteDocument(expectedDocument))),Convert.ToHexString(SHA256.HashData(source!)),true,null)));
            var checkedUpdate=await updater.CheckAsync();if(checkedUpdate.Phase!=UpdatePhase.Available)throw new InvalidOperationException("測試 feed 沒有可用的新版本："+checkedUpdate.Phase);
            var downloaded=await updater.DownloadAsync();if(downloaded.Phase!=UpdatePhase.Ready)throw new InvalidOperationException("更新套件未下載完成："+downloaded.Phase);
            if(!await ApplyUpdate())throw new InvalidOperationException("更新套用未完成。");
        }
        catch(Exception ex)
        {
            File.WriteAllText(SmokeResult,JsonSerializer.Serialize(new{result="fail",error=ex.ToString(),version=typeof(MainWindow).Assembly.GetName().Version?.ToString()}));
            status.Text="更新煙霧測試失敗："+ex.Message;
        }
    }
    private sealed record RestartState(string? SnapshotPath,string? ProjectPath,bool Dirty,bool HadDocument);
    private string RestartMarker=>Path.Combine(paths.Restart,"session.json");
    private bool WriteRestartState()
    {
        try
        {
            string? snapshotPath=null;var document=Document;
            if(document!=null&&source!=null)
            {
                var folder=Path.Combine(paths.Restart,Guid.NewGuid().ToString("N"));Directory.CreateDirectory(folder);
                snapshotPath=Path.Combine(folder,"project.capto");store.Save(new StoredProject(document,source),snapshotPath);
            }
            var state=new RestartState(snapshotPath,projectPath,dirty,document!=null);
            var temp=RestartMarker+".tmp-"+Guid.NewGuid().ToString("N");
            try{File.WriteAllText(temp,JsonSerializer.Serialize(state));File.Move(temp,RestartMarker,true);}finally{if(File.Exists(temp))File.Delete(temp);}
            return true;
        }
        catch(Exception ex){Error(new IOException("無法保存重新啟動狀態："+ex.Message,ex));return false;}
    }
    private bool ResumeAfterRestart()
    {
        if(!File.Exists(RestartMarker))return false;
        try
        {
            var state=JsonSerializer.Deserialize<RestartState>(File.ReadAllText(RestartMarker))??throw new InvalidDataException("重新啟動資料無效。");
            if(state.HadDocument)
            {
                if(state.SnapshotPath==null||!Open(state.SnapshotPath))throw new InvalidDataException("重新啟動快照無法開啟。");
                projectPath=state.ProjectPath;dirty=state.Dirty;
            }
            else{history=null;source=null;projectPath=null;dirty=false;canvas.SetDocument(null,null);}
            UpdateStatus();File.Delete(RestartMarker);restoreFailed=false;status.Text="已恢復重新啟動前的文件";return true;
        }
        catch(Exception ex){restoreFailed=true;Error(new IOException("無法恢復重新啟動前的文件；恢復標記已保留："+ex.Message,ex));return false;}
    }
    private void SavePreferences(){try{preferences.Style=canvas.CurrentStyle;preferences.Save(paths.SettingsFile);}catch(Exception ex){Error(ex);}}
    private void ConfigureGlobalHotkey()
    {
        if(globalHotkeys==null)return;
        if(preferences.GlobalCaptureVirtualKey==0){globalHotkeys.Replace([]);return;}
        var error=BackgroundDecisions.ShortcutError(preferences.GlobalCaptureVirtualKey,preferences.GlobalCaptureModifiers,preferences.ToolKeys.Values);
        if(error!=null)throw new InvalidDataException(error);
        globalHotkeys.Replace([new HotkeyBinding(1101,preferences.GlobalCaptureVirtualKey,(HotkeyModifiers)preferences.GlobalCaptureModifiers)]);
    }
    private void SetGlobalHotkey()
    {
        if(busy)return;
        var dialog=SettingsDialog("全域速拍快捷鍵",520);
        var value=new TextBox{IsReadOnly=true,Text=preferences.GlobalCaptureVirtualKey==0?"點此錄製快捷鍵":ShortcutLabel(preferences.GlobalCaptureVirtualKey,preferences.GlobalCaptureModifiers),FontSize=20,Padding=new Thickness(12),Margin=new Thickness(0,2,0,16)};
        uint candidateKey=preferences.GlobalCaptureVirtualKey,candidateMods=preferences.GlobalCaptureModifiers;
        var message=SettingsNote("包含 Ctrl 或 Alt，可搭配字母、數字或 F1–F12。套用時會檢查 Windows 全域佔用。");
        value.PreviewKeyDown+=(_,e)=>{e.Handled=true;var key=e.Key==Key.System?e.SystemKey:e.Key;if(key==Key.Escape){dialog.DialogResult=false;return;}if(key is Key.LeftCtrl or Key.RightCtrl or Key.LeftAlt or Key.RightAlt or Key.LeftShift or Key.RightShift or Key.LWin or Key.RWin)return;
            var modifiers=(uint)((Keyboard.Modifiers.HasFlag(ModifierKeys.Alt)?1:0)|(Keyboard.Modifiers.HasFlag(ModifierKeys.Control)?2:0)|(Keyboard.Modifiers.HasFlag(ModifierKeys.Shift)?4:0)|(Keyboard.Modifiers.HasFlag(ModifierKeys.Windows)?8:0));
            var vk=(uint)KeyInterop.VirtualKeyFromKey(key);var error=BackgroundDecisions.ShortcutError(vk,modifiers,preferences.ToolKeys.Values);if(error!=null){message.Text=error;return;}candidateKey=vk;candidateMods=modifiers;value.Text=ShortcutLabel(vk,modifiers);message.Text="可使用；套用時仍會檢查 Windows 全域佔用。";};
        var apply=Btn("套用",()=>dialog.DialogResult=true);var disable=Btn("停用",()=>{candidateKey=0;candidateMods=0;dialog.DialogResult=true;});var cancel=Btn("取消",()=>dialog.DialogResult=false);
        var panel=new StackPanel{Margin=new Thickness(22)};panel.Children.Add(SettingsHeading("全域速拍快捷鍵"));panel.Children.Add(SettingsNote("點選欄位，按下要使用的組合鍵。背景框選只複製圖片，不替換編輯器畫布。"));panel.Children.Add(value);panel.Children.Add(message);var buttons=Row(apply,disable,cancel);buttons.HorizontalAlignment=HorizontalAlignment.Right;panel.Children.Add(buttons);dialog.Content=panel;cancel.IsCancel=true;dialog.Loaded+=(_,_)=>value.Focus();
        if(dialog.ShowDialog()!=true)return;
        var oldKey=preferences.GlobalCaptureVirtualKey;var oldMods=preferences.GlobalCaptureModifiers;var oldLegacy=preferences.GlobalCaptureKey;preferences.GlobalCaptureVirtualKey=candidateKey;preferences.GlobalCaptureModifiers=candidateMods;preferences.GlobalCaptureKey="";
        try{ConfigureGlobalHotkey();preferences.Save(paths.SettingsFile);}catch(Exception ex){preferences.GlobalCaptureVirtualKey=oldKey;preferences.GlobalCaptureModifiers=oldMods;preferences.GlobalCaptureKey=oldLegacy;try{ConfigureGlobalHotkey();}catch{}Error(ex);}
    }
    private static string ShortcutLabel(uint key,uint mods)=>((mods&2)!=0?"Ctrl+":"")+((mods&1)!=0?"Alt+":"")+((mods&4)!=0?"Shift+":"")+((mods&8)!=0?"Win+":"")+(key is >=0x70 and <=0x7B?"F"+(key-0x6F):((char)key).ToString());
    private void SetLaunchAtLogin()
    {
        if(busy)return;
        var dialog=SettingsDialog("登入啟動",460);var panel=new StackPanel{Margin=new Thickness(22)};
        panel.Children.Add(SettingsHeading("登入啟動"));panel.Children.Add(SettingsNote("登入 Windows 後在通知區啟動 Capto，編輯器視窗保持隱藏。"));
        var enabledChoice=new CheckBox{Content="登入時啟動 Capto",IsChecked=preferences.LaunchAtLogin,Margin=new Thickness(0,4,0,20)};panel.Children.Add(enabledChoice);
        var cancel=Btn("取消",()=>dialog.DialogResult=false);cancel.IsCancel=true;var buttons=Row(Btn("套用",()=>dialog.DialogResult=true),cancel);buttons.HorizontalAlignment=HorizontalAlignment.Right;panel.Children.Add(buttons);dialog.Content=panel;
        if(dialog.ShowDialog()!=true)return;
        var oldDesired=preferences.LaunchAtLogin;var oldApplied=preferences.StartupPreferenceApplied;var oldCommand=preferences.StartupAppliedCommand;bool? oldRegistry=null;
        try{var enabled=enabledChoice.IsChecked==true;oldRegistry=LaunchAtLogin.IsApplied(paths);LaunchAtLogin.Set(paths,enabled);preferences.LaunchAtLogin=enabled;preferences.StartupPreferenceApplied=true;preferences.StartupAppliedCommand=enabled?LaunchAtLogin.Command(paths):"";preferences.Save(paths.SettingsFile);}
        catch(Exception ex){preferences.LaunchAtLogin=oldDesired;preferences.StartupPreferenceApplied=oldApplied;preferences.StartupAppliedCommand=oldCommand;if(oldRegistry is { } applied)try{LaunchAtLogin.Set(paths,applied);}catch{}Error(ex);}
    }
    private void OpenStartupSettings(){try{Process.Start(new ProcessStartInfo("ms-settings:startupapps"){UseShellExecute=true});}catch(Exception ex){Error(ex);}}
    private void SetToolKeys()
    {
        var dialog=SettingsDialog("工具快捷鍵",460,620);var list=new StackPanel();var editors=new Dictionary<ToolKind,TextBox>();
        foreach(var tool in preferences.ToolKeys.Keys){var box=new TextBox{Width=64,MaxLength=1,Text=preferences.ToolKeys[tool],Margin=new Thickness(4)};var label=Label(toolNames[(int)tool]);label.Width=135;list.Children.Add(Row(EditorIcons.Glyph(EditorIcons.ForTool(tool)),label,Label("Ctrl+Alt+"),box));editors[tool]=box;}
        var panel=new DockPanel{Margin=new Thickness(22)};var heading=new StackPanel();heading.Children.Add(SettingsHeading("工具快捷鍵"));heading.Children.Add(SettingsNote("每個工具使用 Ctrl+Alt+一個英文字母，不可重複。"));DockPanel.SetDock(heading,Dock.Top);panel.Children.Add(heading);
        var cancel=Btn("取消",()=>dialog.DialogResult=false);cancel.IsCancel=true;var buttons=Row(Btn("套用",()=>dialog.DialogResult=true),cancel);buttons.HorizontalAlignment=HorizontalAlignment.Right;DockPanel.SetDock(buttons,Dock.Bottom);panel.Children.Add(buttons);panel.Children.Add(new ScrollViewer{Content=list,VerticalScrollBarVisibility=ScrollBarVisibility.Auto});dialog.Content=panel;if(dialog.ShowDialog()!=true)return;
        var values=editors.ToDictionary(x=>x.Key,x=>x.Value.Text.Trim().ToUpperInvariant());
        if(values.Values.Any(x=>x.Length!=1||!char.IsAsciiLetter(x[0]))||values.Values.Distinct().Count()!=values.Count){Error(new InvalidDataException("工具快捷鍵必須是互不重複的英文字母。"));return;}
        if(preferences.GlobalCaptureVirtualKey!=0&&BackgroundDecisions.ShortcutError(preferences.GlobalCaptureVirtualKey,preferences.GlobalCaptureModifiers,values.Values)!=null){Error(new InvalidDataException("工具快捷鍵與目前全域速拍快捷鍵衝突。"));return;}
        preferences.ToolKeys=values;SavePreferences();
    }
    private void Restart()
    {
        if(!CanRestartOrUpdate()||!SaveAllAndCheckpoint()||!WriteRestartState())return;
        try { var exe=Environment.ProcessPath??throw new IOException("找不到目前程式路徑。");var args=new List<string>{"--restart-wait",Environment.ProcessId.ToString()};var start=new ProcessStartInfo(exe){UseShellExecute=false};foreach(var arg in args)start.ArgumentList.Add(arg);Process.Start(start);restarting=true;Application.Current.Shutdown(); }
        catch(Exception ex){if(File.Exists(RestartMarker))File.Delete(RestartMarker);Error(ex);}
    }
}
