import AppKit
import EditorCore
import Application
import MacPlatform
import PlatformContracts

@MainActor final class CanvasView: NSView, NSTextViewDelegate {
    static let imagePadding: CGFloat = 48
    let session: EditorSession
    let renderer: MacRenderer
    var tool: Tool = .arrow { didSet { draft=nil; original=nil; start=nil; resizeHandle=nil; resetCrop(); needsDisplay=true; invalidateToolCursor() } }
    var style=Style() { didSet { if style.color != oldValue.color { invalidateToolCursor() } } }
    private var cachedToolCursor: NSCursor?
    var selected: UUID? { didSet { needsDisplay=true; selectionChanged?(selected) } }
    var selectionChanged: ((UUID?) -> Void)?
    var zoom: Double=1
    var changed: (() -> Void)?
    var annotationCreated: ((Annotation) -> Void)?
    var importURL: ((URL) -> Void)?
    var copySelection: (() -> Void)?
    var pasteContent: (() -> Void)?
    var onError: ((Error) -> Void)?
    var textChanged: (() -> Void)?
    private var textEditor: InlineTextView?
    private var editingText: Annotation?
    private var textHost: NSView?
    private var moved=false
    private var editTextOnClick=false
    private var tracking: NSTrackingArea?
    var status: ((String) -> Void)?
    private var preview: CGImage?
    private var draft: Annotation?
    private var original: Annotation?
    private var start: Point?
    private var resizeHandle: Int?
    private var pendingCrop: CropSelection? { didSet { needsDisplay=true; cropChanged?(pendingCrop?.rect) } }
    var cropChanged: ((Rect?) -> Void)?
    var cropFinished: (() -> Void)?
    private var cropOriginal: CropSelection?
    private var cropHandle: CropSelection.Handle?
    private var cropMoving=false
    private var cropContext: Document?
    private func resetCrop() {
        cropOriginal=nil; cropHandle=nil; cropMoving=false
        cropContext=session.document
        pendingCrop=tool == .crop ? session.document.map { CropSelection(document:$0) } : nil
    }
    private var spaceDown=false
    private var panPoint: NSPoint?
    private var originalScroll: NSPoint?
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    init(session: EditorSession,renderer: MacRenderer) {
        self.session=session; self.renderer=renderer; super.init(frame:.zero)
        registerForDraggedTypes([.fileURL,.png,.tiff])
        setAccessibilityLabel("圖片標註畫布")
    }
    required init?(coder: NSCoder) { fatalError() }
    var imageRect: NSRect {
        guard let d=session.document else { return .zero }
        let w=Double(d.outputWidth)*zoom,h=Double(d.outputHeight)*zoom
        return NSRect(x:max(Self.imagePadding,(bounds.width-w)/2),y:max(Self.imagePadding,(bounds.height-h)/2),width:w,height:h)
    }
    func resizeCanvas() {
        let viewport=enclosingScrollView?.contentSize ?? NSSize(width:800,height:600)
        let d=session.document
        setFrameSize(NSSize(width:max(viewport.width,Double(d?.outputWidth ?? 0)*zoom+2*Self.imagePadding),height:max(viewport.height,Double(d?.outputHeight ?? 0)*zoom+2*Self.imagePadding)))
        layoutTextEditor()
        window?.invalidateCursorRects(for:self)
        needsDisplay=true
    }
    func refresh() {
        if tool == .crop, cropContext != session.document { resetCrop() }
        guard let doc=session.document else { preview=nil; resizeCanvas(); return }
        do { var visible=doc; if let editingText {
                visible.objects.removeAll{$0.id == editingText.id}
            }; preview=try renderer.renderCG(visible,source:session.source,maxDimension:2400) } catch { onError?(error) }
        resizeCanvas()
    }
    func viewPoint(_ p: Point) -> NSPoint {
        guard let d=session.document else { return .zero }; let q=d.outputPoint(p)
        return NSPoint(x:imageRect.minX+q.x*zoom,y:imageRect.minY+q.y*zoom)
    }
    func sourcePoint(_ event: NSEvent) -> Point {
        let p=convert(event.locationInWindow,from:nil)
        return session.document!.sourcePoint(.init((p.x-imageRect.minX)/zoom,(p.y-imageRect.minY)/zoom))
    }
    /// Keep gesture coordinates tied to the committed image so growing the preview cannot move the pointer.
    var draftDocument: Document? {
        guard var doc=session.document, let draft,
              original != nil || draft.tool != .arrow || AnnotationInteraction.canCreateArrow(draft,document:doc,zoom:zoom) else { return nil }
        if let index=doc.objects.firstIndex(where:{$0.id == draft.id}) { doc.objects[index]=draft } else { doc.objects.append(draft) }
        AnnotationInteraction.expandCanvas(&doc,for:draft)
        guard (try? doc.validated()) != nil else { return nil }
        return doc
    }
    func previewRect(for document: Document) -> NSRect {
        let points=document.crop.corners.map { viewPoint($0) }
        let xs=points.map(\.x), ys=points.map(\.y)
        return NSRect(x:xs.min()!,y:ys.min()!,width:xs.max()!-xs.min()!,height:ys.max()!-ys.min()!)
    }
    override func draw(_ dirtyRect: NSRect) {
        EditorTheme.canvas.setFill(); bounds.fill()
        guard let d=session.document, let preview, let ctx=NSGraphicsContext.current?.cgContext else {
            let title="截圖、標註，然後分享。" as NSString
            let attrs: [NSAttributedString.Key:Any]=[.font:NSFont.systemFont(ofSize:26,weight:.semibold),.foregroundColor:NSColor(calibratedWhite:0.85,alpha:1)]
            let size=title.size(withAttributes:attrs); title.draw(at:NSPoint(x:(bounds.width-size.width)/2,y:bounds.height/2-60),withAttributes:attrs)
            let detail="螢幕速拍  ·  開啟圖片  ·  ⌘V 貼上\n也可以把圖片拖到這裡" as NSString
            let para=NSMutableParagraphStyle(); para.alignment = .center
            detail.draw(in:NSRect(x:0,y:bounds.height/2,width:bounds.width,height:70),withAttributes:[.font:NSFont.systemFont(ofSize:14),.foregroundColor:NSColor.secondaryLabelColor,.paragraphStyle:para]); return
        }
        drawImageSurround(in: dirtyRect)
        // Checkerboard is UI-only and never reaches exports.
        NSColor.white.setFill(); imageRect.fill()
        ctx.saveGState(); ctx.clip(to:imageRect)
        NSColor(calibratedWhite:0.9,alpha:1).setFill()
        let tile: CGFloat=12
        let visible=imageRect.intersection(visibleRect)
        if !visible.isEmpty {
            let firstRow=max(0,Int((visible.minY-imageRect.minY)/tile)), lastRow=Int((visible.maxY-imageRect.minY)/tile)
            let firstCol=max(0,Int((visible.minX-imageRect.minX)/tile)), lastCol=Int((visible.maxX-imageRect.minX)/tile)
            for row in firstRow...lastRow { for col in firstCol...lastCol where (row+col)%2 == 0 { NSRect(x:imageRect.minX+CGFloat(col)*tile,y:imageRect.minY+CGFloat(row)*tile,width:tile,height:tile).fill() } }
        }
        MacRenderer.drawImage(preview,in:imageRect,context:ctx); ctx.restoreGState()
        if let temp=draftDocument {
            let rect=previewRect(for:temp)
            if let cg=try? renderer.renderCG(temp,source:session.source,maxDimension:1600) {
                ctx.saveGState(); ctx.clip(to:rect); NSColor.white.setFill(); rect.fill(); MacRenderer.drawImage(cg,in:rect,context:ctx); ctx.restoreGState()
            }
        }
        if textEditor == nil, let selected,let o=(draft?.id == selected ? draft : d.objects.first{$0.id == selected}) {
            NSColor.systemCyan.setStroke(); let b=AnnotationInteraction.selectionBounds(o).corners.map{viewPoint($0)}, outline=NSBezierPath()
            outline.move(to:b[0]); b.dropFirst().forEach{outline.line(to:$0)}; outline.close(); outline.lineWidth=1; outline.setLineDash([5,3],count:2,phase:0); outline.stroke()
            for p in handles(o) {
                let q=viewPoint(p), circle=NSBezierPath(ovalIn:NSRect(x:q.x-5,y:q.y-5,width:10,height:10))
                NSColor.systemCyan.setFill(); circle.fill(); NSColor.white.setStroke(); circle.lineWidth=2; circle.stroke()
            }
        }
        if let crop=pendingCrop {
            let r=cropViewRect(crop.rect)
            ctx.saveGState(); ctx.clip(to:imageRect)
            let shade=NSBezierPath(rect:imageRect); shade.append(NSBezierPath(rect:r)); shade.windingRule = .evenOdd
            NSColor.black.withAlphaComponent(0.58).setFill(); shade.fill()
            NSColor.white.withAlphaComponent(0.35).setStroke()
            let grid=NSBezierPath(); grid.lineWidth=0.5
            for fraction in [1.0/3,2.0/3] {
                grid.move(to:NSPoint(x:r.minX+r.width*fraction,y:r.minY)); grid.line(to:NSPoint(x:r.minX+r.width*fraction,y:r.maxY))
                grid.move(to:NSPoint(x:r.minX,y:r.minY+r.height*fraction)); grid.line(to:NSPoint(x:r.maxX,y:r.minY+r.height*fraction))
            }
            grid.stroke(); ctx.restoreGState()
            NSColor.black.withAlphaComponent(0.6).setStroke(); let outline=NSBezierPath(rect:r); outline.lineWidth=3; outline.stroke()
            NSColor.white.setStroke(); outline.lineWidth=1; outline.stroke()
            for (index,p) in crop.handles.enumerated() {
                let q=cropViewPoint(p), corner=index%2 == 0
                let size=NSSize(width:corner || index == 1 || index == 5 ? 10 : 5,height:corner || index == 3 || index == 7 ? 10 : 5)
                let handle=NSBezierPath(rect:NSRect(x:q.x-size.width/2,y:q.y-size.height/2,width:size.width,height:size.height))
                NSColor.white.setFill(); handle.fill(); NSColor.darkGray.setStroke(); handle.lineWidth=0.5; handle.stroke()
            }
        }
    }
    /// A screen-sized focus margin, distinct from both the image and transparent pixels.
    private func drawImageSurround(in dirtyRect: NSRect) {
        let surround=imageRect.insetBy(dx:-Self.imagePadding,dy:-Self.imagePadding)
        let visible=surround.intersection(visibleRect).intersection(dirtyRect)
        guard !visible.isEmpty else { return }
        NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
        let ring=NSBezierPath(rect:surround); ring.append(NSBezierPath(rect:imageRect))
        ring.windingRule = .evenOdd; ring.addClip()
        NSBezierPath(rect:visible).addClip()
        NSColor(calibratedWhite:0.95,alpha:1).setFill(); visible.fill()
        NSColor(calibratedWhite:0.86,alpha:1).setFill()
        let tile: CGFloat=24
        let firstRow=Int(floor((visible.minY-surround.minY)/tile)), lastRow=Int(floor((visible.maxY-surround.minY)/tile))
        let firstCol=Int(floor((visible.minX-surround.minX)/tile)), lastCol=Int(floor((visible.maxX-surround.minX)/tile))
        for row in firstRow...lastRow {
            for col in firstCol...lastCol where (row+col)%2 == 0 {
                NSRect(x:surround.minX+CGFloat(col)*tile,y:surround.minY+CGFloat(row)*tile,width:tile,height:tile).fill()
            }
        }
    }
    private func cropViewPoint(_ p: Point) -> NSPoint { NSPoint(x:imageRect.minX+p.x*zoom,y:imageRect.minY+p.y*zoom) }
    private func cropViewRect(_ r: Rect) -> NSRect { NSRect(origin:cropViewPoint(.init(r.x,r.y)),size:NSSize(width:r.width*zoom,height:r.height*zoom)) }
    private func cropPoint(_ event: NSEvent) -> Point {
        let p=convert(event.locationInWindow,from:nil)
        return Point((p.x-imageRect.minX)/zoom,(p.y-imageRect.minY)/zoom)
    }
    private func cropHandle(at location: NSPoint) -> CropSelection.Handle? {
        guard let crop=pendingCrop else { return nil }
        // Nearest handle wins when a small crop makes the hit regions overlap.
        let nearest=crop.handles.enumerated().min { cropViewPoint($0.element).distance(to:location) < cropViewPoint($1.element).distance(to:location) }
        if let nearest, cropViewPoint(nearest.element).distance(to:location)<=12 { return CropSelection.Handle(rawValue:nearest.offset) }
        let r=cropViewRect(crop.rect)
        if location.x>=r.minX && location.x<=r.maxX {
            if abs(location.y-r.minY)<=6 { return .top }; if abs(location.y-r.maxY)<=6 { return .bottom }
        }
        if location.y>=r.minY && location.y<=r.maxY {
            if abs(location.x-r.minX)<=6 { return .left }; if abs(location.x-r.maxX)<=6 { return .right }
        }
        return nil
    }
    private func handles(_ o: Annotation) -> [Point] { AnnotationInteraction.handles(o) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    private var drawingCursor: NSCursor {
        if let cachedToolCursor { return cachedToolCursor }
        let cursor=ToolCursor.make(tool:tool,color:style.color,stamp:"✓")
        cachedToolCursor=cursor; return cursor
    }
    private func invalidateToolCursor() {
        cachedToolCursor=nil; window?.invalidateCursorRects(for:self); updatePointer()
    }
    private func pointer(at location: NSPoint, modifiers: NSEvent.ModifierFlags) -> NSCursor {
        guard let doc=session.document else { return .arrow }
        if panPoint != nil { return .closedHand }
        if spaceDown { return .openHand }
        if let crop=pendingCrop {
            if cropMoving && cropOriginal != nil { return .closedHand }
            if let handle=cropHandle ?? cropHandle(at:location) {
                switch handle {
                case .top,.bottom: return .resizeUpDown
                case .left,.right: return .resizeLeftRight
                default: return .crosshair
                }
            }
            if cropViewRect(crop.rect).contains(location) { return .openHand }
            return imageRect.contains(location) ? .crosshair : .arrow
        }
        if original != nil { return resizeHandle == nil ? .closedHand : .crosshair }
        if draft != nil { return drawingCursor }
        if let textHost, textHost.frame.contains(location) { return .iBeam }
        let p=doc.sourcePoint(.init((location.x-imageRect.minX)/zoom,(location.y-imageRect.minY)/zoom))
        if tool != .crop, !modifiers.contains(.option) {
            if let o=doc.objects.first(where:{$0.id == selected}), AnnotationInteraction.handle(o,at:p,document:doc,zoom:zoom) != nil { return .crosshair }
            if imageRect.contains(location), doc.objects.reversed().contains(where:{AnnotationInteraction.hit($0,at:p,document:doc,zoom:zoom)}) { return .openHand }
        }
        return imageRect.contains(location) || (tool == .text && modifiers.contains(.option)) ? drawingCursor : .arrow
    }
    private func updatePointer(_ event: NSEvent? = nil) {
        guard let window, window.isKeyWindow else { return }
        let location=convert(event?.locationInWindow ?? window.mouseLocationOutsideOfEventStream,from:nil)
        guard visibleRect.contains(location) else { return }
        pointer(at:location,modifiers:event?.modifierFlags ?? NSEvent.modifierFlags).set()
    }
    override func resetCursorRects() {
        addCursorRect(visibleRect,cursor:.arrow)
        let rect=imageRect.intersection(visibleRect)
        if !rect.isEmpty { addCursorRect(rect,cursor:spaceDown ? .openHand : drawingCursor) }
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area=NSTrackingArea(rect:.zero,options:[.mouseMoved,.mouseEnteredAndExited,.cursorUpdate,.activeInKeyWindow,.inVisibleRect],owner:self)
        addTrackingArea(area); tracking=area
    }
    override func mouseMoved(with event: NSEvent) { updatePointer(event) }
    override func mouseEntered(with event: NSEvent) { updatePointer(event) }
    override func mouseExited(with event: NSEvent) { NSCursor.arrow.set() }
    override func cursorUpdate(with event: NSEvent) { updatePointer(event) }
    override func flagsChanged(with event: NSEvent) { updatePointer(event); super.flagsChanged(with:event) }
    override func mouseDown(with event: NSEvent) {
        defer { updatePointer(event) }
        guard finishTextEditing() else { return }
        window?.makeFirstResponder(self)
        guard let doc=session.document else { return }
        moved=false
        editTextOnClick=false
        if spaceDown { panPoint=event.locationInWindow; originalScroll=enclosingScrollView?.contentView.bounds.origin; return }
        if let crop=pendingCrop {
            let location=convert(event.locationInWindow,from:nil)
            cropHandle=cropHandle(at:location)
            guard imageRect.contains(location) || cropHandle != nil else { selected=nil; return }
            start=cropPoint(event); cropOriginal=crop
            cropMoving=cropHandle == nil && crop.rect.contains(start!)
            return
        }
        let p=sourcePoint(event); start=p
        // Handles can sit on the crop edge; test them before rejecting outside-image clicks.
        if tool != .crop, !event.modifierFlags.contains(.option) {
            if let o=doc.objects.first(where:{$0.id == selected}), let index=AnnotationInteraction.handle(o,at:p,document:doc,zoom:zoom) {
                original=o; draft=o; resizeHandle=index; return
            }
            if doc.crop.contains(p), let o=doc.objects.reversed().first(where:{AnnotationInteraction.hit($0,at:p,document:doc,zoom:zoom)}) {
                // Selection is decided before this click, independently of double-click timing.
                editTextOnClick=o.tool == .text && selected == o.id
                selected=o.id; original=o; draft=o
                if o.tool == .text && !editTextOnClick { status?("已選取文字框 · ⌘C 複製 · 再點一次編輯") }
                needsDisplay=true; return
            }
        }
        guard doc.crop.contains(p) || AnnotationInteraction.canExpandCanvas(tool) else { start=nil; selected=nil; return }
        selected=nil
        // A plain click in the checkered surround focuses the canvas for whole-image
        // copy. Outside text creation is explicit; drawing drags still expand it.
        if tool == .text, !doc.crop.contains(p), !event.modifierFlags.contains(.option) { start=nil; return }
        if tool != .text, !doc.crop.contains(p) { return }
        if tool == .text { beginTextEditing(id:nil,point:p,tool:tool); start=nil }
        else if tool != .select && tool != .crop { draft=Annotation(tool:tool,points:[p,p],style:style) }
        needsDisplay=true
    }
    override func mouseDragged(with event: NSEvent) {
        defer { updatePointer(event) }
        if let panPoint,let origin=originalScroll,let scroll=enclosingScrollView {
            let p=event.locationInWindow; scroll.contentView.scroll(to:NSPoint(x:origin.x-(p.x-panPoint.x),y:origin.y+(p.y-panPoint.y))); scroll.reflectScrolledClipView(scroll.contentView); return
        }
        if cropOriginal != nil { updateCropDrag(event); return }
        guard let start,let document=session.document else { return }; let p=sourcePoint(event)
        if !moved, viewPoint(p).distance(to:viewPoint(start)) < 3 { return }
        moved=true
        if original == nil, draft == nil, !document.crop.contains(start), AnnotationInteraction.canExpandCanvas(tool), tool != .text {
            draft=Annotation(tool:tool,points:[start,start],style:style)
        }
        if var o=original {
            if let handle=resizeHandle {
                if o.tool == .text { o=TextLayout.resizing(o,corner:handle,to:p) }
                else if [.arrow,.line].contains(o.tool) { o.points[handle == 0 ? 0 : o.points.count-1]=p }
                else {
                    let b=o.bounds, anchor=handle == 0 ? b.corners[2] : b.corners[0], corner=handle == 0 ? b.corners[0] : b.corners[2]
                    // Highlight handles sit on the ink bounds. Apply the drag delta to the
                    // underlying path corner so grabbing that outer handle does not jump the stroke.
                    let target=o.tool == .highlight ? corner+(p-start) : p
                    let sx=(target.x-anchor.x)/(abs(corner.x-anchor.x)<0.01 ? 1 : corner.x-anchor.x), sy=(target.y-anchor.y)/(abs(corner.y-anchor.y)<0.01 ? 1 : corner.y-anchor.y)
                    o.points=o.points.map{.init(anchor.x+($0.x-anchor.x)*sx,anchor.y+($0.y-anchor.y)*sy)}
                }
            } else { o.move(by:p-start) }; draft=o
        } else if draft != nil {
            if tool == .pen || tool == .highlight { if draft!.points.last!.distance(to:p)>0.8 { draft!.points.append(p) } }
            else { draft!.points[draft!.points.count-1]=p }
        }
        needsDisplay=true
    }
    override func mouseUp(with event: NSEvent) {
        defer { draft=nil; original=nil; start=nil; resizeHandle=nil; editTextOnClick=false; panPoint=nil; originalScroll=nil; cropOriginal=nil; cropHandle=nil; cropMoving=false; needsDisplay=true; updatePointer(event) }
        if panPoint != nil { return }
        if cropOriginal != nil { updateCropDrag(event); return }
        guard var draft else { return }
        if original == nil, draft.tool == .arrow, let doc=session.document {
            // Use release position too: dragging out and back must not commit a stale arrow.
            draft.points[draft.points.count-1]=sourcePoint(event)
            guard moved, AnnotationInteraction.canCreateArrow(draft,document:doc,zoom:zoom) else { return }
        }
        if original != nil, !moved {
            if editTextOnClick && draft.tool == .text && resizeHandle == nil { beginTextEditing(id:draft.id,point:draft.points[0],tool:draft.tool) }
            return
        }
        if original == nil && draft.tool != .arrow && draft.points.first!.distance(to:draft.points.last!)<1 && draft.points.count<=2 { return }
        do {
            try session.edit(original == nil ? "新增\(draft.tool.title)" : resizeHandle == nil ? "移動" : "調整物件") { doc in
                if let i=doc.objects.firstIndex(where:{$0.id == draft.id}) { doc.objects[i]=draft } else { doc.objects.append(draft) }
                AnnotationInteraction.expandCanvas(&doc,for:draft)
            }
            if original == nil { annotationCreated?(draft) }
            selected=draft.id; changed?()
        } catch { onError?(error) }
    }
    func beginTextEditing(id: UUID?, point: Point, tool: Tool) {
        guard tool == .text, finishTextEditing(), session.document != nil else { return }
        let annotation=session.document?.objects.first{$0.id == id} ?? Annotation(tool:tool,points:[point],style:style)
        editingText=annotation; selected=annotation.id
        let host=NSView(frame:.zero), editor=InlineTextView(frame:.zero)
        host.wantsLayer=true; host.layer?.borderColor=NSColor.systemCyan.cgColor; host.layer?.borderWidth=1
        editor.isRichText=false; editor.importsGraphics=false; editor.allowsUndo=true
        editor.drawsBackground=false; editor.insertionPointColor = .systemCyan
        editor.textContainerInset = .zero; editor.textContainer?.lineFragmentPadding=0
        editor.isHorizontallyResizable=false; editor.isVerticallyResizable=false
        editor.textContainer?.widthTracksTextView=true; editor.textContainer?.heightTracksTextView=true
        editor.string=annotation.text
        let textStyle=annotation.style
        editor.textStorage?.setAttributes(AnnotationInteraction.textAttributes(textStyle),range:NSRange(location:0,length:(editor.string as NSString).length))
        editor.typingAttributes=AnnotationInteraction.textAttributes(textStyle)
        editor.setAccessibilityLabel("畫布文字")
        editor.setAccessibilityHelp("直接輸入文字；Return 換行，Command Return 完成，Escape 取消。")
        editor.delegate=self
        editor.finish={ [weak self] in self?.finishTextEditing() ?? true }
        editor.cancel={ [weak self] in self?.cancelTextEditing() }
        editor.compositionDidChange={ [weak self] in self?.layoutTextEditor() }
        textHost=host; textEditor=editor; addSubview(host); host.addSubview(editor)
        refresh(); window?.makeFirstResponder(editor); editor.setSelectedRange(NSRange(location:(editor.string as NSString).length,length:0))
        status?("直接輸入文字 · Return 換行 · ⌘Return 完成 · Esc 取消")
    }
    private func layoutTextEditor() {
        guard let editor=textEditor, let host=textHost, let annotation=editingText, let doc=session.document else { return }
        let textStyle=annotation.style
        // Keep source-space typography. The parent view applies the same scale and rotation as the image.
        let content=TextLayout.contentRect(annotation)
        let size=editor.editingSize(fixedWidth:content?.width,minimumHeight:content?.height ?? textStyle.fontSize*1.5,fontSize:textStyle.fontSize)
        let width=size.width, height=size.height
        let anchor=content.map { Point($0.minX,$0.minY) } ?? annotation.points[0]
        let a=doc.outputPoint(anchor), x=doc.outputPoint(anchor + .init(1,0)), y=doc.outputPoint(anchor + .init(0,1))
        let sx=a.distance(to:x)*zoom, sy=a.distance(to:y)*zoom
        host.frameRotation=0; host.setFrameSize(NSSize(width:width*sx,height:height*sy)); host.setBoundsSize(NSSize(width:width,height:height))
        host.frameRotation=CGFloat(doc.quarterTurns*90)
        host.setFrameOrigin(viewPoint(anchor))
        editor.frame=NSRect(x:0,y:0,width:width,height:height)
    }
    func textDidChange(_ notification: Notification) {
        layoutTextEditor(); textChanged?()
    }
    func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
        guard let replacementString else { return true }
        let next=(textView.string as NSString).replacingCharacters(in:affectedCharRange,with:replacementString)
        if next.count>10000 { NSSound.beep(); status?("文字最多 10,000 字，請縮短內容。"); return false }
        return true
    }
    /// Recovery includes the in-progress text without splitting its document undo transaction.
    func recoveryProject() -> StoredProject? {
        guard var project=session.stored() else { return nil }
        if var annotation=editingText, let editor=textEditor {
            annotation.text=editor.string; annotation=TextLayout.fitted(annotation)
            let index=project.document.objects.firstIndex{$0.id == annotation.id}
            if annotation.tool == .text && annotation.text.isEmpty { project.document.objects.removeAll{$0.id == annotation.id} }
            else if let index { project.document.objects[index]=annotation } else { project.document.objects.append(annotation) }
            if !annotation.text.isEmpty { AnnotationInteraction.expandCanvas(&project.document,for:annotation) }
        }
        return project
    }
    /// A quiet capture may temporarily hide/rekey the editor window. Keep the draft alive.
    func beginQuietCaptureFocusPreservation() -> Bool {
        guard let editor=textEditor else { return false }
        editor.preserveDraftOnResign=true
        return window?.firstResponder === editor
    }
    func endQuietCaptureFocusPreservation(restoreFocus: Bool) {
        guard let editor=textEditor else { return }
        if restoreFocus, window?.isVisible == true, window?.firstResponder !== editor {
            window?.makeFirstResponder(editor)
        }
        editor.preserveDraftOnResign=false
    }
    @discardableResult func finishTextEditing() -> Bool {
        guard var annotation=editingText, let editor=textEditor else { return true }
        editor.unmarkText(); annotation.text=editor.string; annotation=TextLayout.fitted(annotation)
        let existed=session.document?.objects.contains{$0.id == annotation.id} ?? false
        do {
            try session.edit(existed ? "編輯文字" : "新增\(annotation.tool.title)") { doc in
                let index=doc.objects.firstIndex{$0.id == annotation.id}
                if annotation.tool == .text && annotation.text.isEmpty { doc.objects.removeAll{$0.id == annotation.id} }
                else if let index { doc.objects[index]=annotation } else { doc.objects.append(annotation) }
                if !annotation.text.isEmpty { AnnotationInteraction.expandCanvas(&doc,for:annotation) }
            }
        } catch { onError?(error); return false }
        closeTextEditor()
        if !existed && !annotation.text.isEmpty { annotationCreated?(annotation) }
        selected=session.document?.objects.contains{$0.id == annotation.id} == true ? annotation.id : nil
        changed?(); return true
    }
    private func cancelTextEditing() {
        closeTextEditor(); selected=nil; refresh(); textChanged?()
        status?("已取消文字編輯")
    }
    private func closeTextEditor() {
        let editor=textEditor, host=textHost
        textEditor=nil; editingText=nil; textHost=nil
        editor?.finish=nil; editor?.cancel=nil
        if window?.firstResponder === editor { window?.makeFirstResponder(self) }
        host?.removeFromSuperview()
    }
    private func updateCropDrag(_ event: NSEvent) {
        guard let start, var crop=cropOriginal else { return }
        let p=cropPoint(event)
        if !moved, p.distance(to:start)*zoom<3 { return }
        moved=true
        if let handle=cropHandle { crop.resize(handle,to:p) }
        else if cropMoving { crop.move(by:p-start) }
        else { crop.draw(from:start,to:p) }
        pendingCrop=crop
    }
    func setCropSize(width: Double,height: Double) {
        guard var crop=pendingCrop else { return }
        crop.setSize(width:width,height:height); pendingCrop=crop
    }
    func cancelCrop() {
        guard pendingCrop != nil else { return }
        pendingCrop=nil; cropOriginal=nil; start=nil; cropFinished?()
        status?("已取消裁剪")
    }
    func applyCrop() {
        guard finishTextEditing(), let crop=pendingCrop,let doc=session.document else { return }
        do {
            try session.edit("裁剪") { $0.applyCrop(crop.sourceRect(in:doc)) }
            pendingCrop=nil; cropOriginal=nil; start=nil; cropFinished?(); changed?()
        } catch { onError?(error) }
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 49 { spaceDown=true; window?.invalidateCursorRects(for:self); updatePointer(); return }
        if event.keyCode == 53, pendingCrop != nil { cancelCrop(); return }
        if event.keyCode == 53 { draft=nil; pendingCrop=nil; original=nil; start=nil; selected=nil; needsDisplay=true; return }
        if event.keyCode == 36 { applyCrop(); return }
        if event.keyCode == 51 || event.keyCode == 117 { deleteSelected(); return }
        if [123,124,125,126].contains(Int(event.keyCode)), let id=selected {
            let step=event.modifierFlags.contains(.shift) ? 10.0 : 1.0
            let delta=Point(event.keyCode == 123 ? -step : event.keyCode == 124 ? step : 0,event.keyCode == 126 ? -step : event.keyCode == 125 ? step : 0)
            do { try session.edit("移動") { d in if let i=d.objects.firstIndex(where:{$0.id == id}) { d.objects[i].move(by:delta); AnnotationInteraction.expandCanvas(&d,for:d.objects[i]) } }; changed?() } catch { onError?(error) }; return
        }
        super.keyDown(with:event)
    }
    override func keyUp(with event: NSEvent) { if event.keyCode == 49 { spaceDown=false; window?.invalidateCursorRects(for:self); updatePointer() } else { super.keyUp(with:event) } }
    override func magnify(with event: NSEvent) { guard finishTextEditing() else { return }; zoom=min(8,max(0.05,zoom*(1+event.magnification))); resizeCanvas(); status?("\(Int(zoom*100))%") }
    func deleteSelected() { guard finishTextEditing() else { return }; guard let id=selected else { return }; do { try session.edit("刪除物件"){$0.objects.removeAll{$0.id == id}}; selected=nil; changed?() } catch { onError?(error) } }
    @objc func copy(_ sender: Any?) { copySelection?() }
    @objc func paste(_ sender: Any?) { pasteContent?() }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if let urls=sender.draggingPasteboard.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL],let url=urls.first { importURL?(url); return true }
        if let data=sender.draggingPasteboard.data(forType:.png) ?? sender.draggingPasteboard.data(forType:.tiff) {
            // Pass through a local temporary import; never the global clipboard.
            let url=FileManager.default.temporaryDirectory.appendingPathComponent("Capto-drop-"+UUID().uuidString+".png")
            do { try data.write(to:url); importURL?(url); try? FileManager.default.removeItem(at:url); return true } catch { onError?(error) }
        }
        return false
    }
}
private extension NSPoint { func distance(to p: NSPoint) -> CGFloat { hypot(x-p.x,y-p.y) } }

