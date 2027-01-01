using System.Security.Cryptography;
using System.Text.Json;
using Velopack;
using Velopack.Logging;
using Velopack.Locators;
using Velopack.Sources;

namespace Capto.Update;

public enum UpdatePhase { Disabled, Idle, Checking, Available, Downloading, Ready, Applying, Error }
public sealed record UpdateStatus(UpdatePhase Phase, int Percent = 0, string? Version = null, string? Error = null);
public sealed record UpdateSettings(string SourceUrl, string? PublicKeyPem = null, bool LocalUnsignedTest = false,
    TimeSpan? Timeout = null);

/// <summary>UI-independent, single-operation update flow. Caller owns normal WPF shutdown.</summary>
public sealed class UpdateCoordinator : IDisposable
{
    private readonly UpdateSettings settings;
    private readonly SemaphoreSlim gate = new(1, 1);
    private readonly CancellationTokenSource lifetime = new();
    private volatile bool disposed;
    private UpdateManager? manager;
    private UpdateInfo? update;
    private VerifiedSource? source;
    private bool ready;
    private bool applying;
    public UpdateStatus Status { get; private set; } = new(UpdatePhase.Idle);
    public event Action<UpdateStatus>? StatusChanged;

    public UpdateCoordinator(UpdateSettings settings, string dataDirectory)
    {
        this.settings = settings;
        var data = Path.GetFullPath(dataDirectory);
        if (data.Split(Path.DirectorySeparatorChar).Any(part => part.Equals("current", StringComparison.OrdinalIgnoreCase)))
            throw new InvalidOperationException("Update data must live outside the replaceable current directory.");
        if (string.IsNullOrWhiteSpace(settings.SourceUrl)) Set(new(UpdatePhase.Disabled));
        else ValidateSettings(settings);
    }

    public static void InitializeVelopack() => VelopackApp.Build().Run();

    public static void ValidateSettings(UpdateSettings settings)
    {
        if (!Uri.TryCreate(settings.SourceUrl, UriKind.Absolute, out var uri) ||
            uri.UserInfo.Length > 0 || uri.Query.Length > 0 || uri.Fragment.Length > 0 ||
            (uri.Scheme != Uri.UriSchemeHttps &&
             !(settings.LocalUnsignedTest && uri.Scheme == Uri.UriSchemeHttp &&
               (uri.Host.Equals("localhost", StringComparison.OrdinalIgnoreCase) ||
                uri.Host == "127.0.0.1" || uri.Host == "[::1]"))))
            throw new InvalidOperationException("Update source must be HTTPS; HTTP is only allowed for explicit localhost testing.");
        if (!settings.LocalUnsignedTest && string.IsNullOrWhiteSpace(settings.PublicKeyPem))
            throw new InvalidOperationException("A release public key is required for production updates.");
        if (settings.LocalUnsignedTest && uri.Scheme != Uri.UriSchemeHttp)
            throw new InvalidOperationException("Unsigned test mode is restricted to localhost HTTP.");
    }

