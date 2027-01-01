using System.Diagnostics;
using System.IO;

namespace Capto.Windows.Services;

/// <summary>Best-effort local diagnostics; log write failures must not fail startup.</summary>
public sealed class StartupDiagnostics
{
    private readonly string path;
    private readonly object gate = new();
    private readonly Stopwatch elapsed = Stopwatch.StartNew();
    public StartupDiagnostics(string dataDirectory)
    {
        path = Path.Combine(dataDirectory, "startup.log");
        try
        {
            if (File.Exists(path) && new FileInfo(path).Length > 256 * 1024)
                File.Move(path, Path.Combine(dataDirectory, "startup.previous.log"), true);
        }
        catch { /* Logging must not prevent the editor from opening. */ }
    }

    // Default to CPU rendering for the portable build. An explicit developer override
    // permits comparison without touching the user's system-wide graphics settings.
    public static bool UseSoftwareRendering(string? preference) =>
        !string.Equals(preference?.Trim(), "default", StringComparison.OrdinalIgnoreCase);

    public void Write(string stage, Exception? error = null)
    {
        try
        {
            lock (gate)
                File.AppendAllText(path, $"{DateTimeOffset.UtcNow:O} pid={Environment.ProcessId} +{elapsed.ElapsedMilliseconds}ms {stage}{(error == null ? "" : Environment.NewLine + error)}{Environment.NewLine}");
        }
        catch { /* Diagnostics are optional; preserve the original result/exception. */ }
    }
}
