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
    public void BeforeEncoderStart(bool excluded)
    {
        var current = picker ?? throw new InvalidOperationException("未選取錄影範圍");
        current.Token.ThrowIfCancellationRequested();
        current.Dispose();
        picker = null;
        restore = true;
        show(excluded ? Mode.ShowWithoutActivation : Mode.Minimize);
    }
    public void Finish()
    {
        picker?.Dispose();
        picker = null;
        if (restore) show(Mode.ShowWithoutActivation);
        restore = false;
    }
}
