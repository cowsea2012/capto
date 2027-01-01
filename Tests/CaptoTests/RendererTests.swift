import Testing
import Foundation
import AppKit
import EditorCore
import MacPlatform
import PlatformContracts
final class RendererTests {
    @Test @MainActor func renderedArrowGrowsFromFineTailToBroadShoulder() throws {
        let context=ImageCodec.context(300,120)!
        let data=try ImageCodec.encode(context.makeImage()!)
        var d=Document(name:"taper",width:300,height:120)
        var arrow=Annotation(tool:.arrow,points:[.init(20,60),.init(280,60)])
        arrow.style.width=18; d.objects=[arrow]
        let image=try MacRenderer().renderCG(d,source:data)
        func thickness(_ x: Int) -> Int { (0..<120).filter{pixel(image,x,$0)[3]>128}.count }
        #expect(thickness(35)>0)
        #expect(thickness(175)>thickness(35)*3)
        #expect(thickness(210)>thickness(175))
    }

    func source(width: Int=80,height: Int=60) throws -> Data {
        let ctx=ImageCodec.context(width,height)!
        ctx.setFillColor(NSColor.red.cgColor); ctx.fill(CGRect(x:0,y:0,width:width/2,height:height))
        ctx.setFillColor(NSColor.blue.cgColor); ctx.fill(CGRect(x:width/2,y:0,width:width/2,height:height/2))
        return try ImageCodec.encode(ctx.makeImage()!)
    }
    func pixel(_ image: CGImage,_ x: Int,_ y: Int) -> [UInt8] {
        let ctx=ImageCodec.context(image.width,image.height)!; ctx.draw(image,in:CGRect(x:0,y:0,width:image.width,height:image.height))
        let bytes=ctx.data!.assumingMemoryBound(to:UInt8.self),i=(y*image.width+x)*4
        return (0..<4).map{bytes[i+$0]}
    }
    @Test @MainActor func testPNGTransparencyAndJPEGBackgroundAndOutputDimensions() throws {
        let r=MacRenderer(),d=Document(name:"test",width:80,height:60),data=try source()
        let png=try r.render(d,source:data,format:.png),jpeg=try r.render(d,source:data,format:.jpeg)
        let a=try ImageCodec.decode(png.data),b=try ImageCodec.decode(jpeg.data)
        expectEqual(a.width,80); expectEqual(a.height,60)
        // Find a transparent corner regardless of CG buffer scanline convention.
        let corners=[pixel(a,70,5),pixel(a,70,55)]; expectTrue(corners.contains{$0[3] == 0})
        let jpegCorners=[pixel(b,70,5),pixel(b,70,55)]; expectTrue(jpegCorners.contains{$0[0]>240 && $0[1]>240 && $0[2]>240})
        var transformed=d; transformed.applyCrop(.init(x:0,y:0,width:40,height:60)); transformed.rotate(1); transformed.outputWidth=120; transformed.outputHeight=80
        let output=try r.renderCG(transformed,source:data); expectEqual(output.width,120); expectEqual(output.height,80)
        expectGreater(pixel(output,60,40)[0],240); expectLess(pixel(output,60,40)[2],10)
    }
    @Test @MainActor func testAllToolsRenderWithTransformsAndStableEncoding() throws {
        var d=Document(name:"test",width:800,height:600); let data=try source(width:800,height:600)
        for (i,tool) in Tool.allCases.filter({$0 != .select && $0 != .crop}).enumerated() {
            var o=Annotation(tool:tool,points:[.init(Double(i*60+10),100),.init(Double(i*60+50),200)]); o.text="測試"; d.objects.append(o)
        }
        d.rotate(1); let r=MacRenderer(); let a=try r.render(d,source:data,format:.png),b=try r.render(d,source:data,format:.png)
        expectEqual(a.width,600); expectEqual(a.height,800); expectEqual(a.data,b.data)
        let cg=try ImageCodec.decode(a.data); expectEqual(cg.colorSpace?.name,CGColorSpace.sRGB)
    }
    @Test @MainActor func testPixelationDoesNotCoverLaterAnnotation() throws {
        var d=Document(name:"test",width:80,height:60)
        var cover=Annotation(tool:.rectangle,points:[.init(0,0),.init(80,60)]); cover.style.color=Color(0,1,0); cover.style.filled=true
        let mosaic=Annotation(tool:.pixelate,points:[.init(0,0),.init(80,60)])
        d.objects=[cover,mosaic]
        let image=try MacRenderer().renderCG(d,source:source()); let center=pixel(image,40,30)
        expectGreater(center[1],240); expectLess(center[0],10)
    }
    @Test @MainActor func testOversizedInputAndMismatchedProjectRejected() throws {
        var d=Document(name:"test",width:80,height:60); d.sourceWidth=81
        expectThrows(try MacRenderer().renderCG(d,source:source()))
        expectThrows(try ImageCodec.decode(Data("invalid".utf8)))
    }
}
