import Foundation

public struct Point: Codable, Equatable, Sendable {
    public var x: Double; public var y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    public static func + (a: Self, b: Self) -> Self { .init(a.x+b.x, a.y+b.y) }
    public static func - (a: Self, b: Self) -> Self { .init(a.x-b.x, a.y-b.y) }
    public func distance(to p: Self) -> Double { hypot(x-p.x, y-p.y) }
}
public struct Rect: Codable, Equatable, Sendable {
    public var x: Double; public var y: Double; public var width: Double; public var height: Double
    public init(x: Double, y: Double, width: Double, height: Double) { self.x=x; self.y=y; self.width=width; self.height=height }
    public init(_ a: Point, _ b: Point) { self.init(x: min(a.x,b.x), y: min(a.y,b.y), width: abs(a.x-b.x), height: abs(a.y-b.y)) }
    public func contains(_ p: Point, padding: Double = 0) -> Bool { p.x >= x-padding && p.y >= y-padding && p.x <= x+width+padding && p.y <= y+height+padding }
    public var corners: [Point] { [.init(x,y), .init(x+width,y), .init(x+width,y+height), .init(x,y+height)] }
    public func intersection(_ r: Self) -> Self { let a=max(x,r.x), b=max(y,r.y); return .init(x:a,y:b,width:max(0,min(x+width,r.x+r.width)-a),height:max(0,min(y+height,r.y+r.height)-b)) }
}
public struct Color: Codable, Equatable, Sendable {
    public var r: Double; public var g: Double; public var b: Double; public var a: Double
    public init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) { self.r=r; self.g=g; self.b=b; self.a=a }
    public static let pink = Color(1,0.16,0.43)
    public static let white = Color(1,1,1)
}
public enum Tool: String, Codable, CaseIterable, Sendable {
    case select, arrow, text, rectangle, roundedRectangle, ellipse, line, pen, highlight, stamp, pixelate, crop
    /// Stamp remains decodable solely for existing projects.
    public static var available: [Tool] { allCases.filter { $0 != .stamp } }
    public var title: String { switch self {
    case .select: return "選取"; case .arrow: return "箭頭"; case .text: return "文字"; case .rectangle: return "矩形"
    case .roundedRectangle: return "圓角矩形"; case .ellipse: return "橢圓形"; case .line: return "直線"; case .pen: return "標記"
    case .highlight: return "反白工具"; case .stamp: return "圖章"; case .pixelate: return "像素化"; case .crop: return "裁剪"
    } }
}
public struct Style: Codable, Equatable, Sendable {
    public var color: Color = .pink
    public var width: Double = 6
    public var fontSize: Double = 32
    public var filled: Bool = false
    public init() {}
}
public struct Annotation: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID = UUID()
    public var tool: Tool
    public var points: [Point]
    public var style: Style
    public var text: String = ""
    public var stamp: String = "✓"
    /// Two text points define a resizable box; old one-point text keeps natural sizing.
    public var textBox: Rect? { tool == .text && points.count == 2 ? Rect(points[0],points[1]) : nil }
    public init(tool: Tool, points: [Point], style: Style = Style()) { self.tool=tool; self.points=points; self.style=style }
    public var bounds: Rect {
        guard let p=points.first else { return .init(x:0,y:0,width:0,height:0) }
        if let textBox { return textBox }
        if tool == .text { return .init(x:p.x,y:p.y,width:max(style.fontSize, Double(text.split(separator:"\n",omittingEmptySubsequences:false).map(\.count).max() ?? 1)*style.fontSize),height:Double(text.filter{$0 == "\n"}.count+1)*style.fontSize*1.3) }
        if tool == .stamp { let s=style.fontSize*1.8; return .init(x:p.x,y:p.y,width:s+Double(text.count)*style.fontSize*0.7,height:s*1.4) }
        return .init(x:points.map(\.x).min()!,y:points.map(\.y).min()!,width:points.map(\.x).max()!-points.map(\.x).min()!,height:points.map(\.y).max()!-points.map(\.y).min()!)
    }
    public func hit(_ p: Point, tolerance: Double) -> Bool {
        if [.arrow,.line,.pen,.highlight].contains(tool) {
            for (a,b) in zip(points,points.dropFirst()) {
                let dx=b.x-a.x, dy=b.y-a.y, d=dx*dx+dy*dy
                let t=d == 0 ? 0 : min(1,max(0,((p.x-a.x)*dx+(p.y-a.y)*dy)/d))
                if p.distance(to:.init(a.x+t*dx,a.y+t*dy)) <= tolerance+style.width { return true }
            }
            return false
        }
        return bounds.contains(p,padding:tolerance)
    }
    public mutating func move(by delta: Point) { points=points.map{$0+delta} }
}
/// Source coordinates are original pixels with a top-left origin. View zoom never enters this model.
public struct Document: Codable, Equatable, Sendable {
    public var id: UUID = UUID()
    public var name: String
    public var sourceWidth: Int; public var sourceHeight: Int
    public var objects: [Annotation] = []
    public var crop: Rect
    /// Visible source pixels when the canvas first expands. Nil keeps legacy image/crop behavior.
    /// Pixels outside this clip are white; the immutable source asset is never padded or replaced.
    public var imageClip: Rect? = nil
    public var quarterTurns: Int = 0
    public var outputWidth: Int; public var outputHeight: Int
    public var jpegQuality: Double = 0.9
    public var jpegBackground: Color = .white
    public init(name: String, width: Int, height: Int) { self.name=name; sourceWidth=width; sourceHeight=height; outputWidth=width; outputHeight=height; crop = .init(x:0,y:0,width:Double(width),height:Double(height)) }
    public var rotatedSize: Point { quarterTurns % 2 == 0 ? .init(crop.width,crop.height) : .init(crop.height,crop.width) }
    public func outputPoint(_ p: Point) -> Point {
        let a=p.x-crop.x, b=p.y-crop.y
        let q: Point
        switch quarterTurns { case 1: q = .init(crop.height-b,a); case 2: q = .init(crop.width-a,crop.height-b); case 3: q = .init(b,crop.width-a); default: q = .init(a,b) }
        return .init(q.x*Double(outputWidth)/rotatedSize.x,q.y*Double(outputHeight)/rotatedSize.y)
    }
    public func sourcePoint(_ p: Point) -> Point {
        let a=p.x*rotatedSize.x/Double(outputWidth), b=p.y*rotatedSize.y/Double(outputHeight)
        let q: Point
        switch quarterTurns { case 1: q = .init(b,crop.height-a); case 2: q = .init(crop.width-a,crop.height-b); case 3: q = .init(crop.width-b,a); default: q = .init(a,b) }
        return .init(q.x+crop.x,q.y+crop.y)
    }
    public mutating func rotate(_ turns: Int) { quarterTurns = (quarterTurns+turns+4)%4; if abs(turns)%2 == 1 { swap(&outputWidth,&outputHeight) } }
    public mutating func applyCrop(_ rect: Rect) {
        let r=crop.intersection(rect); guard r.width >= 1, r.height >= 1 else { return }
        let sx=Double(outputWidth)/rotatedSize.x, sy=Double(outputHeight)/rotatedSize.y
        crop=r; outputWidth=max(1,Int((rotatedSize.x*sx).rounded())); outputHeight=max(1,Int((rotatedSize.y*sy).rounded()))
        if let imageClip {
            let visible=imageClip.intersection(r)
            self.imageClip=visible.width>0 && visible.height>0 ? visible : .init(x:0,y:0,width:0,height:0)
        }
    }
    /// Grow only; callers commit this in the same history transaction as the annotation.
    public mutating func expandCanvas(toInclude rect: Rect) {
        guard [rect.x,rect.y,rect.width,rect.height].allSatisfy(\.isFinite), rect.width>=0, rect.height>=0,
              abs(rect.x)<1_000_000, abs(rect.y)<1_000_000, rect.width<2_000_000, rect.height<2_000_000 else { return }
        let left=floor(min(crop.x,rect.x)), top=floor(min(crop.y,rect.y))
        let right=ceil(max(crop.x+crop.width,rect.x+rect.width)), bottom=ceil(max(crop.y+crop.height,rect.y+rect.height))
        guard rect.x<crop.x || rect.y<crop.y || rect.x+rect.width>crop.x+crop.width || rect.y+rect.height>crop.y+crop.height else { return }
        let sx=Double(outputWidth)/rotatedSize.x, sy=Double(outputHeight)/rotatedSize.y
        if imageClip == nil { imageClip=crop.intersection(.init(x:0,y:0,width:Double(sourceWidth),height:Double(sourceHeight))) }
        crop = .init(x:left,y:top,width:right-left,height:bottom-top)
        outputWidth=max(1,Int((rotatedSize.x*sx).rounded())); outputHeight=max(1,Int((rotatedSize.y*sy).rounded()))
    }
    public func validated() throws {
        guard sourceWidth > 0, sourceHeight > 0, sourceWidth <= 16000, sourceHeight <= 16000, sourceWidth*sourceHeight <= 40_000_000,
              outputWidth > 0, outputHeight > 0, outputWidth <= 16000, outputHeight <= 16000, outputWidth*outputHeight <= 40_000_000,
              (0...3).contains(quarterTurns), [crop.x,crop.y,crop.width,crop.height,jpegQuality].allSatisfy(\.isFinite),
              crop.width >= 1, crop.height >= 1,
              (0...1).contains(jpegQuality), [jpegBackground.r,jpegBackground.g,jpegBackground.b,jpegBackground.a].allSatisfy({$0.isFinite && (0...1).contains($0)}), objects.count <= 10000, Set(objects.map(\.id)).count == objects.count else { throw ModelError.invalidDocument }
        for o in objects {
            guard ![.select,.crop].contains(o.tool), !o.points.isEmpty, ([.text,.stamp].contains(o.tool) || o.points.count >= 2), o.points.count <= 100000, o.text.count <= 10000,
                  o.points.allSatisfy({$0.x.isFinite && $0.y.isFinite && abs($0.x)<1_000_000 && abs($0.y)<1_000_000}),
                  o.style.width.isFinite, (1...256).contains(o.style.width), o.style.fontSize.isFinite, (0.1...512).contains(o.style.fontSize),
                  [o.style.color.r,o.style.color.g,o.style.color.b,o.style.color.a].allSatisfy({$0.isFinite && (0...1).contains($0)}) else { throw ModelError.invalidDocument }
        }
        if let imageClip {
            guard [imageClip.x,imageClip.y,imageClip.width,imageClip.height].allSatisfy(\.isFinite),
                  imageClip.x>=0, imageClip.y>=0, imageClip.width>=0, imageClip.height>=0,
                  imageClip.x+imageClip.width<=Double(sourceWidth)+0.001, imageClip.y+imageClip.height<=Double(sourceHeight)+0.001,
                  abs(crop.x)<1_000_000, abs(crop.y)<1_000_000, crop.width<=16000, crop.height<=16000 else { throw ModelError.invalidDocument }
        } else {
            guard crop.x>=0, crop.y>=0, crop.x+crop.width<=Double(sourceWidth)+0.001, crop.y+crop.height<=Double(sourceHeight)+0.001 else { throw ModelError.invalidDocument }
        }
        for o in objects where o.textBox != nil {
            guard let box=o.textBox, box.width>=8,box.height>=8,box.width<=16000,box.height<=16000 else { throw ModelError.invalidDocument }
        }
    }
}
public enum ModelError: Error, LocalizedError { case invalidDocument; public var errorDescription: String? { "圖片或專案資料無效；上限為 4,000 萬像素、單邊 16,000 像素。" } }

/// History shares immutable source image outside the model; bounded to 32 MB of serialized document states.
public struct History {
    public private(set) var document: Document
    private struct Entry { var name: String; var document: Document; var bytes: Int }
    private var past: [Entry] = []; private var future: [Entry] = []
    public var undoName: String? { past.last?.name }; public var redoName: String? { future.last?.name }
    public init(_ document: Document) { self.document=document }
    private func entry(_ name: String, _ doc: Document) -> Entry { .init(name:name,document:doc,bytes:(try? JSONEncoder().encode(doc).count) ?? 0) }
    public mutating func commit(_ name: String, _ new: Document) {
        guard new != document else { return }
        past.append(entry(name,document)); document=new; future=[]
        while past.count > 100 || past.reduce(0,{$0+$1.bytes}) > 32*1024*1024 { past.removeFirst() }
    }
    public mutating func undo() { guard let e=past.popLast() else { return }; future.append(entry(e.name,document)); document=e.document }
    public mutating func redo() { guard let e=future.popLast() else { return }; past.append(entry(e.name,document)); document=e.document }
}
