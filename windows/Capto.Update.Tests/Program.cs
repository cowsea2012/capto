using Capto.Update;
using System.Net;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

if (args.Length == 5 && args[0] == "--verify-signed-feed")
{
    var settings = new UpdateSettings(args[1], File.ReadAllText(args[3]), Timeout: TimeSpan.FromMinutes(10));
    UpdateCoordinator.ValidateSettings(settings);
    using var verified = await VerifiedSource.CreateAsync(settings, CancellationToken.None);
    var productionFeed = await verified.GetReleaseFeed(null!, "Capto", "win", null, null);
    var asset = productionFeed.Assets.Single(a => a.PackageId == "Capto" && a.Version.ToString() == args[2] && a.Type == Velopack.VelopackAssetType.Full);
    await verified.DownloadReleaseEntry(null!, asset, args[4], null, CancellationToken.None);
    await verified.VerifyFileAsync(asset.FileName, args[4], CancellationToken.None);
    Console.WriteLine($"Verified signed HTTPS feed and package {asset.FileName} ({new FileInfo(args[4]).Length} bytes)");
    return;
}

if (args.Length == 4 && args[0] == "--verify-local-feed-dir")
{
    var directory = Path.GetFullPath(args[1]);
    var data = Directory.GetFiles(directory)
        .Where(path => path.EndsWith(".nupkg", StringComparison.OrdinalIgnoreCase) ||
            Path.GetFileName(path) is "capto-manifest.json" or "releases.win.json")
        .ToDictionary(path => Path.GetFileName(path)!, File.ReadAllBytes);
    using var localServer = new TestServer(data);
    args = ["--verify-local-feed", localServer.Url, args[2], args[3]];
    await VerifyRealFeed(args);
    return;
}
if (args.Length == 4 && args[0] == "--verify-local-feed")
{
    await VerifyRealFeed(args);
    return;
}

static async Task VerifyRealFeed(string[] args)
{
    using var verified = await VerifiedSource.CreateAsync(new UpdateSettings(args[1], LocalUnsignedTest: true), CancellationToken.None);
    var realFeed = await verified.GetReleaseFeed(null!, "Capto", "win", null, null);
    var asset = realFeed.Assets.Single(a => a.PackageId == "Capto" && a.Version.ToString() == args[2] && a.Type == Velopack.VelopackAssetType.Full);
    await verified.DownloadReleaseEntry(null!, asset, args[3], p => { if (p == 100) Console.WriteLine("Download 100%"); }, CancellationToken.None);
    await verified.VerifyFileAsync(asset.FileName, args[3], CancellationToken.None);
    Console.WriteLine($"Verified real feed and package {asset.FileName} ({new FileInfo(args[3]).Length} bytes)");
}

int checks = 0;
void Pass(bool condition, string name) { if (!condition) throw new Exception(name); checks++; }
async Task Reject(Func<Task> action, string name) { try { await action(); throw new Exception(name + " accepted"); } catch (Exception ex) when (ex is InvalidOperationException or CryptographicException or HttpRequestException or InvalidDataException) { checks++; } }
RejectSync(() => UpdateCoordinator.ValidateSettings(new("http://example.com")), "public HTTP");
RejectSync(() => UpdateCoordinator.ValidateSettings(new("https://example.com")), "missing public key");
RejectSync(() => UpdateCoordinator.ValidateSettings(new("http://evil.localhost.example", LocalUnsignedTest: true)), "fake localhost");
UpdateCoordinator.ValidateSettings(new("http://127.0.0.1:5000", LocalUnsignedTest: true)); checks++;
void RejectSync(Action action, string name) { try { action(); throw new Exception(name + " accepted"); } catch (InvalidOperationException) { checks++; } }

