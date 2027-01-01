import AppKit
import EditorCore

@MainActor final class CropBar: NSView, NSTextFieldDelegate {
    var onSize: ((Double,Double) -> Void)?
    var onApply: (() -> Void)?
    var onCancel: (() -> Void)?
    var onFocusCanvas: (() -> Void)?
    private let widthField=NSTextField(string:""), heightField=NSTextField(string:"")
    private var current: Rect?

    override init(frame: NSRect) {
        super.init(frame:frame)
        let title=NSTextField(labelWithString:"裁剪")
        title.font = .systemFont(ofSize:14,weight:.semibold)
        let size=NSStackView(views:[widthField,NSTextField(labelWithString:"×"),heightField,NSTextField(labelWithString:"px")])
        size.spacing=8; size.alignment = .centerY
        for (field,name) in [(widthField,"裁剪寬度"),(heightField,"裁剪高度")] {
            field.alignment = .center; field.font = .monospacedDigitSystemFont(ofSize:13,weight:.medium)
            field.widthAnchor.constraint(equalToConstant:76).isActive=true
            field.setAccessibilityLabel(name); field.toolTip=name+"（輸出像素）"
            field.delegate=self; field.target=self; field.action=#selector(sizeEntered)
        }
        let cancel=EditorButton(title:"取消",target:self,action:#selector(cancel)), apply=EditorButton(title:"套用",target:self,action:#selector(apply))
        apply.emphasis = .primary
        cancel.image=NSImage(systemSymbolName:"xmark",accessibilityDescription:nil)
        apply.image=NSImage(systemSymbolName:"checkmark",accessibilityDescription:nil)
        for button in [cancel,apply] { button.imagePosition = .imageLeading; button.setAccessibilityLabel(button.title+"裁剪") }
        let actions=NSStackView(views:[cancel,apply]); actions.spacing=8
        for view in [title,size,actions] { view.translatesAutoresizingMaskIntoConstraints=false; addSubview(view); view.centerYAnchor.constraint(equalTo:centerYAnchor).isActive=true }
        NSLayoutConstraint.activate([title.leadingAnchor.constraint(equalTo:leadingAnchor,constant:18),size.centerXAnchor.constraint(equalTo:centerXAnchor),actions.trailingAnchor.constraint(equalTo:trailingAnchor,constant:-14),title.trailingAnchor.constraint(lessThanOrEqualTo:size.leadingAnchor,constant:-12),size.trailingAnchor.constraint(lessThanOrEqualTo:actions.leadingAnchor,constant:-12)])
    }
    required init?(coder:NSCoder) { fatalError() }
    func update(_ rect: Rect?) {
        current=rect; isHidden=rect == nil
        guard let rect else { return }
        widthField.stringValue=String(Int(rect.width)); heightField.stringValue=String(Int(rect.height))
    }
    @discardableResult private func commitSize() -> Bool {
        guard let w=Double(widthField.stringValue), let h=Double(heightField.stringValue), w.isFinite,h.isFinite,w>=1,h>=1 else {
            NSSound.beep(); update(current); return false
        }
        onSize?(w,h); return true
    }
    @objc private func sizeEntered() { if commitSize() { onFocusCanvas?() } }
    func controlTextDidEndEditing(_ notification: Notification) { _=commitSize() }
    @objc private func apply() { guard commitSize() else { return }; onApply?() }
    @objc private func cancel() { onCancel?() }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) { onCancel?(); return true }
        return false
    }
}
