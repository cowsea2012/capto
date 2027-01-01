using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Capto.Core;

namespace Capto.Windows;

public sealed class EditorCanvas : FrameworkElement
{
    public CaptoDocument? Document {get;private set;}
    public byte[]? Source {get;private set;}
    private BitmapSource? _bitmap;
    public ToolKind Tool {get;private set;}=ToolKind.Arrow;
    public AnnotationStyle CurrentStyle {get;set;}=new();
    public Guid? Selected {get;private set;}
    public double Zoom {get;set;}=1;
    public Annotation? Draft {get;private set;}
    public RectD? CropRect {get;private set;}
    private RectD _cropStart;
    private Point _viewStart;
    private PointD _sourceStart;
    private Annotation? _original;
    private int? _handle;
    private int? _cropHandle;
    private bool _cropMove;
    private bool _dragging;
    private bool _editTextOnClick;
    private bool _moved;
    private bool _pan;
    private Point _panStart;
    public event Action<string,CaptoDocument>? Commit;
    public event Action<Guid?>? SelectionChanged;
    public event Action<RectD?>? CropChanged;
    public event Action<Guid?,PointD>? EditText;
    public event Action? CropDone;
    public event Action<double,double>? Pan;
    public EditorCanvas(){FocusVisualStyle=null;Focusable=true;AllowDrop=true;RestoreToolCursor();}
    public void RestoreToolCursor()=>Cursor=Tool switch
    {
        ToolKind.Text=>Cursors.IBeam,
        ToolKind.Pen or ToolKind.Highlight=>Cursors.Pen,
        ToolKind.Select or ToolKind.Arrow=>Cursors.Arrow,
        _=>Cursors.Cross
    };
    public void SetDocument(CaptoDocument? document,byte[]? source)
    {
        Document=document;Source=source;_bitmap=source==null?null:WindowsRenderer.Decode(source);Selected=null;Draft=null;ResetCrop();InvalidateVisual();
    }
    public void Select(Guid id){Selected=id;SelectionChanged?.Invoke(id);InvalidateVisual();}
    public void Refresh(CaptoDocument document){Document=document;Draft=null;ResetCrop();InvalidateVisual();}
    public void SetTool(ToolKind tool){Tool=tool;Draft=null;Selected=null;RestoreToolCursor();SelectionChanged?.Invoke(null);ResetCrop();InvalidateVisual();}
    public void CancelDraft(){Draft=null;_original=null;_handle=null;_dragging=false;_pan=false;ReleaseMouseCapture();RestoreToolCursor();InvalidateVisual();}
    public void ResetCrop(){CropRect=Tool==ToolKind.Crop&&Document!=null?new RectD(0,0,Document.OutputWidth,Document.OutputHeight):null;CropChanged?.Invoke(CropRect);}
    public void SetCropSize(double width,double height){if(Document==null||CropRect is not { } r)return;var min=CropMinimum();width=Math.Clamp(Math.Round(width),min.X,Document.OutputWidth);height=Math.Clamp(Math.Round(height),min.Y,Document.OutputHeight);CropRect=new(Math.Min(r.X,Document.OutputWidth-width),Math.Min(r.Y,Document.OutputHeight-height),width,height);CropChanged?.Invoke(CropRect);InvalidateVisual();}
    public void CancelCrop(){SetTool(ToolKind.Arrow);CropDone?.Invoke();}
    public void ApplyCrop()
    {
        if(Document==null||CropRect is not { } r)return;
        var copy=Document.Clone();copy.ApplyCrop(new RectD(copy.SourcePoint(new(r.X,r.Y)),copy.SourcePoint(new(r.X+r.Width,r.Y+r.Height))));Commit?.Invoke("裁剪",copy);SetTool(ToolKind.Arrow);CropDone?.Invoke();
    }
    private PointD CropMinimum()=>Document==null?new(1,1):new(Math.Max(1,Math.Ceiling(Document.OutputWidth/Document.RotatedSize.X)),Math.Max(1,Math.Ceiling(Document.OutputHeight/Document.RotatedSize.Y)));
    public Rect ImageRect => Document==null?Rect.Empty:new Rect(Math.Max(20,(ActualWidth-Document.OutputWidth*Zoom)/2),Math.Max(20,(ActualHeight-Document.OutputHeight*Zoom)/2),Document.OutputWidth*Zoom,Document.OutputHeight*Zoom);
    public Point View(PointD source){var p=Document!.OutputPoint(source);var r=ImageRect;return new(r.X+p.X*Zoom,r.Y+p.Y*Zoom);}
    private PointD SourcePoint(Point view){var r=ImageRect;return Document!.SourcePoint(new((view.X-r.X)/Zoom,(view.Y-r.Y)/Zoom));}
    private PointD OutputPoint(Point view){var r=ImageRect;return new((view.X-r.X)/Zoom,(view.Y-r.Y)/Zoom);}
    private Point CropView(PointD p){var r=ImageRect;return new(r.X+p.X*Zoom,r.Y+p.Y*Zoom);}
    protected override void OnRender(DrawingContext dc)
    {
        dc.DrawRectangle(new SolidColorBrush(Color.FromRgb(29,34,40)),null,new Rect(RenderSize));
        if(Document==null||_bitmap==null){var t=TextLayout.Make("截圖、標註，然後分享。",Brushes.White,26);dc.DrawText(t,new Point((ActualWidth-t.Width)/2,ActualHeight/2-55));var hint=TextLayout.Make("螢幕速拍  ·  開啟圖片  ·  Ctrl+V 貼上\n也可以把圖片拖到這裡",Brushes.Gray,14);dc.DrawText(hint,new Point((ActualWidth-hint.Width)/2,ActualHeight/2));return;}
        var r=ImageRect;dc.DrawRectangle(Brushes.White,null,r);dc.PushClip(new RectangleGeometry(r));
        for(var y=r.Y;y<r.Bottom;y+=12)for(var x=r.X;x<r.Right;x+=12)if((((int)((x-r.X)/12)+(int)((y-r.Y)/12))&1)==0)dc.DrawRectangle(new SolidColorBrush(Color.FromRgb(228,228,228)),null,new Rect(x,y,Math.Min(12,r.Right-x),Math.Min(12,r.Bottom-y)));
        dc.PushTransform(new TranslateTransform(r.X,r.Y));dc.PushTransform(new ScaleTransform(Zoom,Zoom));WindowsRenderer.Draw(dc,Document,_bitmap);dc.Pop();dc.Pop();dc.Pop();
        if(Draft is { } draft&&CanvasExpansion.Preview(Document,draft,_original!=null,Zoom,WindowsRenderer.Bounds(draft)) is { } preview){
            var points=preview.Crop.Corners.Select(View).ToArray();var rect=new Rect(new Point(points.Min(p=>p.X),points.Min(p=>p.Y)),new Point(points.Max(p=>p.X),points.Max(p=>p.Y)));
            // Preview uses the committed transform for its placement; mouse coordinates stay fixed.
            dc.DrawRectangle(Brushes.White,null,rect);dc.PushClip(new RectangleGeometry(rect));
            dc.PushTransform(new TranslateTransform(rect.X,rect.Y));dc.PushTransform(new ScaleTransform(rect.Width/preview.OutputWidth,rect.Height/preview.OutputHeight));
            WindowsRenderer.Draw(dc,preview,_bitmap);dc.Pop();dc.Pop();dc.Pop();
        }
        if(Selected is { } id&&Document.Objects.FirstOrDefault(x=>x.Id==id) is { } o){var item=Draft?.Id==id?Draft:o;var b=WindowsRenderer.Bounds(item).Corners.Select(View).ToArray();var selection=new SolidColorBrush(Color.FromRgb(115,179,255));var pen=new Pen(selection,1){DashStyle=new DashStyle([5,3],0)};dc.DrawGeometry(null,pen,WindowsRenderer.Polygon(b.Select(p=>new PointD(p.X,p.Y)).ToArray()));foreach(var p in WindowsRenderer.Handles(item)){var q=View(p);dc.DrawEllipse(selection,new Pen(Brushes.White,2),q,5,5);}}
        if(CropRect is { } crop){var a=CropView(new(crop.X,crop.Y));var b=CropView(new(crop.X+crop.Width,crop.Y+crop.Height));var cr=new Rect(a,b);dc.PushClip(new RectangleGeometry(r));var shade=new SolidColorBrush(Color.FromArgb(115,0,0,0));dc.DrawRectangle(shade,null,new Rect(r.X,r.Y,r.Width,Math.Max(0,cr.Y-r.Y)));dc.DrawRectangle(shade,null,new Rect(r.X,cr.Bottom,r.Width,Math.Max(0,r.Bottom-cr.Bottom)));dc.DrawRectangle(shade,null,new Rect(r.X,cr.Y,Math.Max(0,cr.X-r.X),cr.Height));dc.DrawRectangle(shade,null,new Rect(cr.Right,cr.Y,Math.Max(0,r.Right-cr.Right),cr.Height));dc.DrawRectangle(null,new Pen(Brushes.White,1.5),cr);for(var i=1;i<3;i++){var grid=new Pen(new SolidColorBrush(Color.FromArgb(100,255,255,255)),1);dc.DrawLine(grid,new Point(cr.X+cr.Width*i/3,cr.Y),new Point(cr.X+cr.Width*i/3,cr.Bottom));dc.DrawLine(grid,new Point(cr.X,cr.Y+cr.Height*i/3),new Point(cr.Right,cr.Y+cr.Height*i/3));}foreach(var p in CropHandles(crop)){var q=CropView(p);dc.DrawRectangle(Brushes.White,new Pen(Brushes.Black,1),new Rect(q.X-4,q.Y-4,8,8));}dc.Pop();}
    }
    private static PointD[] CropHandles(RectD r)=>[new(r.X,r.Y),new(r.X+r.Width/2,r.Y),new(r.X+r.Width,r.Y),new(r.X+r.Width,r.Y+r.Height/2),new(r.X+r.Width,r.Y+r.Height),new(r.X+r.Width/2,r.Y+r.Height),new(r.X,r.Y+r.Height),new(r.X,r.Y+r.Height/2)];
    private int? FindCropHandle(Point p){if(CropRect is not { } crop)return null;var points=CropHandles(crop);for(var i=0;i<points.Length;i++)if((CropView(points[i])-p).Length<=10)return i;return null;}
    private int? FindHandle(Annotation o,Point p){var handles=WindowsRenderer.Handles(o);for(var i=0;i<handles.Length;i++)if((View(handles[i])-p).Length<=12)return i;return null;}
    protected override void OnMouseDown(MouseButtonEventArgs e)
    {
        base.OnMouseDown(e);if(Document==null||e.ChangedButton!=MouseButton.Left)return;Focus();var p=e.GetPosition(this);
        var selected=Selected is { } id?Document.Objects.FirstOrDefault(o=>o.Id==id):null;
        _handle=selected==null?null:FindHandle(selected,p);
        if(!ImageRect.Contains(p)&&_handle==null&&!CanvasExpansion.CanExpand(Tool)&&!Keyboard.IsKeyDown(Key.Space))return;
        e.Handled=true;_editTextOnClick=false;_moved=false;_viewStart=p;_sourceStart=SourcePoint(p);_dragging=true;CaptureMouse();
        if(Keyboard.IsKeyDown(Key.Space)){_pan=true;_panStart=p;Cursor=Cursors.Hand;return;}
        if(Tool==ToolKind.Crop&&CropRect is { } crop){_cropStart=crop;_cropHandle=FindCropHandle(p);_cropMove=_cropHandle==null&&new Rect(CropView(new(crop.X,crop.Y)),CropView(new(crop.X+crop.Width,crop.Y+crop.Height))).Contains(p);if(!_cropMove&&_cropHandle==null){var q=OutputPoint(p);CropRect=new(q.X,q.Y,1,1);_cropStart=CropRect.Value;}return;}
        var hit=_handle!=null?selected:ImageRect.Contains(p)?Document.Objects.AsEnumerable().Reverse().FirstOrDefault(o=>WindowsRenderer.Hit(o,_sourceStart,Document,Zoom)):null;
        if(hit!=null){_editTextOnClick=TextClickInteraction.ShouldEdit(Selected==hit.Id,hit.Tool==ToolKind.Text,_handle!=null,false,hit.Bounds.Contains(_sourceStart));Selected=hit.Id;SelectionChanged?.Invoke(Selected);_original=hit;Draft=Clone(hit);InvalidateVisual();return;}
        Selected=null;SelectionChanged?.Invoke(null);_original=null;
        if(Tool==ToolKind.Text){_dragging=false;ReleaseMouseCapture();EditText?.Invoke(null,_sourceStart);return;}
        if(Tool==ToolKind.Select)return;
        Draft=new Annotation{Tool=Tool,Points=[_sourceStart,_sourceStart],Style=Clone(CurrentStyle)};InvalidateVisual();
    }
    protected override void OnMouseMove(MouseEventArgs e)
    {
        base.OnMouseMove(e);if(!_dragging||Document==null)return;var p=e.GetPosition(this);if((p-_viewStart).Length>=1)_moved=true;
        if(_pan){Pan?.Invoke(p.X-_panStart.X,p.Y-_panStart.Y);_panStart=p;return;}
        if(Tool==ToolKind.Crop&&CropRect is { } r){var q=OutputPoint(p);if(_cropHandle is { } h)CropRect=ResizeCrop(_cropStart,h,q);else if(_cropMove){var delta=q-OutputPoint(_viewStart);CropRect=new(Math.Clamp(Math.Round(_cropStart.X+delta.X),0,Document.OutputWidth-_cropStart.Width),Math.Clamp(Math.Round(_cropStart.Y+delta.Y),0,Document.OutputHeight-_cropStart.Height),_cropStart.Width,_cropStart.Height);}else CropRect=DrawCrop(OutputPoint(_viewStart),q);CropChanged?.Invoke(CropRect);InvalidateVisual();return;}
        if(Draft==null)return;var source=SourcePoint(p);if(_original!=null){Draft=Clone(_original);if(_handle is { } handle){if(Draft.Tool==ToolKind.Text)Draft=TextLayout.Resize(Draft,handle,source);else if(Draft.Tool is ToolKind.Arrow or ToolKind.Line)Draft.Points[handle==0?0:Draft.Points.Count-1]=source;else{var before=_original.Bounds;var anchor=before.Corners[handle==0?2:0];var box=new RectD(anchor,source);
                        var oldWidth=Math.Max(.0001,before.Width);var oldHeight=Math.Max(.0001,before.Height);
                        Draft.Points=Draft.Points.Select(pt=>new PointD(box.X+(pt.X-before.X)*box.Width/oldWidth,box.Y+(pt.Y-before.Y)*box.Height/oldHeight)).ToList();}}else Draft.Move(source-_sourceStart);}
        else if(Draft.Tool is ToolKind.Pen or ToolKind.Highlight)Draft.Points.Add(source);else Draft.Points[^1]=source;
        InvalidateVisual();
    }
    protected override void OnMouseUp(MouseButtonEventArgs e)
    {
        base.OnMouseUp(e);if(e.ChangedButton!=MouseButton.Left||!_dragging||Document==null)return;e.Handled=true;_dragging=false;ReleaseMouseCapture();RestoreToolCursor();
        if(_pan){_pan=false;return;}if(Tool==ToolKind.Crop){_cropHandle=null;_cropMove=false;return;}
        if(Draft is { } draft){
            if(_original==null&&draft.Tool==ToolKind.Arrow)draft.Points[^1]=SourcePoint(e.GetPosition(this));
            var distance=(_viewStart-e.GetPosition(this)).Length;var valid=_original!=null?distance>=1:draft.Tool==ToolKind.Arrow?CanvasExpansion.CanCreateArrow(draft,Document,Zoom):draft.Tool is ToolKind.Pen or ToolKind.Highlight?draft.Points.Count>2&&PathLength(draft,Document)*Zoom>=8:distance>=2;
            if(!valid&&_editTextOnClick&&!_moved&&_original?.Tool==ToolKind.Text&&_handle==null){EditText?.Invoke(_original.Id,_sourceStart);Draft=null;_original=null;InvalidateVisual();return;}
            if(valid){var copy=Document.Clone();if(_original is { } old){var index=copy.Objects.FindIndex(o=>o.Id==old.Id);if(index>=0)copy.Objects[index]=draft;}else copy.Objects.Add(draft);WindowsRenderer.ExpandCanvas(copy,draft);Commit?.Invoke(_original==null?"新增標註":"調整標註",copy);Selected=draft.Id;SelectionChanged?.Invoke(Selected);}
        }
        Draft=null;_original=null;_handle=null;InvalidateVisual();
    }
    private RectD DrawCrop(PointD a,PointD b){var d=Document!;a=new(Math.Clamp(Math.Round(a.X),0,d.OutputWidth),Math.Clamp(Math.Round(a.Y),0,d.OutputHeight));b=new(Math.Clamp(Math.Round(b.X),0,d.OutputWidth),Math.Clamp(Math.Round(b.Y),0,d.OutputHeight));var r=new RectD(a,b);var min=CropMinimum();return new(r.X,r.Y,Math.Min(d.OutputWidth-r.X,Math.Max(min.X,r.Width)),Math.Min(d.OutputHeight-r.Y,Math.Max(min.Y,r.Height)));}
    private RectD ResizeCrop(RectD r,int h,PointD q){var d=Document!;var min=CropMinimum();var left=r.X;var right=r.X+r.Width;var top=r.Y;var bottom=r.Y+r.Height;if(h is 0 or 6 or 7)left=Math.Min(right-min.X,Math.Max(0,Math.Round(q.X)));if(h is 2 or 3 or 4)right=Math.Max(left+min.X,Math.Min(d.OutputWidth,Math.Round(q.X)));if(h is 0 or 1 or 2)top=Math.Min(bottom-min.Y,Math.Max(0,Math.Round(q.Y)));if(h is 4 or 5 or 6)bottom=Math.Max(top+min.Y,Math.Min(d.OutputHeight,Math.Round(q.Y)));return new(left,top,right-left,bottom-top);}
    private static double PathLength(Annotation o,CaptoDocument d){var length=0.0;for(var i=1;i<o.Points.Count;i++)length+=d.OutputPoint(o.Points[i-1]).DistanceTo(d.OutputPoint(o.Points[i]));return length;}
    private static Annotation Clone(Annotation a)=>System.Text.Json.JsonSerializer.Deserialize<Annotation>(System.Text.Json.JsonSerializer.Serialize(a))!;
    private static AnnotationStyle Clone(AnnotationStyle s)=>new(){Color=s.Color,Width=s.Width,FontSize=s.FontSize,Filled=s.Filled};
}
