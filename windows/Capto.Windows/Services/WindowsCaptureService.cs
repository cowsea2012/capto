using System.ComponentModel;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;

namespace Capto.Windows.Services;

public enum CaptureMode { Crosshair, FullScreen, Window }
public interface ICaptureService
{
    Task<byte[]?> CaptureAsync(CaptureMode mode, Window owner, CancellationToken ct = default);
}

/// <summary>Physical-pixel Win32 capture, with one-monitor region semantics matching macOS.</summary>
public sealed class WindowsCaptureService : ICaptureService
{
    public static bool Chinese { get; set; } = true;
    bool busy;
    Task<byte[]>? pendingWindowCapture;
    public async Task<byte[]?> CaptureAsync(CaptureMode mode, Window owner, CancellationToken ct = default)
    {
        if (busy) throw new InvalidOperationException("正在進行另一個速拍。");
        busy = true;
        var wasVisible=owner.IsVisible;
        var wasActive=owner.IsActive;
        var oldState=owner.WindowState;
        try
        {
            ct.ThrowIfCancellationRequested();
            if (mode == CaptureMode.Window)
            {
                if (pendingWindowCapture is { IsCompleted: false })
                    throw new IOException("上一個視窗仍未回應擷取。可以改用全螢幕／框選，或稍後再試。");
                var picker = new WindowPicker(owner);
                if (picker.ShowDialog() != true || picker.Selected == 0) return null;
                owner.Hide();
                await Task.Delay(180, ct);
                var selectedWindow = picker.Selected;
                // PrintWindow calls a foreign process and can block. Bound the user-facing wait;
                // a late completion only disposes its private GDI buffers, never opens a document.
                pendingWindowCapture = Task.Run(() => CaptureWindow(selectedWindow), ct);
                try { return await pendingWindowCapture.WaitAsync(TimeSpan.FromSeconds(8), ct); }
                catch (TimeoutException ex) { throw new IOException("視窗擷取逾時；目前文件未改動。請改用全螢幕／框選。", ex); }
            }
            owner.Hide();
            await Task.Delay(180, ct);
            if (mode == CaptureMode.FullScreen)
            {
                var displays = System.Windows.Forms.Screen.AllScreens.DistinctBy(s => s.Bounds).ToArray();
                var chosen = await SelectDisplay(displays, ct);
                if (chosen is not { } picked) return null;
                await Task.Delay(180, ct);
                return CaptureScreen(new Native.Rect
                {
                    Left = picked.Left,
                    Top = picked.Top,
                    Right = picked.Right,
                    Bottom = picked.Bottom
                });
            }
            var screens = System.Windows.Forms.Screen.AllScreens.Select(s => s.Bounds).Distinct().ToArray();
            return await SelectRegion(screens, r=>CaptureBitmap(new Native.Rect {
                Left=r.Left, Top=r.Top, Right=r.Right, Bottom=r.Bottom
            }), ct);
        }
        finally
        {
            busy = false;
            if(wasVisible){owner.Show();owner.WindowState=oldState;if(wasActive)owner.Activate();}
        }
    }
    // Freeze every physical display before showing any window. ShowDialog would
    // disable sibling overlays, so all screens share one completion instead.
    internal static async Task<byte[]?> SelectRegion(System.Drawing.Rectangle[] screens,
        Func<System.Drawing.Rectangle, BitmapSource> snapshot, CancellationToken ct)
    {
        var winner = await SelectOverlay(screens, snapshot, ct);
        return winner?.Selection is { } selection ? Encode(new CroppedBitmap(winner.Snapshot, selection)) : null;
    }
    internal static async Task<(string Device, System.Drawing.Rectangle Area)?> SelectRecordingRegion(CancellationToken ct)
    {
        var screens = System.Windows.Forms.Screen.AllScreens.DistinctBy(s => s.Bounds).ToArray();
        var winner = await SelectOverlay(screens.Select(s => s.Bounds).ToArray(), r => CaptureBitmap(new Native.Rect {
            Left=r.Left, Top=r.Top, Right=r.Right, Bottom=r.Bottom
        }), ct, recording:true);
        if (winner == null || ct.IsCancellationRequested) return null;
        var screen = screens.Single(s => s.Bounds == winner.DisplayBounds);
        if (!System.Windows.Forms.Screen.AllScreens.Any(s => s.DeviceName == screen.DeviceName && s.Bounds == screen.Bounds))
            throw new IOException("螢幕配置已變更，請重新框選。");
        return (screen.DeviceName, winner.RecordingArea);
    }
    internal static async Task<RegionOverlay?> SelectOverlay(System.Drawing.Rectangle[] screens,
        Func<System.Drawing.Rectangle, BitmapSource> snapshot, CancellationToken ct, bool recording = false)
    {
        if (screens.Length == 0) throw new IOException("找不到可擷取的螢幕。");
        var done = new TaskCompletionSource<RegionOverlay?>(TaskCreationOptions.RunContinuationsAsynchronously);
        var overlays = new List<RegionOverlay>();
        void Cancel() => done.TrySetResult(null);
        try
        {
            foreach (var screen in screens)
            {
                ct.ThrowIfCancellationRequested();
                var overlay = new RegionOverlay(screen, snapshot(screen), recording);
                overlay.Starting += () => {
                    foreach (var other in overlays) if (other != overlay) other.ResetSelection();
                };
                overlay.Completed += () => done.TrySetResult(overlay);
                overlay.Closed += (_,_) => Cancel();
                overlays.Add(overlay);
            }
            using var registration = ct.Register(Cancel);
            foreach (var overlay in overlays) overlay.Show();
            Native.GetCursorPos(out var point);
            var index = Array.FindIndex(screens,s=>s.Contains(point.X,point.Y));
            overlays[Math.Max(0,index)].Activate();
            return await done.Task;
        }
        finally
        {
            foreach (var overlay in overlays) if (overlay.IsVisible) overlay.Close();
        }
    }
    public static BitmapSource Decode(byte[] bytes)
    {
        using var stream = new MemoryStream(bytes);
        var image = BitmapDecoder.Create(stream, BitmapCreateOptions.PreservePixelFormat, BitmapCacheOption.OnLoad).Frames[0];
        image.Freeze();
        return image;
    }
    static byte[] Encode(BitmapSource bitmap)
    {
        using var stream = new MemoryStream();
        var encoder = new PngBitmapEncoder();
        encoder.Frames.Add(BitmapFrame.Create(bitmap)); encoder.Save(stream); return stream.ToArray();
    }
    static byte[] CaptureScreen(Native.Rect bounds) => Encode(CaptureBitmap(bounds));
    static BitmapSource CaptureBitmap(Native.Rect bounds)
    {
        var screen = Native.GetDC(0);
        if (screen == 0) throw Native.Error("無法取得螢幕擷取內容。");
        try { return ReadPixels(screen, bounds.Width, bounds.Height, hdc => Native.BitBlt(hdc, 0, 0, bounds.Width, bounds.Height, screen, bounds.Left, bounds.Top, 0x40CC0020)); }
        finally { Native.ReleaseDC(0, screen); }
    }
    static byte[] CaptureWindow(nint hwnd)
    {
        if (!Native.IsWindow(hwnd) || Native.IsIconic(hwnd)) throw new IOException("視窗已關閉或最小化，請重新選擇。");
        if (Native.GetWindowDisplayAffinity(hwnd, out var affinity) && affinity != 0) throw new IOException("此視窗禁止擷取。");
        if (!Native.GetWindowRect(hwnd, out var bounds)) throw Native.Error("無法讀取視窗範圍。");
        var screen = Native.GetDC(0);
        if (screen == 0) throw Native.Error("無法建立視窗擷取。");
        try
        {
            // PW_RENDERFULLCONTENT asks the window to render its pixels; no fallback to an unrelated screen rectangle.
            var frameImage = ReadPixels(screen, bounds.Width, bounds.Height, hdc => Native.PrintWindow(hwnd, hdc, 2), rejectBlank: true);
            // Remove invisible resize margins using DWM's physical extended frame rectangle.
            if (Native.DwmGetWindowAttribute(hwnd, 9, out Native.Rect frame, Marshal.SizeOf<Native.Rect>()) == 0)
            {
                var x = Math.Max(0, frame.Left - bounds.Left); var y = Math.Max(0, frame.Top - bounds.Top);
                var width = Math.Min(frame.Width, bounds.Width - x); var height = Math.Min(frame.Height, bounds.Height - y);
                if (width > 0 && height > 0) return Encode(new CroppedBitmap(frameImage, new Int32Rect(x, y, width, height)));
            }
            return Encode(frameImage);
        }
        finally { Native.ReleaseDC(0, screen); }
    }
    static BitmapSource ReadPixels(nint screen, int width, int height, Func<nint, bool> capture, bool rejectBlank = false)
    {
        if (width <= 0 || height <= 0 || width > 16000 || height > 16000 || (long)width * height > 40_000_000)
            throw new IOException("擷取超過支援的 40MP／16000 像素限制。");
        var memory = Native.CreateCompatibleDC(screen);
        if (memory == 0) throw Native.Error("無法配置擷取記憶體。");
        nint bitmap = 0, old = 0;
        try
        {
            var info = new Native.BitmapInfo { Header = new Native.BitmapInfoHeader {
                Size = (uint)Marshal.SizeOf<Native.BitmapInfoHeader>(), Width = width, Height = -height, Planes = 1, BitCount = 32 } };
            bitmap = Native.CreateDIBSection(screen, ref info, 0, out var pointer, 0, 0);
            if (bitmap == 0) throw Native.Error("無法配置擷取像素。");
            old = Native.SelectObject(memory, bitmap);
            if (!capture(memory)) throw Native.Error("此畫面無法擷取，可能受內容保護或應用程式不支援。請改用全螢幕或框選。");
            var pixels = new byte[checked(width * height * 4)]; Marshal.Copy(pointer, pixels, 0, pixels.Length);
            if (rejectBlank)
            {
                bool anyColor = false;
                for (int i = 0; i < pixels.Length && !anyColor; i += 4)
                    anyColor = pixels[i] != 0 || pixels[i + 1] != 0 || pixels[i + 2] != 0;
                if (!anyColor) throw new IOException("視窗只回傳全黑影像；未取代目前文件。請改用全螢幕或框選。");
            }
            // GDI's reserved alpha byte is undefined. Use opaque Bgr32, not an accidentally transparent image.
            var image = BitmapSource.Create(width, height, 96, 96, PixelFormats.Bgr32, null, pixels, width * 4);
            image.Freeze();
            return image;
        }
        finally
        {
            if (old != 0) Native.SelectObject(memory, old);
            if (bitmap != 0) Native.DeleteObject(bitmap);
            Native.DeleteDC(memory);
        }
    }

