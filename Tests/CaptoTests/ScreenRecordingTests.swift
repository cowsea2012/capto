import Testing
import Foundation
@preconcurrency import AVFoundation
import AppKit
@testable import Capto
import ScreenCaptureKit
import PlatformContracts
@testable import MacPlatform

private struct RecordingSample: @unchecked Sendable { let value: CMSampleBuffer }

struct ScreenRecordingTests {
    @Test @MainActor func configurationUsesEvenRetinaDimensionsAndOptionalSystemAudio() {
        let huge=MacScreenRecording.pixelDimensions(rect:CGRect(x:0,y:0,width:12000,height:8000),scale:2)
        #expect(huge.0 == 4096); #expect(huge.1 <= 4096)
        let rect=CGRect(x:5,y:8,width:101.5,height:63.5)
        let mute=MacScreenRecording.configuration(rect:rect,scale:2,options:.init())
        #expect(mute.width == 202); #expect(mute.height == 126)
        #expect(!mute.capturesAudio); #expect(mute.excludesCurrentProcessAudio)
        #expect(mute.sourceRect == rect)
        let audio=MacScreenRecording.configuration(rect:rect,scale:2,options:.init(systemAudio:true))
        #expect(audio.capturesAudio); #expect(audio.sampleRate == 48000); #expect(audio.channelCount == 2)
        #expect(audio.minimumFrameInterval == CMTime(value:1,timescale:30))
    }
    @Test func noFrameRemovesOnlyOwnedOutput() async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:root) }
        let sentinel=root.appendingPathComponent("existing.mp4"); try Data([1,2,3]).write(to:sentinel)
        let url=root.appendingPathComponent("new.mp4")
        let writer=try RecordingWriter(url:url,width:64,height:48,systemAudio:false)
        do { _=try await writer.finish(); Issue.record("No frame unexpectedly succeeded") } catch {}
        #expect(!FileManager.default.fileExists(atPath:url.path))
        #expect(try Data(contentsOf:sentinel) == Data([1,2,3]))
    }
    @Test func staticVideoHasRequestedDurationAndNoAudioTrack() async throws {
        let url=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".mp4")
        defer { try? FileManager.default.removeItem(at:url) }
        let writer=try RecordingWriter(url:url,width:64,height:48,systemAudio:false)
        let frame=RecordingSample(value:try videoFrame(at:CMTime(seconds:10,preferredTimescale:600)))
        await withCheckedContinuation { continuation in writer.queue.async { writer.append(frame.value,type:.screen); continuation.resume() } }
        _=try await writer.finish(at:2)
        let asset=AVURLAsset(url:url)
        let video=try await asset.loadTracks(withMediaType:.video), audio=try await asset.loadTracks(withMediaType:.audio)
        #expect(video.count == 1); #expect(audio.isEmpty)
        let duration=try await asset.load(.duration)
        #expect(abs(duration.seconds-2)<0.06)
        let summary=await CompletedRecording.read(url:url,systemAudio:false)
        #expect(summary.width == 64); #expect(summary.height == 48)
        #expect(abs((summary.duration ?? 0)-2)<0.06)
        #expect((summary.bytes ?? 0)>0); #expect(summary.details.contains("靜音"))
        let reader=try AVAssetReader(asset:asset)
        let output=AVAssetReaderTrackOutput(track:try #require(video.first),outputSettings:[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA])
        reader.add(output); #expect(reader.startReading()); #expect(output.copyNextSampleBuffer() != nil)
    }
    @Test func existingOutputCannotBeReplaced() throws {
        let url=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".mp4")
        try Data([42]).write(to:url); defer { try? FileManager.default.removeItem(at:url) }
        do { _=try RecordingWriter(url:url,width:64,height:48,systemAudio:false); Issue.record("Existing path accepted") } catch {}
        #expect(try Data(contentsOf:url) == Data([42]))
    }
    @Test func systemAudioProducesDecodableAACTrack() async throws {
        let url=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".mp4")
        defer { try? FileManager.default.removeItem(at:url) }
        let writer=try RecordingWriter(url:url,width:64,height:48,systemAudio:true)
        let frame=RecordingSample(value:try videoFrame(at:CMTime(seconds:10,preferredTimescale:48000)))
        let sound=RecordingSample(value:try audioFrame(at:CMTime(seconds:10,preferredTimescale:48000)))
        await withCheckedContinuation { continuation in writer.queue.async { writer.append(frame.value,type:.screen); writer.append(sound.value,type:.audio); continuation.resume() } }
        _=try await writer.finish(at:1)
        let asset=AVURLAsset(url:url), tracks=try await asset.loadTracks(withMediaType:.audio)
        #expect(tracks.count == 1)
        let reader=try AVAssetReader(asset:asset)
        let output=AVAssetReaderTrackOutput(track:try #require(tracks.first),outputSettings:[AVFormatIDKey:kAudioFormatLinearPCM])
        reader.add(output); #expect(reader.startReading()); #expect(output.copyNextSampleBuffer() != nil)
        #expect(abs(try await asset.load(.duration).seconds-1)<0.06)
    }
    private func audioFrame(at time: CMTime) throws -> CMSampleBuffer {
        var description=AudioStreamBasicDescription(mSampleRate:48000,mFormatID:kAudioFormatLinearPCM,mFormatFlags:kAudioFormatFlagIsSignedInteger|kAudioFormatFlagIsPacked,mBytesPerPacket:4,mFramesPerPacket:1,mBytesPerFrame:4,mChannelsPerFrame:2,mBitsPerChannel:16,mReserved:0)
        var format: CMAudioFormatDescription?
        #expect(CMAudioFormatDescriptionCreate(allocator:kCFAllocatorDefault,asbd:&description,layoutSize:0,layout:nil,magicCookieSize:0,magicCookie:nil,extensions:nil,formatDescriptionOut:&format) == noErr)
        var block: CMBlockBuffer?
        #expect(CMBlockBufferCreateWithMemoryBlock(allocator:kCFAllocatorDefault,memoryBlock:nil,blockLength:4096,blockAllocator:kCFAllocatorDefault,customBlockSource:nil,offsetToData:0,dataLength:4096,flags:0,blockBufferOut:&block) == noErr)
        let bytes=try #require(block); #expect(CMBlockBufferFillDataBytes(with:0,blockBuffer:bytes,offsetIntoDestination:0,dataLength:4096) == noErr)
        var timing=CMSampleTimingInfo(duration:CMTime(value:1,timescale:48000),presentationTimeStamp:time,decodeTimeStamp:.invalid), size=4, sample: CMSampleBuffer?
        #expect(CMSampleBufferCreateReady(allocator:kCFAllocatorDefault,dataBuffer:bytes,formatDescription:try #require(format),sampleCount:1024,sampleTimingEntryCount:1,sampleTimingArray:&timing,sampleSizeEntryCount:1,sampleSizeArray:&size,sampleBufferOut:&sample) == noErr)
        return try #require(sample)
    }
    private func videoFrame(at time: CMTime) throws -> CMSampleBuffer {
        var pixel: CVPixelBuffer?
        #expect(CVPixelBufferCreate(kCFAllocatorDefault,64,48,kCVPixelFormatType_32BGRA,nil,&pixel) == kCVReturnSuccess)
        let image=try #require(pixel)
        CVPixelBufferLockBaseAddress(image,[])
        if let base=CVPixelBufferGetBaseAddress(image) { memset(base,128,CVPixelBufferGetDataSize(image)) }
        CVPixelBufferUnlockBaseAddress(image,[])
        var format: CMVideoFormatDescription?
        #expect(CMVideoFormatDescriptionCreateForImageBuffer(allocator:kCFAllocatorDefault,imageBuffer:image,formatDescriptionOut:&format) == noErr)
        var timing=CMSampleTimingInfo(duration:CMTime(value:1,timescale:30),presentationTimeStamp:time,decodeTimeStamp:.invalid), sample: CMSampleBuffer?
        #expect(CMSampleBufferCreateReadyWithImageBuffer(allocator:kCFAllocatorDefault,imageBuffer:image,formatDescription:try #require(format),sampleTiming:&timing,sampleBufferOut:&sample) == noErr)
        return try #require(sample)
    }
}

