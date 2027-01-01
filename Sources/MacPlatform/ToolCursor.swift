import AppKit
import EditorCore

/// Original vector artwork, rendered at the display scale by NSImage.
/// The drawing hotspot is the arrow tip, pen nib or small cross, never the badge centre.
@MainActor public enum ToolCursor {
    public static func make(tool: Tool, color: Color, stamp: String) -> NSCursor {
        if tool == .select { return .arrow }
        let tip=NSPoint(x:7,y:29)
        let image=NSImage(size:NSSize(width:40,height:40),flipped:true) { _ in
            func outline(_ path: NSBezierPath, filled: Bool = false, width: CGFloat = 2) {
                path.lineJoinStyle = .round; path.lineCapStyle = .round
                NSColor.white.setStroke(); path.lineWidth=width+3; path.stroke()
                NSColor.black.setStroke(); path.lineWidth=width+1; path.stroke()
                color.nsColor.withAlphaComponent(1).setStroke(); path.lineWidth=width; path.stroke()
                if filled { color.nsColor.withAlphaComponent(1).setFill(); path.fill() }
            }
            func polygon(_ points: [NSPoint]) -> NSBezierPath {
                let p=NSBezierPath(); p.move(to:points[0]); points.dropFirst().forEach{p.line(to:$0)}; p.close(); return p
            }
            func cross() {
                let p=NSBezierPath(); p.move(to:.init(x:2,y:29)); p.line(to:.init(x:12,y:29))
                p.move(to:.init(x:7,y:24)); p.line(to:.init(x:7,y:34)); outline(p,width:1)
            }
            let box=NSRect(x:17,y:5,width:18,height:16)
            switch tool {
            case .arrow:
                let arrow=Annotation(tool:.arrow,points:[.init(33,4),.init(tip.x,tip.y)])
                outline(polygon(AnnotationInteraction.arrowPoints(arrow).map(\.nsPoint)),filled:true,width:0.8)
            case .pen,.highlight:
                let nib=polygon([tip,.init(x:10,y:21),.init(x:15,y:26)])
                let body=polygon([.init(x:12,y:19),.init(x:26,y:5),.init(x:33,y:12),.init(x:19,y:26)])
                outline(nib,filled:true,width:1); outline(body,filled:tool == .highlight,width:2)
                if tool == .highlight {
                    let p=NSBezierPath(); p.move(to:.init(x:5,y:34)); p.line(to:.init(x:20,y:34)); outline(p,width:3)
                }
            case .rectangle: cross(); outline(NSBezierPath(rect:box))
            case .roundedRectangle: cross(); outline(NSBezierPath(roundedRect:box,xRadius:5,yRadius:5))
            case .ellipse: cross(); outline(NSBezierPath(ovalIn:box))
            case .line:
                cross(); let p=NSBezierPath(); p.move(to:.init(x:17,y:20)); p.line(to:.init(x:34,y:5)); outline(p)
            case .text,.stamp:
                cross()
                if tool == .stamp { outline(NSBezierPath(ovalIn:NSRect(x:16,y:3,width:21,height:21))) }
                let text=(tool == .text ? "a" : stamp) as NSString
                let attrs: [NSAttributedString.Key:Any]=[.font:NSFont.systemFont(ofSize:tool == .text ? 25 : 17,weight:.bold),.foregroundColor:color.nsColor.withAlphaComponent(1),.strokeColor:NSColor.white,.strokeWidth: -5]
                text.draw(at:NSPoint(x:tool == .text ? 18 : 19,y:0),withAttributes:attrs)
            case .pixelate:
                cross()
                for row in 0..<3 { for col in 0..<3 {
                    let p=NSBezierPath(rect:NSRect(x:17+col*6,y:4+row*6,width:5,height:5))
                    NSColor.white.setStroke(); p.lineWidth=2; p.stroke()
                    (row+col)%2 == 0 ? NSColor.black.setFill() : NSColor.lightGray.setFill(); p.fill()
                } }
            case .crop:
                cross(); let p=NSBezierPath(); p.move(to:.init(x:20,y:2)); p.line(to:.init(x:20,y:19)); p.line(to:.init(x:37,y:19))
                p.move(to:.init(x:16,y:7)); p.line(to:.init(x:32,y:7)); p.line(to:.init(x:32,y:24)); outline(p)
            case .select: break
            }
            return true
        }
        return NSCursor(image:image,hotSpot:tip)
    }
}
