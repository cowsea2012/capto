import Foundation

/// Transient crop geometry in the current output's pixel coordinates.
/// Keeping this separate from source space makes every handle follow the visible axes.
public struct CropSelection: Equatable {
    public enum Handle: Int, CaseIterable { case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left }
    public private(set) var rect: Rect
    public let limit: Rect
    public let minimum: Point

    public init(document: Document) {
        limit=Rect(x:0,y:0,width:Double(document.outputWidth),height:Double(document.outputHeight))
        minimum=Point(max(1,ceil(limit.width/document.rotatedSize.x)),max(1,ceil(limit.height/document.rotatedSize.y)))
        rect=limit
    }
    public var handles: [Point] {
        let r=rect, mx=r.x+r.width/2, my=r.y+r.height/2
        return [Point(r.x,r.y),Point(mx,r.y),Point(r.x+r.width,r.y),Point(r.x+r.width,my),
                Point(r.x+r.width,r.y+r.height),Point(mx,r.y+r.height),Point(r.x,r.y+r.height),Point(r.x,my)]
    }
    public mutating func resize(_ handle: Handle, to point: Point) {
        guard point.x.isFinite, point.y.isFinite else { return }
        var left=rect.x, right=rect.x+rect.width, top=rect.y, bottom=rect.y+rect.height
        if [.topLeft,.left,.bottomLeft].contains(handle) { left=min(right-minimum.x,max(0,point.x.rounded())) }
        if [.topRight,.right,.bottomRight].contains(handle) { right=max(left+minimum.x,min(limit.width,point.x.rounded())) }
        if [.topLeft,.top,.topRight].contains(handle) { top=min(bottom-minimum.y,max(0,point.y.rounded())) }
        if [.bottomLeft,.bottom,.bottomRight].contains(handle) { bottom=max(top+minimum.y,min(limit.height,point.y.rounded())) }
        rect=Rect(x:left,y:top,width:right-left,height:bottom-top)
    }
    public mutating func move(by delta: Point) {
        guard delta.x.isFinite, delta.y.isFinite else { return }
        rect.x=min(limit.width-rect.width,max(0,(rect.x+delta.x).rounded()))
        rect.y=min(limit.height-rect.height,max(0,(rect.y+delta.y).rounded()))
    }
    public mutating func setSize(width: Double, height: Double) {
        guard width.isFinite,height.isFinite else { return }
        rect.width=min(limit.width,max(minimum.x,width.rounded()))
        rect.height=min(limit.height,max(minimum.y,height.rounded()))
        rect.x=min(rect.x,limit.width-rect.width); rect.y=min(rect.y,limit.height-rect.height)
    }
    public mutating func draw(from a: Point, to b: Point) {
        guard [a.x,a.y,b.x,b.y].allSatisfy(\.isFinite) else { return }
        let a=Point(min(limit.width,max(0,a.x.rounded())),min(limit.height,max(0,a.y.rounded())))
        let b=Point(min(limit.width,max(0,b.x.rounded())),min(limit.height,max(0,b.y.rounded())))
        rect=Rect(a,b); setSize(width:rect.width,height:rect.height)
    }
    public func sourceRect(in document: Document) -> Rect {
        Rect(document.sourcePoint(rect.corners[0]),document.sourcePoint(rect.corners[2]))
    }
}