using var rsa = RSA.Create(2048);
var key = rsa.ExportSubjectPublicKeyInfoPem();
var settingsDirectory = Path.Combine(Path.GetTempPath(), "capto-update-settings-" + Guid.NewGuid().ToString("N"));
Directory.CreateDirectory(settingsDirectory);
try
{
    const string releaseJson = "{\"sourceUrl\":\"https://github.com/cowsea2012/capto/releases/latest/download\",\"manualDownloadUrl\":\"https://github.com/cowsea2012/capto/releases/latest\"}";
    ReleaseUpdateConfiguration Load(string json)
    {
        using var config = new MemoryStream(Encoding.UTF8.GetBytes(json));
        using var publicKey = new MemoryStream(Encoding.UTF8.GetBytes(key));
        return ReleaseUpdateSettingsLoader.Load(settingsDirectory, config, publicKey);
    }
    var builtIn = Load(releaseJson);
    Pass(builtIn.Settings.SourceUrl == "https://github.com/cowsea2012/capto/releases/latest/download" &&
        builtIn.Settings.PublicKeyPem == key &&
        builtIn.ManualDownloadUrl == "https://github.com/cowsea2012/capto/releases/latest", "packaged release defaults");

    var overridePath = Path.Combine(settingsDirectory, "update-settings.json");
    File.WriteAllText(overridePath, "{\"sourceUrl\":\"\",\"manualDownloadUrl\":\"\"}");
    var disabled = Load(releaseJson);
    Pass(disabled.Settings.SourceUrl == "" && disabled.Settings.PublicKeyPem == "" &&
        disabled.ManualDownloadUrl == null, "complete explicit disable override");

    File.WriteAllText(overridePath, "{\"sourceUrl\":\"http://127.0.0.1:5000\",\"localUnsignedTest\":true}");
    void RejectLocal(string name)
    {
        try { Load(releaseJson); throw new Exception(name + " accepted"); }
        catch (InvalidDataException) { checks++; }
    }
    RejectLocal("unsigned localhost in production");
    File.WriteAllText(overridePath, JsonSerializer.Serialize(new {sourceUrl="https://example.com", publicKeyPem=key}));
    RejectLocal("substituted public key");
    File.WriteAllText(overridePath, JsonSerializer.Serialize(new {sourceUrl="", manualDownloadUrl="https://example.com"}));
    RejectLocal("manual link substitution");
    File.WriteAllText(overridePath, "{\"sourceUrl\":false}");
    try { Load(releaseJson); throw new Exception("invalid type accepted"); }
    catch (InvalidDataException) { checks++; }
    File.WriteAllText(overridePath, "{\"manualDownloadUrl\":\"http://example.com\"}");
    try { Load(releaseJson); throw new Exception("invalid manual URL accepted"); }
    catch (InvalidDataException) { checks++; }
    File.WriteAllText(overridePath, "{\"sourceUrl\":\"\",\"sourceUrl\":\"https://example.com\"}");
    try { Load(releaseJson); throw new Exception("duplicate source accepted"); }
    catch (InvalidDataException) { checks++; }
    File.WriteAllText(overridePath, "{");
    try { Load(releaseJson); throw new Exception("malformed override accepted"); }
    catch (JsonException) { checks++; }
}
finally { Directory.Delete(settingsDirectory, true); }
var feed = Encoding.UTF8.GetBytes("{\"Assets\":[]}");
var package = Encoding.UTF8.GetBytes("synthetic package bytes");
var manifest = JsonSerializer.SerializeToUtf8Bytes(new Dictionary<string,string> { ["releases.win.json"] = Convert.ToHexString(SHA256.HashData(feed)), ["Capto-0.1.1-full.nupkg"] = Convert.ToHexString(SHA256.HashData(package)) });
var signature = rsa.SignData(manifest, HashAlgorithmName.SHA256, RSASignaturePadding.Pss);
var server = new TestServer(new() { ["capto-manifest.json"] = manifest, ["capto-manifest.sig"] = signature, ["releases.win.json"] = feed });
using (server)
{
    var setting = new UpdateSettings(server.Url, key);
    using (var source = await VerifiedSource.CreateAsync(setting, CancellationToken.None))
    {
        Pass(true, "valid signature/feed");
        var packagePath = Path.GetTempFileName();
        try
        {
            await File.WriteAllBytesAsync(packagePath, package);
            await source.VerifyFileAsync("Capto-0.1.1-full.nupkg", packagePath, CancellationToken.None); checks++;
            await File.WriteAllTextAsync(packagePath, "tampered");
            await Reject(() => source.VerifyFileAsync("Capto-0.1.1-full.nupkg", packagePath, CancellationToken.None), "tampered package");
        }
        finally { File.Delete(packagePath); }
    }
    server.Files["releases.win.json"] = Encoding.UTF8.GetBytes("{\"Assets\":[{}]}");
    await Reject(() => VerifiedSource.CreateAsync(setting, CancellationToken.None), "tampered feed");
    server.Files["releases.win.json"] = feed;
    server.Files["capto-manifest.sig"] = new byte[signature.Length];
    await Reject(() => VerifiedSource.CreateAsync(setting, CancellationToken.None), "invalid signature");
    server.Files["capto-manifest.sig"] = signature[..^1];
    await Reject(() => VerifiedSource.CreateAsync(setting, CancellationToken.None), "truncated signature");
    server.Files["capto-manifest.sig"] = signature;
    server.Statuses["capto-manifest.json"] = 302;
    await Reject(() => VerifiedSource.CreateAsync(setting, CancellationToken.None), "downgraded HTTP redirect rejected");
    server.Statuses.Remove("capto-manifest.json");
    server.Files["capto-manifest.json"] = new byte[4 * 1024 * 1024 + 1];
    server.Chunked.Add("capto-manifest.json");
    await Reject(() => VerifiedSource.CreateAsync(setting, CancellationToken.None), "oversized chunked metadata");
    server.Chunked.Clear(); server.Files["capto-manifest.json"] = manifest;
    server.Files.Remove("capto-manifest.sig");
    // Verify safe loopback redirect chain succeeds (models GitHub Releases 302 asset redirects)
    server.Files["redirected-manifest.json"] = manifest;
    server.Redirects["capto-manifest.json"] = "/redirected-manifest.json";
    using (var redirectedLocal = await VerifiedSource.CreateAsync(new(server.Url, LocalUnsignedTest: true), CancellationToken.None)) Pass(true, "safe redirect followed");
    server.Redirects["capto-manifest.json"] = "http://example.com/capto-manifest.json";
    await Reject(() => VerifiedSource.CreateAsync(new(server.Url, LocalUnsignedTest: true), CancellationToken.None), "external redirect rejected in local mode");
    server.Redirects["capto-manifest.json"] = "/capto-manifest.json";
    await Reject(() => VerifiedSource.CreateAsync(new(server.Url, LocalUnsignedTest: true), CancellationToken.None), "redirect loop rejected");
    server.Redirects.Remove("capto-manifest.json");
    using (var local = await VerifiedSource.CreateAsync(new(server.Url, LocalUnsignedTest: true), CancellationToken.None)) Pass(true, "explicit unsigned local");
    var coordinator = new UpdateCoordinator(new(server.Url, LocalUnsignedTest: true), Path.GetTempPath());
    var pending = coordinator.CheckAsync();
    coordinator.Dispose();
    try { await pending; } catch (Exception ex) when (ex is OperationCanceledException or InvalidOperationException or HttpRequestException) { }
    Pass(true, "dispose during check does not dispose gate before release");
}
// Exercises the package temporary-file close/rename path on Windows as well as macOS.
var assetFeed = Encoding.UTF8.GetBytes("{\"Assets\":[{\"PackageId\":\"Capto\",\"Version\":\"0.1.1\",\"Type\":\"Full\",\"FileName\":\"Capto-0.1.1-full.nupkg\",\"SHA1\":\"00\",\"SHA256\":\"00\",\"Size\":23}]}");
var manifest2 = JsonSerializer.SerializeToUtf8Bytes(new Dictionary<string,string> {
    ["releases.win.json"] = Convert.ToHexString(SHA256.HashData(assetFeed)),
    ["Capto-0.1.1-full.nupkg"] = Convert.ToHexString(SHA256.HashData(package)) });
