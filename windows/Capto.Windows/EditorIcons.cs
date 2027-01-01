using System.Windows;
using System.Windows.Controls;
using System.Windows.Data;
using System.Windows.Media;
using Capto.Core;
using ShapePath = System.Windows.Shapes.Path;

namespace Capto.Windows;

// Vector paths stay sharp at Windows display scaling; no font-icon dependency.
internal static class EditorIcons
{
    public static string ForTool(ToolKind tool) => tool switch
    {
        ToolKind.Select => "M 5 3 L 5 20 L 10 15 L 14 21 L 17 19 L 13 13 L 20 12 Z",
        ToolKind.Arrow => "M 4 20 L 20 4 M 9 4 L 20 4 L 20 15",
        ToolKind.Text => "M 4 5 L 20 5 M 12 5 L 12 21 M 8 21 L 16 21 M 4 5 L 4 8 M 20 5 L 20 8",
        ToolKind.Line => "M 4 20 L 20 4",
        ToolKind.Rectangle => "M 4 5 L 20 5 L 20 20 L 4 20 Z",
        ToolKind.RoundedRectangle => "M 8 5 L 16 5 Q 20 5 20 9 L 20 16 Q 20 20 16 20 L 8 20 Q 4 20 4 16 L 4 9 Q 4 5 8 5 Z",
        ToolKind.Ellipse => "M 21 12 A 9 8 0 1 1 3 12 A 9 8 0 1 1 21 12 Z",
        ToolKind.Pen => "M 4 17 L 3 21 L 8 20 L 21 7 L 17 3 Z M 14 6 L 18 10 M 4 17 L 8 20",
        ToolKind.Highlight => "M 5 14 L 14 4 L 21 11 L 12 20 Z M 5 14 L 3 20 L 8 22 L 12 20 M 3 23 L 19 23",
        ToolKind.Pixelate => "M 3 3 L 10 3 L 10 10 L 3 10 Z M 14 3 L 21 3 L 21 10 L 14 10 Z M 3 14 L 10 14 L 10 21 L 3 21 Z M 14 14 L 21 14 L 21 21 L 14 21 Z",
        ToolKind.Crop => "M 7 2 L 7 17 L 22 17 M 2 7 L 17 7 L 17 22 M 7 17 L 21 3",
        _ => "M 4 12 L 20 12"
    };
    public const string Open = "M 3 7 L 3 20 L 20 20 L 22 10 L 8 10 L 6 7 Z M 3 7 L 3 4 L 10 4 L 13 7 L 20 7 L 20 10";
    public const string Paste = "M 8 5 L 4 5 L 4 22 L 20 22 L 20 5 L 16 5 M 8 3 L 16 3 L 16 8 L 8 8 Z M 8 12 L 16 12 M 8 16 L 14 16";
    public const string Copy = "M 8 8 L 21 8 L 21 22 L 8 22 Z M 16 8 L 16 3 L 3 3 L 3 17 L 8 17";
    public const string Export = "M 4 14 L 4 21 L 20 21 L 20 14 M 12 16 L 12 3 M 7 8 L 12 3 L 17 8";
    public const string Undo = "M 8 5 L 3 10 L 8 15 M 3 10 L 15 10 Q 22 10 21 16 Q 21 21 15 21";
    public const string Redo = "M 16 5 L 21 10 L 16 15 M 21 10 L 9 10 Q 2 10 3 16 Q 3 21 9 21";
    public const string Capture = "M 8 4 L 4 4 L 4 8 M 16 4 L 20 4 L 20 8 M 4 16 L 4 20 L 8 20 M 20 16 L 20 20 L 16 20 M 12 7 L 12 17 M 7 12 L 17 12";
    public const string Chevron = "M 6 9 L 12 15 L 18 9";
    public const string Drag = "M 4 5 L 20 5 L 20 19 L 4 19 Z M 4 16 L 9 11 L 13 15 L 16 12 L 20 16 M 15 9 L 16 9";
    public const string More = "M 4 6 L 20 6 M 4 12 L 20 12 M 4 18 L 20 18";
    public const string Settings = "M 4 6 L 20 6 M 4 12 L 20 12 M 4 18 L 20 18 M 8 3 L 8 9 M 16 9 L 16 15 M 10 15 L 10 21";
    public const string Save = "M 4 3 L 17 3 L 21 7 L 21 21 L 4 21 Z M 8 3 L 8 10 L 17 10 L 17 3 M 8 21 L 8 14 L 17 14 L 17 21";
    public const string Refresh = "M 20 8 A 9 9 0 1 0 21 15 M 20 3 L 20 8 L 15 8";
    public const string Close = "M 6 6 L 18 18 M 18 6 L 6 18";
    public const string Keyboard = "M 3 6 L 21 6 L 21 19 L 3 19 Z M 6 10 L 7 10 M 11 10 L 12 10 M 16 10 L 17 10 M 6 14 L 7 14 M 11 14 L 12 14 M 16 14 L 17 14 M 8 17 L 16 17";

    public static FrameworkElement Glyph(string data, double size=18)
    {
        var path = new ShapePath { Data=Geometry.Parse(data), StrokeThickness=1.7,
            StrokeStartLineCap=PenLineCap.Round, StrokeEndLineCap=PenLineCap.Round,
            StrokeLineJoin=PenLineJoin.Round };
        path.SetBinding(ShapePath.StrokeProperty,new Binding("Foreground") { RelativeSource=new RelativeSource(RelativeSourceMode.FindAncestor,typeof(Control),1) });
        var grid=new Grid{Width=24,Height=24};grid.Children.Add(path);
        return new Viewbox{Width=size,Height=size,Child=grid,Stretch=Stretch.Uniform};
    }
    public static FrameworkElement Content(string path,string title,double size=18)
    {
        var row=new StackPanel{Orientation=Orientation.Horizontal,VerticalAlignment=VerticalAlignment.Center};
        row.Children.Add(Glyph(path,size));
        if(title.Length>0)row.Children.Add(new TextBlock{Text=title,Margin=new Thickness(7,0,0,0),VerticalAlignment=VerticalAlignment.Center});
        return row;
    }
}
