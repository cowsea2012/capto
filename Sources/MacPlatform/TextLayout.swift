import AppKit
import EditorCore

public enum TextLayout {
    public static let options: NSString.DrawingOptions = [.usesLineFragmentOrigin,.usesFontLeading]
    public static func attributes(_ style: Style) -> [NSAttributedString.Key:Any] {
        let paragraph=NSMutableParagraphStyle(); paragraph.lineBreakMode = .byWordWrapping
        return [.font:NSFont.systemFont(ofSize:style.fontSize,weight:.bold),.foregroundColor:style.color.nsColor,.paragraphStyle:paragraph]
    }
    public static func padding(_ fontSize: Double) -> Double { 2+fontSize*0.06 }
    public static func contentRect(_ annotation: Annotation) -> CGRect? {
        annotation.textBox?.nsRect.insetBy(dx:padding(annotation.style.fontSize),dy:padding(annotation.style.fontSize))
    }
    public static func measured(_ text: String, fontSize: Double, width: Double) -> NSSize {
        var style=Style(); style.fontSize=fontSize
        let value=text.isEmpty ? " " : text+(text.hasSuffix("\n") ? " " : "")
        return (value as NSString).boundingRect(with:NSSize(width:max(0.01,width),height:1_000_000),options:options,attributes:attributes(style)).size
    }
    public static func fitted(_ annotation: Annotation) -> Annotation {
        guard let box=annotation.textBox else { return annotation }
        var low=0.1, high=512.0
        for _ in 0..<16 {
            let font=(low+high)/2, inset=padding(font)
            let size=measured(annotation.text,fontSize:font,width:box.width-2*inset)
            if size.width<=box.width-2*inset && size.height<=box.height-2*inset { low=font } else { high=font }
        }
        var result=annotation; result.style.fontSize=low; return result
    }
    public static func resizing(_ annotation: Annotation, corner: Int, to point: Point) -> Annotation {
        guard annotation.tool == .text,(0..<4).contains(corner),point.x.isFinite,point.y.isFinite else { return annotation }
        let box=AnnotationInteraction.bounds(annotation), anchor=box.corners[(corner+2)%4]
        let left=corner == 0 || corner == 3, top=corner == 0 || corner == 1
        let x=left ? min(anchor.x-8,max(anchor.x-16000,point.x)) : max(anchor.x+8,min(anchor.x+16000,point.x))
        let y=top ? min(anchor.y-8,max(anchor.y-16000,point.y)) : max(anchor.y+8,min(anchor.y+16000,point.y))
        let rect=Rect(anchor,Point(x,y))
        var result=annotation; result.points=[rect.corners[0],rect.corners[2]]
        return fitted(result)
    }
}