using (var packageServer = new TestServer(new() { ["capto-manifest.json"] = manifest2,
    ["releases.win.json"] = assetFeed, ["Capto-0.1.1-full.nupkg"] = package }))
using (var verified = await VerifiedSource.CreateAsync(new(packageServer.Url, LocalUnsignedTest: true), CancellationToken.None))
{
    var asset = Velopack.VelopackAssetFeed.FromJson(Encoding.UTF8.GetString(assetFeed)).Assets.Single();
    var path = Path.GetTempFileName();
    try {
        await verified.DownloadReleaseEntry(null!, asset, path, null, CancellationToken.None);
        Pass(File.ReadAllBytes(path).SequenceEqual(package), "verified downloaded package rename");
        packageServer.Files[asset.FileName] = Encoding.UTF8.GetBytes("modified package");
        await Reject(() => verified.DownloadReleaseEntry(null!, asset, path, null, CancellationToken.None), "downloaded package tamper");
        Pass(File.ReadAllBytes(path).SequenceEqual(package), "old verified package retained");
    } finally { File.Delete(path); }
}
Console.WriteLine($"{checks} update security checks passed");

// A loopback TCP server avoids requiring an HTTP.sys URL reservation on Windows.
sealed class TestServer : IDisposable
{
    readonly TcpListener listener = new(IPAddress.Loopback, 0);
    readonly CancellationTokenSource stop = new();
    public Dictionary<string, byte[]> Files { get; }
    public Dictionary<string, int> Statuses { get; } = new();
    public Dictionary<string, string> Redirects { get; } = new();
    public HashSet<string> Chunked { get; } = new();
    public string Url { get; }
    public TestServer(Dictionary<string, byte[]> files)
    {
        Files = files;
        listener.Start();
        Url = $"http://127.0.0.1:{((IPEndPoint)listener.LocalEndpoint).Port}";
        _ = Serve();
    }
    async Task Serve()
    {
        while (!stop.IsCancellationRequested)
        {
            TcpClient client;
            try { client = await listener.AcceptTcpClientAsync(stop.Token); } catch { break; }
            using (client)
            try
            {
                using var stream = client.GetStream();
                using var reader = new StreamReader(stream, Encoding.ASCII, false, 1024, leaveOpen: true);
                var request = await reader.ReadLineAsync(stop.Token);
                if (request == null) continue;
                string? line;
                while ((line = await reader.ReadLineAsync(stop.Token)) is not null && line.Length != 0) { }
                var parts = request.Split(' ');
                var name = parts.Length > 1 ? parts[1].Split('?')[0].TrimStart('/') : "";
                var hasRedirect = Redirects.TryGetValue(name, out var redirectLocation);
                var status = hasRedirect ? 302 : Statuses.GetValueOrDefault(name, Files.ContainsKey(name) ? 200 : 404);
                var body = status == 200 ? Files[name] : [];
                var chunked = status == 200 && Chunked.Contains(name);
                var header = $"HTTP/1.1 {status} Test\r\nConnection: close\r\n" +
                    (status == 302 ? $"Location: {(hasRedirect ? redirectLocation : "http://example.com/")}\r\n" : "") +
                    (chunked ? "Transfer-Encoding: chunked\r\n" : $"Content-Length: {body.Length}\r\n") + "\r\n";
                await stream.WriteAsync(Encoding.ASCII.GetBytes(header), stop.Token);
                if (chunked) await stream.WriteAsync(Encoding.ASCII.GetBytes($"{body.Length:X}\r\n"), stop.Token);
                await stream.WriteAsync(body, stop.Token);
                if (chunked) await stream.WriteAsync(Encoding.ASCII.GetBytes("\r\n0\r\n\r\n"), stop.Token);
            }
            catch (Exception ex) when (ex is IOException or OperationCanceledException or ObjectDisposedException)
            {
                // Rejecting clients can close early, including the oversized chunked response test.
            }
        }
    }
    public void Dispose() { stop.Cancel(); listener.Stop(); }
}
