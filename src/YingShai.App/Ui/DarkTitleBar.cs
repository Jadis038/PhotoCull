using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;

namespace YingShai.App.Ui;

/// <summary>
/// 启用 Windows 10/11 原生深色标题栏与深色标题背景（DWM API，纯视觉，零性能开销）。
/// 在旧版 Windows 上自动静默忽略，不影响启动。
/// </summary>
internal static class DarkTitleBar
{
    private const int DwmwaUseImmersiveDarkModeBefore20H1 = 19;
    private const int DwmwaUseImmersiveDarkMode = 20;
    private const int DwmwaBorderColor = 34;
    private const int DwmwaCaptionColor = 35;

    [DllImport("dwmapi.dll", PreserveSig = true)]
    private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);

    public static void Apply(Window window)
    {
        void ApplyCore()
        {
            try
            {
                var hwnd = new WindowInteropHelper(window).Handle;
                if (hwnd == IntPtr.Zero) return;
                int dark = 1;
                if (DwmSetWindowAttribute(hwnd, DwmwaUseImmersiveDarkMode, ref dark, sizeof(int)) != 0)
                    DwmSetWindowAttribute(hwnd, DwmwaUseImmersiveDarkModeBefore20H1, ref dark, sizeof(int));

                // Win11 标题栏颜色：#17171B（COLORREF 为 0x00BBGGRR）
                int captionColor = 0x001B1717;
                DwmSetWindowAttribute(hwnd, DwmwaCaptionColor, ref captionColor, sizeof(int));
                int borderColor = 0x00302828;
                DwmSetWindowAttribute(hwnd, DwmwaBorderColor, ref borderColor, sizeof(int));
            }
            catch { }
        }

        if (new WindowInteropHelper(window).Handle != IntPtr.Zero)
            ApplyCore();
        else
            window.SourceInitialized += (_, _) => ApplyCore();
    }
}
