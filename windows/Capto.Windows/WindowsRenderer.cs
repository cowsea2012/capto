using System.IO;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Capto.Core;

namespace Capto.Windows;

public static class WindowsRenderer
{
    public static BitmapSource Decode(byte[] data)
    {
        using var stream=new MemoryStream(data);
        var decoder=BitmapDecoder.Create(stream,BitmapCreateOptions.PreservePixelFormat,BitmapCacheOption.OnLoad);
        var frame=decoder.Frames[0];
        if(frame.PixelWidth<1||frame.PixelHeight<1||frame.PixelWidth>16000||frame.PixelHeight>16000||(long)frame.PixelWidth*frame.PixelHeight>40_000_000) throw new InvalidDataException("圖片尺寸超出上限。");
        BitmapSource image=frame;
        if(frame.ColorContexts is { Count: > 0 } contexts)
        {
            try
            {
                var destination=new ColorContext(PixelFormats.Bgra32);
                image=new ColorConvertedBitmap(frame,contexts[0],destination,PixelFormats.Bgra32);
            }
            catch(Exception ex) when(ex is NotSupportedException or ArgumentException or FileFormatException or System.Runtime.InteropServices.COMException)
            {throw new InvalidDataException("圖片色彩描述檔無法轉換為 sRGB；原圖片未修改。",ex);}
        }
        var normalized=new FormatConvertedBitmap(image,PixelFormats.Pbgra32,null,0);normalized.Freeze();return normalized;
    }
    public static byte[] Normalize(byte[] data,out int width,out int height)
    {
        var image=Decode(data); width=image.PixelWidth;height=image.PixelHeight;
        var target=new FormatConvertedBitmap(image,PixelFormats.Pbgra32,null,0); target.Freeze();
        var encoder=new PngBitmapEncoder();encoder.Frames.Add(BitmapFrame.Create(target));
        using var stream=new MemoryStream();encoder.Save(stream);return stream.ToArray();
    }
    public static Color ColorOf(RgbaColor c) => Color.FromArgb((byte)Math.Round(c.A*255),(byte)Math.Round(c.R*255),(byte)Math.Round(c.G*255),(byte)Math.Round(c.B*255));
    public static Point PointOf(PointD p)=>new(p.X,p.Y);
    public static Rect RectOf(RectD r)=>new(r.X,r.Y,r.Width,r.Height);
    public static PointD[] ArrowPoints(Annotation o)
    {
        return CanvasExpansion.ArrowPoints(o);
    }
    public static void ExpandCanvas(CaptoDocument d,Annotation o)=>CanvasExpansion.Expand(d,o,Bounds(o));
    public static RectD Bounds(Annotation o)
    {
        if(o.Tool==ToolKind.Arrow){var p=ArrowPoints(o);if(p.Length>0)return new(p.Min(x=>x.X),p.Min(x=>x.Y),p.Max(x=>x.X)-p.Min(x=>x.X),p.Max(x=>x.Y)-p.Min(x=>x.Y));}
        if(o.Tool==ToolKind.Text&&o.TextBox==null&&o.Points.Count>0){var f=TextLayout.Format(o.Style.FontSize,o.Style.Color);var t=TextLayout.Make(o.Text,f,o.Style.FontSize);return new(o.Points[0].X,o.Points[0].Y,Math.Max(1,t.Width),Math.Max(o.Style.FontSize*1.2,t.Height));}
        return o.Bounds;
    }
    public static PointD[] Handles(Annotation o)
    {
        if(o.Tool==ToolKind.Stamp)return [];
        if(o.Tool is ToolKind.Arrow or ToolKind.Line)return o.Points.Count>=2?[o.Points[0],o.Points[^1]]:[];
        var b=Bounds(o);return o.Tool==ToolKind.Text?b.Corners:[b.Corners[0],b.Corners[2]];
    }
    public static bool Hit(Annotation o,PointD source,CaptoDocument document,double zoom)
    {
        if(o.Tool==ToolKind.Stamp)return false;
        var p=document.OutputPoint(source);var tol=10/zoom;
        if(o.Tool is ToolKind.Arrow or ToolKind.Line or ToolKind.Pen or ToolKind.Highlight)
        {
            var pts=o.Tool==ToolKind.Arrow?ArrowPoints(o):o.Points.ToArray();
            for(var i=1;i<pts.Length;i++){
                var a=document.OutputPoint(pts[i-1]);var b=document.OutputPoint(pts[i]);var dx=b.X-a.X;var dy=b.Y-a.Y;var len=dx*dx+dy*dy;var t=len==0?0:Math.Clamp(((p.X-a.X)*dx+(p.Y-a.Y)*dy)/len,0,1);
                if(p.DistanceTo(new(a.X+dx*t,a.Y+dy*t))<=tol+o.Style.Width*(o.Tool==ToolKind.Highlight?4:1))return true;
            }
            return false;
        }
        var corners=Bounds(o).Corners.Select(document.OutputPoint).ToArray();
        var box=new RectD(corners.Min(x=>x.X),corners.Min(x=>x.Y),corners.Max(x=>x.X)-corners.Min(x=>x.X),corners.Max(x=>x.Y)-corners.Min(x=>x.Y));
        if(o.Tool is ToolKind.Text or ToolKind.Pixelate||o.Style.Filled)return box.Contains(p,tol);
        var edges=o.Tool==ToolKind.Ellipse ? 0 : 1;
        if(edges==0){var rx=Math.Max(1,box.Width/2);var ry=Math.Max(1,box.Height/2);var v=Math.Pow((p.X-box.X-rx)/rx,2)+Math.Pow((p.Y-box.Y-ry)/ry,2);return Math.Abs(v-1)<Math.Max(tol/rx,tol/ry)*2;}
        return box.Contains(p,tol)&&(!new RectD(box.X+tol+o.Style.Width,box.Y+tol+o.Style.Width,Math.Max(0,box.Width-2*(tol+o.Style.Width)),Math.Max(0,box.Height-2*(tol+o.Style.Width))).Contains(p));
    }
    public static byte[] Render(CaptoDocument document,byte[] source,bool jpeg=false,Annotation? draft=null)
    {
        document.Validate();var bitmap=Decode(source);
        if(bitmap.PixelWidth!=document.SourceWidth||bitmap.PixelHeight!=document.SourceHeight)throw new InvalidDataException("原圖與專案尺寸不符。");
        var visual=new DrawingVisual();using(var dc=visual.RenderOpen())Draw(dc,document,bitmap,jpeg,draft);
        var target=new RenderTargetBitmap(document.OutputWidth,document.OutputHeight,96,96,PixelFormats.Pbgra32);target.Render(visual);
        BitmapEncoder encoder=jpeg?new JpegBitmapEncoder{QualityLevel=(int)Math.Clamp(Math.Round(document.JpegQuality*100),1,100)}:new PngBitmapEncoder();encoder.Frames.Add(BitmapFrame.Create(target));
        using var stream=new MemoryStream();encoder.Save(stream);return stream.ToArray();
    }
    public static void Draw(DrawingContext dc,CaptoDocument d,BitmapSource source,bool jpeg=false,Annotation? draft=null)
    {
        dc.PushClip(new RectangleGeometry(new Rect(0,0,d.OutputWidth,d.OutputHeight)));
        if(jpeg)dc.DrawRectangle(new SolidColorBrush(ColorOf(d.JpegBackground)),null,new Rect(0,0,d.OutputWidth,d.OutputHeight));
        var p=d.OutputPoint(new(0,0));var x=d.OutputPoint(new(1,0));var y=d.OutputPoint(new(0,1));
        dc.PushTransform(new MatrixTransform(x.X-p.X,x.Y-p.Y,y.X-p.X,y.Y-p.Y,p.X,p.Y));
        if(d.ImageClip is { } clip){
            var margin=new CombinedGeometry(GeometryCombineMode.Exclude,new RectangleGeometry(RectOf(d.Crop)),new RectangleGeometry(RectOf(clip)));
            dc.DrawGeometry(Brushes.White,null,margin);dc.PushClip(new RectangleGeometry(RectOf(clip)));
        }
        dc.DrawImage(source,new Rect(0,0,d.SourceWidth,d.SourceHeight));
        foreach(var o in d.Objects.Where(o=>o.Tool==ToolKind.Pixelate&&o.Id!=draft?.Id))DrawPixelate(dc,source,o);
        if(draft?.Tool==ToolKind.Pixelate)DrawPixelate(dc,source,draft);
        if(d.ImageClip!=null)dc.Pop();
        foreach(var o in d.Objects.Where(o=>o.Tool!=ToolKind.Pixelate&&o.Id!=draft?.Id))DrawAnnotation(dc,o);
        if(draft!=null&&draft.Tool!=ToolKind.Pixelate)DrawAnnotation(dc,draft);
        dc.Pop();dc.Pop();
    }
    private static void DrawPixelate(DrawingContext dc,BitmapSource baseImage,Annotation o)
    {
        var r=o.Bounds.Intersection(new(0,0,baseImage.PixelWidth,baseImage.PixelHeight));var x=(int)Math.Floor(r.X);var y=(int)Math.Floor(r.Y);var w=Math.Min(baseImage.PixelWidth-x,(int)Math.Ceiling(r.Width));var h=Math.Min(baseImage.PixelHeight-y,(int)Math.Ceiling(r.Height));if(w<=0||h<=0)return;
        var crop=new FormatConvertedBitmap(new CroppedBitmap(baseImage,new Int32Rect(x,y,w,h)),PixelFormats.Bgra32,null,0);
        var pixels=new byte[w*h*4];crop.CopyPixels(pixels,w*4,0);var block=(int)Math.Max(4,Math.Round(o.Style.Width*2));
        for(var by=0;by<h;by+=block)for(var bx=0;bx<w;bx+=block){var sample=((Math.Min(h-1,by+block/2)*w)+Math.Min(w-1,bx+block/2))*4;for(var yy=by;yy<Math.Min(h,by+block);yy++)for(var xx=bx;xx<Math.Min(w,bx+block);xx++){var at=(yy*w+xx)*4;Buffer.BlockCopy(pixels,sample,pixels,at,4);}}
        var mosaic=BitmapSource.Create(w,h,96,96,PixelFormats.Bgra32,null,pixels,w*4);mosaic.Freeze();dc.DrawImage(mosaic,new Rect(x,y,w,h));
    }
    public static void DrawAnnotation(DrawingContext dc,Annotation o)
    {
        if(o.Points.Count==0)return;var start=o.Points[0];var r=RectOf(o.Bounds);var brush=new SolidColorBrush(ColorOf(o.Style.Color));var pen=new Pen(brush,o.Style.Width){StartLineCap=PenLineCap.Round,EndLineCap=PenLineCap.Round,LineJoin=PenLineJoin.Round};
        switch(o.Tool)
        {
            case ToolKind.Arrow:{var pts=ArrowPoints(o);if(pts.Length<3)break;var g=Polygon(pts);dc.DrawGeometry(brush,null,g);break;}
            case ToolKind.Rectangle:dc.DrawRectangle(o.Style.Filled?brush:null,o.Style.Filled?null:pen,r);break;
            case ToolKind.RoundedRectangle:dc.DrawRoundedRectangle(o.Style.Filled?brush:null,o.Style.Filled?null:pen,r,Math.Min(20,r.Width/4),Math.Min(20,r.Height/4));break;
            case ToolKind.Ellipse:dc.DrawEllipse(o.Style.Filled?brush:null,o.Style.Filled?null:pen,new Point(r.X+r.Width/2,r.Y+r.Height/2),r.Width/2,r.Height/2);break;
            case ToolKind.Line: case ToolKind.Pen: case ToolKind.Highlight:{
                if(o.Points.Count<2)break;
                if(o.Tool==ToolKind.Highlight)pen=new Pen(new SolidColorBrush(ColorOf(o.Style.Color).withAlpha(.28)),o.Style.Width*4){StartLineCap=PenLineCap.Flat,EndLineCap=PenLineCap.Flat,LineJoin=PenLineJoin.Round};
                var g=new StreamGeometry();using(var c=g.Open()){c.BeginFigure(PointOf(start),false,false);
                    if(o.Tool==ToolKind.Line)foreach(var p in o.Points.Skip(1))c.LineTo(PointOf(p),true,false);
                    else{for(var i=1;i<o.Points.Count;i++){var prev=o.Points[i-1];var cur=o.Points[i];var mid=new PointD((prev.X+cur.X)/2,(prev.Y+cur.Y)/2);c.BezierTo(PointOf(prev),PointOf(prev),PointOf(mid),true,false);}c.LineTo(PointOf(o.Points[^1]),true,false);}
                }dc.DrawGeometry(null,pen,g);break;}
            case ToolKind.Text:TextLayout.Draw(dc,o);break;
            case ToolKind.Stamp:{var size=o.Style.FontSize*1.8;dc.DrawGeometry(brush,null,Polygon([new(start.X+size*.4,start.Y+size*.8),new(start.X+size*.25,start.Y+size*1.4),new(start.X+size*.75,start.Y+size*.8)]));dc.DrawEllipse(brush,null,new Point(start.X+size/2,start.Y+size/2),size/2,size/2);var glyph=TextLayout.Make(o.Stamp,TextLayout.Format(o.Style.FontSize,RgbaColor.White),o.Style.FontSize);dc.DrawText(glyph,new Point(start.X+(size-glyph.Width)/2,start.Y+(size-glyph.Height)/2));var label=TextLayout.Make(o.Text,TextLayout.Format(o.Style.FontSize*.7,o.Style.Color),o.Style.FontSize*.7);dc.DrawText(label,new Point(start.X+size+8,start.Y+size*.5-o.Style.FontSize*.5));break;}
        }
    }
    private static Color withAlpha(this Color c,double a)=>Color.FromArgb((byte)Math.Round(a*255),c.R,c.G,c.B);
    public static Geometry Polygon(PointD[] points){var g=new StreamGeometry();using(var c=g.Open()){c.BeginFigure(PointOf(points[0]),true,true);foreach(var p in points.Skip(1))c.LineTo(PointOf(p),true,false);}g.Freeze();return g;}
}