    internal static async Task<System.Drawing.Rectangle?> SelectDisplay(
        System.Windows.Forms.Screen[] screens, CancellationToken ct)
    {
        if (screens.Length == 0) throw new IOException("找不到可擷取的螢幕。");
        var done = new TaskCompletionSource<System.Drawing.Rectangle?>(TaskCreationOptions.RunContinuationsAsynchronously);
        var overlays = new List<DisplayHighlightOverlay>();
        var timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(35) };
        void Cancel() => done.TrySetResult(null);
        void SyncFromCursor()
        {
            if (done.Task.IsCompleted) return;
            Native.GetCursorPos(out var pt);
            var active = overlays.FirstOrDefault(o => o.DisplayBounds.Contains(pt.X, pt.Y)) ?? overlays[0];
            foreach (var o in overlays) o.SetHighlighted(o == active);
        }
        try
        {
            bool multi = screens.Length > 1;
            for (int i = 0; i < screens.Length; i++)
            {
                ct.ThrowIfCancellationRequested();
                var s = screens[i];
                var label = Chinese ? $"顯示器 {i + 1}" : $"Display {i + 1}";
                var overlay = new DisplayHighlightOverlay(s.Bounds, label, multi);
                overlay.Hovered += () => { foreach (var o in overlays) o.SetHighlighted(o == overlay); };
                overlay.Selected += () => done.TrySetResult(overlay.DisplayBounds);
                overlay.Cancelled += Cancel;
                overlay.Closed += (_, _) => Cancel();
                overlays.Add(overlay);
            }
            using var registration = ct.Register(Cancel);
            foreach (var o in overlays) o.Show();
            SyncFromCursor();
            timer.Tick += (_, _) => SyncFromCursor();
            timer.Start();
            return await done.Task;
        }
        finally
        {
            timer.Stop();
            foreach (var o in overlays) if (o.IsVisible) o.Close();
        }
    }

    sealed class DisplayHighlightOverlay : Window
    {
        public System.Drawing.Rectangle DisplayBounds { get; }
        readonly DisplayHighlightVisual visual;
        public event Action? Hovered, Selected, Cancelled;
        public DisplayHighlightOverlay(System.Drawing.Rectangle bounds, string label, bool multi)
        {
            DisplayBounds = bounds;
            ShowActivated = false;
            WindowStyle = WindowStyle.None;
            AllowsTransparency = true;
            Background = Brushes.Transparent;
            ResizeMode = ResizeMode.NoResize;
            ShowInTaskbar = false;
            Topmost = true;
            Cursor = Cursors.Hand;
            WindowStartupLocation = WindowStartupLocation.Manual;
            visual = new DisplayHighlightVisual(label, bounds.Width, bounds.Height, multi);
            Content = visual;
            void Place() => Native.SetWindowPos(new WindowInteropHelper(this).Handle, new nint(-1), bounds.Left, bounds.Top, bounds.Width, bounds.Height, 0x0010);
            SourceInitialized += (_, _) => Place();
            Loaded += (_, _) => Place();
            MouseEnter += (_, _) => Hovered?.Invoke();
            MouseMove += (_, _) => Hovered?.Invoke();
            MouseLeftButtonDown += (_, e) => { e.Handled = true; Selected?.Invoke(); };
            MouseRightButtonDown += (_, e) => { e.Handled = true; Cancelled?.Invoke(); };
            PreviewKeyDown += (_, e) =>
            {
                if (e.Key == Key.Escape) { e.Handled = true; Cancelled?.Invoke(); }
                else if (e.Key == Key.Enter) { e.Handled = true; Selected?.Invoke(); }
            };
        }
        public void SetHighlighted(bool value)
        {
            if (visual.Highlighted == value) return;
            visual.Highlighted = value;
            visual.InvalidateVisual();
            if (value) Activate();
        }
    }

    sealed class DisplayHighlightVisual(string label, int pixelWidth, int pixelHeight, bool multi) : FrameworkElement
    {
        public bool Highlighted { get; set; }
        protected override void OnRender(DrawingContext dc)
        {
            var rect = new Rect(0, 0, ActualWidth, ActualHeight);
            if (Highlighted)
            {
                var accent = Color.FromRgb(77, 163, 255);
                dc.DrawRectangle(new SolidColorBrush(Color.FromArgb(18, accent.R, accent.G, accent.B)), null, rect);
                dc.DrawRectangle(null, new Pen(new SolidColorBrush(accent), 6), new Rect(3, 3, Math.Max(0, ActualWidth - 6), Math.Max(0, ActualHeight - 6)));
                dc.DrawRectangle(null, new Pen(new SolidColorBrush(Color.FromArgb(115, 255, 255, 255)), 1), new Rect(7, 7, Math.Max(0, ActualWidth - 14), Math.Max(0, ActualHeight - 14)));
                var dpi = VisualTreeHelper.GetDpi(this).PixelsPerDip;
                var title = new FormattedText($"{label} · {pixelWidth} × {pixelHeight} px",
                    System.Globalization.CultureInfo.CurrentCulture, FlowDirection.LeftToRight,
                    new Typeface(new FontFamily("Microsoft JhengHei UI"), FontStyles.Normal, FontWeights.SemiBold, FontStretches.Normal),
                    15, new SolidColorBrush(Color.FromRgb(238, 242, 248)), dpi);
                var subText = multi
                    ? (Chinese ? "點擊擷取此螢幕 · 移動滑鼠切換螢幕 · Esc 取消" : "Click to capture this screen · Move pointer to switch · Esc to cancel")
                    : (Chinese ? "點擊擷取此螢幕 · Esc 取消" : "Click to capture this screen · Esc to cancel");
                var sub = new FormattedText(subText,
                    System.Globalization.CultureInfo.CurrentCulture, FlowDirection.LeftToRight,
                    new Typeface("Microsoft JhengHei UI"), 12, new SolidColorBrush(Color.FromRgb(163, 182, 207)), dpi);
                var pillW = Math.Max(title.Width, sub.Width) + 44;
                var pillH = title.Height + sub.Height + 26;
                var pill = new Rect((ActualWidth - pillW) / 2, 40, pillW, pillH);
                dc.DrawRoundedRectangle(new SolidColorBrush(Color.FromArgb(236, 23, 27, 34)), new Pen(new SolidColorBrush(accent), 1.5), pill, 13, 13);
                dc.DrawText(title, new Point(pill.X + (pill.Width - title.Width) / 2, pill.Y + 11));
                dc.DrawText(sub, new Point(pill.X + (pill.Width - sub.Width) / 2, pill.Y + 15 + title.Height));
            }
            else
            {
                dc.DrawRectangle(new SolidColorBrush(Color.FromArgb(84, 0, 0, 0)), null, rect);
            }
        }
    }

    static BitmapSource? TryCaptureWindowThumbnail(nint hwnd)
    {
        try
        {
            if (!Native.IsWindow(hwnd) || Native.IsIconic(hwnd)) return null;
            if (Native.GetWindowDisplayAffinity(hwnd, out var affinity) && affinity != 0) return null;
            if (!Native.GetWindowRect(hwnd, out var bounds) || bounds.Width <= 30 || bounds.Height <= 30) return null;
            var screen = Native.GetDC(0);
            if (screen == 0) return null;
            try
            {
                var full = ReadPixels(screen, bounds.Width, bounds.Height, hdc => Native.PrintWindow(hwnd, hdc, 2), rejectBlank: true);
                BitmapSource cropped = full;
                if (Native.DwmGetWindowAttribute(hwnd, 9, out Native.Rect frame, Marshal.SizeOf<Native.Rect>()) == 0)
                {
                    var x = Math.Max(0, frame.Left - bounds.Left);
                    var y = Math.Max(0, frame.Top - bounds.Top);
                    var width = Math.Min(frame.Width, bounds.Width - x);
                    var height = Math.Min(frame.Height, bounds.Height - y);
                    if (width > 0 && height > 0) cropped = new CroppedBitmap(full, new Int32Rect(x, y, width, height));
                }
                double ratio = Math.Min(440.0 / cropped.PixelWidth, 270.0 / cropped.PixelHeight);
                if (ratio < 1.0)
                {
                    var scaled = new TransformedBitmap(cropped, new ScaleTransform(ratio, ratio));
                    // Cache only the small preview, not a transform retaining the full desktop bitmap.
                    var preview = new CachedBitmap(scaled, BitmapCreateOptions.None, BitmapCacheOption.OnLoad);
                    preview.Freeze();
                    return preview;
                }
                cropped.Freeze();
                return cropped;
            }
            finally { Native.ReleaseDC(0, screen); }
        }
        catch { return null; }
    }

    internal static int MoveThumbnail(int index, int count, int columns, Key key)
    {
        if (index < 0 || index >= count || columns < 1) return -1;
        int delta = key switch { Key.Left => -1, Key.Right => 1, Key.Up => -columns, Key.Down => columns, _ => 0 };
        return Math.Clamp(index + delta, 0, count - 1);
    }

    sealed class WindowPicker : Window
    {
        readonly List<WindowEntry> allEntries = [];
        readonly WrapPanel grid = new() { Orientation = Orientation.Horizontal, Margin = new Thickness(16) };
        readonly Dictionary<nint, Border> cards = [];
        readonly Dictionary<nint, Image> thumbImages = [];
        readonly Dictionary<nint, BitmapSource> thumbCache = [];
        readonly TextBox searchBox = new();
        readonly TextBlock countLabel = new();
        readonly TextBlock footerSummary = new();
        readonly Button captureBtn = new();
        readonly CancellationTokenSource thumbCts = new();
        public nint Selected { get; private set; }

        public WindowPicker(Window owner)
        {
            Owner = owner;
            Title = Chinese ? "選擇要速拍的視窗" : "Select a window";
            Width = Math.Min(920, SystemParameters.WorkArea.Width);
            Height = Math.Min(620, SystemParameters.WorkArea.Height);
            WindowStartupLocation = WindowStartupLocation.CenterScreen;
            Background = new SolidColorBrush(Color.FromRgb(20, 24, 32));
            Foreground = new SolidColorBrush(Color.FromRgb(238, 242, 248));

            Native.EnumWindows((hwnd, _) =>
            {
                Native.GetWindowThreadProcessId(hwnd, out var pid);
                if (pid == Environment.ProcessId || !Native.IsWindowVisible(hwnd) || Native.IsIconic(hwnd)) return true;
                if (Native.DwmGetWindowAttributeInt(hwnd, 14, out var cloaked, sizeof(int)) == 0 && cloaked != 0) return true;
                var titleBuf = new StringBuilder(512);
                Native.GetWindowText(hwnd, titleBuf, titleBuf.Capacity);
                if (titleBuf.Length == 0) return true;
                if (!Native.GetWindowRect(hwnd, out var rect) || rect.Width <= 30 || rect.Height <= 30) return true;
                string procName = "";
                try { procName = System.Diagnostics.Process.GetProcessById((int)pid).ProcessName; } catch { }
                allEntries.Add(new WindowEntry(hwnd, string.IsNullOrWhiteSpace(procName) ? "App" : procName, titleBuf.ToString(), rect.Width, rect.Height));
                return true;
            }, 0);

            if (allEntries.Count > 0) Selected = allEntries[0].Handle;

            var root = new DockPanel();

            // Header
            var header = new Border
            {
                Background = new SolidColorBrush(Color.FromRgb(33, 38, 47)),
                BorderBrush = new SolidColorBrush(Color.FromRgb(48, 56, 70)),
                BorderThickness = new Thickness(0, 0, 0, 1),
                Padding = new Thickness(18, 12, 18, 12)
            };
            var headerRow = new DockPanel();
            var titleBlock = new TextBlock
            {
                Text = Chinese ? "選擇要速拍的視窗" : "Select Window",
                FontSize = 15,
                FontWeight = FontWeights.Bold,
                VerticalAlignment = VerticalAlignment.Center
            };
            countLabel.Foreground = new SolidColorBrush(Color.FromRgb(143, 184, 242));
            countLabel.FontSize = 12;
            countLabel.Margin = new Thickness(10, 0, 0, 0);
            countLabel.VerticalAlignment = VerticalAlignment.Center;

            searchBox.Width = 240;
            searchBox.Height = 28;
            searchBox.Padding = new Thickness(8, 4, 8, 4);
            searchBox.Background = new SolidColorBrush(Color.FromRgb(19, 23, 31));
            searchBox.Foreground = new SolidColorBrush(Color.FromRgb(238, 242, 248));
            searchBox.BorderBrush = new SolidColorBrush(Color.FromRgb(56, 66, 84));
            searchBox.CaretBrush = Brushes.White;
            searchBox.ToolTip = Chinese ? "搜尋 App 或視窗名稱" : "Search app or window title";
            searchBox.TextChanged += (_, _) => RebuildGrid();
            DockPanel.SetDock(searchBox, Dock.Right);

            headerRow.Children.Add(searchBox);
            headerRow.Children.Add(titleBlock);
            headerRow.Children.Add(countLabel);
            header.Child = headerRow;
            DockPanel.SetDock(header, Dock.Top);
            root.Children.Add(header);

            // Footer
            var footer = new Border
            {
                Background = new SolidColorBrush(Color.FromRgb(33, 38, 47)),
                BorderBrush = new SolidColorBrush(Color.FromRgb(48, 56, 70)),
                BorderThickness = new Thickness(0, 1, 0, 0),
                Padding = new Thickness(18, 12, 18, 12)
            };
            var footerRow = new DockPanel();
            captureBtn.Content = Chinese ? "擷取視窗" : "Capture Window";
            captureBtn.Padding = new Thickness(16, 6, 16, 6);
            captureBtn.Margin = new Thickness(8, 0, 0, 0);
            captureBtn.Background = new SolidColorBrush(Color.FromRgb(77, 163, 255));
            captureBtn.Foreground = new SolidColorBrush(Color.FromRgb(8, 24, 43));
            captureBtn.FontWeight = FontWeights.Bold;
            captureBtn.BorderThickness = new Thickness(0);
            captureBtn.Click += (_, _) => { if (Selected != 0) DialogResult = true; };

            var cancelBtn = new Button
            {
                Content = Chinese ? "取消" : "Cancel",
                Padding = new Thickness(14, 6, 14, 6),
                Background = new SolidColorBrush(Color.FromRgb(40, 47, 59)),
                Foreground = new SolidColorBrush(Color.FromRgb(230, 236, 245)),
                BorderBrush = new SolidColorBrush(Color.FromRgb(58, 68, 84))
            };
            cancelBtn.Click += (_, _) => Close();

            DockPanel.SetDock(captureBtn, Dock.Right);
            DockPanel.SetDock(cancelBtn, Dock.Right);
            footerSummary.Foreground = new SolidColorBrush(Color.FromRgb(152, 165, 184));
            footerSummary.FontSize = 12;
            footerSummary.TextTrimming = TextTrimming.CharacterEllipsis;
            footerSummary.VerticalAlignment = VerticalAlignment.Center;
            footerRow.Children.Add(captureBtn);
            footerRow.Children.Add(cancelBtn);
            footerRow.Children.Add(footerSummary);
            footer.Child = footerRow;
            DockPanel.SetDock(footer, Dock.Bottom);
            root.Children.Add(footer);

            // Scrollable 3-column thumbnail grid
            var scroller = new ScrollViewer
            {
                VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
                HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
                Content = grid
            };
            root.Children.Add(scroller);
            Content = root;

            RebuildGrid();
            Loaded += (_, _) => StartThumbnails();
            Closed += (_, _) => thumbCts.Cancel();
            PreviewKeyDown += (_, e) =>
            {
                if (e.Key == Key.Escape) { e.Handled = true; Close(); }
                else if (e.Key == Key.Enter && Selected != 0) { e.Handled = true; DialogResult = true; }
                else if (!searchBox.IsKeyboardFocusWithin && e.Key is Key.Left or Key.Right or Key.Up or Key.Down
                         && cards.TryGetValue(Selected, out var current))
                {
                    var columns = Math.Max(1, (int)(grid.ActualWidth / (current.Width + current.Margin.Right)));
                    var next = MoveThumbnail(grid.Children.IndexOf(current), grid.Children.Count, columns, e.Key);
                    if (next < 0) return;
                    var card = (Border)grid.Children[next];
                    Select((nint)card.Tag);
                    card.BringIntoView();
                    e.Handled = true;
                }
            };
        }

        void StartThumbnails()
        {
            var token = thumbCts.Token;
            var handles = allEntries.Select(e => e.Handle).ToArray();
            _ = Task.Run(() =>
            {
                Parallel.ForEach(handles, new ParallelOptions { MaxDegreeOfParallelism = 4, CancellationToken = token }, hwnd =>
                {
                    if (token.IsCancellationRequested) return;
                    var img = TryCaptureWindowThumbnail(hwnd);
                    if (img == null || token.IsCancellationRequested) return;
                    Dispatcher.BeginInvoke(() =>
                    {
                        thumbCache[hwnd] = img;
                        if (thumbImages.TryGetValue(hwnd, out var target)) target.Source = img;
                    });
                });
            }, token);
        }

        void RebuildGrid()
        {
            grid.Children.Clear();
            cards.Clear();
            thumbImages.Clear();
            var q = (searchBox.Text ?? "").Trim();
            var items = string.IsNullOrEmpty(q)
                ? allEntries
                : allEntries.Where(e => e.AppName.Contains(q, StringComparison.OrdinalIgnoreCase) || e.Title.Contains(q, StringComparison.OrdinalIgnoreCase)).ToList();

            if (!items.Any(i => i.Handle == Selected)) Selected = items.FirstOrDefault()?.Handle ?? 0;
            countLabel.Text = Chinese ? $"{items.Count} 個視窗" : $"{items.Count} windows";

            foreach (var entry in items)
            {
                var card = new Border
                {
                    Tag = entry.Handle,
                    Focusable = true,
                    Width = 264,
                    Height = 198,
                    Margin = new Thickness(0, 0, 14, 14),
                    CornerRadius = new CornerRadius(11),
                    Padding = new Thickness(10),
                    Cursor = Cursors.Hand
                };
                var stack = new StackPanel();
                var stage = new Border
                {
                    Height = 132,
                    CornerRadius = new CornerRadius(8),
                    Background = new SolidColorBrush(Color.FromRgb(14, 17, 22)),
                    ClipToBounds = true
                };
                var img = new Image { Stretch = Stretch.Uniform, Margin = new Thickness(4) };
                if (thumbCache.TryGetValue(entry.Handle, out var cached)) img.Source = cached;
                thumbImages[entry.Handle] = img;
                stage.Child = img;
                stack.Children.Add(stage);

                var topRow = new DockPanel { Margin = new Thickness(0, 8, 0, 0) };
                var dim = new TextBlock
                {
                    Text = $"{entry.Width} × {entry.Height}",
                    FontSize = 10.5,
                    Foreground = new SolidColorBrush(Color.FromRgb(140, 154, 175)),
                    VerticalAlignment = VerticalAlignment.Center
                };
                DockPanel.SetDock(dim, Dock.Right);
                var app = new TextBlock
                {
                    Text = entry.AppName,
                    FontSize = 12.5,
                    FontWeight = FontWeights.SemiBold,
                    Foreground = new SolidColorBrush(Color.FromRgb(238, 242, 248)),
                    TextTrimming = TextTrimming.CharacterEllipsis
                };
                topRow.Children.Add(dim);
                topRow.Children.Add(app);
                stack.Children.Add(topRow);

                stack.Children.Add(new TextBlock
                {
                    Text = entry.Title,
                    FontSize = 11.5,
                    Foreground = new SolidColorBrush(Color.FromRgb(152, 165, 184)),
                    TextTrimming = TextTrimming.CharacterEllipsis,
                    Margin = new Thickness(0, 2, 0, 0)
                });
                card.Child = stack;
                card.MouseLeftButtonDown += (_, e) =>
                {
                    card.Focus();
                    Select(entry.Handle);
                    if (e.ClickCount >= 2 && Selected != 0) DialogResult = true;
                };
                card.MouseEnter += (_, _) => ApplyCardStyle(entry.Handle, hovered: true);
                card.MouseLeave += (_, _) => ApplyCardStyle(entry.Handle, hovered: false);
                cards[entry.Handle] = card;
                ApplyCardStyle(entry.Handle, hovered: false);
                grid.Children.Add(card);
            }
            UpdateFooter(items);
        }

        void Select(nint handle)
        {
            var prev = Selected;
            Selected = handle;
            if (prev != 0) ApplyCardStyle(prev, hovered: false);
            ApplyCardStyle(handle, hovered: false);
            UpdateFooter(allEntries);
        }

        void ApplyCardStyle(nint handle, bool hovered)
        {
            if (!cards.TryGetValue(handle, out var card)) return;
            bool selected = handle == Selected;
            card.Background = new SolidColorBrush(selected
                ? Color.FromRgb(29, 51, 80)
                : hovered ? Color.FromRgb(40, 48, 62) : Color.FromRgb(32, 37, 46));
            card.BorderBrush = new SolidColorBrush(selected
                ? Color.FromRgb(77, 163, 255)
                : hovered ? Color.FromRgb(81, 97, 120) : Color.FromRgb(48, 56, 70));
            card.BorderThickness = new Thickness(selected ? 2 : 1);
        }

        void UpdateFooter(IReadOnlyList<WindowEntry> entries)
        {
            var active = entries.FirstOrDefault(e => e.Handle == Selected);
            footerSummary.Text = active != null
                ? $"{active.AppName} — {active.Title}  ({active.Width} × {active.Height})"
                : (Chinese ? "點兩下縮圖或按 Enter 直接擷取" : "Double-click a thumbnail or press Enter to capture");
            captureBtn.IsEnabled = Selected != 0;
        }
    }
    sealed record WindowEntry(nint Handle, string AppName, string Title, int Width, int Height);

    internal sealed class RegionOverlay : Window
    {
        readonly System.Drawing.Rectangle bounds;
        readonly RegionVisual surface;
        RegionSelectionGesture gesture=new();
        public BitmapSource Snapshot { get; }
        public event Action? Starting, Completed;
        public void ResetSelection() {
            gesture=new();
            surface.Selection=null;
            surface.InvalidateVisual();
        }
        public Int32Rect? Selection { get; private set; }
        public System.Drawing.Rectangle DisplayBounds => bounds;
        public System.Drawing.Rectangle RecordingArea => Selection is { } r
            ? new(r.X, r.Y, r.Width & ~1, r.Height & ~1)
            : throw new InvalidOperationException("尚未選取錄影範圍");
        public RegionOverlay(System.Drawing.Rectangle bounds, BitmapSource image, bool recording = false)
        {
            this.bounds = bounds; Snapshot = image; ShowActivated=false;
            WindowStyle = WindowStyle.None; ResizeMode = ResizeMode.NoResize; ShowInTaskbar = false; Topmost = true;
            Background = Brushes.Black; Cursor = Cursors.Cross; WindowStartupLocation = WindowStartupLocation.Manual;
            surface = new RegionVisual(image, recording); Content = surface;
            if (recording) {
                Title = "Capto · 框選錄影區域";
                MouseRightButtonDown += (_, e) => { e.Handled = true; Close(); };
            }
            void Place() => Native.SetWindowPos(new WindowInteropHelper(this).Handle, new nint(-1), bounds.Left, bounds.Top, bounds.Width, bounds.Height, 0x0010);
            SourceInitialized += (_, _) => Place();
            Loaded += (_, _) => Place();
            PreviewKeyDown += (_, e) => { if (e.Key == Key.Escape) { e.Handled = true; Close(); } };
            MouseLeftButtonDown += (_, e) =>
            {
                Begin(Position());
                e.Handled=true;
            };
            MouseMove += (_, e) =>
            {
                if (gesture.Start is not { } first) return;
                surface.Selection = new Rect(new System.Windows.Point(first.X,first.Y), Position()); surface.InvalidateVisual();
            };
            MouseLeftButtonUp += (_, e) =>
            {
                End(Position());
                e.Handled=true;
            };
        }
        internal void Begin(Point point)
        {
            Starting?.Invoke();
            if (gesture.MouseDown(new(point.X,point.Y))) { Finish(point); return; }
            surface.Selection = new Rect(point,point);
            CaptureMouse();
        }
        internal void End(Point end)
        {
            var complete=gesture.MouseUp(new(end.X,end.Y));
            ReleaseMouseCapture();
            if(complete) Finish(end);
        }
        System.Windows.Point Position()
        {
            Native.GetCursorPos(out var p);
            return Local(p.X,p.Y);
        }
        internal Point Local(int x,int y)
        {
            return new(Math.Clamp(x - bounds.Left, 0, bounds.Width), Math.Clamp(y - bounds.Top, 0, bounds.Height));
        }
        void Finish(System.Windows.Point end)
        {
            if (gesture.Start is not { } first) return;
            var rect = new Rect(new System.Windows.Point(first.X,first.Y), end);
            int x = (int)Math.Floor(rect.X), y = (int)Math.Floor(rect.Y);
            int w = Math.Min(bounds.Width - x, (int)Math.Ceiling(rect.Width));
            int h = Math.Min(bounds.Height - y, (int)Math.Ceiling(rect.Height));
            if (w < 2 || h < 2) return;
            Selection = new Int32Rect(x, y, w, h); Completed?.Invoke();
        }
    }
    sealed class RegionVisual(BitmapSource image, bool recording) : FrameworkElement
    {
        public Rect? Selection { get; set; }
        protected override void OnRender(DrawingContext dc)
        {
            var scaleX = ActualWidth / image.PixelWidth; var scaleY = ActualHeight / image.PixelHeight;
            dc.DrawImage(image, new Rect(0, 0, ActualWidth, ActualHeight));
            dc.DrawRectangle(new SolidColorBrush(Color.FromArgb(95, 0, 0, 0)), null, new Rect(0, 0, ActualWidth, ActualHeight));
            if (recording && Selection == null)
            {
                var hint = new FormattedText(Chinese?"拖曳框選錄影區域    ·    Esc 或右鍵取消":"Drag to record an area    ·    Esc or right-click to cancel", System.Globalization.CultureInfo.CurrentCulture,
                    FlowDirection.LeftToRight, new Typeface("Microsoft JhengHei UI"), 15, Brushes.White, VisualTreeHelper.GetDpi(this).PixelsPerDip);
                var x = Math.Max(12, (ActualWidth - hint.Width) / 2);
                dc.DrawRoundedRectangle(new SolidColorBrush(Color.FromRgb(32,35,40)), null, new Rect(x-12,14,hint.Width+24,hint.Height+16),8,8);
                dc.DrawText(hint,new Point(x,22));
            }
            if (Selection is { } physical)
            {
                var region = new Rect(physical.X * scaleX, physical.Y * scaleY, physical.Width * scaleX, physical.Height * scaleY);
                dc.PushClip(new RectangleGeometry(region)); dc.DrawImage(image, new Rect(0, 0, ActualWidth, ActualHeight)); dc.Pop();
                dc.DrawRectangle(null, new Pen(Brushes.White, 1), region);
                int Dimension(double value) => recording ? (int)value & ~1 : (int)Math.Round(value);
                var text = new FormattedText($"{Dimension(physical.Width)} × {Dimension(physical.Height)}  •  Esc {(Chinese?"取消":"to cancel")}", System.Globalization.CultureInfo.CurrentCulture, FlowDirection.LeftToRight,
                    new Typeface("Microsoft JhengHei UI"), 14, Brushes.White, VisualTreeHelper.GetDpi(this).PixelsPerDip);
                var position = new System.Windows.Point(Math.Clamp(region.Left, 0, Math.Max(0, ActualWidth - text.Width - 12)), Math.Clamp(region.Bottom + 8, 0, Math.Max(0, ActualHeight - text.Height - 10)));
                dc.DrawRectangle(Brushes.Black, null, new Rect(position.X - 4, position.Y - 2, text.Width + 8, text.Height + 4)); dc.DrawText(text, position);
            }
        }
    }

    static class Native
    {
        [StructLayout(LayoutKind.Sequential)] public struct Rect { public int Left, Top, Right, Bottom; public readonly int Width => Right - Left; public readonly int Height => Bottom - Top; }
        [StructLayout(LayoutKind.Sequential)] public struct Point { public int X, Y; }
        [StructLayout(LayoutKind.Sequential)] public struct MonitorInfo { public int Size; public Rect Monitor, Work; public uint Flags; }
        [StructLayout(LayoutKind.Sequential)] public struct BitmapInfoHeader { public uint Size; public int Width, Height; public ushort Planes, BitCount; public uint Compression, SizeImage; public int XPelsPerMeter, YPelsPerMeter; public uint ClrUsed, ClrImportant; }
        [StructLayout(LayoutKind.Sequential)] public struct BitmapInfo { public BitmapInfoHeader Header; public uint Color; }
        public delegate bool EnumProc(nint hwnd, nint param);
        public static Exception Error(string message) => new IOException(message, new Win32Exception(Marshal.GetLastWin32Error()));
        [DllImport("user32.dll")] public static extern bool GetCursorPos(out Point point);
        [DllImport("user32.dll")] public static extern nint MonitorFromPoint(Point point, uint flags);
        [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)] public static extern bool GetMonitorInfo(nint monitor, ref MonitorInfo info);
        [DllImport("user32.dll")] public static extern nint GetDC(nint hwnd);
        [DllImport("user32.dll")] public static extern int ReleaseDC(nint hwnd, nint dc);
        [DllImport("gdi32.dll", SetLastError = true)] public static extern nint CreateCompatibleDC(nint dc);
        [DllImport("gdi32.dll", SetLastError = true)] public static extern nint CreateDIBSection(nint dc, ref BitmapInfo info, uint usage, out nint bits, nint section, uint offset);
        [DllImport("gdi32.dll")] public static extern nint SelectObject(nint dc, nint obj);
        [DllImport("gdi32.dll")] public static extern bool DeleteObject(nint obj);
        [DllImport("gdi32.dll")] public static extern bool DeleteDC(nint dc);
        [DllImport("gdi32.dll", SetLastError = true)] public static extern bool BitBlt(nint dst, int x, int y, int width, int height, nint src, int sx, int sy, uint operation);
        [DllImport("user32.dll", SetLastError = true)] public static extern bool PrintWindow(nint hwnd, nint dc, uint flags);
        [DllImport("user32.dll")] public static extern bool GetWindowRect(nint hwnd, out Rect rect);
        [DllImport("user32.dll")] public static extern bool GetWindowDisplayAffinity(nint hwnd, out uint affinity);
        [DllImport("user32.dll")] public static extern bool IsWindow(nint hwnd);
        [DllImport("user32.dll")] public static extern bool IsIconic(nint hwnd);
        [DllImport("user32.dll")] public static extern bool IsWindowVisible(nint hwnd);
        [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc callback, nint param);
        [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(nint hwnd, out uint pid);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(nint hwnd, StringBuilder text, int size);
        [DllImport("user32.dll")] public static extern bool SetWindowPos(nint hwnd, nint after, int x, int y, int width, int height, uint flags);
        [DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(nint hwnd, int attr, out Rect value, int size);
        [DllImport("dwmapi.dll", EntryPoint = "DwmGetWindowAttribute")] public static extern int DwmGetWindowAttributeInt(nint hwnd, int attr, out int value, int size);
    }
}
