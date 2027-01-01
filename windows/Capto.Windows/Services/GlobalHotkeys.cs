using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;
using Capto.Core;

namespace Capto.Windows.Services;

[Flags]
public enum HotkeyModifiers : uint { Alt = 1, Control = 2, Shift = 4, Windows = 8 }
public sealed record HotkeyBinding(int Id, uint VirtualKey, HotkeyModifiers Modifiers);

/// <summary>Stages user-selected shortcuts before retiring the current registration.</summary>
public sealed class GlobalHotkeys : IDisposable
{
    readonly HwndSource source;
    readonly Action<int> invoked;
    readonly StagedHotkeySet registrations;
    public GlobalHotkeys(Window owner, Action<int> invoked)
    {
        var handle = new WindowInteropHelper(owner).EnsureHandle();
        source = HwndSource.FromHwnd(handle) ?? throw new InvalidOperationException("找不到視窗快捷鍵接收器。");
        this.invoked = invoked;
        registrations=new StagedHotkeySet((nativeId,binding)=>{
            if(!RegisterHotKey(source.Handle,nativeId,binding.Modifiers|0x4000,binding.VirtualKey))
                throw new Win32Exception(Marshal.GetLastWin32Error());
        },nativeId=>UnregisterHotKey(source.Handle,nativeId));
        source.AddHook(Hook);
    }
    public void Replace(IEnumerable<HotkeyBinding> bindings)
    {
        try{registrations.Replace(bindings.Select(x=>new ShortcutRegistration(x.Id,x.VirtualKey,(uint)x.Modifiers)));}
        catch(Win32Exception conflict){throw new InvalidOperationException("快捷鍵被其他程式使用，已保留原設定。",conflict);}
    }
    nint Hook(nint hwnd, int message, nint wParam, nint lParam, ref bool handled)
    {
        if (message == 0x0312 && registrations.Resolve((int)wParam) is { } logicalId) { handled = true; invoked(logicalId); }
        return 0;
    }
    public void Dispose() { registrations.Clear(); source.RemoveHook(Hook); }
    [DllImport("user32.dll", SetLastError = true)] static extern bool RegisterHotKey(nint hwnd, int id, uint modifiers, uint key);
    [DllImport("user32.dll")] static extern bool UnregisterHotKey(nint hwnd, int id);
}
