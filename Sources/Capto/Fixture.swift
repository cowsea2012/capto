import AppKit
import MacPlatform
import PlatformContracts
@MainActor enum Fixture {
    static func make() throws -> ImageAsset {
        let width=1000,height=640,ctx=ImageCodec.context(1000,640)!
        ctx.setFillColor(NSColor(srgbRed:0.96,green:0.97,blue:0.99,alpha:1).cgColor); ctx.fill(CGRect(x:0,y:0,width:width,height:height))
        ctx.translateBy(x:0,y:640); ctx.scaleBy(x:1,y:-1)
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current=NSGraphicsContext(cgContext:ctx,flipped:true)
        NSColor.white.setFill(); NSBezierPath(roundedRect:NSRect(x:80,y:200,width:840,height:350),xRadius:14,yRadius:14).fill()
        let attrs: [NSAttributedString.Key:Any]=[.font:NSFont.systemFont(ofSize:22,weight:.medium),.foregroundColor:NSColor.darkGray]
        ("CAPTO   /   PROJECT NOTES" as NSString).draw(at:NSPoint(x:115,y:235),withAttributes:attrs)
        for (i,title) in ["01   擷取靈感","02   標註重點","03   複製與分享"].enumerated() { (title as NSString).draw(at:NSPoint(x:115,y:310+i*65),withAttributes:attrs) }
        ("本機處理  ·  可編輯專案" as NSString).draw(at:NSPoint(x:505,y:345),withAttributes:attrs)
        NSGraphicsContext.restoreGraphicsState()
        return .init(data:try ImageCodec.encode(ctx.makeImage()!),width:width,height:height)
    }
}
