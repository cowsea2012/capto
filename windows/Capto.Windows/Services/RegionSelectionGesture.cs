using Capto.Core;

namespace Capto.Windows.Services;

/// <summary>Physical-pixel input state; release is authoritative even if a move arrives with the button already up.</summary>
public sealed class RegionSelectionGesture
{
    public PointD? Start {get;private set;}
    private bool pressed;

    // A short first click can still be followed by a second click to select a region.
    public bool MouseDown(PointD point)
    {
        if(Start is not null&&!pressed)return true;
        Start=point;pressed=true;return false;
    }

    public bool MouseUp(PointD point)
    {
        if(!pressed)return false;
        pressed=false;
        if(Start is not { } first)return false;
        var dx=point.X-first.X;var dy=point.Y-first.Y;
        return dx*dx+dy*dy>9;
    }
}
