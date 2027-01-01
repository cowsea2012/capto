namespace Capto.Core;

/// Platform-independent canvas geometry; previews never mutate the committed document.
public static class CanvasExpansion
{
    public static bool CanExpand(ToolKind tool)=>tool is not (ToolKind.Select or ToolKind.Crop or ToolKind.Pixelate or ToolKind.Stamp);
    public static bool CanCreateArrow(Annotation o,CaptoDocument d,double zoom)=>o.Points.Count>=2&&d.OutputPoint(o.Points[0]).DistanceTo(d.OutputPoint(o.Points[^1]))*zoom>=8;
    public static PointD[] ArrowPoints(Annotation o)
    {
        if(o.Points.Count<2)return [];
        var a=o.Points[0];var b=o.Points[^1];var dx=b.X-a.X;var dy=b.Y-a.Y;var length=Math.Sqrt(dx*dx+dy*dy);var w=o.Style.Width;
        if(length<=0)return [];
        var width=Math.Min(w,length/6);var tail=width*.08;var shoulder=width*.65;var ux=dx/length;var uy=dy/length;var head=Math.Min(length*.38,Math.Max(18,width*4.2));
        return [new(a.X-uy*tail,a.Y+ux*tail),new(b.X-ux*head-uy*shoulder,b.Y-uy*head+ux*shoulder),new(b.X-ux*head-uy*width*1.8,b.Y-uy*head+ux*width*1.8),b,new(b.X-ux*head+uy*width*1.8,b.Y-uy*head-ux*width*1.8),new(b.X-ux*head+uy*shoulder,b.Y-uy*head-ux*shoulder),new(a.X+uy*tail,a.Y-ux*tail)];
    }
    public static void Expand(CaptoDocument d,Annotation o,RectD? renderedBounds=null)
    {
        if(!CanExpand(o.Tool))return;
        var b=renderedBounds??o.Bounds;
        if(renderedBounds==null&&o.Tool==ToolKind.Arrow){var p=ArrowPoints(o);if(p.Length>0)b=new(p.Min(x=>x.X),p.Min(x=>x.Y),p.Max(x=>x.X)-p.Min(x=>x.X),p.Max(x=>x.Y)-p.Min(x=>x.Y));}
        var ink=o.Tool switch {ToolKind.Arrow=>0,ToolKind.Text=>Math.Max(3,o.Style.FontSize*.08),ToolKind.Highlight=>o.Style.Width*2,_=>o.Style.Width/2};
        var scale=Math.Min(d.OutputWidth/d.RotatedSize.X,d.OutputHeight/d.RotatedSize.Y);var padding=ink+2/scale;
        d.ExpandCanvas(new(b.X-padding,b.Y-padding,b.Width+padding*2,b.Height+padding*2));
    }
    public static CaptoDocument? Preview(CaptoDocument d,Annotation draft,bool editing,double zoom,RectD? renderedBounds=null)
    {
        if(!editing&&draft.Tool==ToolKind.Arrow&&!CanCreateArrow(draft,d,zoom))return null;
        var next=d.Clone();var index=next.Objects.FindIndex(o=>o.Id==draft.Id);
        if(index>=0)next.Objects[index]=draft;else next.Objects.Add(draft);
        Expand(next,draft,renderedBounds);
        try{next.Validate();return next;}catch(InvalidDataException){return null;}
    }
}