    public async Task<UpdateStatus> CheckAsync(CancellationToken cancellationToken = default)
    {
        ObjectDisposedException.ThrowIf(disposed, this);
        if (Status.Phase == UpdatePhase.Disabled) return Status;
        if (applying) throw new InvalidOperationException("Update is applying.");
        if (!await gate.WaitAsync(0, cancellationToken)) throw new InvalidOperationException("An update operation is already running.");
        try
        {
            using var linked = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken, lifetime.Token);
            var operationToken = linked.Token;
            ready = false; update = null;
            Set(new(UpdatePhase.Checking));
            source?.Dispose();
            source = await VerifiedSource.CreateAsync(settings, operationToken);
            manager = new UpdateManager(source, new UpdateOptions { ExplicitChannel = "win" });
            if (!manager.IsInstalled || !manager.IsPortable)
                throw new InvalidOperationException("Updates require a Velopack-installed portable build.");
            update = await manager.CheckForUpdatesAsync().WaitAsync(settings.Timeout ?? TimeSpan.FromSeconds(30), operationToken);
            Set(update is null ? new(UpdatePhase.Idle) : new(UpdatePhase.Available, Version: update.TargetFullRelease.Version.ToString()));
            return Status;
        }
        catch (Exception ex) { Set(new(UpdatePhase.Error, Error: ex.Message)); throw; }
        finally { gate.Release(); }
    }

    public async Task<UpdateStatus> DownloadAsync(CancellationToken cancellationToken = default)
    {
        ObjectDisposedException.ThrowIf(disposed, this);
        if (applying) throw new InvalidOperationException("Update is applying.");
        if (!await gate.WaitAsync(0, cancellationToken)) throw new InvalidOperationException("An update operation is already running.");
        try
        {
            if (manager is null || update is null || source is null) throw new InvalidOperationException("Check for an update first.");
            Set(new(UpdatePhase.Downloading, Version: update.TargetFullRelease.Version.ToString()));
            using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken, lifetime.Token);
            timeout.CancelAfter(settings.Timeout ?? TimeSpan.FromMinutes(10));
            await manager.DownloadUpdatesAsync(update, percent => Set(new(UpdatePhase.Downloading, Math.Clamp(percent, 0, 100), update.TargetFullRelease.Version.ToString())), timeout.Token);
            var asset = update.TargetFullRelease;
            string packagePath = Path.Combine(VelopackLocator.Current.PackagesDir ?? throw new InvalidOperationException("Packages directory unavailable."), asset.FileName);
            await source.VerifyFileAsync(asset.FileName, packagePath, timeout.Token);
            ready = true;
            Set(new(UpdatePhase.Ready, 100, asset.Version.ToString()));
            return Status;
        }
        catch (Exception ex) { ready = false; Set(new(UpdatePhase.Error, Error: ex.Message)); throw; }
        finally { gate.Release(); }
    }

    /// <summary>Returns false when saving was cancelled; successful call requests graceful app exit.</summary>
    public async Task<bool> ApplyAsync(Func<CancellationToken, Task<bool>> saveAllAndCheckpoint,
        Action requestNormalExit, CancellationToken cancellationToken = default)
    {
        ObjectDisposedException.ThrowIf(disposed, this);
        if (applying) throw new InvalidOperationException("Update is applying.");
        if (!await gate.WaitAsync(0, cancellationToken)) throw new InvalidOperationException("An update operation is already running.");
        var updaterLaunched = false;
        try
        {
            if (!ready || manager is null || update is null || source is null) throw new InvalidOperationException("No verified update is ready.");
            if (!await saveAllAndCheckpoint(cancellationToken)) return false;
            var asset = update.TargetFullRelease;
            await source.VerifyFileAsync(asset.FileName, Path.Combine(VelopackLocator.Current.PackagesDir ?? throw new InvalidOperationException("Packages directory unavailable."), asset.FileName), cancellationToken);
            // A portable build must be writable without elevation. Refuse before invoking updater.
            var root = VelopackLocator.Current.RootAppDir ?? throw new InvalidOperationException("Portable root unavailable.");
            var probe = Path.Combine(root, ".capto-update-write-probe-" + Guid.NewGuid().ToString("N"));
            using (new FileStream(probe, FileMode.CreateNew, FileAccess.Write, FileShare.None, 1, FileOptions.DeleteOnClose)) { }
            var current = VelopackLocator.Current.AppContentDir ?? throw new InvalidOperationException("Current application directory unavailable.");
            var currentProbe = Path.Combine(current, ".capto-update-write-probe-" + Guid.NewGuid().ToString("N"));
            using (new FileStream(currentProbe, FileMode.CreateNew, FileAccess.Write, FileShare.None, 1, FileOptions.DeleteOnClose)) { }
            applying = true;
            Set(new(UpdatePhase.Applying, 100, asset.Version.ToString()));
            // Unlike ApplyUpdatesAndRestart, this waits for the host's normal shutdown.
            manager.WaitExitThenApplyUpdates(asset, silent: false, restart: true);
            updaterLaunched = true;
            requestNormalExit();
            return true;
        }
        catch (Exception ex) { if (!updaterLaunched) applying = false; Set(new(UpdatePhase.Error, Error: ex.Message)); throw; }
        finally { gate.Release(); }
    }

    private void Set(UpdateStatus value) { Status = value; if (!disposed) StatusChanged?.Invoke(value); }
    // Closing may race an async finally/gate.Release. Keep the managed semaphore alive until process exit.
    public void Dispose() { if (disposed) return; disposed = true; lifetime.Cancel(); }
}

