// Run with swift test-text-transition.swift /path/to/libCaptoLab.dylib.
// Model the interval after AppKit detaches the text view and before Metal
// closes its cutout. No editor window is shown and no screen capture is used.
import AppKit

typealias Sink = @convention(c) (UnsafePointer<CChar>, UnsafeRawPointer?, Int) -> Void
typealias Create = @convention(c) (UnsafeRawPointer, Int, UnsafePointer<CChar>, Double, UInt32, Sink) -> UnsafeMutableRawPointer
typealias SetBackdrop = @convention(c) (UnsafeMutableRawPointer, UnsafeRawPointer, Int, Int) -> Void
typealias Action = @convention(c) (UnsafeMutableRawPointer) -> Void

_ = NSApplication.shared
let library = dlopen(CommandLine.arguments[1], RTLD_NOW | RTLD_LOCAL)!
let create = unsafeBitCast(dlsym(library, "lab_text_create")!, to: Create.self)
let setBackdrop = unsafeBitCast(dlsym(library, "lab_text_set_backdrop")!, to: SetBackdrop.self)
let prepare = dlsym(library, "lab_text_prepare_detach").map { unsafeBitCast($0, to: Action.self) }
let release = unsafeBitCast(dlsym(library, "lab_text_release")!, to: Action.self)
let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 200),
                      styleMask: .borderless, backing: .buffered, defer: false)
let root = window.contentView!
let container = NSView(frame: NSRect(x: 30, y: 55, width: 320, height: 80))
root.addSubview(container)
let text = "Capto 73"
let pointer = text.withCString { create($0, text.utf8.count, "test", 32, 0xff296e, { _,_,_ in }) }
let editor = Unmanaged<NSScrollView>.fromOpaque(pointer).takeUnretainedValue()
editor.frame = container.bounds
container.addSubview(editor)
let pixels: [UInt8] = [32, 180, 220, 255, 32, 180, 220, 255]
pixels.withUnsafeBytes { setBackdrop(pointer, $0.baseAddress!, 2, 1) }
root.layoutSubtreeIfNeeded()
let original = editor.bitmapImageRepForCachingDisplay(in: editor.bounds)!
editor.cacheDisplay(in: editor.bounds, to: original)
prepare?(pointer)
container.removeFromSuperview()
editor.removeFromSuperview()
release(pointer)

guard let cover = root.subviews.first as? NSImageView else {
    print("FAIL: the old cutout exposes the window background")
    exit(1)
}
let center = NSPoint(x: cover.frame.midX, y: cover.frame.midY)
precondition(cover.frame == container.frame && cover.hitTest(center) == nil)
let bitmap = cover.image!.representations.first as! NSBitmapImageRep
// Compare with the actual rendered editor to include display color management.
precondition(bitmap.pixelsWide == original.pixelsWide && bitmap.pixelsHigh == original.pixelsHigh)
var blue = 0, pink = 0
for y in stride(from: 0, to: bitmap.pixelsHigh, by: 3) {
    for x in stride(from: 0, to: bitmap.pixelsWide, by: 3) {
        guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
        precondition(bitmap.colorAt(x: x, y: y) == original.colorAt(x: x, y: y))
        if color.blueComponent > 0.7 && color.blueComponent - color.redComponent > 0.35 { blue += 1 }
        if color.redComponent > 0.8 && color.greenComponent < 0.4 { pink += 1 }
    }
}
print("Backdrop samples:", blue, "text samples:", pink)
precondition(blue > 500 && pink > 10)
RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.35))
precondition(root.subviews.isEmpty)
print("PASS: backdrop and text preserved, no hit target, temporary view removed")
