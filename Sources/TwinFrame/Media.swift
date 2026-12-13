import AVFoundation
import CoreImage

struct CaptureError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct Frame {
    let crop: CGRect
    let width: Int
    let height: Int

    init(_ extent: CGRect, vertical: Bool, limit: Int = 10000) {
        let x = vertical ? 9 : 16, y = vertical ? 16 : 9
        let unit = min(extent.width / CGFloat(x), extent.height / CGFloat(y))
        let size = CGSize(width: CGFloat(x) * unit, height: CGFloat(y) * unit)
        crop = CGRect(x: extent.midX - size.width/2, y: extent.midY - size.height/2,
                      width: size.width, height: size.height)
        let scale = min(Int(unit), limit / 16) / 2 * 2
        width = x * scale
        height = y * scale
    }

    func render(_ source: CIImage) -> CIImage {
        let scale = CGFloat(width) / crop.width
        return source.cropped(to: crop)
            .transformed(by: .init(translationX: -crop.minX, y: -crop.minY))
            .transformed(by: .init(scaleX: scale, y: scale))
    }
}

final class Movie {
    let writer: AVAssetWriter
    let video: AVAssetWriterInput
    let audio: AVAssetWriterInput?
    let adapter: AVAssetWriterInputPixelBufferAdaptor
    let frame: Frame
    var started = false
    var first = CMTime.invalid

    init(frame: Frame, fps: Int, hevc: Bool, sound: Bool) throws {
        self.frame = frame
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let rate = max(2500000, frame.width * frame.height * fps / (hevc ? 6 : 4))
        video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: hevc ? AVVideoCodecType.hevc : .h264,
            AVVideoWidthKey: frame.width, AVVideoHeightKey: frame.height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: rate,
                                              AVVideoExpectedSourceFrameRateKey: fps]
        ])
        video.expectsMediaDataInRealTime = true
        adapter = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: frame.width,
                kCVPixelBufferHeightKey as String: frame.height,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String:Any]()
            ])
        audio = sound ? AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000,
            AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 128000
        ]) : nil
        guard writer.canAdd(video) else { throw CaptureError("Video codec unavailable.") }
        writer.add(video)
        if let audio {
            audio.expectsMediaDataInRealTime = true
            guard writer.canAdd(audio) else { throw CaptureError("Audio encoder unavailable.") }
            writer.add(audio)
        }
        guard writer.startWriting() else { throw writer.error ?? CaptureError("Can't start recording.") }
    }

    func push(_ image: CIImage, time: CMTime, context: CIContext, style: Finish = Finish()) throws {
        if !first.isValid {
            first = time
            writer.startSession(atSourceTime: time)
        }
        guard writer.status == .writing else { throw writer.error ?? CaptureError("Recording interrupted.") }
        guard video.isReadyForMoreMediaData else { return }
        var buffer: CVPixelBuffer?
        guard let pool = adapter.pixelBufferPool,
              CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == 0, let buffer else {
            throw CaptureError("Out of video memory. Try a lower resolution.")
        }
        context.render(style.apply(frame.render(image)), to: buffer, bounds: CGRect(x: 0, y: 0, width: frame.width, height: frame.height),
                       colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        guard adapter.append(buffer, withPresentationTime: time) else {
            throw writer.error ?? CaptureError("Frame encoding failed.")
        }
        started = true
    }

    func addAudio(_ sample: CMSampleBuffer) throws {
        if started, let audio, sample.presentationTimeStamp >= first, audio.isReadyForMoreMediaData,
           !audio.append(sample) { throw writer.error ?? CaptureError("Audio encoding failed.") }
    }

    func close(_ done: @escaping () -> Void) {
        video.markAsFinished()
        audio?.markAsFinished()
        writer.finishWriting(completionHandler: done)
    }
}
