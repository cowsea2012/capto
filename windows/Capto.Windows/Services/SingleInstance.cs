using System.IO;
using System.IO.Pipes;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;
using System.Text.Json;

namespace Capto.Windows.Services;

/// <summary>One instance per portable root and Windows user; no global writable IPC.</summary>
public sealed class SingleInstance : IDisposable
{
    readonly Mutex mutex;
    readonly string pipeName;
    readonly CancellationTokenSource cancellation = new();
    readonly bool ownsMutex;
    Task? server;
    public bool IsPrimary => ownsMutex;
    public SingleInstance(string portableRoot)
    {
        var user = WindowsIdentity.GetCurrent().User?.Value ?? Environment.UserName;
        var key = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(Path.GetFullPath(portableRoot).ToUpperInvariant() + "|" + user)))[..24];
        pipeName = "Capto-" + key;
        mutex = new Mutex(false, "Local\\" + pipeName);
        try { ownsMutex = mutex.WaitOne(0); } catch (AbandonedMutexException) { ownsMutex = true; }
    }
    public async Task ForwardAsync(string[] args, CancellationToken ct = default)
    {
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
        timeout.CancelAfter(TimeSpan.FromSeconds(8));
        var json = JsonSerializer.SerializeToUtf8Bytes(args);
        if (json.Length > 64 * 1024) throw new IOException("開啟檔案參數過長。");
        using var pipe = new NamedPipeClientStream(".", pipeName, PipeDirection.Out, PipeOptions.Asynchronous);
        await pipe.ConnectAsync(timeout.Token);
        await pipe.WriteAsync(BitConverter.GetBytes(json.Length), timeout.Token);
        await pipe.WriteAsync(json, timeout.Token);
        await pipe.FlushAsync(timeout.Token);
    }
    public void Listen(Action<string[]> received, Action<Exception>? onError = null)
    {
        if (!IsPrimary || server is not null) throw new InvalidOperationException("此實例不可啟動重複接收器。");
        server = Task.Run(async () =>
        {
            while (!cancellation.IsCancellationRequested)
            {
                try
                {
                    using var pipe = new NamedPipeServerStream(pipeName, PipeDirection.In, 1, PipeTransmissionMode.Byte,
                        PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly);
                    await pipe.WaitForConnectionAsync(cancellation.Token);
                    using var clientTimeout = CancellationTokenSource.CreateLinkedTokenSource(cancellation.Token);
                    clientTimeout.CancelAfter(TimeSpan.FromSeconds(5));
                    var header = new byte[4];
                    await pipe.ReadExactlyAsync(header, clientTimeout.Token);
                    var size = BitConverter.ToInt32(header);
                    if (size is < 2 or > 65536) throw new IOException("無效的開啟參數。");
                    var data = new byte[size];
                    await pipe.ReadExactlyAsync(data, clientTimeout.Token);
                    var args = JsonSerializer.Deserialize<string[]>(data) ?? [];
                    if (args.Any(s => s is null || s.Length > 32767)) throw new IOException("無效的檔案路徑。");
                    received(args);
                }
                catch (OperationCanceledException) when (cancellation.IsCancellationRequested) { break; }
                catch (Exception ex) { onError?.Invoke(ex); }
            }
        });
    }
    public void Dispose()
    {
        cancellation.Cancel();
        // The primary creates and disposes this object on the same STA thread.
        if (ownsMutex) mutex.ReleaseMutex();
        mutex.Dispose();
    }
}
