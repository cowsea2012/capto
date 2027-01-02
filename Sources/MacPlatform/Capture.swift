import AppKit
import ScreenCaptureKit
import EditorCore
import PlatformContracts

private final class OverlayWindow: NSWindow { override var canBecomeKey: Bool { true } }
private final class RecordingOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}
struct RegionSelection {
    private(set) var start: NSPoint?
    private(set) var end: NSPoint?
    mutating func begin(_ point: NSPoint) { if start == nil { start=point }; end=point }
    mutating func move(_ point: NSPoint) { guard start != nil else { return }; end=point }
    var rect: CGRect? { guard let start,let end else { return nil }; return Rect(Point(start),Point(end)).nsRect }
    mutating func finish(_ point: NSPoint) -> CGRect? {
        guard start != nil else { return nil } // Ignore a mouse-up belonging to the launch click.
        move(point)
        guard let rect,rect.width>=2,rect.height>=2 else { return nil }
        start=nil; end=nil
        return rect
    }
}
final class RegionView: NSView {
    var hideShortcuts = false
    var done: ((CGRect?) -> Void)?; var selection=RegionSelection()
    var onBegin: (() -> Void)?
    var onEnter: (() -> Void)?
    private var cursorTrackingArea: NSTrackingArea?
    override var acceptsFirstResponder: Bool { true }; override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds,cursor:.crosshair) }
    override func updateTrackingAreas() {
        if let cursorTrackingArea { removeTrackingArea(cursorTrackingArea) }
        super.updateTrackingAreas()
        // Cursor rects alone only cover the key window. Track every overlay in
        // the active app so entering a second display works before the first click.
        let area=NSTrackingArea(rect:.zero,options:[.mouseEnteredAndExited,.mouseMoved,.cursorUpdate,.activeInActiveApp,.inVisibleRect],owner:self,userInfo:nil)
        addTrackingArea(area); cursorTrackingArea=area
    }
    override func cursorUpdate(with event: NSEvent) { NSCursor.crosshair.set() }
    override func mouseEntered(with event: NSEvent) {
        if NSEvent.pressedMouseButtons == 0 { onEnter?() }
        NSCursor.crosshair.set()
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.20).setFill(); bounds.fill()
        if let r=selection.rect { NSColor.white.setStroke(); let p=NSBezierPath(rect:r); p.lineWidth=1; p.stroke()
            let scale=window?.backingScaleFactor ?? 1
            (String(format:hideShortcuts ? MacText.regionSize : MacText.regionSizeWithKey,Int(r.width*scale),Int(r.height*scale)) as NSString).draw(at:NSPoint(x:r.minX,y:max(0,r.minY-26)),withAttributes:[.font:NSFont.monospacedSystemFont(ofSize:14,weight:.medium),.foregroundColor:NSColor.white,.backgroundColor:NSColor.black.withAlphaComponent(0.8)])
        }
    }
    private func point(_ event: NSEvent) -> NSPoint {
        let p=convert(event.locationInWindow,from:nil)
        return NSPoint(x:min(bounds.maxX,max(0,p.x)),y:min(bounds.maxY,max(0,p.y)))
    }
    override func mouseDown(with event: NSEvent) { NSCursor.crosshair.set(); onBegin?(); selection.begin(point(event)); needsDisplay=true }
    override func mouseDragged(with event: NSEvent) { NSCursor.crosshair.set(); selection.move(point(event)); needsDisplay=true }
    override func mouseMoved(with event: NSEvent) { NSCursor.crosshair.set(); selection.move(point(event)); needsDisplay=true }
    override func mouseUp(with event: NSEvent) {
        if let rect=selection.finish(point(event)) { done?(rect) }
        needsDisplay=true
    }
    override func keyDown(with event: NSEvent) { if event.keyCode == 53 { done?(nil) } }
}
/// Each display has its own local coordinate system. The first click, rather than
/// the launch button's display, determines which display the recording uses.
@MainActor final class RecordingRegionPicker {
    struct Display { let id: UInt32; let frame: CGRect; var screen: NSScreen? = nil }
    private(set) var windows: [NSWindow] = []
    private var completed=false
    private let completion: (RecordingRegion?) -> Void
    init(displays: [Display], hideShortcuts: Bool = false, completion: @escaping (RecordingRegion?) -> Void) {
        self.completion=completion
        for display in displays {
            let window: RecordingOverlayPanel
            if let screen=display.screen {
                // The screen initializer's origin is relative to that screen.
                // Bind before ordering so separate desktop Spaces use the right display.
                window=RecordingOverlayPanel(contentRect:NSRect(origin:.zero,size:display.frame.size),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false,screen:screen)
            } else {
                window=RecordingOverlayPanel(contentRect:display.frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            }
            window.setFrame(display.frame,display:false)
            window.title=MacText.recordTitle; window.acceptsMouseMovedEvents=true
            window.isReleasedWhenClosed=false; window.backgroundColor = .clear; window.isOpaque=false
            // All Spaces alone does not make an app window eligible to join
            // another app's fullscreen Space or Stage Manager set.
            window.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.canJoinAllApplications,.stationary]
            window.ignoresMouseEvents=false; window.hidesOnDeactivate=false
            window.isFloatingPanel=true; window.becomesKeyOnlyIfNeeded=false
            window.level = .floating
            let view=RegionView(frame:NSRect(origin:.zero,size:display.frame.size)); view.hideShortcuts=hideShortcuts; window.contentView=view
            view.onEnter={ [weak self,weak window,weak view] in
                window?.makeKey(); window?.makeFirstResponder(view)
                if let view { window?.invalidateCursorRects(for:view) }
                self?.logState("enter")
            }
            view.onBegin={ [weak self,weak view,weak window] in
                guard let self, !self.completed else { return }
                for other in self.windows.compactMap({ $0.contentView as? RegionView }) where other !== view {
                    other.selection=RegionSelection(); other.needsDisplay=true
                }
                window?.makeKey(); window?.makeFirstResponder(view)
                self.logState("mouseDown")
            }
            view.done={ [weak self] rect in self?.finish(rect.map { RecordingRegion(displayID:display.id,rect:$0) }) }
            windows.append(window)
        }
    }
    func present(initialDisplayIndex: Int) {
        guard !completed else { return }
        NSApp.activate(ignoringOtherApps:true)
        windows.forEach {
            $0.orderFrontRegardless()
            #if DEBUG
            let native=CGWindowListCopyWindowInfo(.optionIncludingWindow,CGWindowID($0.windowNumber)) as? [[String:Any]]
            NSLog("Capto recording overlay frame=%@ screen=%@ visible=%d native=%@",NSStringFromRect($0.frame),$0.screen?.localizedName ?? "unknown",$0.isVisible ? 1 : 0,String(describing:native?.first?[kCGWindowBounds as String]))
            #endif
        }
        if windows.indices.contains(initialDisplayIndex) {
            let initial=windows[initialDisplayIndex]
            initial.makeKey(); initial.makeFirstResponder(initial.contentView)
            NSCursor.crosshair.set()
        }
        logState("present")
    }
    private func logState(_ reason: String) {
        #if DEBUG
        let mouse=NSEvent.mouseLocation
        NSLog("Capto recording overlay %@ active=%d frontPID=%d mouse=%@ hit=%d",reason,NSApp.isActive ? 1 : 0,NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1,NSStringFromPoint(mouse),NSWindow.windowNumber(at:mouse,belowWindowWithWindowNumber:0))
        for window in windows {
            NSLog("Capto recording overlay window=%d frame=%@ key=%d activeSpace=%d occluded=%d ignoresMouse=%d",window.windowNumber,NSStringFromRect(window.frame),window.isKeyWindow ? 1 : 0,window.isOnActiveSpace ? 1 : 0,window.occlusionState.contains(.visible) ? 0 : 1,window.ignoresMouseEvents ? 1 : 0)
        }
        #endif
    }
    private func finish(_ region: RecordingRegion?) {
        guard !completed else { return }
        completed=true
        #if DEBUG
        if let region { NSLog("Capto recording selection display=%u rect=%@",region.displayID,NSStringFromRect(region.rect)) }
        #endif
        for window in windows {
            if let view=window.contentView as? RegionView { view.done=nil; view.onBegin=nil; view.onEnter=nil }
            window.orderOut(nil); window.close()
        }
        windows.removeAll()
        NSCursor.arrow.set()
        completion(region)
    }
}
@MainActor public final class MacCapture: CaptureService {
    public init() {}
    public var hideShortcuts = false
    public var fallbackForegroundApplication: NSRunningApplication?
    public var capabilities: CaptureCapabilities { .init(modes:CaptureMode.allCases,supportsWindowShadows:true) }
    public var permission: CapturePermission { CGPreflightScreenCaptureAccess() ? .granted : .notGranted }
    public func capture(_ request: CaptureRequest) async throws -> ImageAsset {
        do { return try await captureImage(request) }
        catch { throw Self.captureError(error) }
    }
    // CGPreflight is informational only. Let ScreenCaptureKit perform the actual
    // authorization check/request, including after permission changes in Settings.
    static func captureError(_ error: Error) -> Error {
        let native=error as NSError
        if native.domain == SCStreamErrorDomain && native.code == SCStreamError.Code.userDeclined.rawValue {
            return ServiceError.permissionDenied
        }
        return error
    }
    static func configuration(for request: CaptureRequest) -> SCStreamConfiguration {
        let config=SCStreamConfiguration()
        config.showsCursor=false; config.ignoreShadowsSingleWindow = !request.shadows; config.scalesToFit=false
        config.colorSpaceName=CGColorSpace.sRGB
        // Keep ScreenCaptureKit's default clear background. backgroundColor is an
        // assign CGColorRef; an NSColor conversion can expire across the await below.
        return config
    }
    // NSPopUpButton.addItem(withTitle:) collapses repeated titles. Build the
    // menu explicitly and resolve the selected identity, never its row number.
    static func sourcePicker(_ choices: [(id: UInt32, title: String)], width: CGFloat) -> NSPopUpButton {
        let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: width, height: 30))
        let menu = NSMenu()
        let counts = Dictionary(grouping: choices, by: { $0.title })
        for choice in choices {
            let repeated = (counts[choice.title]?.count ?? 0) > 1
            let title = repeated ? String(format:MacText.sourceLabel,choice.title,choice.id) : choice.title
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.representedObject = choice.id
            menu.addItem(item)
        }
        picker.menu = menu
        if !choices.isEmpty { picker.selectItem(at: 0) }
        return picker
    }

    /// Removes any transparent or shadow-padding outer margins from single-window
    /// captures so the window fills the canvas edge-to-edge with no white border.
    static func trimWindowMargins(_ image: CGImage) -> CGImage {
        let w = image.width, h = image.height
        guard w > 2, h > 2 else { return image }
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &bytes,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return image }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))

        let threshold: UInt8 = 24
        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in 0..<h {
            let row = y * w * 4
            for x in 0..<w {
                if bytes[row + x * 4 + 3] >= threshold {
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }
        guard maxX >= minX, maxY >= minY else { return image }
        let crop = CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
        if Int(crop.width) == w && Int(crop.height) == h { return image }
        return image.cropping(to: crop) ?? image
    }

    private func captureImage(_ request: CaptureRequest) async throws -> ImageAsset {
        let content=try await SCShareableContent.excludingDesktopWindows(false,onScreenWindowsOnly:true)
        var screen=NSScreen.screens.first{$0.frame.contains(NSEvent.mouseLocation)} ?? NSScreen.main!
        var displayID=(screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as! NSNumber).uint32Value
        let visible=NSApp.windows.filter{$0.isVisible && $0.level == .normal}
        let previousKey=NSApp.keyWindow
        let wasActive=NSApp.isActive
        let previousApp=NSWorkspace.shared.frontmostApplication
        let restoreExternal = (!wasActive || visible.isEmpty) ? (previousApp?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? fallbackForegroundApplication : previousApp) : nil
        visible.forEach{$0.orderOut(nil)}
        defer {
            visible.forEach{$0.orderFront(nil)}
            if wasActive { NSApp.activate(ignoringOtherApps:true); previousKey?.makeKey() }
            if let restoreExternal, restoreExternal.processIdentifier != ProcessInfo.processInfo.processIdentifier { restoreExternal.activate() }
        }
        let filter: SCContentFilter
        var rect: CGRect?
        var selectedWindowFrame: CGRect?
        if request.mode == .window {
            let windows=content.windows.filter{$0.owningApplication?.processID != ProcessInfo.processInfo.processIdentifier && $0.windowLayer == 0 && $0.frame.width>30 && $0.frame.height>30}
            guard !windows.isEmpty else { throw ServiceError.unavailable(MacText.noWindow) }
            let id = try await selectWindow(windows)
            guard let selected = windows.first(where: { $0.windowID == id }) else {
                throw ServiceError.unavailable(MacText.windowGone)
            }
            selectedWindowFrame = selected.frame
            filter = SCContentFilter(desktopIndependentWindow: selected)
        } else {
            if request.mode == .display {
                let entries: [DisplayHighlightPicker.Entry] = content.displays.compactMap { display in
                    guard let matched = NSScreen.screens.first(where: {
                        ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == display.displayID
                    }) else { return nil }
                    return .init(
                        id: display.displayID,
                        name: matched.localizedName,
                        pixelWidth: display.width,
                        pixelHeight: display.height,
                        frame: matched.frame,
                        screen: matched
                    )
                }
                guard !entries.isEmpty else { throw ServiceError.unavailable(MacText.noDisplay) }
                displayID = try await selectDisplay(entries)
                screen = NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == displayID } ?? screen
            }
            guard let display=content.displays.first(where:{$0.displayID == displayID}) else { throw ServiceError.unavailable(MacText.displayGone) }
            let own=content.applications.filter{$0.processID == ProcessInfo.processInfo.processIdentifier}
            filter=SCContentFilter(display:display,excludingApplications:own,exceptingWindows:[])
            if request.mode == .region { rect=try await selectRegion(screen) }
        }
        let config=Self.configuration(for:request)
        let scale=Double(filter.pointPixelScale)
        if request.mode == .window {
            // Single-window capture fills the canvas cleanly without shadow/white padding.
            config.ignoreShadowsSingleWindow = true
            config.scalesToFit = true
            let area = selectedWindowFrame ?? filter.contentRect
            config.width = max(1, Int((area.width * scale).rounded()))
            config.height = max(1, Int((area.height * scale).rounded()))
        } else {
            let area = rect ?? filter.contentRect
            config.width = max(1, Int((area.width * scale).rounded()))
            config.height = max(1, Int((area.height * scale).rounded()))
            if let rect { config.sourceRect = rect }
        }
        // Allow overlay/picker dismissal to reach the compositor before requesting the frame.
        try await Task.sleep(nanoseconds:180_000_000)
        var cg=try await SCScreenshotManager.captureImage(contentFilter:filter,configuration:config)
        if request.mode == .window {
            cg = Self.trimWindowMargins(cg)
        }
        return .init(data:try ImageCodec.encode(cg),width:cg.width,height:cg.height,scale:scale)
    }
    /// Allows selection on any connected screen without capturing or touching the clipboard.
    public func selectRecordingRegion() async throws -> RecordingRegion {
        let screens=NSScreen.screens
        let displays=screens.compactMap { screen -> RecordingRegionPicker.Display? in
            guard let id=(screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value else { return nil }
            return .init(id:id,frame:screen.frame,screen:screen)
        }
        guard !displays.isEmpty else {
            throw ServiceError.unavailable(MacText.noDisplay)
        }
        let visible=NSApp.windows.filter{$0.isVisible && $0.level == .normal}
        let previousKey=NSApp.keyWindow, wasActive=NSApp.isActive
        let external=NSWorkspace.shared.frontmostApplication
        visible.forEach{$0.orderOut(nil)}
        defer {
            visible.forEach{$0.orderFront(nil)}
            if wasActive { NSApp.activate(ignoringOtherApps:true); previousKey?.makeKey() }
            else { (external?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? fallbackForegroundApplication : external)?.activate() }
        }
        let region: RecordingRegion=try await withCheckedThrowingContinuation { continuation in
            let picker=RecordingRegionPicker(displays:displays,hideShortcuts:hideShortcuts) { [weak self] region in
                self?.recordingPicker=nil
                if let region { continuation.resume(returning:region) }
                else { continuation.resume(throwing:ServiceError.cancelled) }
            }
            recordingPicker=picker
            picker.present(initialDisplayIndex:displays.firstIndex(where:{$0.frame.contains(NSEvent.mouseLocation)}) ?? 0)
        }
        try await Task.sleep(nanoseconds:180_000_000)
        return region
    }
    private func selectRegion(_ screen: NSScreen) async throws -> CGRect {
        try await withCheckedThrowingContinuation { continuation in
            let window=OverlayWindow(contentRect:screen.frame,styleMask:.borderless,backing:.buffered,defer:false)
            window.title=MacText.captureTitle; window.acceptsMouseMovedEvents=true; window.ignoresMouseEvents=false
            window.isReleasedWhenClosed=false; window.backgroundColor = .clear; window.isOpaque=false; window.level = .screenSaver
            window.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary]
            let view=RegionView(frame:NSRect(origin:.zero,size:screen.frame.size)); view.hideShortcuts=hideShortcuts; window.contentView=view
            view.done={ [weak window,weak view] rect in
                view?.done=nil; window?.orderOut(nil); window?.close(); self.overlay=nil
                if let rect { continuation.resume(returning:rect) } else { continuation.resume(throwing:ServiceError.cancelled) }
            }
            // Retain until callback; AppKit does not own a borderless window created without a controller.
            overlay=window
            NSApp.activate(ignoringOtherApps:true); window.makeKeyAndOrderFront(nil); window.makeFirstResponder(view)
        }
    }
    private func selectDisplay(_ entries: [DisplayHighlightPicker.Entry]) async throws -> UInt32 {
        try await withCheckedThrowingContinuation { continuation in
            let picker = DisplayHighlightPicker(entries: entries, hideShortcuts: hideShortcuts) { [weak self] id in
                self?.displayPicker = nil
                if let id { continuation.resume(returning: id) }
                else { continuation.resume(throwing: ServiceError.cancelled) }
            }
            displayPicker = picker
            picker.present()
        }
    }
    private func selectWindow(_ windows: [SCWindow]) async throws -> UInt32 {
        try await withCheckedThrowingContinuation { continuation in
            let picker = WindowThumbnailPicker(windows: windows) { [weak self] id in
                self?.windowPicker = nil
                if let id { continuation.resume(returning: id) }
                else { continuation.resume(throwing: ServiceError.cancelled) }
            }
            windowPicker = picker
            picker.present()
        }
    }
    private var overlay: NSWindow?
    private var recordingPicker: RecordingRegionPicker?
    private var displayPicker: DisplayHighlightPicker?
    private var windowPicker: WindowThumbnailPicker?
}
