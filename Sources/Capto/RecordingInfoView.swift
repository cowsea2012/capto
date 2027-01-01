import AppKit
@preconcurrency import AVFoundation
import PlatformContracts

/// Metadata is read from the completed movie, never inferred from the selection.
struct CompletedRecording {
    let url: URL
    let duration: TimeInterval?
    let width: Int?
    let height: Int?
    let bytes: Int64?
    let systemAudio: Bool
    let completedAt: Date

    static func read(url: URL, systemAudio: Bool) async -> CompletedRecording {
        let asset=AVURLAsset(url:url)
        let duration=try? await asset.load(.duration)
        let track=try? await asset.loadTracks(withMediaType:.video).first
        let size=try? await track?.load(.naturalSize)
        let attributes=try? FileManager.default.attributesOfItem(atPath:url.path)
        let seconds=duration?.seconds
        return .init(url:url,duration:seconds.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil },width:size.map { Int($0.width) },height:size.map { Int($0.height) },bytes:(attributes?[.size] as? NSNumber)?.int64Value,systemAudio:systemAudio,completedAt:Date())
    }
    var details: String {
        let time=duration.map { String(format:"%02d:%02d",Int($0)/60,Int($0)%60) } ?? "時長未取得"
        let dimensions=width.flatMap { w in height.map { "\(w) × \($0) px" } } ?? "尺寸未取得"
        let fileSize=bytes.map { ByteCountFormatter.string(fromByteCount:$0,countStyle:.file) } ?? "大小未取得"
        let date=DateFormatter.localizedString(from:completedAt,dateStyle:.short,timeStyle:.short)
        return "\(time) · \(dimensions) · \(fileSize) · \(systemAudio ? "系統聲音" : "靜音") · \(date)"
    }
}

@MainActor final class RecordingInfoView: NSView, NSDraggingSource {
    let titleLabel=NSTextField(labelWithString:"")
    let detailsLabel=NSTextField(labelWithString:"")
    let folderButton=EditorButton(title:"開啟所在資料夾",target:nil,action:nil)
    var onReveal: (() -> Void)?
    var onDragError: ((Error) -> Void)?
    private(set) var fileURL: URL?
    private var dragStart: NSPoint?
    override init(frame: NSRect) {
        super.init(frame:frame)
        wantsLayer=true; layer?.backgroundColor=EditorTheme.control.cgColor
        titleLabel.font = .systemFont(ofSize:12,weight:.medium); titleLabel.textColor=EditorTheme.text
        detailsLabel.font = .systemFont(ofSize:11); detailsLabel.textColor=EditorTheme.muted
        for label in [titleLabel,detailsLabel] {
            label.lineBreakMode = .byTruncatingMiddle
            label.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        }
        folderButton.image=NSImage(systemSymbolName:"folder",accessibilityDescription:nil)
        folderButton.imagePosition = .imageLeading; folderButton.target=self; folderButton.action=#selector(reveal)
        folderButton.setAccessibilityLabel("開啟錄影所在資料夾")
        for view in [titleLabel,detailsLabel,folderButton] { view.translatesAutoresizingMaskIntoConstraints=false; addSubview(view) }
        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo:leadingAnchor,constant:14), titleLabel.topAnchor.constraint(equalTo:topAnchor,constant:10),
            detailsLabel.leadingAnchor.constraint(equalTo:titleLabel.leadingAnchor),detailsLabel.topAnchor.constraint(equalTo:titleLabel.bottomAnchor,constant:4),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo:folderButton.leadingAnchor,constant:-12),detailsLabel.trailingAnchor.constraint(lessThanOrEqualTo:folderButton.leadingAnchor,constant:-12),
            folderButton.trailingAnchor.constraint(equalTo:trailingAnchor,constant:-14),folderButton.centerYAnchor.constraint(equalTo:centerYAnchor)
        ])
        isHidden=true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func reveal() { onReveal?() }
    func show(title: String, details: String, completed: CompletedRecording? = nil) {
        titleLabel.stringValue=title; detailsLabel.stringValue=details
        titleLabel.toolTip=completed?.url.path; detailsLabel.toolTip=details
        folderButton.isHidden=completed == nil
        fileURL=completed?.url
        toolTip=completed == nil ? nil : "拖曳整條資訊列可把影片拖到聊天軟件或 Finder；原影片保留在下載資料夾。"
        setAccessibilityHelp(toolTip)
        window?.invalidateCursorRects(for:self)
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit=super.hitTest(point) else { return nil }
        if hit === folderButton || hit.isDescendant(of:folderButton) { return hit }
        // Labels forward the same drag gesture as the empty area of the bar.
        return fileURL == nil ? hit : self
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { fileURL != nil }
    override func resetCursorRects() {
        super.resetCursorRects()
        if fileURL != nil {
            addCursorRect(NSRect(x:0,y:0,width:max(0,folderButton.frame.minX),height:bounds.height),cursor:.openHand)
        }
    }
    override func mouseDown(with event: NSEvent) { dragStart=fileURL == nil ? nil : event.locationInWindow }
    override func mouseUp(with event: NSEvent) { dragStart=nil }
    override func mouseDragged(with event: NSEvent) {
        guard let start=dragStart,let fileURL,hypot(event.locationInWindow.x-start.x,event.locationInWindow.y-start.y)>=3 else { return }
        dragStart=nil
        do {
            let drag=NSDraggingItem(pasteboardWriter:try Self.pasteboardWriter(for:fileURL))
            let icon=NSWorkspace.shared.icon(forFile:fileURL.path)
            drag.setDraggingFrame(NSRect(origin:convert(event.locationInWindow,from:nil),size:NSSize(width:64,height:64)),contents:icon)
            beginDraggingSession(with:[drag],event:event,source:self)
        } catch { onDragError?(error) }
    }
    static func pasteboardWriter(for url: URL) throws -> NSURL {
        var directory: ObjCBool=false
        guard url.isFileURL,FileManager.default.fileExists(atPath:url.path,isDirectory:&directory),!directory.boolValue,FileManager.default.isReadableFile(atPath:url.path) else {
            throw ServiceError.unavailable("錄影檔案已移動、刪除或無法讀取。")
        }
        // NSURL lets AppKit supply standard file-drag representations to receivers.
        return url as NSURL
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
}
