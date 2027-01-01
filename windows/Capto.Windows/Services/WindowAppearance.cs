using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;

namespace Capto.Windows.Services;

internal static class WindowAppearance
{
    // Keep the system title bar, resize borders and snap controls; request dark chrome.
    public static void UseDarkTitleBar(Window window)
    {
        var enabled=1;
        _=DwmSetWindowAttribute(new WindowInteropHelper(window).Handle,20,ref enabled,sizeof(int));
    }
    [DllImport("dwmapi.dll")]
    private static extern int DwmSetWindowAttribute(IntPtr window,int attribute,ref int value,int size);
}
