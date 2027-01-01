namespace Capto.Core;

public enum CropHandle { TopLeft,Top,TopRight,Right,BottomRight,Bottom,BottomLeft,Left }
public sealed class CropSelection
{
    public RectD Rect { get; private set; }
    public RectD Limit { get; }
    public PointD Minimum { get; }
    public CropSelection(CaptoDocument document)
    {
        Limit=new(0,0,document.OutputWidth,document.OutputHeight);
        Minimum=new(Math.Max(1,Math.Ceiling(Limit.Width/document.RotatedSize.X)),Math.Max(1,Math.Ceiling(Limit.Height/document.RotatedSize.Y)));
        Rect=Limit;
    }
    public PointD[] Handles { get { var r=Rect;var mx=r.X+r.Width/2;var my=r.Y+r.Height/2;return [new(r.X,r.Y),new(mx,r.Y),new(r.X+r.Width,r.Y),new(r.X+r.Width,my),new(r.X+r.Width,r.Y+r.Height),new(mx,r.Y+r.Height),new(r.X,r.Y+r.Height),new(r.X,my)]; } }
    public void Resize(CropHandle handle,PointD point)
    {
        if(!double.IsFinite(point.X)||!double.IsFinite(point.Y))return;
        var left=Rect.X;var right=Rect.X+Rect.Width;var top=Rect.Y;var bottom=Rect.Y+Rect.Height;
        if(handle is CropHandle.TopLeft or CropHandle.Left or CropHandle.BottomLeft)left=Math.Min(right-Minimum.X,Math.Max(0,Math.Round(point.X,MidpointRounding.AwayFromZero)));
        if(handle is CropHandle.TopRight or CropHandle.Right or CropHandle.BottomRight)right=Math.Max(left+Minimum.X,Math.Min(Limit.Width,Math.Round(point.X,MidpointRounding.AwayFromZero)));
        if(handle is CropHandle.TopLeft or CropHandle.Top or CropHandle.TopRight)top=Math.Min(bottom-Minimum.Y,Math.Max(0,Math.Round(point.Y,MidpointRounding.AwayFromZero)));
        if(handle is CropHandle.BottomLeft or CropHandle.Bottom or CropHandle.BottomRight)bottom=Math.Max(top+Minimum.Y,Math.Min(Limit.Height,Math.Round(point.Y,MidpointRounding.AwayFromZero)));
        Rect=new(left,top,right-left,bottom-top);
    }
    public void Move(PointD delta)
    {
        if(!double.IsFinite(delta.X)||!double.IsFinite(delta.Y))return;
        Rect=Rect with { X=Math.Min(Limit.Width-Rect.Width,Math.Max(0,Math.Round(Rect.X+delta.X,MidpointRounding.AwayFromZero))),Y=Math.Min(Limit.Height-Rect.Height,Math.Max(0,Math.Round(Rect.Y+delta.Y,MidpointRounding.AwayFromZero))) };
    }
    public void SetSize(double width,double height)
    {
        if(!double.IsFinite(width)||!double.IsFinite(height))return;
        var w=Math.Min(Limit.Width,Math.Max(Minimum.X,Math.Round(width,MidpointRounding.AwayFromZero)));
        var h=Math.Min(Limit.Height,Math.Max(Minimum.Y,Math.Round(height,MidpointRounding.AwayFromZero)));
        Rect=new(Math.Min(Rect.X,Limit.Width-w),Math.Min(Rect.Y,Limit.Height-h),w,h);
    }
    public void Draw(PointD a,PointD b)
    {
        if(!new[]{a.X,a.Y,b.X,b.Y}.All(double.IsFinite))return;
        a=new(Math.Clamp(Math.Round(a.X,MidpointRounding.AwayFromZero),0,Limit.Width),Math.Clamp(Math.Round(a.Y,MidpointRounding.AwayFromZero),0,Limit.Height));
        b=new(Math.Clamp(Math.Round(b.X,MidpointRounding.AwayFromZero),0,Limit.Width),Math.Clamp(Math.Round(b.Y,MidpointRounding.AwayFromZero),0,Limit.Height));
        Rect=new(a,b);SetSize(Rect.Width,Rect.Height);
    }
    public RectD SourceRect(CaptoDocument document)=>new(document.SourcePoint(Rect.Corners[0]),document.SourcePoint(Rect.Corners[2]));
}
public sealed class DocumentHistory
{
    private sealed record Entry(string Name,CaptoDocument Document,int Bytes);
    private readonly List<Entry> past=[];
    private readonly List<Entry> future=[];
    private CaptoDocument current;
    public CaptoDocument Document=>current.Clone();
    public string? UndoName=>past.LastOrDefault()?.Name;
    public string? RedoName=>future.LastOrDefault()?.Name;
    public long RetainedUndoBytes=>past.Sum(e=>(long)e.Bytes);
    public DocumentHistory(CaptoDocument document) { current=document.Clone(); }
    private static Entry Make(string name,CaptoDocument doc) { var bytes=CaptoJson.WriteDocument(doc);return new(name,CaptoJson.ReadDocument(bytes),bytes.Length); }
    public void Commit(string name,CaptoDocument next)
    {
        next.Validate();var bytes=CaptoJson.WriteDocument(next);
        if(bytes.AsSpan().SequenceEqual(CaptoJson.WriteDocument(current)))return;
        past.Add(Make(name,current));current=CaptoJson.ReadDocument(bytes);future.Clear();
        while(past.Count>100||past.Sum(e=>(long)e.Bytes)>32L*1024*1024)past.RemoveAt(0);
    }
    public void Undo() { if(past.Count==0)return;var e=past[^1];past.RemoveAt(past.Count-1);future.Add(Make(e.Name,current));current=e.Document; }
    public void Redo() { if(future.Count==0)return;var e=future[^1];future.RemoveAt(future.Count-1);past.Add(Make(e.Name,current));current=e.Document; }
}
