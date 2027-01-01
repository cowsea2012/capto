import AppKit
import EditorCore

/// Hit targets are measured in view points, after crop, rotation, output scaling and zoom.
public enum AnnotationInteraction {
    public static func canExpandCanvas(_ tool: Tool) -> Bool {
        ![.select,.crop,.pixelate,.stamp].contains(tool)
    }
    /// Include rendered ink, not selection handles, with two output pixels for antialiasing.
    public static func expandCanvas(_ document: inout Document, for object: Annotation) {
        guard canExpandCanvas(object.tool) else { return }
        let b=bounds(object)
        let ink: Double
        switch object.tool {
        case .arrow: ink=0
        case .text: ink=max(3,object.style.fontSize*0.08)
        case .highlight: ink=object.style.width*2
        default: ink=object.style.width/2
        }
        let scale=min(Double(document.outputWidth)/document.rotatedSize.x,Double(document.outputHeight)/document.rotatedSize.y)
        let padding=ink+2/scale
        document.expandCanvas(toInclude:.init(x:b.x-padding,y:b.y-padding,width:b.width+padding*2,height:b.height+padding*2))
    }
    public static func arrowPoints(_ o: Annotation) -> [Point] {
        guard let a=o.points.first, let b=o.points.last else { return [] }
        let dx=b.x-a.x, dy=b.y-a.y, length=hypot(dx,dy), w=o.style.width
        guard length>0 else { return [] }
        // A fine tail grows toward the shoulder. Cap width on short arrows so
        // a large selected size cannot produce a squat triangle or bow tie.
        let width=min(w,length/6), tail=width*0.08, shoulder=width*0.65
        let ux=dx/length, uy=dy/length, head=min(length*0.38,max(18,width*4.2))
        return [.init(a.x-uy*tail,a.y+ux*tail), .init(b.x-ux*head-uy*shoulder,b.y-uy*head+ux*shoulder),
                .init(b.x-ux*head-uy*width*1.8,b.y-uy*head+ux*width*1.8), b,
                .init(b.x-ux*head+uy*width*1.8,b.y-uy*head-ux*width*1.8),
                .init(b.x-ux*head+uy*shoulder,b.y-uy*head-ux*shoulder), .init(a.x+uy*tail,a.y-ux*tail)]
    }
    /// Creation only: existing arrows remain freely editable, even after zooming out.
    public static func canCreateArrow(_ o: Annotation, document: Document, zoom: Double) -> Bool {
        guard let a=o.points.first, let b=o.points.last else { return false }
        return document.outputPoint(a).distance(to:document.outputPoint(b))*zoom >= 8
    }
    public static func textAttributes(_ style: Style) -> [NSAttributedString.Key: Any] {
        TextLayout.attributes(style)
    }
    public static func bounds(_ o: Annotation) -> Rect {
        if o.tool == .arrow {
            let points=arrowPoints(o)
            if !points.isEmpty { return Annotation(tool:.line,points:points).bounds }
        }
        if let box=o.textBox { return box }
        guard o.tool == .text, let p=o.points.first else { return o.bounds }
        let size=(o.text as NSString).size(withAttributes:textAttributes(o.style))
        return Rect(x:p.x,y:p.y,width:max(1,size.width),height:max(o.style.fontSize*1.2,size.height))
    }
    /// UI bounds include highlight ink; model bounds stay unchanged for scaling and canvas expansion.
    public static func selectionBounds(_ o: Annotation) -> Rect {
        guard o.tool == .highlight, let first=o.points.first else { return bounds(o) }
        let path=CGMutablePath(); path.move(to:first.nsPoint)
        for (a,b) in zip(o.points,o.points.dropFirst()) {
            path.addCurve(to:Point((a.x+b.x)/2,(a.y+b.y)/2).nsPoint,control1:a.nsPoint,control2:a.nsPoint)
        }
        path.addLine(to:o.points.last!.nsPoint)
        // Match the renderer's smoothed path, fourfold width, flat caps and rounded joins.
        let ink=path.copy(strokingWithWidth:o.style.width*4,lineCap:.butt,lineJoin:.round,miterLimit:10).boundingBoxOfPath
        guard !ink.isNull, !ink.isEmpty else { return bounds(o) }
        return .init(x:ink.minX,y:ink.minY,width:ink.width,height:ink.height)
    }
    public static func handles(_ o: Annotation) -> [Point] {
        if o.tool == .text { return bounds(o).corners }
        if o.tool == .stamp { return [] }
        if [.arrow,.line].contains(o.tool) { return [o.points.first!,o.points.last!] }
        if o.tool == .highlight { let b=selectionBounds(o); return [b.corners[0],b.corners[2]] }
        return [o.bounds.corners[0],o.bounds.corners[2]]
    }
    public static func handle(_ o: Annotation, at point: Point, document: Document, zoom: Double) -> Int? {
        let p=document.outputPoint(point)
        let nearest=handles(o).enumerated().min { document.outputPoint($0.element).distance(to:p) < document.outputPoint($1.element).distance(to:p) }
        guard let nearest,document.outputPoint(nearest.element).distance(to:p)*zoom<=12 else { return nil }
        return nearest.offset
    }
    public static func hit(_ o: Annotation, at point: Point, document: Document, zoom: Double) -> Bool {
        if o.tool == .stamp { return false } // Legacy display only; the stamp tool has been removed.
        let path=CGMutablePath(), rect=bounds(o).nsRect
        var filled=o.style.filled
        switch o.tool {
        case .arrow:
            let points=arrowPoints(o); guard let first=points.first else { return false }
            path.move(to:first.nsPoint); points.dropFirst().forEach{path.addLine(to:$0.nsPoint)}; path.closeSubpath(); filled=true
        case .line,.pen,.highlight:
            guard let first=o.points.first else { return false }; path.move(to:first.nsPoint)
            if o.tool == .line { o.points.dropFirst().forEach{path.addLine(to:$0.nsPoint)} }
            else {
                for (a,b) in zip(o.points,o.points.dropFirst()) { path.addCurve(to:Point((a.x+b.x)/2,(a.y+b.y)/2).nsPoint,control1:a.nsPoint,control2:a.nsPoint) }
                path.addLine(to:o.points.last!.nsPoint)
            }
            filled=false
        case .ellipse: path.addEllipse(in:rect)
        case .roundedRectangle: path.addRoundedRect(in:rect,cornerWidth:min(20,rect.width/4),cornerHeight:min(20,rect.height/4))
        default: path.addRect(rect); if [.text,.stamp,.pixelate].contains(o.tool) { filled=true }
        }
        let region: CGPath = filled ? path : path.copy(strokingWithWidth:o.style.width*(o.tool == .highlight ? 4 : 1),lineCap:.round,lineJoin:.round,miterLimit:10)
        let origin=document.outputPoint(.init(0,0)), x=document.outputPoint(.init(1,0)), y=document.outputPoint(.init(0,1))
        var transform=CGAffineTransform(a:(x.x-origin.x)*zoom,b:(x.y-origin.y)*zoom,c:(y.x-origin.x)*zoom,d:(y.y-origin.y)*zoom,tx:origin.x*zoom,ty:origin.y*zoom)
        guard let viewPath=region.copy(using:&transform) else { return false }
        let p=document.outputPoint(point), q=CGPoint(x:p.x*zoom,y:p.y*zoom)
        return viewPath.contains(q) || viewPath.copy(strokingWithWidth:20,lineCap:.round,lineJoin:.round,miterLimit:10).contains(q)
    }
}
