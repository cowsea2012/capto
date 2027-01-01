import AppKit
import ImageIO
import UniformTypeIdentifiers
import EditorCore
import PlatformContracts

extension Color {
    public var nsColor: NSColor { NSColor(srgbRed:r,green:g,blue:b,alpha:a) }
    public init(_ c: NSColor) { let c=c.usingColorSpace(.sRGB) ?? .systemPink; self.init(c.redComponent,c.greenComponent,c.blueComponent,c.alphaComponent) }
}
extension Point { public var nsPoint: NSPoint { .init(x:x,y:y) }; public init(_ p: NSPoint) { self.init(p.x,p.y) } }
extension Rect { public var nsRect: NSRect { .init(x:x,y:y,width:width,height:height) } }

public enum ImageCodec {
    public static func decode(_ data: Data) throws -> CGImage {
        guard data.count <= 256*1024*1024, let source=CGImageSourceCreateWithData(data as CFData,nil),
              let props=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
              let w=props[kCGImagePropertyPixelWidth] as? Int, let h=props[kCGImagePropertyPixelHeight] as? Int,
              w>0,h>0,w<=16000,h<=16000,w*h<=40_000_000,
              let image=CGImageSourceCreateImageAtIndex(source,0,[kCGImageSourceShouldCacheImmediately:true] as CFDictionary) else { throw ModelError.invalidDocument }
        return image
    }
    public static func encode(_ image: CGImage, format: ImageFormat = .png, quality: Double = 0.9) throws -> Data {
        let result=NSMutableData()
        guard let dest=CGImageDestinationCreateWithData(result, (format == .png ? UTType.png.identifier : UTType.jpeg.identifier) as CFString,1,nil) else { throw ServiceError.unavailable(MacText.imageEncoder) }
        CGImageDestinationAddImage(dest,image,[kCGImageDestinationLossyCompressionQuality:quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw ServiceError.unavailable(MacText.encodeImage) }; return result as Data
    }
    /// Apply EXIF orientation, then genuinely convert pixels into sRGB through a color-managed context.
    public static func importImage(_ data: Data) throws -> ImageAsset {
        _ = try decode(data)
        guard let src=CGImageSourceCreateWithData(data as CFData,nil),
              let cg=CGImageSourceCreateThumbnailAtIndex(src,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:16000] as CFDictionary),
              let ctx=context(cg.width,cg.height) else { throw ModelError.invalidDocument }
        ctx.draw(cg,in:CGRect(x:0,y:0,width:cg.width,height:cg.height))
        guard let normalized=ctx.makeImage() else { throw ModelError.invalidDocument }
        return .init(data:try encode(normalized),width:cg.width,height:cg.height)
    }
    public static func context(_ width: Int, _ height: Int) -> CGContext? {
        CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:width*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)
    }
}
@MainActor public final class MacRenderer: ImageRenderer {
    private var cachedData: Data?; private var cachedImage: CGImage?
    public init() {}
    public func sourceImage(_ source: Data) throws -> CGImage {
        if cachedData == source, let cachedImage { return cachedImage }
        let image=try ImageCodec.decode(source); cachedData=source; cachedImage=image; return image
    }
    public func render(_ document: Document, source: Data, format: ImageFormat) throws -> ImageAsset {
        let cg=try renderCG(document,source:source,format:format)
        return .init(data:try ImageCodec.encode(cg,format:format,quality:document.jpegQuality),width:cg.width,height:cg.height)
    }
    public func renderCG(_ document: Document, source: Data, format: ImageFormat = .png, maxDimension: Int? = nil) throws -> CGImage {
        try document.validated(); var d=document
        if let maxDimension { let s=min(1,Double(maxDimension)/Double(max(d.outputWidth,d.outputHeight))); d.outputWidth=max(1,Int(Double(d.outputWidth)*s)); d.outputHeight=max(1,Int(Double(d.outputHeight)*s)) }
        guard let ctx=ImageCodec.context(d.outputWidth,d.outputHeight) else { throw ServiceError.unavailable(MacText.imageTooLarge) }
        let base=try sourceImage(source)
        guard base.width == d.sourceWidth, base.height == d.sourceHeight else { throw ServiceError.unavailable(MacText.sourceSize) }
        ctx.translateBy(x:0,y:CGFloat(d.outputHeight)); ctx.scaleBy(x:1,y:-1)
        if format == .jpeg { ctx.setFillColor(d.jpegBackground.nsColor.cgColor); ctx.fill(CGRect(x:0,y:0,width:d.outputWidth,height:d.outputHeight)) }
        let p=d.outputPoint(.init(0,0)), x=d.outputPoint(.init(1,0)), y=d.outputPoint(.init(0,1))
        ctx.concatenate(CGAffineTransform(a:x.x-p.x,b:x.y-p.y,c:y.x-p.x,d:y.y-p.y,tx:p.x,ty:p.y))
        if let clip=d.imageClip {
            // Preserve original alpha inside the visible image, white only in the added canvas.
            ctx.addRect(d.crop.nsRect); if clip.width>0 && clip.height>0 { ctx.addRect(clip.nsRect) }
            ctx.setFillColor(NSColor.white.cgColor); ctx.drawPath(using:.eoFill)
            ctx.saveGState(); ctx.clip(to:clip.nsRect)
        }
        Self.drawImage(base,in:CGRect(x:0,y:0,width:d.sourceWidth,height:d.sourceHeight),context:ctx)
        // Privacy effects always sample the original base, never annotation text.
        for o in d.objects where o.tool == .pixelate {
            let r=o.bounds.intersection(.init(x:0,y:0,width:Double(base.width),height:Double(base.height))).nsRect.integral
            guard r.width>0,r.height>0,let patch=base.cropping(to:r) else { continue }
            let block=max(4,o.style.width*2)
            if let small=ImageCodec.context(max(1,Int(r.width/block)),max(1,Int(r.height/block))) {
                small.interpolationQuality = .low; small.draw(patch,in:CGRect(x:0,y:0,width:small.width,height:small.height))
                if let mosaic=small.makeImage() { ctx.saveGState(); ctx.interpolationQuality = .none; Self.drawImage(mosaic,in:r,context:ctx); ctx.restoreGState() }
            }
        }
        if d.imageClip != nil { ctx.restoreGState() }
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current=NSGraphicsContext(cgContext:ctx,flipped:true)
        for object in d.objects where object.tool != .pixelate { Self.draw(object) }
        NSGraphicsContext.restoreGraphicsState()
        guard let image=ctx.makeImage() else { throw ServiceError.unavailable(MacText.renderImage) }; return image
    }
    public static func drawImage(_ image: CGImage,in rect: CGRect,context: CGContext) {
        context.saveGState(); context.translateBy(x:rect.minX,y:rect.maxY); context.scaleBy(x:1,y:-1)
        context.draw(image,in:CGRect(origin:.zero,size:rect.size)); context.restoreGState()
    }
    private static func draw(_ o: Annotation) {
        guard let start=o.points.first else { return }
        let color=o.style.color.nsColor, w=o.style.width, r=o.bounds.nsRect
        color.setStroke(); color.setFill()
        let path=NSBezierPath(); path.lineWidth=w; path.lineCapStyle = .round; path.lineJoinStyle = .round
        switch o.tool {
        case .arrow:
            let pts=AnnotationInteraction.arrowPoints(o)
            guard let first=pts.first else { return }
            path.move(to:first.nsPoint); pts.dropFirst().forEach{path.line(to:$0.nsPoint)}; path.close(); path.fill()
        case .rectangle,.roundedRectangle,.ellipse:
            let shape: NSBezierPath = o.tool == .ellipse ? NSBezierPath(ovalIn:r) : o.tool == .roundedRectangle ? NSBezierPath(roundedRect:r,xRadius:min(20,r.width/4),yRadius:min(20,r.height/4)) : NSBezierPath(rect:r)
            shape.lineWidth=w; if o.style.filled { shape.fill() } else { shape.stroke() }
        case .line,.pen,.highlight:
            path.move(to:start.nsPoint)
            if o.tool == .pen || o.tool == .highlight {
                for i in 1..<o.points.count { let prev=o.points[i-1],cur=o.points[i]; let mid=Point((prev.x+cur.x)/2,(prev.y+cur.y)/2); path.curve(to:mid.nsPoint,controlPoint1:prev.nsPoint,controlPoint2:prev.nsPoint) }
                if let last=o.points.last { path.line(to:last.nsPoint) }
            } else { o.points.dropFirst().forEach{path.line(to:$0.nsPoint)} }
            if o.tool == .highlight { color.withAlphaComponent(0.28).setStroke(); path.lineWidth=w*4; path.lineCapStyle = .butt }; path.stroke()
        case .text:
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            if let box=o.textBox { NSBezierPath(rect:box.nsRect).addClip() }
            func drawText(_ attributes: [NSAttributedString.Key:Any]) {
                if let rect=TextLayout.contentRect(o) { (o.text as NSString).draw(with:rect,options:TextLayout.options,attributes:attributes) }
                else { (o.text as NSString).draw(at:start.nsPoint,withAttributes:attributes) }
            }
            let shadow=NSShadow(); shadow.shadowColor = NSColor.black.withAlphaComponent(0.3); shadow.shadowBlurRadius=2; shadow.shadowOffset=NSSize(width:0,height:1)
            var attrs=AnnotationInteraction.textAttributes(o.style); attrs[.shadow]=shadow; attrs[.strokeWidth]=8; attrs[.strokeColor]=NSColor.white
            drawText(attrs)
            attrs.removeValue(forKey:.strokeWidth); attrs.removeValue(forKey:.strokeColor); attrs.removeValue(forKey:.shadow)
            drawText(attrs)
        case .stamp:
            let s=o.style.fontSize*1.8, circle=CGRect(x:start.x,y:start.y,width:s,height:s)
            let tail=NSBezierPath(); tail.move(to:NSPoint(x:start.x+s*0.4,y:start.y+s*0.8)); tail.line(to:NSPoint(x:start.x+s*0.25,y:start.y+s*1.4)); tail.line(to:NSPoint(x:start.x+s*0.75,y:start.y+s*0.8)); tail.close(); tail.fill()
            NSBezierPath(ovalIn:circle).fill()
            let symbol=o.stamp as NSString, attrs: [NSAttributedString.Key:Any]=[.font:NSFont.systemFont(ofSize:o.style.fontSize,weight:.heavy),.foregroundColor:NSColor.white]
            let size=symbol.size(withAttributes:attrs); symbol.draw(at:NSPoint(x:circle.midX-size.width/2,y:circle.midY-size.height/2),withAttributes:attrs)
            (o.text as NSString).draw(at:NSPoint(x:circle.maxX+8,y:circle.midY-o.style.fontSize/2),withAttributes:[.font:NSFont.systemFont(ofSize:o.style.fontSize*0.7,weight:.bold),.foregroundColor:color,.strokeColor:NSColor.white,.strokeWidth:-4])
        default: break
        }
    }
}
@MainActor public final class MacClipboard: ClipboardService {
    private let pasteboard: NSPasteboard
    public init(pasteboard: NSPasteboard = .general) { self.pasteboard=pasteboard }
    public func readImage() throws -> ImageAsset {
        let pb=pasteboard
        guard let data=pb.data(forType:.png) ?? pb.data(forType:.tiff) else { throw ServiceError.unavailable(MacText.noClipboardImage) }; return try ImageCodec.importImage(data)
    }
    public func writeImage(_ image: ImageAsset) throws {
        let cg=try ImageCodec.decode(image.data), rep=NSBitmapImageRep(cgImage:cg)
        guard let tiff=rep.tiffRepresentation else { throw ServiceError.unavailable(MacText.tiff) }
        let item=NSPasteboardItem(); item.setData(image.data,forType:.png); item.setData(tiff,forType:.tiff)
        pasteboard.clearContents()
        guard pasteboard.writeObjects([item]) else { throw ServiceError.unavailable(MacText.clipboardWrite) }
    }
}
