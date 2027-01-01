using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace Capto.Update;

public sealed record ReleaseUpdateConfiguration(UpdateSettings Settings, string? ManualDownloadUrl);

/// <summary>Trust only embedded release settings. An explicit local opt-out is still supported.</summary>
public static class ReleaseUpdateSettingsLoader
{
    public static ReleaseUpdateConfiguration Load(string dataDirectory, Stream packagedSettings, Stream packagedPublicKey)
    {
        var overridePath = Path.Combine(dataDirectory, "update-settings.json");
        if (File.Exists(overridePath))
        {
            var json = File.ReadAllText(overridePath);
            using var document = JsonDocument.Parse(json);
            var root = document.RootElement;
            if (root.ValueKind != JsonValueKind.Object ||
                !root.TryGetProperty("sourceUrl", out var source) ||
                source.ValueKind != JsonValueKind.String || source.GetString() != "")
                throw new InvalidDataException("正式版僅接受停用更新的設定。");
            var local = Parse(json);
            if (local.Settings.LocalUnsignedTest || !string.IsNullOrEmpty(local.Settings.PublicKeyPem) ||
                local.ManualDownloadUrl is not null)
                throw new InvalidDataException("正式版禁止覆蓋更新公鑰或下載網址。");
            return local;
        }

        using var settingsReader = new StreamReader(packagedSettings, Encoding.UTF8, true, 1024, true);
        using var keyReader = new StreamReader(packagedPublicKey, Encoding.UTF8, true, 1024, true);
        var packaged = Parse(settingsReader.ReadToEnd(), keyReader.ReadToEnd());
        if (packaged.Settings.LocalUnsignedTest)
            throw new InvalidDataException("正式版禁止未簽署更新。");
        return packaged;
    }

    public static ReleaseUpdateConfiguration Parse(string json, string? packagedPublicKey = null)
    {
        using var document = JsonDocument.Parse(json);
        var root = document.RootElement;
        if (root.ValueKind != JsonValueKind.Object)
            throw new InvalidDataException("更新設定必須是 JSON 物件。");
        var names = new HashSet<string>(StringComparer.Ordinal);
        foreach (var property in root.EnumerateObject())
            if (!names.Add(property.Name))
                throw new InvalidDataException($"更新設定 {property.Name} 重複。");

        string ReadString(string name)
        {
            if (!root.TryGetProperty(name, out var value)) return "";
            if (value.ValueKind != JsonValueKind.String)
                throw new InvalidDataException($"更新設定 {name} 必須是字串。");
            return value.GetString() ?? "";
        }
        bool ReadBool(string name)
        {
            if (!root.TryGetProperty(name, out var value)) return false;
            if (value.ValueKind is not (JsonValueKind.True or JsonValueKind.False))
                throw new InvalidDataException($"更新設定 {name} 必須是布林值。");
            return value.GetBoolean();
        }

        var seconds = 600;
        if (root.TryGetProperty("timeoutSeconds", out var timeout))
        {
            if (timeout.ValueKind != JsonValueKind.Number || !timeout.TryGetInt32(out seconds))
                throw new InvalidDataException("更新設定 timeoutSeconds 必須是整數。");
        }

        var source = ReadString("sourceUrl");
        var key = packagedPublicKey ?? ReadString("publicKeyPem");
        var settings = new UpdateSettings(source, key, ReadBool("localUnsignedTest"),
            TimeSpan.FromSeconds(Math.Clamp(seconds, 5, 3600)));
        if (!string.IsNullOrWhiteSpace(source))
        {
            UpdateCoordinator.ValidateSettings(settings);
            if (!settings.LocalUnsignedTest)
            {
                if (!key.TrimStart().StartsWith("-----BEGIN PUBLIC KEY-----", StringComparison.Ordinal))
                    throw new InvalidDataException("正式更新需要 RSA 公鑰 PEM。");
                using var rsa = RSA.Create();
                rsa.ImportFromPem(key);
            }
        }

        var manual = ReadString("manualDownloadUrl");
        if (string.IsNullOrWhiteSpace(manual)) return new(settings, null);
        if (!Uri.TryCreate(manual, UriKind.Absolute, out var url) ||
            url.Scheme != Uri.UriSchemeHttps || url.UserInfo.Length > 0)
            throw new InvalidDataException("手動下載網址必須是 HTTPS URL。");
        return new(settings, url.AbsoluteUri);
    }
}
