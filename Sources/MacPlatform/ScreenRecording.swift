import AppKit
import AVFoundation
import ScreenCaptureKit
import PlatformContracts

/// All sample consumption and writer transitions run on this queue, including finalization.
final class RecordingWriter: NSObject, SCStreamOutput, @unchecked Sendable {
    let queue=DispatchQueue(label:"app.capto.recording.writer")
    let url: URL
    private let writer: AVAssetWriter
    private let video: AVAssetWriterInput
    private let audio: AVAssetWriterInput?
    private var firstPTS: CMTime?
    private var firstHost: TimeInterval?
    private var lastVideo: CMSampleBuffer?
    private var lastPTS=CMTime.invalid
    var onFailure: (@Sendable (Error) -> Void)?
    private var failure: Error? { didSet { if oldValue == nil, let failure { onFailure?(failure) } } }
    private var finishing=false
    init(url: URL, width: Int, height: Int, systemAudio: Bool) throws {
        guard !FileManager.default.fileExists(atPath:url.path) else { throw ServiceError.unavailable(MacText.filenameTaken) }
        self.url=url
        writer=try AVAssetWriter(outputURL:url,fileType:.mp4)
        video=AVAssetWriterInput(mediaType:.video,outputSettings:[AVVideoCodecKey:AVVideoCodecType.h264,AVVideoWidthKey:width,AVVideoHeightKey:height])
        video.expectsMediaDataInRealTime=true
        guard writer.canAdd(video) else { throw ServiceError.unavailable(MacText.videoEncoder) }
        writer.add(video)
        if systemAudio {
            let input=AVAssetWriterInput(mediaType:.audio,outputSettings:[AVFormatIDKey:kAudioFormatMPEG4AAC,AVSampleRateKey:48000,AVNumberOfChannelsKey:2,AVEncoderBitRateKey:128000])
            input.expectsMediaDataInRealTime=true
            guard writer.canAdd(input) else { throw ServiceError.unavailable(MacText.audioEncoder) }
            writer.add(input); audio=input
        } else { audio=nil }
        super.init()
        guard writer.startWriting() else {
            let error=writer.error ?? ServiceError.unavailable(MacText.createMovie)
            writer.cancelWriting(); try? FileManager.default.removeItem(at:url); throw error
        }
    }
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        detectWriterFailure()
        if type == .screen {
            guard let attachments=CMSampleBufferGetSampleAttachmentsArray(sampleBuffer,createIfNecessary:false) as? [[SCStreamFrameInfo:Any]],
                  let raw=attachments.first?[.status] as? Int, SCFrameStatus(rawValue:raw) == .complete else { return }
        }
        append(sampleBuffer,type:type)
    }
    /// Also used by synthetic media tests; caller must be on queue.
    func append(_ sample: CMSampleBuffer, type: SCStreamOutputType) {
        detectWriterFailure()
        guard !finishing, failure == nil, sample.isValid else { return }
        let pts=CMSampleBufferGetPresentationTimeStamp(sample)
        if type == .screen {
            guard CMSampleBufferGetImageBuffer(sample) != nil else { return }
            if firstPTS == nil { firstPTS=pts; firstHost=ProcessInfo.processInfo.systemUptime; writer.startSession(atSourceTime:pts) }
            guard !lastPTS.isValid || pts > lastPTS else { return }
            if video.isReadyForMoreMediaData {
                if !video.append(sample) { failure=writer.error ?? ServiceError.unavailable(MacText.videoWrite) }
                else { lastVideo=sample; lastPTS=pts }
            }
        } else if type == .audio, let firstPTS, pts >= firstPTS, let audio, audio.isReadyForMoreMediaData {
            if !audio.append(sample) { failure=writer.error ?? ServiceError.unavailable(MacText.audioWrite) }
        }
    }
    func finish(at elapsed: TimeInterval? = nil) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                guard !self.finishing else { continuation.resume(throwing:ServiceError.unavailable(MacText.finalizing)); return }
                self.finishing=true
                self.completeFinish(elapsed:elapsed ?? (ProcessInfo.processInfo.systemUptime-(self.firstHost ?? ProcessInfo.processInfo.systemUptime)),attempt:0,continuation:continuation)
            }
        }
    }
    private func detectWriterFailure() {
        if !finishing, failure == nil, writer.status == .failed {
            failure=writer.error ?? ServiceError.unavailable(MacText.encoderStopped)
        }
    }
    private func completeFinish(elapsed: TimeInterval?, attempt: Int, continuation: CheckedContinuation<URL,Error>) {
        if failure == nil, writer.status == .failed { failure=writer.error ?? ServiceError.unavailable(MacText.encoderStopped) }
        if firstPTS != nil, failure == nil, !video.isReadyForMoreMediaData {
            guard attempt < 200 else {
                writer.cancelWriting(); removeOwnedFile(); continuation.resume(throwing:ServiceError.unavailable(MacText.lastFrame)); return
            }
            queue.asyncAfter(deadline:.now()+0.01) { self.completeFinish(elapsed:elapsed,attempt:attempt+1,continuation:continuation) }
            return
        }
        guard self.failure == nil, let first=self.firstPTS, let last=self.lastVideo else {
            let error=self.failure ?? ServiceError.unavailable(MacText.emptyMovie)
            self.writer.cancelWriting(); self.removeOwnedFile(); continuation.resume(throwing:error); return
        }
        let duration=max(1.0/30,elapsed ?? (ProcessInfo.processInfo.systemUptime-(self.firstHost ?? ProcessInfo.processInfo.systemUptime)))
        let end=max(self.lastPTS+CMTime(value:1,timescale:30),first+CMTime(seconds:duration,preferredTimescale:600))
        // SCK emits idle frames for a static desktop. Extend the final complete frame
        // to the stop time, so a motionless recording retains its real duration.
        var timing=CMSampleTimingInfo(duration:CMTime(value:1,timescale:30),presentationTimeStamp:end-CMTime(value:1,timescale:30),decodeTimeStamp:.invalid)
        var duplicate: CMSampleBuffer?
        if timing.presentationTimeStamp > self.lastPTS, self.video.isReadyForMoreMediaData,
           CMSampleBufferCreateCopyWithNewTiming(allocator:kCFAllocatorDefault,sampleBuffer:last,sampleTimingEntryCount:1,sampleTimingArray:&timing,sampleBufferOut:&duplicate) == noErr, let duplicate {
            if !self.video.append(duplicate) { self.failure=self.writer.error ?? ServiceError.unavailable(MacText.lastWrite) }
        }
        self.writer.endSession(atSourceTime:end); self.video.markAsFinished(); self.audio?.markAsFinished()
        self.writer.finishWriting {
            self.queue.async {
                if self.writer.status == .completed, self.failure == nil,
                   let size=(try? FileManager.default.attributesOfItem(atPath:self.url.path)[.size]) as? NSNumber, size.intValue>0 {
                    continuation.resume(returning:self.url)
                } else {
                    let error=self.failure ?? self.writer.error ?? ServiceError.unavailable(MacText.incomplete)
                    self.removeOwnedFile(); continuation.resume(throwing:error)
                }
            }
        }
    }
    func cancel() async {
        await withCheckedContinuation { continuation in queue.async { guard !self.finishing else { continuation.resume(); return }; self.finishing=true; self.writer.cancelWriting(); self.removeOwnedFile(); continuation.resume() } }
    }
    private func removeOwnedFile() { try? FileManager.default.removeItem(at:url) }
}

