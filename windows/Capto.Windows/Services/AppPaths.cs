using System.IO;

namespace Capto.Windows.Services;

/// <summary>Data stays beside current, never inside the directory Velopack replaces.</summary>
public sealed record AppPaths(string Root, string Data, bool IsPortable)
{
    public string Recovery => Path.Combine(Data, "Recovery");
    public string SettingsFile => Path.Combine(Data, "settings.json");
    public string Restart => Path.Combine(Data, "Restart");
    public static AppPaths Resolve()
    {
        var executableDirectory = Path.TrimEndingDirectorySeparator(Path.GetFullPath(AppContext.BaseDirectory));
        var parent = Directory.GetParent(executableDirectory)?.FullName;
        var isPackaged = string.Equals(Path.GetFileName(executableDirectory), "current", StringComparison.OrdinalIgnoreCase)
            && parent is not null && File.Exists(Path.Combine(parent, "Update.exe"));
        var root = isPackaged ? parent! : executableDirectory;
        return new(root, Path.Combine(root, "Data"), true);
    }
    public void EnsureWritable()
    {
        try
        {
            Directory.CreateDirectory(Data);
            RequirePlain(Data);
            var probe = Path.Combine(Data, ".write-probe-" + Guid.NewGuid().ToString("N"));
            using (new FileStream(probe, FileMode.CreateNew, FileAccess.Write, FileShare.None, 1, FileOptions.DeleteOnClose)) { }
            Directory.CreateDirectory(Recovery);
            Directory.CreateDirectory(Restart);
            RequirePlain(Recovery);
            RequirePlain(Restart);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            throw new IOException("Portable 資料夾無法寫入。請把整個 Capto 資料夾（包括 Data）搬到可寫入的位置後再開啟；不需管理員權限。位置：" + Data, ex);
        }
    }
    static void RequirePlain(string directory)
    {
        if (new DirectoryInfo(directory).Attributes.HasFlag(FileAttributes.ReparsePoint))
            throw new IOException("Portable Data／Recovery／Restart 不可指向 symlink 或 junction，以免更新時意外替換資料。");
    }
}
