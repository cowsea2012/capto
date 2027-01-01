// Owned by the bridge dispatcher. Keep the picker lifetime separate from the
// movie lifetime: reopening cancels a pending selection, never a live recording.
internal sealed class CaptureVisibility(Action<CaptureVisibility.Mode> show)
{
    internal enum Mode { Hide, ShowWithoutActivation, Minimize, Restore }
    bool restore;
    CancellationTokenSource? picker;
    public CancellationToken Begin(bool visible, bool recording)
    {
        restore = visible;
        if (recording) picker = new CancellationTokenSource();
        if (visible) show(Mode.Hide);
        return picker?.Token ?? CancellationToken.None;
    }
    public void CancelSelection() => picker?.Cancel();
    public void Reopen()
    {
        CancelSelection();
        show(Mode.Restore);
    }
    public void BeforeEncoderStart()
    {
        var current = picker ?? throw new InvalidOperationException("未選取錄影範圍");
        current.Token.ThrowIfCancellationRequested();
        current.Dispose();
        picker = null;
        restore = true;
        show(Mode.Minimize);
    }
    public void Finish()
    {
        picker?.Dispose();
        picker = null;
        if (restore) show(Mode.ShowWithoutActivation);
        restore = false;
    }
}

// All rectangles are physical desktop pixels. Never place a button over any
// recorded pixel, including when the selected display has a negative origin.
internal static class RecordingPlacement
{
    public static System.Drawing.Rectangle? Find(System.Drawing.Rectangle area, System.Drawing.Rectangle work, System.Drawing.Size size)
    {
        if (size.Width>work.Width || size.Height>work.Height) return null;
        var x=Math.Clamp(area.Right-size.Width,work.Left,work.Right-size.Width);
        var y=Math.Clamp(area.Top,work.Top,work.Bottom-size.Height);
        const int gap=12;
        foreach (var pos in new (int x,int y)[] {
            (x, area.Top-size.Height-gap), (x,area.Bottom+gap),
            (area.Right+gap,y), (area.Left-size.Width-gap,y),
            (work.Right-size.Width,work.Top), (work.Left,work.Bottom-size.Height)
        }) {
            var rect=new System.Drawing.Rectangle(pos.x,pos.y,size.Width,size.Height);
            if (work.Contains(rect) && !area.IntersectsWith(rect)) return rect;
        }
        return null;
    }
}