@MainActor public final class MacScreenRecording: NSObject, ScreenRecordingService, SCStreamDelegate {
    public var onFailure: ((Error) -> Void)?
    private var stream: SCStream?
    private var writer: RecordingWriter?
    private var stopping=false
    private var starting=false
    private var startFailure: Error?
    public override init() { super.init() }
    static func pixelDimensions(rect: CGRect, scale: CGFloat) -> (Int,Int) {
        guard rect.width.isFinite, rect.height.isFinite, scale.isFinite, rect.width>0,rect.height>0,scale>0 else { return (2,2) }
        let width=rect.width*scale,height=rect.height*scale
        guard width.isFinite,height.isFinite else { return (2,2) }
        let factor=min(1,4096/max(width,height))
        return (max(2,Int((width*factor).rounded(.down))/2*2),max(2,Int((height*factor).rounded(.down))/2*2))
    }
    static func configuration(rect: CGRect, scale: CGFloat, options: ScreenRecordingOptions) -> SCStreamConfiguration {
        let config=SCStreamConfiguration(), size=pixelDimensions(rect:rect,scale:scale)
        config.sourceRect=rect; config.width=size.0; config.height=size.1
        config.minimumFrameInterval=CMTime(value:1,timescale:30); config.queueDepth=5
        config.showsCursor=true; config.scalesToFit=true
        config.capturesAudio=options.systemAudio; config.sampleRate=48000; config.channelCount=2; config.excludesCurrentProcessAudio=true
        return config
    }
    public func start(region: RecordingRegion, options: ScreenRecordingOptions) async throws {
        guard !starting, !stopping, stream == nil, writer == nil else { throw ServiceError.unavailable(MacText.alreadyRecording) }
        starting=true; startFailure=nil
        defer { starting=false }
        do {
            let url=try RecordingDestination.outputURL(in:options.outputDirectory)
            let content=try await SCShareableContent.excludingDesktopWindows(false,onScreenWindowsOnly:true)
            guard let display=content.displays.first(where:{$0.displayID == region.displayID}) else { throw ServiceError.unavailable(MacText.displayGone) }
            let own=content.applications.filter{$0.processID == ProcessInfo.processInfo.processIdentifier}
            let filter=SCContentFilter(display:display,excludingApplications:own,exceptingWindows:[])
            guard region.rect.origin.x.isFinite,region.rect.origin.y.isFinite,region.rect.width.isFinite,region.rect.height.isFinite else { throw ServiceError.unavailable(MacText.invalidRegion) }
            let rect=region.rect.intersection(CGRect(origin:.zero,size:filter.contentRect.size))
            guard !rect.isNull,rect.width>=2,rect.height>=2 else { throw ServiceError.unavailable(MacText.invalidRegion) }
            let config=Self.configuration(rect:rect,scale:CGFloat(filter.pointPixelScale),options:options)
            let output=try RecordingWriter(url:url,width:config.width,height:config.height,systemAudio:options.systemAudio)
            writer=output
            let capture=SCStream(filter:filter,configuration:config,delegate:self); stream=capture
            output.onFailure={ [weak self,weak capture] error in
                Task { @MainActor in
                    guard let self, let capture else { return }
                    await self.handleFailure(capture,error:error)
                }
            }
            try capture.addStreamOutput(output,type:.screen,sampleHandlerQueue:output.queue)
            if options.systemAudio { try capture.addStreamOutput(output,type:.audio,sampleHandlerQueue:output.queue) }
            try await capture.startCapture()
            if let startFailure { throw startFailure }
        } catch {
            if let stream { try? await stream.stopCapture() }
            await writer?.cancel(); writer=nil; stream=nil
            throw MacCapture.captureError(error)
        }
    }
    public func stop() async throws -> URL {
        guard !starting, !stopping, let stream,let writer else { throw ServiceError.unavailable(MacText.noMovie) }
        stopping=true
        defer { self.stream=nil; self.writer=nil; stopping=false }
        do { try await stream.stopCapture() }
        catch { await writer.cancel(); throw MacCapture.captureError(error) }
        return try await writer.finish()
    }
    private func handleFailure(_ capture: SCStream, error: Error) async {
        guard self.stream === capture, !stopping else { return }
        if starting { startFailure=error; return }
        stopping=true
        try? await capture.stopCapture()
        await writer?.cancel(); writer=nil; stream=nil; stopping=false
        onFailure?(MacCapture.captureError(error))
    }
    nonisolated public func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in await self.handleFailure(stream,error:error) }
    }
}
