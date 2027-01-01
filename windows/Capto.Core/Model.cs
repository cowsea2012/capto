using System.Text.Json;
using System.Text.Json.Serialization;

namespace Capto.Core;

public readonly record struct PointD(double X, double Y)
{
    public static PointD operator +(PointD a, PointD b) => new(a.X+b.X,a.Y+b.Y);
    public static PointD operator -(PointD a, PointD b) => new(a.X-b.X,a.Y-b.Y);
    public double DistanceTo(PointD p) => Math.Sqrt((X-p.X)*(X-p.X)+(Y-p.Y)*(Y-p.Y));
}
public record struct RectD(double X,double Y,double Width,double Height)
{
    public RectD(PointD a,PointD b):this(Math.Min(a.X,b.X),Math.Min(a.Y,b.Y),Math.Abs(a.X-b.X),Math.Abs(a.Y-b.Y)){}
    public bool Contains(PointD p,double padding=0) => p.X>=X-padding&&p.Y>=Y-padding&&p.X<=X+Width+padding&&p.Y<=Y+Height+padding;
    public PointD[] Corners => [new(X,Y),new(X+Width,Y),new(X+Width,Y+Height),new(X,Y+Height)];
    public RectD Intersection(RectD r) { var x=Math.Max(X,r.X); var y=Math.Max(Y,r.Y); return new(x,y,Math.Max(0,Math.Min(X+Width,r.X+r.Width)-x),Math.Max(0,Math.Min(Y+Height,r.Y+r.Height)-y)); }
}
public readonly record struct RgbaColor(double R,double G,double B,double A=1)
{
    public static RgbaColor Pink => new(1,.16,.43);
    public static RgbaColor White => new(1,1,1);
    [JsonIgnore] public bool IsValid => new[]{R,G,B,A}.All(v=>double.IsFinite(v)&&v>=0&&v<=1);
}
public enum ToolKind { Select,Arrow,Text,Rectangle,RoundedRectangle,Ellipse,Line,Pen,Highlight,Stamp,Pixelate,Crop }
public sealed class AnnotationStyle
{
    public RgbaColor Color { get; set; } = RgbaColor.Pink;
    public double Width { get; set; } = 6;
    public double FontSize { get; set; } = 32;
    public bool Filled { get; set; }
}
public sealed class Annotation
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public ToolKind Tool { get; set; }
    public List<PointD> Points { get; set; } = [];
    public AnnotationStyle Style { get; set; } = new();
    public string Text { get; set; } = "";
    public string Stamp { get; set; } = "✓";
    [JsonIgnore] public RectD? TextBox => Tool==ToolKind.Text&&Points.Count==2 ? new RectD(Points[0],Points[1]):null;
    [JsonIgnore] public RectD Bounds
    {
        get {
            if(Points.Count==0) return new(0,0,0,0);
            if(TextBox is { } box) return box;
            var p=Points[0];
            if(Tool==ToolKind.Text) { var lines=Text.Split('\n'); return new(p.X,p.Y,Math.Max(Style.FontSize,lines.Max(x=>x.Length)*Style.FontSize),lines.Length*Style.FontSize*1.3); }
            if(Tool==ToolKind.Stamp) { var s=Style.FontSize*1.8;return new(p.X,p.Y,s+Text.Length*Style.FontSize*.7,s*1.4); }
            var minX=Points.Min(x=>x.X); var minY=Points.Min(x=>x.Y); return new(minX,minY,Points.Max(x=>x.X)-minX,Points.Max(x=>x.Y)-minY);
        }
    }
    public bool Hit(PointD p,double tolerance)
    {
        if(Tool is ToolKind.Arrow or ToolKind.Line or ToolKind.Pen or ToolKind.Highlight) {
            for(var i=1;i<Points.Count;i++) { var a=Points[i-1];var b=Points[i];var dx=b.X-a.X;var dy=b.Y-a.Y;var d=dx*dx+dy*dy;var t=d==0?0:Math.Clamp(((p.X-a.X)*dx+(p.Y-a.Y)*dy)/d,0,1);if(p.DistanceTo(new(a.X+t*dx,a.Y+t*dy))<=tolerance+Style.Width)return true; }
            return false;
        }
        return Bounds.Contains(p,tolerance);
    }
    public void Move(PointD delta) { for(var i=0;i<Points.Count;i++)Points[i]+=delta; }
}
public sealed class CaptoDocument
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public string Name { get; set; } = "";
    public int SourceWidth { get; set; }
    public int SourceHeight { get; set; }
    public List<Annotation> Objects { get; set; } = [];
    public RectD Crop { get; set; }
    [JsonIgnore(Condition=JsonIgnoreCondition.WhenWritingNull)] public RectD? ImageClip { get; set; }
    public int QuarterTurns { get; set; }
    public int OutputWidth { get; set; }
    public int OutputHeight { get; set; }
    public double JpegQuality { get; set; } = .9;
    public RgbaColor JpegBackground { get; set; } = RgbaColor.White;
    public CaptoDocument(){}
    public CaptoDocument(string name,int width,int height) { Name=name;SourceWidth=OutputWidth=width;SourceHeight=OutputHeight=height;Crop=new(0,0,width,height); }
    [JsonIgnore] public PointD RotatedSize => QuarterTurns%2==0?new(Crop.Width,Crop.Height):new(Crop.Height,Crop.Width);
    public PointD OutputPoint(PointD p)
    {
        var a=p.X-Crop.X;var b=p.Y-Crop.Y;
        var q=QuarterTurns switch {1=>new PointD(Crop.Height-b,a),2=>new PointD(Crop.Width-a,Crop.Height-b),3=>new PointD(b,Crop.Width-a),_=>new PointD(a,b)};
        return new(q.X*OutputWidth/RotatedSize.X,q.Y*OutputHeight/RotatedSize.Y);
    }
    public PointD SourcePoint(PointD p)
    {
        var a=p.X*RotatedSize.X/OutputWidth;var b=p.Y*RotatedSize.Y/OutputHeight;
        var q=QuarterTurns switch {1=>new PointD(b,Crop.Height-a),2=>new PointD(Crop.Width-a,Crop.Height-b),3=>new PointD(Crop.Width-b,a),_=>new PointD(a,b)};
        return new(q.X+Crop.X,q.Y+Crop.Y);
    }
    public void Rotate(int turns) { QuarterTurns=((QuarterTurns+turns)%4+4)%4;if(Math.Abs(turns)%2==1)(OutputWidth,OutputHeight)=(OutputHeight,OutputWidth); }
    public void ApplyCrop(RectD rect)
    {
        var r=Crop.Intersection(rect);if(r.Width<1||r.Height<1)return;
        var sx=(double)OutputWidth/RotatedSize.X;var sy=(double)OutputHeight/RotatedSize.Y;
        Crop=r;OutputWidth=Math.Max(1,(int)Math.Round(RotatedSize.X*sx,MidpointRounding.AwayFromZero));OutputHeight=Math.Max(1,(int)Math.Round(RotatedSize.Y*sy,MidpointRounding.AwayFromZero));
        if(ImageClip is { } clip){var visible=clip.Intersection(r);ImageClip=visible.Width>0&&visible.Height>0?visible:new(0,0,0,0);}
    }
    public void ExpandCanvas(RectD rect)
    {
        if(!new[]{rect.X,rect.Y,rect.Width,rect.Height}.All(double.IsFinite)||rect.Width<0||rect.Height<0||Math.Abs(rect.X)>=1_000_000||Math.Abs(rect.Y)>=1_000_000||rect.Width>=2_000_000||rect.Height>=2_000_000)return;
        if(rect.X>=Crop.X&&rect.Y>=Crop.Y&&rect.X+rect.Width<=Crop.X+Crop.Width&&rect.Y+rect.Height<=Crop.Y+Crop.Height)return;
        var left=Math.Floor(Math.Min(Crop.X,rect.X));var top=Math.Floor(Math.Min(Crop.Y,rect.Y));
        var right=Math.Ceiling(Math.Max(Crop.X+Crop.Width,rect.X+rect.Width));var bottom=Math.Ceiling(Math.Max(Crop.Y+Crop.Height,rect.Y+rect.Height));
        var sx=(double)OutputWidth/RotatedSize.X;var sy=(double)OutputHeight/RotatedSize.Y;
        ImageClip ??= Crop.Intersection(new(0,0,SourceWidth,SourceHeight));Crop=new(left,top,right-left,bottom-top);
        OutputWidth=(int)Math.Clamp(Math.Round(RotatedSize.X*sx,MidpointRounding.AwayFromZero),1,int.MaxValue);
        OutputHeight=(int)Math.Clamp(Math.Round(RotatedSize.Y*sy,MidpointRounding.AwayFromZero),1,int.MaxValue);
    }
    public void Validate()
    {
        static void Bad()=>throw new InvalidDataException("Invalid Capto document.");
        if(Id==Guid.Empty||Name is null||SourceWidth<=0||SourceHeight<=0||SourceWidth>16000||SourceHeight>16000||(long)SourceWidth*SourceHeight>40_000_000||OutputWidth<=0||OutputHeight<=0||OutputWidth>16000||OutputHeight>16000||(long)OutputWidth*OutputHeight>40_000_000||QuarterTurns is <0 or >3||!new[]{Crop.X,Crop.Y,Crop.Width,Crop.Height,JpegQuality}.All(double.IsFinite)||Crop.Width<1||Crop.Height<1||JpegQuality<0||JpegQuality>1||!JpegBackground.IsValid||Objects is null||Objects.Count>10000||Objects.Select(o=>o.Id).Distinct().Count()!=Objects.Count)Bad();
        if(ImageClip is { } clip){if(!new[]{clip.X,clip.Y,clip.Width,clip.Height}.All(double.IsFinite)||clip.X<0||clip.Y<0||clip.Width<0||clip.Height<0||clip.X+clip.Width>SourceWidth+.001||clip.Y+clip.Height>SourceHeight+.001||Math.Abs(Crop.X)>=1_000_000||Math.Abs(Crop.Y)>=1_000_000||Crop.Width>16000||Crop.Height>16000)Bad();}
        else if(Crop.X<0||Crop.Y<0||Crop.X+Crop.Width>SourceWidth+.001||Crop.Y+Crop.Height>SourceHeight+.001)Bad();
        var items=Objects ?? throw new InvalidDataException("Missing objects.");
        foreach(var o in items) {
            if(o is null)throw new InvalidDataException("Null annotation.");
            if(o.Id==Guid.Empty||!Enum.IsDefined(o.Tool)||o.Tool is ToolKind.Select or ToolKind.Crop||o.Points is null||o.Points.Count==0||o.Points.Count>100000||((o.Tool is not ToolKind.Text and not ToolKind.Stamp)&&o.Points.Count<2)||o.Text is null||o.Text.Length>10000||o.Stamp is null||o.Style is null||!o.Points.All(p=>double.IsFinite(p.X)&&double.IsFinite(p.Y)&&Math.Abs(p.X)<1_000_000&&Math.Abs(p.Y)<1_000_000)||!double.IsFinite(o.Style.Width)||o.Style.Width<1||o.Style.Width>256||!double.IsFinite(o.Style.FontSize)||o.Style.FontSize<.1||o.Style.FontSize>512||!o.Style.Color.IsValid)Bad();
            if(o.TextBox is { } b&&(b.Width<8||b.Height<8||b.Width>16000||b.Height>16000))Bad();
        }
    }
    public CaptoDocument Clone()=>CaptoJson.ReadDocument(CaptoJson.WriteDocument(this));
}
public static class CaptoJson
{
    public static readonly JsonSerializerOptions Options=new() { PropertyNamingPolicy=JsonNamingPolicy.CamelCase,WriteIndented=true,UnmappedMemberHandling=JsonUnmappedMemberHandling.Disallow,PropertyNameCaseInsensitive=false,Converters={new JsonStringEnumConverter<ToolKind>(JsonNamingPolicy.CamelCase,allowIntegerValues:false)} };
    public static byte[] WriteDocument(CaptoDocument document) { document.Validate();return JsonSerializer.SerializeToUtf8Bytes(document,Options); }
    public static CaptoDocument ReadDocument(ReadOnlySpan<byte> data)
    {
        using var tree=JsonDocument.Parse(data.ToArray());
        Require(tree.RootElement,"id","name","sourceWidth","sourceHeight","objects","crop","quarterTurns","outputWidth","outputHeight","jpegQuality","jpegBackground");
        Require(tree.RootElement.GetProperty("crop"),"x","y","width","height");
        if(tree.RootElement.TryGetProperty("imageClip",out var clip))Require(clip,"x","y","width","height");
        Require(tree.RootElement.GetProperty("jpegBackground"),"r","g","b","a");
        foreach(var item in tree.RootElement.GetProperty("objects").EnumerateArray()) {
            Require(item,"id","tool","points","style","text","stamp");
            foreach(var point in item.GetProperty("points").EnumerateArray())Require(point,"x","y");
            var style=item.GetProperty("style");Require(style,"color","width","fontSize","filled");
            Require(style.GetProperty("color"),"r","g","b","a");
        }
        var d=JsonSerializer.Deserialize<CaptoDocument>(data,Options)??throw new InvalidDataException("Empty document.");d.Validate();return d;
    }
    private static void Require(JsonElement value,params string[] names)
    {
        if(value.ValueKind!=JsonValueKind.Object)throw new InvalidDataException("Invalid JSON object.");
        foreach(var name in names)if(!value.TryGetProperty(name,out _))throw new InvalidDataException("Missing model field: "+name);
    }
}