internal sealed class VerifiedSource : IUpdateSource, IDisposable
{
    private const int MaxRedirects = 5;
    private readonly Uri baseUri;
    private readonly HttpClient client;
    private readonly bool localUnsignedTest;
    private readonly Dictionary<string, string> hashes;
    private readonly VelopackAssetFeed feed;
    private readonly VelopackAsset[] assets;
    private VerifiedSource(Uri baseUri, HttpClient client, bool localUnsignedTest, Dictionary<string, string> hashes, VelopackAssetFeed feed)
    { this.baseUri = baseUri; this.client = client; this.localUnsignedTest = localUnsignedTest; this.hashes = hashes; this.feed = feed; this.assets = feed.Assets; }

    public static async Task<VerifiedSource> CreateAsync(UpdateSettings settings, CancellationToken token)
    {
        var uri = new Uri(settings.SourceUrl.TrimEnd('/') + "/");
        var client = new HttpClient(new HttpClientHandler { AllowAutoRedirect = false }) { Timeout = settings.Timeout ?? TimeSpan.FromSeconds(30) };
        try
        {
            var manifest = await GetBytes(client, new Uri(uri, "capto-manifest.json"), settings.LocalUnsignedTest, token);
            if (!settings.LocalUnsignedTest)
            {
                var sig = await GetBytes(client, new Uri(uri, "capto-manifest.sig"), settings.LocalUnsignedTest, token);
                using var rsa = RSA.Create();
                rsa.ImportFromPem(settings.PublicKeyPem);
                if (!rsa.VerifyData(manifest, sig, HashAlgorithmName.SHA256, RSASignaturePadding.Pss))
                    throw new CryptographicException("Release manifest signature is invalid.");
            }
            var hashes = JsonSerializer.Deserialize<Dictionary<string, string>>(manifest) ?? throw new InvalidDataException("Empty manifest.");
            var feed = await GetBytes(client, new Uri(uri, "releases.win.json"), settings.LocalUnsignedTest, token);
            Verify("releases.win.json", feed, hashes);
            var parsedFeed = VelopackAssetFeed.FromJson(System.Text.Encoding.UTF8.GetString(feed));
            var assets = parsedFeed.Assets;
            foreach (var asset in assets)
                if (!SafeName(asset.FileName) || !hashes.ContainsKey(asset.FileName))
                    throw new InvalidDataException("Feed references an unsigned or unsafe asset.");
            return new VerifiedSource(uri, client, settings.LocalUnsignedTest, hashes, parsedFeed);
        }
        catch { client.Dispose(); throw; }
    }

    public Task<VelopackAssetFeed> GetReleaseFeed(IVelopackLogger logger, string? appId, string channel, Guid? stagingId, VelopackAsset? latestLocalRelease)
        => Task.FromResult(feed);

    public async Task DownloadReleaseEntry(IVelopackLogger logger, VelopackAsset releaseEntry, string localFile,
        Action<int>? progress, CancellationToken cancelToken)
    {
        if (!assets.Any(a => a.FileName == releaseEntry.FileName && a.Version == releaseEntry.Version))
            throw new InvalidDataException("Release is absent from the signed feed.");
        if (!SafeName(releaseEntry.FileName) || !hashes.TryGetValue(releaseEntry.FileName, out var expected))
            throw new InvalidDataException("Release is absent from signed manifest.");
        var temp = localFile + ".verified-temp";
        try
        {
            using var response = await GetWithSafeRedirectsAsync(client, new Uri(baseUri, releaseEntry.FileName), localUnsignedTest, cancelToken);
            response.EnsureSuccessStatusCode();
            long? size = response.Content.Headers.ContentLength;
            if (size > 1024L * 1024 * 1024) throw new InvalidDataException("Package exceeds 1 GiB.");
            await using var input = await response.Content.ReadAsStreamAsync(cancelToken);
            await using (var output = File.Create(temp))
            {
            using var hash = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
            var buffer = new byte[128 * 1024]; long received = 0;
            while (true)
            {
                int count = await input.ReadAsync(buffer, cancelToken);
                if (count == 0) break;
                received += count;
                if (received > 1024L * 1024 * 1024) throw new InvalidDataException("Package exceeds 1 GiB.");
                hash.AppendData(buffer, 0, count);
                await output.WriteAsync(buffer.AsMemory(0, count), cancelToken);
                if (size > 0) progress?.Invoke((int)Math.Min(99, received * 100 / size.Value));
            }
            if (!Convert.ToHexString(hash.GetHashAndReset()).Equals(expected, StringComparison.OrdinalIgnoreCase))
                throw new CryptographicException("Package signature manifest hash mismatch.");
            await output.FlushAsync(cancelToken);
            } // close file handle before Windows rename
            File.Move(temp, localFile, true);
            progress?.Invoke(100);
        }
        finally { if (File.Exists(temp)) File.Delete(temp); }
    }

