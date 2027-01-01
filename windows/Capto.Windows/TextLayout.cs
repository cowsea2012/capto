using System.Globalization;
using System.Windows;
using System.Windows.Media;
using Capto.Core;

namespace Capto.Windows;

public static class TextLayout
{
    public static Brush Format(double size,RgbaColor color)=>new SolidColorBrush(WindowsRenderer.ColorOf(color));
    public static FormattedText Make(string text,Brush brush,double size=32,double width=double.PositiveInfinity)
    {
        var value=string.IsNullOrEmpty(text)?" ":text+(text.EndsWith('\n')?" ":"");
        var t=new FormattedText(value,CultureInfo.CurrentUICulture,FlowDirection.LeftToRight,new Typeface(new FontFamily("Segoe UI, Microsoft JhengHei UI"),FontStyles.Normal,FontWeights.Bold,FontStretches.Normal),size,brush,1);
        if(double.IsFinite(width))t.MaxTextWidth=Math.Max(.01,width);
        return t;
    }
    public static double Padding(double fontSize)=>2+fontSize*.06;
    public static Annotation Fit(Annotation o)
    {
        if(o.TextBox is not { } box)return o;
        var low=.1;var high=512.0;
        for(var i=0;i<16;i++){
            var f=(low+high)/2;var inset=Padding(f);var t=Make(o.Text,Brushes.Black,f,box.Width-2*inset);
            if(t.Width<=box.Width-2*inset&&t.Height<=box.Height-2*inset)low=f;else high=f;
        }
        o.Style.FontSize=low;return o;
    }
    public static Annotation Resize(Annotation o,int corner,PointD to)
    {
        var box=WindowsRenderer.Bounds(o);var anchor=box.Corners[(corner+2)%4];var left=corner is 0 or 3;var top=corner is 0 or 1;
        var x=left?Math.Min(anchor.X-8,Math.Max(anchor.X-16000,to.X)):Math.Max(anchor.X+8,Math.Min(anchor.X+16000,to.X));
        var y=top?Math.Min(anchor.Y-8,Math.Max(anchor.Y-16000,to.Y)):Math.Max(anchor.Y+8,Math.Min(anchor.Y+16000,to.Y));
        var rect=new RectD(anchor,new PointD(x,y));o.Points=[rect.Corners[0],rect.Corners[2]];return Fit(o);
    }
    public static void Draw(DrawingContext dc,Annotation o)
    {
        if(o.Points.Count==0)return;
        var box=o.TextBox;var size=o.Style.FontSize;var pad=Padding(size);
        var brush=Format(size,o.Style.Color);
        var text=Make(o.Text,brush,size,box.HasValue?box.Value.Width-pad*2:double.PositiveInfinity);
        var origin=box.HasValue?new Point(box.Value.X+pad,box.Value.Y+pad):WindowsRenderer.PointOf(o.Points[0]);
        if(box.HasValue)dc.PushClip(new RectangleGeometry(WindowsRenderer.RectOf(box.Value)));
        // One scalable glyph contour avoids four hinted text copies forming a stepped white halo.
        // Geometry is antialiased at the final canvas/DPI transform and shares the export renderer.
        var glyphs=text.BuildGeometry(origin);glyphs.Freeze();
        var outline=new Pen(Brushes.White,Math.Clamp(size*.12,1,6)){
            LineJoin=PenLineJoin.Round,StartLineCap=PenLineCap.Round,EndLineCap=PenLineCap.Round};outline.Freeze();
        dc.DrawGeometry(null,outline,glyphs);
        dc.DrawGeometry(brush,null,glyphs);
        if(box.HasValue)dc.Pop();
    }
}
