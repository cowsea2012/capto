import Foundation
import AppKit
import EditorCore
import PlatformContracts
import DocumentStore

func fixture() throws -> StoredProject {
    let width=320,height=240
    let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:width,pixelsHigh:height,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:width*4,bitsPerPixel:32)!
    let pixels=rep.bitmapData!
    for y in 0..<height { for x in 0..<width {
        let i=(y*width+x)*4
        pixels[i]=UInt8(x%256); pixels[i+1]=UInt8(y%256); pixels[i+2]=180; pixels[i+3]=255
    }}
    var doc=Document(name:"Mac Windows 互通合成資料",width:width,height:height)
    doc.id=UUID(uuidString:"f56a5c0b-cf84-459e-84f0-756d120a914e")!
    for (i,tool) in Tool.allCases.filter({ ![.select,.crop].contains($0) }).enumerated() {
        var style=Style(); style.width=Double(i+2); style.fontSize=24; style.color=Color(0.8,0.1,0.4,tool == .highlight ? 0.4 : 1); style.filled = i%2 == 0
        var a=Annotation(tool:tool,points:[Point(24+Double(i)*8,28+Double(i)*10),Point(160+Double(i)*4,96+Double(i)*6)],style:style)
        a.id=UUID(uuidString:String(format:"f56a5c0b-cf84-459e-84f0-%012d",i+1))!
        if tool == .pen || tool == .highlight { a.points.append(Point(240,150)) }
        if tool == .text { a.text="繁體中文 IME\nEditable box" }
        if tool == .stamp { a.points=[Point(220,24)]; a.text="Legacy"; a.stamp="?" }
        doc.objects.append(a)
    }
    doc.applyCrop(Rect(x:10,y:8,width:290,height:218)); doc.rotate(1)
    doc.outputWidth=436; doc.outputHeight=435
    doc.jpegQuality=0.83; doc.jpegBackground=Color(0.9,0.95,1)
    try doc.validated()
    return StoredProject(document:doc,source:rep.representation(using:.png,properties:[:])!)
}
let args=CommandLine.arguments
let store=ProjectStore()
guard args.count >= 3 else { fatalError("generate <path.capto> | verify <original.capto> <roundtrip.capto>") }
if ["generate","generate-expanded"].contains(args[1]) {
    var project=try fixture()
    if args[1] == "generate-expanded" {
        let arrow=Annotation(tool:.arrow,points:[.init(-50,-80),.init(180,100)])
        project.document.objects.append(arrow)
        project.document.expandCanvas(toInclude:.init(x:-52,y:-82,width:374,height:324))
    }
    try store.save(project,preview:nil,to:URL(fileURLWithPath:args[2]))
    print("SWIFT_FIXTURE_GENERATED \(args[2])")
} else if args[1] == "resave",args.count == 4 {
    let project=try store.load(URL(fileURLWithPath:args[2]))
    try store.save(project,preview:nil,to:URL(fileURLWithPath:args[3]))
    print("SWIFT_RESAVED expanded Windows project")
} else if args[1] == "verify",args.count == 4 {
    let original=try store.load(URL(fileURLWithPath:args[2]))
    let roundtrip=try store.load(URL(fileURLWithPath:args[3]))
    guard original.document == roundtrip.document, original.source == roundtrip.source else { fatalError("Mac/Windows roundtrip semantic mismatch") }
    for p in [Point(10,8),Point(160,120),Point(300,226)] {
        let result=roundtrip.document.sourcePoint(roundtrip.document.outputPoint(p))
        guard result.distance(to:p)<0.000001 else { fatalError("Transform mismatch") }
    }
    print("SWIFT_ROUNDTRIP_VERIFIED all objects, text box, legacy stamp, source bytes, transform, styles")
} else { fatalError("Unknown interop command") }
