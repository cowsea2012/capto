namespace Capto.Core;

// Pure policy shared by the WPF preference editor and startup integration.
public static class BackgroundDecisions
{
    public static string? ShortcutError(uint key, uint modifiers, IEnumerable<string> toolLetters)
    {
        const uint alt=1, control=2, shift=4, win=8;
        if ((modifiers & ~(alt|control|shift|win)) != 0 || (modifiers & (alt|control)) == 0)
            return "請至少選擇 Ctrl 或 Alt。";
        if ((modifiers & win) != 0) return "Windows 鍵組合保留給系統。";
        if (!(key is >= 0x41 and <= 0x5A || key is >= 0x30 and <= 0x39 || key is >= 0x70 and <= 0x7B))
            return "只支援英文字母、數字或 F1–F12。";
        if (modifiers == alt && key == 0x73) return "Alt+F4 是 Windows 關閉視窗快捷鍵。";
        if (modifiers == control && key is >= 0x41 and <= 0x5A)
            return "此 Ctrl 組合已用於編輯或檔案操作。";
        if (modifiers == (control|shift) && key is >= 0x41 and <= 0x5A)
            return "此 Ctrl+Shift 字母組合可能用於常見編輯操作。";
        if (modifiers == (control|alt) && toolLetters.Any(s=>s.Length==1 && char.ToUpperInvariant(s[0])==key))
            return "此組合已用於工具切換。";
        return null;
    }

    public static bool ShouldRepairMovedStartup(string? existing,string recorded,bool desired)
        => desired && !string.IsNullOrWhiteSpace(recorded)
            && string.Equals(existing,recorded,StringComparison.OrdinalIgnoreCase);
}
