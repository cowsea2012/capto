import Testing
import Foundation
import AppKit
import EditorCore
import Application
import PlatformContracts
import ScreenCaptureKit
@testable import MacPlatform
@MainActor private final class FakeCapture: CaptureService {
    var capabilities: CaptureCapabilities { .init(modes:CaptureMode.allCases,supportsWindowShadows:true) }
    var permission: CapturePermission { .granted }
    var failure: ServiceError?
    var captureCount=0
    func capture(_ request: CaptureRequest) async throws -> ImageAsset {
        captureCount += 1
        if let failure { throw failure }
        return .init(data:Data([1,2,3]),width:1200,height:800,scale:2)
    }
}
struct CaptureTests {
    @Test @MainActor func trimWindowMarginsRemovesTransparentPadding() throws {
        let w = 120, h = 80
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        // Paint opaque window content at x: 4..<100, y: 6..<76 (leaving transparent margins like SCK padding)
        for y in 6..<76 {
            for x in 4..<100 {
                let i = (y * w + x) * 4
                bytes[i] = 30; bytes[i + 1] = 40; bytes[i + 2] = 50; bytes[i + 3] = 255
            }
        }
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = try #require(CGContext(
            data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let raw = try #require(ctx.makeImage())
        let trimmed = MacCapture.trimWindowMargins(raw)
        #expect(trimmed.width == 96)
        #expect(trimmed.height == 70)
    }

    @Test @MainActor func displayHighlightResolvesPointerAcrossMonitors() {
        let entries: [DisplayHighlightPicker.Entry] = [
            .init(id: 1, name: "Main", pixelWidth: 3024, pixelHeight: 1964, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), screen: nil),
            .init(id: 2, name: "Left", pixelWidth: 2560, pixelHeight: 1440, frame: CGRect(x: -1280, y: 0, width: 1280, height: 720), screen: nil),
        ]
        #expect(DisplayHighlightPicker.displayID(at: NSPoint(x: 500, y: 400), in: entries) == 1)
        #expect(DisplayHighlightPicker.displayID(at: NSPoint(x: -400, y: 300), in: entries) == 2)
        #expect(DisplayHighlightPicker.displayID(at: NSPoint(x: 9999, y: 9999), in: entries) == 1)
    }

    @Test func windowThumbnailFilterMatchesAppAndTitleCaseInsensitively() {
        let items = [
            WindowPickerItem(id: 1, appName: "Google Chrome", title: "Capto Roadmap", width: 1200, height: 800, appIcon: nil, window: nil),
            WindowPickerItem(id: 2, appName: "Finder", title: "Downloads", width: 900, height: 600, appIcon: nil, window: nil),
        ]
        #expect(WindowPickerItem.filter(items, query: "").count == 2)
        #expect(WindowPickerItem.filter(items, query: "chrome").map(\.id) == [1])
        #expect(WindowPickerItem.filter(items, query: "DOWN").map(\.id) == [2])
        #expect(WindowPickerItem.filter(items, query: "missing").isEmpty)
    }

    @Test @MainActor func duplicateTitlesDoNotRedirectCapture() {
        let picker = MacCapture.sourcePicker([(31, "同名"), (15, "同名"), (90, "目標")], width: 380)
        #expect(picker.numberOfItems == 3)
        #expect(Set(picker.itemTitles).count == 3)
        picker.selectItem(at: 1)
        #expect((picker.selectedItem?.representedObject as? UInt32) == 15)
        picker.selectItem(withTitle: "目標")
        #expect((picker.selectedItem?.representedObject as? UInt32) == 90)
    }

    @Test func regionSelectionIgnoresOrphanMouseUpAndSupportsTwoClicks() {
        var selection=RegionSelection()
        #expect(selection.finish(.init(x:10,y:10)) == nil)
        #expect(selection.start == nil)
        selection.begin(.init(x:10,y:10))
        #expect(selection.finish(.init(x:10,y:10)) == nil)
        #expect(selection.start != nil)
        selection.move(.init(x:110,y:60))
        selection.begin(.init(x:110,y:60))
        expectEqual(selection.finish(.init(x:110,y:60)),CGRect(x:10,y:10,width:100,height:50))
        #expect(selection.start == nil)
    }
    @Test func regionDragUsesReleasePointInEitherDirection() {
        var selection=RegionSelection()
        selection.begin(.init(x:110,y:60)); selection.move(.init(x:80,y:40))
        expectEqual(selection.finish(.init(x:10,y:10)),CGRect(x:10,y:10,width:100,height:50))
    }
    @Test @MainActor func configurationCanBeCopiedAfterAutoreleasePoolAndSuspension() async throws {
        let config=autoreleasepool {
            let value=MacCapture.configuration(for:.init(.region))
            value.width=320; value.height=200
            return value
        }
        try await Task.sleep(nanoseconds:1_000_000)
        let copied=try #require(config.copy() as? SCStreamConfiguration)
        expectEqual(copied.width,320); expectEqual(copied.height,200)
    }
    @Test @MainActor func onlyScreenCaptureDenialBecomesPermissionError() {
        let denied=NSError(domain:SCStreamErrorDomain,code:SCStreamError.Code.userDeclined.rawValue)
        guard let mapped=MacCapture.captureError(denied) as? ServiceError, case .permissionDenied=mapped else {
            Issue.record("Expected ScreenCaptureKit denial to map to permissionDenied"); return
        }
        for native in [NSError(domain:SCStreamErrorDomain,code:SCStreamError.Code.failedToStart.rawValue),
                       NSError(domain:"OtherService",code:denied.code)] {
            let actual=MacCapture.captureError(native) as NSError
            expectEqual(actual.domain,native.domain); expectEqual(actual.code,native.code)
        }
        guard let cancelled=MacCapture.captureError(ServiceError.cancelled) as? ServiceError, case .cancelled=cancelled else {
            Issue.record("Expected cancellation to remain cancellation"); return
        }
    }
    @Test @MainActor func cancelledOrDeniedCapturePreservesDocument() async throws {
        let session=EditorSession(),fake=FakeCapture()
        try session.open(.init(data:Data([9]),width:100,height:80),name:"unsaved")
        let old=session.document
        for failure in [ServiceError.cancelled,.permissionDenied,.unavailable("window disappeared")] {
            fake.failure=failure
            do { try await session.capture(.init(.window),using:fake,name:"new"); Issue.record("Expected capture error") } catch {}
            expectEqual(session.document,old); expectEqual(session.source,Data([9]))
        }
        expectEqual(fake.captureCount,3)
    }
    @Test @MainActor func retinaResultKeepsPhysicalPixels() async throws {
        let session=EditorSession(),fake=FakeCapture()
        try await session.capture(.init(.region),using:fake,name:"Retina")
        expectEqual(session.document?.outputWidth,1200); expectEqual(session.document?.outputHeight,800)
    }
}
