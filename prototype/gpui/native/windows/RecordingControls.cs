using System.Diagnostics;
using System.Runtime.InteropServices;
using Drawing = System.Drawing;
using Forms = System.Windows.Forms;

// A normal, borderless window. Display-affinity protection also blacks out
// remote desktop clients, so the controls live outside the captured area.
internal sealed class RecordingControls : Forms.Form
{
    readonly Forms.Label clock = new() { TextAlign=Drawing.ContentAlignment.MiddleCenter, ForeColor=Drawing.Color.White };
    readonly Forms.Button stop = new() { FlatStyle=Forms.FlatStyle.Flat, BackColor=Drawing.Color.FromArgb(192,42,65), ForeColor=Drawing.Color.White };
    readonly Forms.Timer refresh = new() { Interval=250 };
    readonly Stopwatch elapsed = new();
    readonly Action stopRecording;
    readonly bool chinese;
    bool temporaryKey;
    protected override bool ShowWithoutActivation => true;

    public RecordingControls(bool chinese, Action stopRecording)
    {
        this.stopRecording=stopRecording;
        this.chinese=chinese;
        FormBorderStyle=Forms.FormBorderStyle.None;
        StartPosition=Forms.FormStartPosition.Manual;
        ShowInTaskbar=false;
        TopMost=true;
        AutoScaleMode=Forms.AutoScaleMode.None;
        BackColor=Drawing.Color.FromArgb(31,35,43);
        Text=chinese?"Capto 錄影":"Capto Recording";
        clock.Text="00:00";
        stop.Text=chinese?"■  停止錄影":"■  Stop";
        stop.FlatAppearance.BorderSize=0;
        stop.Click+=(_,_)=>stopRecording();
        Controls.AddRange([clock,stop]);
        refresh.Tick+=(_,_)=>clock.Text=$"{(int)elapsed.Elapsed.TotalMinutes:00}:{elapsed.Elapsed.Seconds:00}";
        FormClosing+=(_,e)=>{ if(e.CloseReason==Forms.CloseReason.UserClosing){e.Cancel=true;stopRecording();} };
    }

    public bool Prepare(string device, Drawing.Rectangle local, string stopKey)
    {
        var screens=Forms.Screen.AllScreens.OrderByDescending(s=>s.DeviceName==device).ToArray();
        var display=screens.Single(s=>s.DeviceName==device);
        var area=local;
        area.Offset(display.Bounds.Location);
        Location=display.WorkingArea.Location;
        _=Handle;
        foreach(var compact in new[]{false,true})
        foreach(var screen in screens) {
            var work=screen.WorkingArea;
            Location=work.Location;
            var scale=DeviceDpi/96.0;
            int Px(int v)=>(int)Math.Round(v*scale);
            var size=new Drawing.Size(Px(compact?94:176),Px(40));
            if(RecordingPlacement.Find(area,work,size) is not {} candidate) continue;
            Bounds=candidate;
            clock.Visible=!compact;
            clock.SetBounds(0,0,Px(78),Height);
            var left=compact?Px(4):Px(78);
            stop.SetBounds(left,Px(4),Width-left-Px(4),Height-Px(8));
            Show();
            if (work.Contains(Bounds) && !area.IntersectsWith(Bounds)) return true;
            Hide();
        }
        if(string.IsNullOrEmpty(stopKey)) {
            // No safe space on any display. Register a session-only hotkey
            // before offering to record; never record without a stop path.
            temporaryKey=RegisterHotKey(Handle,1,0x4006,(uint)Forms.Keys.F10);
            if (!temporaryKey) throw new InvalidOperationException(chinese?"請在設定指定停止鍵，或縮小錄影範圍。":"Set a stop shortcut or select a smaller area.");
            stopKey="Ctrl+Shift+F10";
        } else if (stopKey.Length==1) stopKey="Ctrl+Alt+Shift+"+stopKey;
        var message=chinese?$"框外沒有空位。錄影時按 {stopKey} 停止，畫面不會顯示控制列。":
            $"No space outside the recording. Press {stopKey} to stop. The recording bar will stay hidden.";
        return Forms.MessageBox.Show(message,"Capto",Forms.MessageBoxButtons.OKCancel)==Forms.DialogResult.OK;
    }
    public void Started() { elapsed.Start(); refresh.Start(); }
    public void Saving() { refresh.Stop(); stop.Enabled=false; stop.Text=chinese?"儲存中…":"Saving…"; }
    protected override void WndProc(ref Forms.Message message)
    {
        if(message.Msg==0x0312 && temporaryKey) { stopRecording();return; }
        base.WndProc(ref message);
    }
    protected override void Dispose(bool disposing)
    {
        if(disposing) {
            if(temporaryKey && IsHandleCreated) UnregisterHotKey(Handle,1);
            temporaryKey=false;
            refresh.Dispose();
        }
        base.Dispose(disposing);
    }
    [DllImport("user32.dll")] static extern bool RegisterHotKey(nint hwnd,int id,uint modifiers,uint key);
    [DllImport("user32.dll")] static extern bool UnregisterHotKey(nint hwnd,int id);
}