    public async Task VerifyFileAsync(string name, string path, CancellationToken token)
    {
        if (!SafeName(name) || !hashes.TryGetValue(name, out var expected)) throw new InvalidDataException("Package is absent from signed manifest.");
        await using var stream = File.OpenRead(path);
        var actual = Convert.ToHexString(await SHA256.HashDataAsync(stream, token));
        if (!actual.Equals(expected, StringComparison.OrdinalIgnoreCase)) throw new CryptographicException("Downloaded package hash mismatch.");
    }

    private static void Verify(string name, byte[] bytes, Dictionary<string, string> hashes)
    {
        if (!SafeName(name) || !hashes.TryGetValue(name, out var expected) || expected.Length != 64 ||
            !Convert.ToHexString(SHA256.HashData(bytes)).Equals(expected, StringComparison.OrdinalIgnoreCase))
            throw new CryptographicException($"Release file verification failed: {name}");
    }
    private static bool SafeName(string name) => name.Length > 0 && name.Length < 200 &&
        name == Path.GetFileName(name) && name != "." && name != ".." && !name.Contains("..") &&
        name.All(c => char.IsAsciiLetterOrDigit(c) || c is '.' or '-' or '_');
    private static bool IsLoopbackHost(string host) =>
        host.Equals("localhost", StringComparison.OrdinalIgnoreCase) || host == "127.0.0.1" || host == "[::1]";

    private static bool IsRedirect(System.Net.HttpStatusCode status) => status is
        System.Net.HttpStatusCode.MovedPermanently or
        System.Net.HttpStatusCode.Found or
        System.Net.HttpStatusCode.SeeOther or
        System.Net.HttpStatusCode.TemporaryRedirect or
        System.Net.HttpStatusCode.PermanentRedirect;

    private static async Task<HttpResponseMessage> GetWithSafeRedirectsAsync(
        HttpClient client, Uri url, bool localUnsignedTest, CancellationToken token)
    {
        var current = url;
        for (int hops = 0; hops <= MaxRedirects; hops++)
        {
            var response = await client.GetAsync(current, HttpCompletionOption.ResponseHeadersRead, token);
            if (!IsRedirect(response.StatusCode))
                return response;
            var location = response.Headers.Location;
            response.Dispose();
            if (location is null || hops == MaxRedirects)
                throw new HttpRequestException("Invalid or excessive redirects from update source.");
            var next = location.IsAbsoluteUri ? location : new Uri(current, location);
            if (next.UserInfo.Length > 0)
                throw new InvalidOperationException("Redirect URL must not contain credentials.");
            if (localUnsignedTest)
            {
                if (next.Scheme != Uri.UriSchemeHttp || !IsLoopbackHost(next.Host))
                    throw new InvalidOperationException("Local unsigned test redirects are restricted to localhost HTTP.");
            }
            else if (next.Scheme != Uri.UriSchemeHttps)
            {
                throw new InvalidOperationException("Production update redirects must remain on HTTPS.");
            }
            current = next;
        }
        throw new HttpRequestException("Too many redirects from update source.");
    }

    private static async Task<byte[]> GetBytes(HttpClient client, Uri url, bool localUnsignedTest, CancellationToken token)
    {
        using var response = await GetWithSafeRedirectsAsync(client, url, localUnsignedTest, token);
        response.EnsureSuccessStatusCode();
        const int max = 4 * 1024 * 1024;
        if (response.Content.Headers.ContentLength > max) throw new InvalidDataException("Metadata exceeds 4 MiB.");
        await using var stream = await response.Content.ReadAsStreamAsync(token);
        using var output = new MemoryStream();
        var buffer = new byte[8192];
        while (true)
        {
            var count = await stream.ReadAsync(buffer, token);
            if (count == 0) break;
            if (output.Length + count > max) throw new InvalidDataException("Metadata exceeds 4 MiB.");
            output.Write(buffer, 0, count);
        }
        return output.ToArray();
    }
    public void Dispose() => client.Dispose();
}