@MainActor final class DragHandle: EditorButton, NSDraggingSource {
    var imageProvider: (() throws -> Data)?
    var onError: ((Error) -> Void)?
    private var temporaryFiles: [URL]=[]
    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        do {
            guard let data=try imageProvider?() else { return }
            let url=FileManager.default.temporaryDirectory.appendingPathComponent("Capto-"+UUID().uuidString+".png"); try data.write(to:url); temporaryFiles.append(url)
            let item=NSPasteboardItem(); item.setString(url.absoluteString,forType:.fileURL); item.setData(data,forType:.png)
            if let image=NSImage(data:data),let tiff=image.tiffRepresentation { item.setData(tiff,forType:.tiff) }
            let drag=NSDraggingItem(pasteboardWriter:item)
            let image=NSImage(data:data) ?? NSImage(size:NSSize(width:64,height:64))
            let ratio=image.size.width/max(1,image.size.height), size=NSSize(width:min(180,100*ratio),height:min(100,180/ratio))
            drag.setDraggingFrame(NSRect(origin:convert(event.locationInWindow,from:nil),size:size),contents:image)
            beginDraggingSession(with:[drag],event:event,source:self)
        } catch { onError?(error) }
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
    // Temp files survive the drop for asynchronous receivers and are scoped to the OS temporary directory.
}
