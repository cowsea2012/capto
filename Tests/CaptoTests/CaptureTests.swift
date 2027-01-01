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
