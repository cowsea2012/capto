using System.IO;
using Microsoft.Win32;
using Capto.Core;

namespace Capto.Windows.Services;

public static class LaunchAtLogin
{
    const string RunPath=@"Software\Microsoft\Windows\CurrentVersion\Run";
    const string Name="CaptoPortable";
    public static string Command(AppPaths paths)
    {
        var launcher=Path.Combine(paths.Root,"Capto.exe");
        if(!File.Exists(launcher)||!File.Exists(Path.Combine(paths.Root,"Update.exe"))||!Directory.Exists(Path.Combine(paths.Root,"current")))
            throw new IOException("找不到完整的 portable 根目錄（Capto.exe、Update.exe、current），無法設定登入啟動。");
        var command="\""+launcher+"\" --background";
        if(command.Length>260)throw new IOException("Portable 路徑太長，Windows 登入啟動命令不可超過 260 字元。請把整個 Capto 資料夾移到較短路徑。");
        return command;
    }
    public static bool IsApplied(AppPaths paths)
    {
        using var key=Registry.CurrentUser.OpenSubKey(RunPath);
        return string.Equals(key?.GetValue(Name) as string,Command(paths),StringComparison.OrdinalIgnoreCase);
    }
    public static string? Reconcile(AppPaths paths,Preferences preferences)
    {
        if(!File.Exists(Path.Combine(paths.Root,"Capto.exe"))||!File.Exists(Path.Combine(paths.Root,"Update.exe"))||!Directory.Exists(Path.Combine(paths.Root,"current")))return null; // source checkout
        // First migration is allowed to install the default. Afterward an OS/user removal
        // remains removed; we never silently re-enable it on every launch.
        if(!preferences.StartupPreferenceApplied)
        {
            preferences.StartupPreferenceApplied=true;
            if(!preferences.LaunchAtLogin)return null;
            Set(paths,true);
            preferences.StartupAppliedCommand=Command(paths);
            return null;
        }
        using var key=Registry.CurrentUser.OpenSubKey(RunPath);
        var existing=key?.GetValue(Name) as string;
        if(string.IsNullOrEmpty(existing))return preferences.LaunchAtLogin?"Capto 登入啟動目前未套用；可從「擷取 > Windows 登入應用程式設定」檢查，或在「設定登入啟動」重新啟用。":null;
        if(string.Equals(existing,Command(paths),StringComparison.OrdinalIgnoreCase))return null;
        if(BackgroundDecisions.ShouldRepairMovedStartup(existing,preferences.StartupAppliedCommand,preferences.LaunchAtLogin))
        {
            // This is the exact entry this portable instance previously wrote.
            using var writable=Registry.CurrentUser.CreateSubKey(RunPath,true);
            writable?.SetValue(Name,Command(paths),RegistryValueKind.String);
            preferences.StartupAppliedCommand=Command(paths);
        }
        return null;
    }
    public static void Set(AppPaths paths,bool enabled)
    {
        using var key=Registry.CurrentUser.CreateSubKey(RunPath,true)??throw new IOException("無法寫入目前使用者的登入啟動設定。");
        var existing=key.GetValue(Name) as string;
        if(enabled)
        {
            if(existing!=null && !string.Equals(existing,Command(paths),StringComparison.OrdinalIgnoreCase))
                throw new IOException("其他 Capto portable 安裝已佔用此登入啟動項目，原設定保留。");
            key.SetValue(Name,Command(paths),RegistryValueKind.String);
        }
        else if(string.Equals(existing,Command(paths),StringComparison.OrdinalIgnoreCase))key.DeleteValue(Name,false);
    }
}
