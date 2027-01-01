using System.IO;
using System.Text.Json;
using Capto.Core;
using Capto.Windows.Services;

namespace Capto.Windows;

public sealed class Preferences
{
    public const double DefaultUiScale=.85;
    public double UiScale {get;set;}=DefaultUiScale;
    public AnnotationStyle Style {get;set;}=new();
    public Dictionary<ToolKind,string> ToolKeys {get;set;}=new()
    {
        [ToolKind.Select]="V",[ToolKind.Arrow]="A",[ToolKind.Text]="T",[ToolKind.Line]="L",
        [ToolKind.Rectangle]="R",[ToolKind.RoundedRectangle]="U",[ToolKind.Ellipse]="E",
        [ToolKind.Pen]="P",[ToolKind.Highlight]="H",[ToolKind.Pixelate]="X",[ToolKind.Crop]="C"
    };
    public string GlobalCaptureKey {get;set;}="";
    public uint GlobalCaptureVirtualKey {get;set;}
    public uint GlobalCaptureModifiers {get;set;}
    public bool LaunchAtLogin {get;set;}=true;
    public bool StartupPreferenceApplied {get;set;}
    public string StartupAppliedCommand {get;set;}="";
    public static Preferences Load(string path)
    {
        if(!File.Exists(path))return new();
        var value=JsonSerializer.Deserialize<Preferences>(File.ReadAllText(path),CaptoJson.Options)??throw new InvalidDataException("偏好設定無效。");
        // A bad display preference must not discard shortcuts, styles or startup choices.
        if(!double.IsFinite(value.UiScale)||value.UiScale<.6||value.UiScale>1.25)value.UiScale=DefaultUiScale;
        if(!double.IsFinite(value.Style.Width)||value.Style.Width<1||value.Style.Width>64||!double.IsFinite(value.Style.FontSize)||value.Style.FontSize<.1||value.Style.FontSize>512||!value.Style.Color.IsValid)throw new InvalidDataException("樣式設定無效。");
        if(value.ToolKeys.Values.Any(s=>s.Length!=1||!char.IsAsciiLetter(s[0]))||value.ToolKeys.Values.Distinct(StringComparer.OrdinalIgnoreCase).Count()!=value.ToolKeys.Count)throw new InvalidDataException("工具快捷鍵設定無效。");
        // Legacy string represented Ctrl+Alt+Shift+letter; an empty string stays disabled.
        if(value.GlobalCaptureVirtualKey==0&&value.GlobalCaptureKey.Length==1&&char.IsAsciiLetter(value.GlobalCaptureKey[0]))
        {value.GlobalCaptureVirtualKey=char.ToUpperInvariant(value.GlobalCaptureKey[0]);value.GlobalCaptureModifiers=7;}
        if(value.GlobalCaptureVirtualKey!=0&&BackgroundDecisions.ShortcutError(value.GlobalCaptureVirtualKey,value.GlobalCaptureModifiers,value.ToolKeys.Values) is { } error)
            throw new InvalidDataException("全域快捷鍵無效："+error);
        return value;
    }
    public void Save(string path)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        var temp=path+".tmp-"+Guid.NewGuid().ToString("N");
        try{File.WriteAllText(temp,JsonSerializer.Serialize(this,CaptoJson.Options));File.Move(temp,path,true);}finally{if(File.Exists(temp))File.Delete(temp);}
    }
}
