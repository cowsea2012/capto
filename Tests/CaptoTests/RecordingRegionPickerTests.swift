import Testing
import AppKit
import PlatformContracts
@testable import MacPlatform

@MainActor struct RecordingRegionPickerTests {
    @Test(arguments: [CGPoint(x:-1280,y:0), CGPoint(x:1920,y:0), CGPoint(x:0,y:1080), CGPoint(x:0,y:-800)])
    func otherDisplayReturnsItsIDAndLocalTopLeftCoordinates(_ origin: CGPoint) throws {
        _=NSApplication.shared
        var result: RecordingRegion?
        var calls=0
        let picker=RecordingRegionPicker(displays:[
            .init(id:1,frame:CGRect(x:0,y:0,width:1920,height:1080)),
            .init(id:2,frame:CGRect(origin:origin,size:CGSize(width:1280,height:800)))
        ]) { result=$0; calls += 1 }
        let windows=picker.windows
        #expect(windows.count == 2); #expect(windows.allSatisfy { !$0.isVisible })
        #expect(windows[0].frame == CGRect(x:0,y:0,width:1920,height:1080))
        #expect(windows[1].frame == CGRect(origin:origin,size:CGSize(width:1280,height:800)))
        let target=try #require(windows[1].contentView as? RegionView)
        // An orphan launch mouse-up must not pick the initial screen.
        target.mouseUp(with:try mouse(.leftMouseUp,on:windows[1],at:CGPoint(x:110,y:110)))
        #expect(calls == 0)
        target.mouseDown(with:try mouse(.leftMouseDown,on:windows[1],at:CGPoint(x:40,y:50)))
        target.mouseDragged(with:try mouse(.leftMouseDragged,on:windows[1],at:CGPoint(x:90,y:80)))
        let completion=target.done
        target.mouseUp(with:try mouse(.leftMouseUp,on:windows[1],at:CGPoint(x:110,y:110)))
        #expect(result?.displayID == 2)
        #expect(result?.rect == CGRect(x:40,y:50,width:70,height:60))
        #expect(picker.windows.isEmpty); #expect(windows.allSatisfy { !$0.isVisible })
        // A late callback from another display cannot resume the continuation twice.
        completion?(CGRect(x:0,y:0,width:10,height:10)); #expect(calls == 1)
    }
    @Test func changingScreensDuringTwoClickSelectionClearsOldSelectionAndEscapeClosesAll() throws {
        _=NSApplication.shared
        var calls=0
        let picker=RecordingRegionPicker(displays:[
            .init(id:1,frame:CGRect(x:0,y:0,width:1000,height:700)),
            .init(id:2,frame:CGRect(x:-1000,y:0,width:1000,height:700))
        ]) { region in #expect(region == nil); calls += 1 }
        let windows=picker.windows
        let a=try #require(windows[0].contentView as? RegionView), b=try #require(windows[1].contentView as? RegionView)
        a.mouseDown(with:try mouse(.leftMouseDown,on:windows[0],at:CGPoint(x:20,y:30)))
        a.mouseUp(with:try mouse(.leftMouseUp,on:windows[0],at:CGPoint(x:20,y:30)))
        #expect(a.selection.start != nil)
        b.mouseDown(with:try mouse(.leftMouseDown,on:windows[1],at:CGPoint(x:50,y:60)))
        #expect(a.selection.start == nil); #expect(b.selection.start == CGPoint(x:50,y:60))
        let escape=try #require(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,windowNumber:windows[1].windowNumber,context:nil,characters:"\u{1b}",charactersIgnoringModifiers:"\u{1b}",isARepeat:false,keyCode:53))
        let late=a.done
        b.keyDown(with:escape); late?(nil)
        #expect(calls == 1); #expect(picker.windows.isEmpty)
        #expect(windows.allSatisfy { !$0.isVisible })
        #expect(a.done == nil); #expect(b.done == nil)
        #expect(a.onEnter == nil); #expect(b.onEnter == nil)
    }
    @Test func secondaryOverlayTracksCursorBeforeClickAndRestoresCursorOnCancel() throws {
        _=NSApplication.shared
        let original=NSCursor.current
        defer { original.set() }
        let picker=RecordingRegionPicker(displays:[
            .init(id:1,frame:CGRect(x:0,y:0,width:1000,height:700)),
            .init(id:2,frame:CGRect(x:-1000,y:0,width:1000,height:700))
        ]) { _ in }
        let window=picker.windows[1], view=try #require(window.contentView as? RegionView)
        #expect(!window.isKeyWindow)
        view.updateTrackingAreas(); view.updateTrackingAreas()
        let areas=view.trackingAreas.filter { $0.owner === view }
        #expect(areas.count == 1)
        let options=try #require(areas.first).options
        #expect(options.contains(.activeInActiveApp)); #expect(options.contains(.cursorUpdate))
        #expect(options.contains(.mouseEnteredAndExited)); #expect(options.contains(.mouseMoved))
        #expect(!options.contains(.activeInKeyWindow)); #expect(!options.contains(.activeAlways))
        NSCursor.arrow.set()
        view.cursorUpdate(with:try mouse(.mouseMoved,on:window,at:CGPoint(x:10,y:10)))
        #expect(NSCursor.current == NSCursor.crosshair)
        view.mouseMoved(with:try mouse(.mouseMoved,on:window,at:CGPoint(x:20,y:20)))
        #expect(NSCursor.current == NSCursor.crosshair); #expect(view.selection.start == nil)
        view.done?(nil)
        #expect(NSCursor.current == NSCursor.arrow); #expect(picker.windows.isEmpty)
    }
    @Test func realDisplayAffinityUsesLocalZeroOriginAndPreservesGlobalFrames() {
        _=NSApplication.shared
        let screens=NSScreen.screens
        let displays=screens.enumerated().map { RecordingRegionPicker.Display(id:UInt32($0.offset),frame:$0.element.frame,screen:$0.element) }
        let picker=RecordingRegionPicker(displays:displays) { _ in }
        for (index,window) in picker.windows.enumerated() {
            #expect(window.frame == screens[index].frame)
            #expect(window.screen == screens[index])
            #expect(!window.isVisible)
            #expect(window.collectionBehavior.contains(.canJoinAllSpaces))
            #expect(window.collectionBehavior.contains(.canJoinAllApplications))
            #expect(window.collectionBehavior.contains(.fullScreenAuxiliary))
            #expect(window.collectionBehavior.contains(.stationary))
            #expect(!window.ignoresMouseEvents); #expect(!window.hidesOnDeactivate)
            #expect(window is NSPanel); #expect(window.styleMask.contains(.nonactivatingPanel))
            #expect((window as? NSPanel)?.isFloatingPanel == true)
            #expect((window as? NSPanel)?.becomesKeyOnlyIfNeeded == false)
            #expect(window.level == .floating)
        }
        (picker.windows.first?.contentView as? RegionView)?.done?(nil)
        #expect(picker.windows.isEmpty)
    }
    @Test func dragBeyondSecondScreenClampsToThatScreen() throws {
        _=NSApplication.shared
        var result: RecordingRegion?
        let picker=RecordingRegionPicker(displays:[.init(id:8,frame:CGRect(x:-1000,y:-700,width:1000,height:700))]) { result=$0 }
        let window=try #require(picker.windows.first), view=try #require(window.contentView as? RegionView)
        view.mouseDown(with:try mouse(.leftMouseDown,on:window,at:CGPoint(x:100,y:200)))
        view.mouseUp(with:try mouse(.leftMouseUp,on:window,at:CGPoint(x:1200,y:900)))
        #expect(result?.displayID == 8)
        #expect(result?.rect == CGRect(x:100,y:200,width:900,height:500))
    }
    private func mouse(_ type: NSEvent.EventType, on window: NSWindow, at point: CGPoint) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with:type,location:CGPoint(x:point.x,y:window.contentView!.bounds.height-point.y),modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1))
    }
}
