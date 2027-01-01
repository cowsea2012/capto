import AppKit
import DocumentStore

/// A page in the existing editor window. Selection always refers to whole works.
@MainActor final class RecoveryIndexView: NSView {
    struct Item {
        let work: RecoveryStore.Work
        let name: String
        let detail: String
        let canOpen: Bool
        let canOpenPrevious: Bool
    }
    var onBack: (() -> Void)?
    var onOpen: ((URL) -> Void)?
    var onDelete: (([UUID]) -> Void)?
    private(set) var items: [Item] = []
    private(set) var selected: Set<UUID> = []
    private var cards: [RecoveryCard] = []
    private let scroll = NSScrollView(), grid = FlippedRecoveryGrid()
    private let heading = NSTextField(labelWithString: "恢復工作")
    private let summary = NSTextField(labelWithString: "")
    private let empty = NSTextField(labelWithString: "目前沒有保留的工作")
    private let back = EditorButton(title: "返回編輯器", target: nil, action: nil)
    private let selectAllButton = EditorButton(title: "全選", target: nil, action: nil)
    private let deleteSelected = EditorButton(title: "刪除所選", target: nil, action: nil)
    private let deleteAllButton = EditorButton(title: "全部刪除", target: nil, action: nil)
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer=true; layer?.backgroundColor=EditorTheme.canvas.cgColor
        heading.font = .systemFont(ofSize:24,weight:.semibold); heading.textColor=EditorTheme.text
        summary.font = .systemFont(ofSize:12); summary.textColor=EditorTheme.muted
        summary.lineBreakMode = .byTruncatingTail
        empty.font = .systemFont(ofSize:16); empty.textColor=EditorTheme.muted; empty.alignment = .center
        for button in [back,selectAllButton,deleteSelected,deleteAllButton] {
            button.target=self; button.setAccessibilityLabel(button.title)
        }
        back.action=#selector(goBack); selectAllButton.action=#selector(selectAllWorks)
        deleteSelected.action=#selector(deleteSelection); deleteAllButton.action=#selector(deleteEverything)
        deleteSelected.emphasis = .destructive; deleteAllButton.emphasis = .destructive
        scroll.hasVerticalScroller=true; scroll.autohidesScrollers=true; scroll.scrollerStyle = .overlay
        scroll.drawsBackground=false; scroll.documentView=grid
        for view in [heading,summary,back,selectAllButton,deleteSelected,deleteAllButton,scroll,empty] { addSubview(view) }
        updateSelection()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var acceptsFirstResponder: Bool { true }
    override func selectAll(_ sender: Any?) { selected=Set(items.map { $0.work.id }); updateSelection() }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onBack?(); return }
        super.keyDown(with:event)
    }
    func display(_ items: [Item]) {
        self.items=items; selected.formIntersection(items.map { $0.work.id })
        cards.forEach { $0.removeFromSuperview() }
        cards=items.map { item in
            let card=RecoveryCard(item:item)
            card.onSelect={ [weak self] id,checked in
                guard let self else { return }
                if checked { self.selected.insert(id) } else { self.selected.remove(id) }
                self.updateSelection()
            }
            card.onOpen={ [weak self] url in self?.onOpen?(url) }
            grid.addSubview(card); return card
        }
        scroll.isHidden=items.isEmpty; empty.isHidden = !items.isEmpty
        updateSelection(); needsLayout=true
        scroll.contentView.scroll(to:.zero); scroll.reflectScrolledClipView(scroll.contentView)
    }
    func setThumbnail(_ image: NSImage?, for id: UUID) { cards.first { $0.item.work.id == id }?.setThumbnail(image) }
    @objc func selectAllWorks() {
        selected = selected.count == items.count ? [] : Set(items.map { $0.work.id }); updateSelection()
    }
    @objc func deleteSelection() { guard !selected.isEmpty else { return }; onDelete?(items.map { $0.work.id }.filter { selected.contains($0) }) }
    @objc func deleteEverything() { guard !items.isEmpty else { return }; onDelete?(items.map { $0.work.id }) }
    @objc private func goBack() { onBack?() }
    private func updateSelection() {
        cards.forEach { $0.check.state = selected.contains($0.item.work.id) ? .on : .off }
        selectAllButton.title = !items.isEmpty && selected.count == items.count ? "取消全選" : "全選"
        selectAllButton.isEnabled = !items.isEmpty
        deleteSelected.isEnabled = !selected.isEmpty; deleteAllButton.isEnabled = !items.isEmpty
        summary.stringValue="\(items.count) 份工作 · 已選 \(selected.count) 份 · 保留最新 20 份，超過時刪除最舊工作及其上一版"
    }
    override func layout() {
        super.layout()
        let margin: CGFloat=24, width=bounds.width-2*margin
        heading.frame=NSRect(x:margin,y:bounds.height-54,width:width,height:32)
        summary.frame=NSRect(x:margin,y:bounds.height-80,width:width,height:20)
        var x=margin
        for button in [back,selectAllButton,deleteSelected,deleteAllButton] {
            button.frame=NSRect(x:x,y:bounds.height-126,width:button.intrinsicContentSize.width,height:34)
            x += button.frame.width+10
        }
        scroll.frame=NSRect(x:margin,y:margin,width:width,height:max(0,bounds.height-166))
        empty.frame=NSRect(x:margin,y:bounds.midY-16,width:width,height:32)
        // Reserve a stable native scrollbar gutter. AppKit can tile the clip
        // view after this layout pass when document overflow becomes known.
        let gutter=NSScroller.scrollerWidth(for:.regular,scrollerStyle:.legacy)
        let available=max(1,scroll.bounds.width-gutter), gap: CGFloat=16, height: CGFloat=276
        let columns=max(1,Int((available+gap)/260))
        let cardWidth=(available-CGFloat(columns-1)*gap)/CGFloat(columns)
        let rows=(cards.count+columns-1)/columns
        grid.frame=NSRect(x:0,y:0,width:available,height:max(scroll.contentSize.height,CGFloat(rows)*(height+gap)))
        for (index,card) in cards.enumerated() {
            card.frame=NSRect(x:CGFloat(index%columns)*(cardWidth+gap),y:CGFloat(index/columns)*(height+gap),width:cardWidth,height:height)
        }
    }
}
@MainActor private final class FlippedRecoveryGrid: NSView { override var isFlipped: Bool { true } }
@MainActor private final class RecoveryCard: NSView {
    let item: RecoveryIndexView.Item
    var onSelect: ((UUID,Bool) -> Void)?
    var onOpen: ((URL) -> Void)?
    let check=NSButton(checkboxWithTitle:"",target:nil,action:nil)
    private let image=NSImageView(), placeholder=NSTextField(labelWithString:"載入縮圖…")
    private let name=NSTextField(labelWithString:""), date=NSTextField(labelWithString:""), detail=NSTextField(labelWithString:"")
    private let open=EditorButton(title:"開啟",target:nil,action:nil), previous=EditorButton(title:"上一版",target:nil,action:nil)
    init(item: RecoveryIndexView.Item) {
        self.item=item; super.init(frame:.zero)
        wantsLayer=true; layer?.backgroundColor=EditorTheme.panel.cgColor; layer?.cornerRadius=10
        image.imageScaling = .scaleProportionallyUpOrDown
        image.wantsLayer=true; image.layer?.backgroundColor=EditorTheme.canvas.cgColor
        placeholder.alignment = .center; placeholder.font = .systemFont(ofSize:12); placeholder.textColor=EditorTheme.muted
        name.stringValue=item.name; name.font = .systemFont(ofSize:13,weight:.semibold); name.textColor=EditorTheme.text
        date.stringValue=DateFormatter.localizedString(from:item.work.modified,dateStyle:.short,timeStyle:.short)
        detail.stringValue=item.detail
        for label in [name,date,detail] { label.lineBreakMode = .byTruncatingTail; label.toolTip=label.stringValue }
        for label in [date,detail] { label.font = .systemFont(ofSize:11); label.textColor=EditorTheme.muted }
        check.target=self; check.action=#selector(toggle); check.setAccessibilityLabel("選取 \(item.name)")
        open.target=self; open.action=#selector(openLatest); open.isEnabled=item.canOpen; open.emphasis = .primary
        previous.target=self; previous.action=#selector(openPrevious); previous.isHidden=item.work.previous == nil; previous.isEnabled=item.canOpenPrevious
        open.setAccessibilityLabel("開啟 \(item.name)"); previous.setAccessibilityLabel("開啟 \(item.name) 上一版")
        for view in [image,placeholder,name,date,detail,check,open,previous] { addSubview(view) }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func setThumbnail(_ image: NSImage?) {
        self.image.image=image; placeholder.isHidden=image != nil
        placeholder.stringValue=item.canOpen ? "無法顯示縮圖" : "損壞資料"
    }
    override func layout() {
        super.layout()
        image.frame=NSRect(x:12,y:114,width:bounds.width-24,height:150)
        placeholder.frame=NSRect(x:12,y:178,width:bounds.width-24,height:20)
        check.frame=NSRect(x:12,y:86,width:22,height:20)
        name.frame=NSRect(x:38,y:86,width:bounds.width-50,height:20)
        date.frame=NSRect(x:12,y:64,width:bounds.width-24,height:17)
        detail.frame=NSRect(x:12,y:46,width:bounds.width-24,height:17)
        open.frame=NSRect(x:12,y:8,width:open.intrinsicContentSize.width,height:34)
        previous.frame=NSRect(x:open.frame.maxX+8,y:8,width:previous.intrinsicContentSize.width,height:34)
    }
    @objc private func toggle() { onSelect?(item.work.id,check.state == .on) }
    @objc private func openLatest() { onOpen?(item.work.latest) }
    @objc private func openPrevious() { if let url=item.work.previous { onOpen?(url) } }
}