@MainActor private final class FakeRecording: ScreenRecordingService {
    var onFailure: ((Error) -> Void)?
    var starts=0, stops=0
    var options: ScreenRecordingOptions?
    var startError: Error?
    var output=URL(fileURLWithPath:"/tmp/fake.mp4")
    func start(region: RecordingRegion, options: ScreenRecordingOptions) async throws { starts += 1; self.options=options; if let startError { throw startError } }
    func stop() async throws -> URL { stops += 1; return output }
}
@MainActor struct ScreenRecordingControllerTests {
    private func wait(_ controller: AppController,for state: AppController.RecordingState) async throws {
        for _ in 0..<200 where controller.recordingState != state { try await Task.sleep(for:.milliseconds(10)) }
        #expect(controller.recordingState == state)
    }
    @Test func destinationIsSnapshottedBeforeSelection() async throws {
        _=NSApplication.shared
        let suite="Capto.RecordingSnapshotTests.\(UUID().uuidString)"
        let defaults=try #require(UserDefaults(suiteName:suite))
        defer { defaults.removePersistentDomain(forName:suite) }
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        let first=root.appendingPathComponent("first",isDirectory:true), second=root.appendingPathComponent("second",isDirectory:true)
        try FileManager.default.createDirectory(at:first,withIntermediateDirectories:true)
        try FileManager.default.createDirectory(at:second,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:root) }
        let preference=RecordingDestination(defaults:defaults); try preference.select(first)
        let controller=AppController(), fake=FakeRecording()
        controller.recordingDestination=preference; controller.recordingService=fake
        controller.registerRecordingStopShortcut={}; controller.unregisterRecordingStopShortcut={}
        controller.recordingRegionSelector={
            try preference.select(second)
            return .init(displayID:1,rect:CGRect(x:0,y:0,width:100,height:100))
        }
        controller.startRecording(); try await wait(controller,for:.recording)
        #expect(fake.options?.outputDirectory == first.standardizedFileURL)
        controller.stopRecording(); try await wait(controller,for:.idle)
        controller.startRecording(); try await wait(controller,for:.recording)
        #expect(fake.options?.outputDirectory == second.standardizedFileURL)
        controller.stopRecording(); try await wait(controller,for:.idle)
    }
    @Test func duplicateStartStopAndCancellationPreserveDocument() async throws {
        _=NSApplication.shared
        let controller=AppController(), fake=FakeRecording()
        controller.recordingService=fake
        controller.recordingRegionSelector={ .init(displayID:1,rect:CGRect(x:0,y:0,width:100,height:100)) }
        var registrations=0,removals=0
        controller.registerRecordingStopShortcut={ registrations += 1 }
        controller.unregisterRecordingStopShortcut={ removals += 1 }
        let context=try #require(ImageCodec.context(20,20))
        context.setFillColor(NSColor.blue.cgColor); context.fill(CGRect(x:0,y:0,width:20,height:20))
        try controller.session.open(.init(data:try ImageCodec.encode(#require(context.makeImage())),width:20,height:20),name:"原圖片")
        let id=controller.session.document?.id, source=controller.session.source
        controller.startRecording(); controller.startRecording()
        try await wait(controller,for:.recording)
        #expect(fake.starts == 1); #expect(controller.recordingState == .recording)
        #expect(fake.options?.systemAudio == false); #expect(registrations == 1)
        let stop=NSMenuItem(title:"",action:#selector(AppController.stopRecording),keyEquivalent:"")
        #expect(controller.validateMenuItem(stop))
        var protections=0
        controller.recordingProtectionConfirmation={ _ in protections += 1; return .alertFirstButtonReturn }
        #expect(controller.applicationShouldTerminate(NSApp) == .terminateCancel)
        controller.restartApp(); #expect(protections == 2); #expect(!controller.restartPrepared)
        controller.beginCapture(.region)
        #expect(!controller.busy)
        controller.stopRecording(); controller.stopRecording()
        try await wait(controller,for:.idle)
        #expect(fake.stops == 1); #expect(controller.recordingState == .idle)
        #expect(removals == 2); #expect(controller.lastRecording?.url == fake.output)
        controller.recordingRegionSelector={ throw ServiceError.cancelled }; controller.startRecording()
        try await wait(controller,for:.idle)
        #expect(fake.starts == 1)
        #expect(registrations == 1); #expect(controller.lastRecording?.url == fake.output)
        #expect(controller.session.document?.id == id); #expect(controller.session.source == source)
    }
    @Test func soundIsChosenBeforeSelectionAndCompletionStaysVisible() async throws {
        _=NSApplication.shared
        let controller=AppController(),fake=FakeRecording()
        controller.buildWindow()
        controller.recordingCompletionPresenter={}
        defer { controller.window.delegate=nil; controller.window.close() }
        controller.recordingService=fake
        controller.registerRecordingStopShortcut={}
        controller.unregisterRecordingStopShortcut={}
        #expect(controller.recordingAudioButton?.state == .off)
        controller.recordingSystemAudio=true
        controller.recordingRegionSelector={
            // Changing the model while selecting must not alter this recording's snapshot.
            controller.recordingSystemAudio=false
            return .init(displayID:1,rect:CGRect(x:0,y:0,width:100,height:100))
        }
        let output=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".mp4")
        try Data([42]).write(to:output); defer { try? FileManager.default.removeItem(at:output) }
        fake.output=output
        controller.startRecording(); try await wait(controller,for:.recording)
        #expect(fake.options?.systemAudio == true)
        #expect(controller.recordingAudioButton?.isEnabled == false)
        controller.stopRecording(); try await wait(controller,for:.idle)
        #expect(!controller.recordingInfoView.isHidden)
        #expect(controller.recordingInfoView.titleLabel.stringValue.contains(output.lastPathComponent))
        #expect(controller.recordingInfoView.detailsLabel.stringValue.contains("系統聲音"))
        #expect(!controller.recordingInfoView.folderButton.isHidden)
        #expect(controller.recordingInfoView.fileURL == output)
        controller.window.setContentSize(NSSize(width:840,height:578))
        controller.window.contentView?.layoutSubtreeIfNeeded()
        let info=controller.recordingInfoView
        #expect(info.titleLabel.frame.maxX <= info.folderButton.frame.minX)
        #expect(info.detailsLabel.frame.maxX <= info.folderButton.frame.minX)
        #expect(info.folderButton.frame.maxX <= info.bounds.width)
        controller.statusLabel.stringValue="其他圖片操作"
        #expect(controller.recordingInfoView.titleLabel.stringValue.contains(output.lastPathComponent))
        var revealed: URL?
        controller.recordingFileRevealer={ revealed=$0 }
        controller.revealRecording(); #expect(revealed == output)
        try FileManager.default.removeItem(at:output)
        revealed=nil; controller.revealRecording(); #expect(revealed == nil)
        #expect(controller.statusLabel.stringValue.contains("已移動或刪除"))
    }
    @Test func movieDragUsesExistingFileAndDoesNotTouchClipboardOrOriginal() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:root) }
        let url=root.appendingPathComponent("含 空格的錄影.mp4"),bytes=Data([42,19,10])
        try bytes.write(to:url)
        let clipboardCount=NSPasteboard.general.changeCount
        let item=try RecordingInfoView.pasteboardWriter(for:url)
        let pasteboard=NSPasteboard.withUniqueName(); defer { pasteboard.releaseGlobally() }
        #expect(pasteboard.writeObjects([item]))
        #expect(pasteboard.string(forType:.fileURL) == url.absoluteString)
        #expect((pasteboard.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL])?.first == url)
        #expect(try Data(contentsOf:url) == bytes)
        #expect(NSPasteboard.general.changeCount == clipboardCount)
        try FileManager.default.removeItem(at:url)
        #expect(throws: (any Error).self) { try RecordingInfoView.pasteboardWriter(for:url) }
        #expect(throws: (any Error).self) { try RecordingInfoView.pasteboardWriter(for:root) }
    }
    @Test func entireCompletedBarIncludingLabelsCanDragButFolderRemainsClickable() {
        _=NSApplication.shared
        let info=RecordingInfoView(frame:NSRect(x:0,y:0,width:840,height:64))
        let recording=CompletedRecording(url:URL(fileURLWithPath:"/tmp/result.mp4"),duration:4,width:910,height:460,bytes:136000,systemAudio:false,completedAt:Date())
        info.isHidden=false; info.show(title:"錄影已保存",details:recording.details,completed:recording)
        info.layoutSubtreeIfNeeded()
        #expect(info.acceptsFirstMouse(for:nil))
        for point in [NSPoint(x:20,y:32),NSPoint(x:400,y:32),NSPoint(x:info.titleLabel.frame.midX,y:info.titleLabel.frame.midY),NSPoint(x:info.detailsLabel.frame.midX,y:info.detailsLabel.frame.midY)] {
            #expect(info.hitTest(point) === info)
        }
        #expect(info.hitTest(NSPoint(x:info.folderButton.frame.midX,y:info.folderButton.frame.midY)) === info.folderButton)
        info.show(title:"錄影中",details:"靜音")
        #expect(info.fileURL == nil); #expect(info.folderButton.isHidden)
        #expect(!info.acceptsFirstMouse(for:nil))
    }
    @Test func shortcutFailureKeepsButtonStopAndFailedStartReleasesShortcut() async throws {
        _=NSApplication.shared
        let controller=AppController(),fake=FakeRecording()
        controller.recordingService=fake
        controller.recordingRegionSelector={ .init(displayID:1,rect:CGRect(x:0,y:0,width:100,height:100)) }
        var removals=0
        controller.registerRecordingStopShortcut={ throw ServiceError.unavailable("被其他 App 佔用") }
        controller.unregisterRecordingStopShortcut={ removals += 1 }
        controller.startRecording(); try await wait(controller,for:.recording)
        #expect(controller.recordingInfoView.detailsLabel.stringValue.contains(HotkeyChoice.recordingStopDefault.display + " 無法使用"))
        controller.stopRecording(); try await wait(controller,for:.idle)
        #expect(fake.stops == 1)
        controller.registerRecordingStopShortcut={}
        fake.startError=ServiceError.cancelled
        controller.startRecording(); try await wait(controller,for:.idle)
        #expect(fake.starts == 2); #expect(removals == 3)
        controller.stopRecording(); #expect(fake.stops == 1)
    }
}
