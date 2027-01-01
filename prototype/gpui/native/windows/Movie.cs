using System.IO;
using ScreenRecorderLib;

sealed class Movie : IDisposable
{
    readonly Recorder recorder;
    readonly string path;
    bool stopping;
    public Movie(string device,System.Drawing.Rectangle area,string? directory,bool audio)
    {
        if (directory==null||!Directory.Exists(directory)) throw new IOException("請選擇有效錄影目錄");
        path=Path.Combine(directory,$"Capto_{DateTime.Now:yyyy-MM-dd_HH-mm-ss}_{Guid.NewGuid()}.mp4");
        var source=new DisplayRecordingSource(device) {
            SourceRect=new ScreenRect(area.X,area.Y,area.Width,area.Height),
            IsCursorCaptureEnabled=true
        };
        var opts=new RecorderOptions {
            SourceOptions=new SourceOptions{RecordingSources=[source]},
            VideoEncoderOptions=new VideoEncoderOptions{Framerate=30},
            AudioOptions=new AudioOptions{IsAudioEnabled=audio, AudioSources=audio?[LoopbackAudioSource.Default]:[]}
        };
        recorder=Recorder.CreateRecorder(opts);
    }
    public void Start(Action<string,string> emit)
    {
        recorder.OnRecordingComplete+=(_,e)=> {
            if(File.Exists(path)&&new FileInfo(path).Length>0) emit("saved",path);
            else emit("error","錄影檔案無效");
        };
        recorder.OnRecordingFailed+=(_,e)=>emit("error",e.Error);
        recorder.OnStatusChanged+=(_,e)=> { if(e.Status==RecorderStatus.Recording) emit("started",""); };
        recorder.Record(path);
    }
    public bool Stop()
    {
        if (stopping) return false;
        recorder.Stop();
        stopping=true;
        return true;
    }
    public void Dispose()=>recorder.Dispose();
}
