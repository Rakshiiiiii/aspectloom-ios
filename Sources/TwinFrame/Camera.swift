import SwiftUI
import AVFoundation
import Photos

enum Lens: String, CaseIterable {
    case ultra = "0.5×", wide = "1×", crop = "2×", tele = "5×", front = "Front"
    var physical: Lens { self == .crop ? .wide : self }
    var device: AVCaptureDevice? {
        let kind: AVCaptureDevice.DeviceType = self == .ultra ? .builtInUltraWideCamera :
            self == .tele ? .builtInTelephotoCamera : .builtInWideAngleCamera
        return AVCaptureDevice.default(kind, for: .video, position: self == .front ? .front : .back)
    }
}

struct Options: Equatable {
    var lens = Lens.wide
    var second: Lens?
    var fps = 30
    var limit = 1920
    var sound = true
    var hevc = true
    var video = false
    var pro = false
    var physical = false
    var stabilize = true
    var mirror = true
}

final class Camera: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate,
                    AVCaptureAudioDataOutputSampleBufferDelegate, AVCapturePhotoCaptureDelegate {
    @Published var sensorRatio: CGFloat = 0.75
    @Published var optics = Optics()
    @Published var primaryLens = Lens.wide
    @Published var switching = false
    private var transition: CIImage?
    private var transitionStart: Double?
    @Published var meter = Readout()
    var finishStyle = Finish()
    @Published var customTitle: String?
    var assist = Assist.off
    var flashMode = AVCaptureDevice.FlashMode.off
    var lockedValues = [Dial:Double]()
    var previousTime = 0.0, microphoneLevel = -80.0
    var frames = 0
    let feeds = [LiveFeed(),LiveFeed()]
    private var reported = false
    private let processing = DispatchQueue(label:"ONE CAM.stills",qos:.userInitiated)
    private let thumbnails = DispatchQueue(label:"ONE CAM.samples",qos:.utility)
    @Published var note = "Preparing camera…"
    @Published var specs = ""
    @Published var ready = false
    @Published var busy = false
    @Published var start: Date?
    @Published var torch = false
    @Published var hasTorch = false
    let lenses = Lens.allCases.filter { $0.device != nil }
    let multi = AVCaptureMultiCamSession.isMultiCamSupported
    private lazy var supportedPairs: [Set<AVCaptureDevice>] = {
        let discovery = AVCaptureDevice.DiscoverySession(deviceTypes:[.builtInWideAngleCamera,
            .builtInTelephotoCamera,.builtInUltraWideCamera],mediaType:.video,position:.unspecified)
        return discovery.supportedMultiCamDeviceSets
    }()
    private lazy var partnerMap: [Lens:[Lens]] = Dictionary(uniqueKeysWithValues:lenses.map { ($0,discover(for:$0)) })
    func partners(for lens:Lens) -> [Lens] { partnerMap[lens] ?? [] }
    private func discover(for lens:Lens) -> [Lens] {
        guard multi, let first = lens.device else { return [] }
        let sets = supportedPairs
        return lenses.filter { other in
            guard other != .crop, other.physical != lens.physical, let second = other.device else { return false }
            return sets.contains { $0.contains(first) && $0.contains(second) }
        }
    }
    let queue = DispatchQueue(label:"TwinFrame.capture", qos:.userInitiated)
    private let context = CIContext(options:[.cacheIntermediates:false])
    private var session: AVCaptureSession?
    var inputs = [AVCaptureDeviceInput]()
    private var outputs = [AVCaptureVideoDataOutput]()
    private var still: AVCapturePhotoOutput?
    var options = Options()
    private var images: [CIImage?] = [nil,nil]
    private var times = [CMTime.invalid,CMTime.invalid]
    private var lastPreview = [0.0,0.0]
    private var movies = [Movie]()
    private let writing = DispatchQueue(label:"ONE CAM.writers",qos:.userInitiated,autoreleaseFrequency:.workItem)
    private let slots = [DispatchSemaphore(value:2), DispatchSemaphore(value:2)]
    private let audioSlots = DispatchSemaphore(value:12)

    private func encodeSample(slot:DispatchSemaphore, work:@escaping ([Movie]) throws -> Void) {
        guard movies.count == 2, slot.wait(timeout:.now()) == .success else { return }
        let pair = movies
        writing.async {
            defer { slot.signal() }
            do { try work(pair) }
            catch {
                self.queue.async {
                    guard let current = self.movies.first, current === pair[0] else { return }
                    self.abort(error.localizedDescription)
                }
            }
        }
    }
    private var pendingShot = false
    private var generation = 0

    private var observers = [NSObjectProtocol]()

    func configure(_ config: Options) {
        generation += 1
        let id = generation
        ready = false

        specs = ""
        note = "Preparing camera…"
        torch = false
        hasTorch = false
        queue.async { self.shutdown() }
        Task { @MainActor in
            let allowed = await AVCaptureDevice.requestAccess(for:.video)
            let library = await PHPhotoLibrary.requestAuthorization(for:.addOnly)
            var mic = true
            if config.video && config.sound { mic = await AVCaptureDevice.requestAccess(for:.audio) }
            guard id == generation else { return }
            guard allowed, library == .authorized || library == .limited else {
                note = "Allow Camera and Add Photos in Settings, then return here."
                return
            }
            guard mic else { note = "Allow microphone access or turn sound off."; return }
            queue.async {
                do { try self.setup(config) }
                catch { self.shutdown(); self.message(error.localizedDescription) }
            }
        }
    }

    func pause() {
        generation += 1
        ready = false
        queue.async {
            if !self.movies.isEmpty { self.finish() }
            self.shutdown()
        }
    }

    private func shutdown() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
        session?.stopRunning()
        session = nil
        inputs = []
        outputs = []
        still = nil
        transition = nil; transitionStart = nil
        reported = false
        images = [nil,nil]
        feeds.forEach { $0.send(nil) }
        times = [.invalid,.invalid]
        lastPreview = [0,0]
    }

    private func setup(_ config: Options) throws {
        options = config
        previousTime = 0
        microphoneLevel = -80
        lockedValues = [:]
        let dual = config.second != nil
        let unavailable = CaptureError("Unsupported combination. Try 1×, one camera or 30 fps.")
        guard !dual || multi else { throw unavailable }
        let s = dual ? AVCaptureMultiCamSession() : AVCaptureSession()
        session = s
        s.beginConfiguration()
        do {
            for lens in [config.lens,config.second].compactMap({$0}) {
                let combined = !dual && !(config.pro && config.physical) && lens != .front ? Optics.rear() : nil
                guard let device = combined ?? lens.device else { throw unavailable }
                let input = try AVCaptureDeviceInput(device:device)
                let out = AVCaptureVideoDataOutput()
                out.alwaysDiscardsLateVideoFrames = true
                out.setSampleBufferDelegate(self, queue:queue)
                guard s.canAddInput(input) else { throw unavailable }
                s.addInputWithNoConnections(input)
                guard s.canAddOutput(out) else { throw unavailable }
                s.addOutputWithNoConnections(out)
                let fps = config.video ? config.fps : 30
                let limit = config.video ? config.limit : (dual ? 1920 : 4096)
                let formats = device.formats.filter { f in
                    let d = f.formatDescription.dimensions
                    return d.width <= limit && d.width >= 640 && (!dual || f.isMultiCamSupported)
                        && CMFormatDescriptionGetMediaSubType(f.formatDescription) == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
                        && f.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= Double(fps) && $0.maxFrameRate >= Double(fps) }
                }
                guard let format = formats.max(by: {
                    if !config.video && !dual {
                        let maxA = $0.supportedMaxPhotoDimensions.last?.width ?? 0
                        let maxB = $1.supportedMaxPhotoDimensions.last?.width ?? 0
                        if maxA != maxB { return maxA < maxB }
                    }
                    let a = $0.formatDescription.dimensions, b = $1.formatDescription.dimensions
                    if dual {
                        let fitsA = a.width*9 == a.height*16, fitsB = b.width*9 == b.height*16
                        if fitsA != fitsB { return fitsB }
                    }
                    return a.width*a.height < b.width*b.height
                }) else { throw unavailable }
                try device.lockForConfiguration()
                device.activeFormat = format
                if device.isVirtualDevice && device.primaryConstituentDeviceSwitchingBehavior != .unsupported {
                    device.setPrimaryConstituentDeviceSwitchingBehavior(.auto,restrictedSwitchingBehaviorConditions:[])
                }
                if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
                if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
                if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { device.whiteBalanceMode = .continuousAutoWhiteBalance }
                device.setExposureTargetBias(0,completionHandler:nil)
                let target = lens == .ultra ? 0.5 : lens == .tele ? 5.0 : lens == .crop ? 2.0 : 1.0
                let zoom: CGFloat = combined == nil ? (lens == .crop ? 2 : 1) :
                    max(device.minAvailableVideoZoomFactor,min(device.maxAvailableVideoZoomFactor,target/Optics.scale(device)))
                guard zoom <= device.maxAvailableVideoZoomFactor && zoom >= device.minAvailableVideoZoomFactor else {
                    device.unlockForConfiguration()
                    throw unavailable
                }
                device.videoZoomFactor = zoom
                let previewFPS = !config.video && !dual && !config.pro && format.videoSupportedFrameRateRanges.contains(where: { $0.minFrameRate <= 60 && $0.maxFrameRate >= 60 }) ? 60:fps
                let duration = CMTime(value:1,timescale:CMTimeScale(previewFPS))
                device.activeVideoMinFrameDuration = duration
                device.activeVideoMaxFrameDuration = duration
                device.unlockForConfiguration()
                if dual { input.videoMinFrameDurationOverride = duration }
                guard let port = input.ports.first(where: {$0.mediaType == .video}) else { throw unavailable }
                let link = AVCaptureConnection(inputPorts:[port], output:out)
                guard s.canAddConnection(link) else { throw unavailable }
                s.addConnection(link)
                try orient(link, lens)
                if config.video && config.stabilize && link.isVideoStabilizationSupported && format.isVideoStabilizationModeSupported(.standard) {
                    link.preferredVideoStabilizationMode = .standard
                }
                if !dual && !config.video {
                    let photo = AVCapturePhotoOutput()
                    guard s.canAddOutput(photo) else { throw unavailable }
                    s.addOutputWithNoConnections(photo)
                    let connection = AVCaptureConnection(inputPorts:[port],output:photo)
                    guard s.canAddConnection(connection) else { throw unavailable }
                    s.addConnection(connection)
                    try orient(connection,lens)
                    if let maxSize = format.supportedMaxPhotoDimensions.last { photo.maxPhotoDimensions = maxSize }
                    photo.maxPhotoQualityPrioritization = .quality
                    still = photo
                }
                inputs.append(input)
                outputs.append(out)
            }
            if config.video && config.sound {
                guard let mic = AVCaptureDevice.default(for:.audio) else { throw unavailable }
                let input = try AVCaptureDeviceInput(device:mic)
                let out = AVCaptureAudioDataOutput()
                out.setSampleBufferDelegate(self,queue:queue)
                guard s.canAddInput(input) else { throw unavailable }
                s.addInput(input)
                guard s.canAddOutput(out) else { throw unavailable }
                s.addOutput(out)
            }
        } catch { s.commitConfiguration(); throw error }
        s.commitConfiguration()
        if let dualSession = s as? AVCaptureMultiCamSession, dualSession.hardwareCost > 1 { throw unavailable }
        for name in [AVCaptureSession.runtimeErrorNotification, AVCaptureSession.wasInterruptedNotification] {
            observers.append(NotificationCenter.default.addObserver(forName:name,object:s,queue:nil) { [weak self] _ in
                guard let self else { return }
                self.queue.async {
                    guard self.session === s else { return }
                    if !self.movies.isEmpty { self.finish() }
                    self.shutdown()
                    DispatchQueue.main.async { self.ready = false; self.note = "Camera interrupted. Tap retry." }
                }
            })
        }
        s.startRunning()
        guard s.isRunning else { throw unavailable }
        let light = inputs.first?.device.hasTorch == true
        guard let main = inputs.first?.device else { throw unavailable }
        var limits = Optics(main,fps:config.video ? config.fps:30)
        limits.flash = still?.supportedFlashModes.contains(.on) == true
        limits.stabilizing = outputs.first?.connection(with:.video)?.activeVideoStabilizationMode == .standard
        let caps = limits
        DispatchQueue.main.async {
            self.primaryLens = config.lens
            self.optics = caps
            self.hasTorch = light
            self.note = "Preparing camera…"
            let id = self.generation
            DispatchQueue.main.asyncAfter(deadline:.now()+5) {
                if id == self.generation && !self.ready && self.note == "Preparing camera…" {
                    self.note = "No live preview. Retry or choose a different lens."
                }
            }
        }
    }

    private func orient(_ link: AVCaptureConnection, _ lens: Lens) throws {
        guard link.isVideoRotationAngleSupported(90) else { throw CaptureError("Portrait rotation unavailable.") }
        link.videoRotationAngle = 90
        if link.isVideoMirroringSupported {
            link.automaticallyAdjustsVideoMirroring = false
            link.isVideoMirrored = lens == .front && options.mirror
        }
    }

    @Published var samples = [Look:CGImage]()
    func sampleLooks(_ pack: CollectionName) {
        queue.async {
            guard let source = self.images.first ?? nil else { return }
            self.thumbnails.async {
                let small = Frame(source.extent,vertical:true,limit:192).render(source)
                guard let cg = self.context.createCGImage(small,from:small.extent) else { return }
                let base = CIImage(cgImage:cg)
                var results = [Look:CGImage]()
                for l in pack.items {
                    autoreleasepool {
                        let picture = l.apply(base,strength:1)
                        results[l] = self.context.createCGImage(picture,from:base.extent)
                    }
                }
                let snapshot = results
                DispatchQueue.main.async { self.samples.merge(snapshot) { _,new in new } }
            }
        }
    }

    func light() {
        queue.async {
            guard let device = self.inputs.first?.device, device.isTorchAvailable else { return }
            do {
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }
                if device.torchMode == .on { device.torchMode = .off }
                else { try device.setTorchModeOn(level:0.5) }
                let on = device.torchMode == .on
                DispatchQueue.main.async { self.torch = on }
            } catch { self.message(error.localizedDescription) }
        }
    }

    func focus(_ point: CGPoint) {
        queue.async {
            guard let d = self.inputs.first?.device, (try? d.lockForConfiguration()) != nil else { return }
            defer { d.unlockForConfiguration() }
            let p = CGPoint(x:point.y,y:d.position == .front && self.options.mirror ? point.x : 1-point.x)
            if self.lockedValues[.focus] == nil && d.isFocusPointOfInterestSupported && d.isFocusModeSupported(.autoFocus) {
                d.focusPointOfInterest = p
                d.focusMode = .autoFocus
            }
            if self.lockedValues[.iso] == nil && self.lockedValues[.shutter] == nil && d.isExposurePointOfInterestSupported && d.isExposureModeSupported(.continuousAutoExposure) {
                d.exposurePointOfInterest = p
                d.exposureMode = .continuousAutoExposure
            }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        if output is AVCaptureAudioDataOutput {
            if let ch = connection.audioChannels.first { microphoneLevel = Double(ch.averagePowerLevel) }
            encodeSample(slot:audioSlots) { pair in
                for movie in pair { try movie.addAudio(sampleBuffer) }
            }
            return
        }
        guard let index = outputs.firstIndex(where: {$0 === output}),
              let pixel = sampleBuffer.imageBuffer else { return }
        var source = CIImage(cvPixelBuffer:pixel)
        let time = sampleBuffer.presentationTimeStamp
        if index == 0, let previous = transition {
            if transitionStart == nil { transitionStart = time.seconds }
            let fraction = (time.seconds - (transitionStart ?? time.seconds))/0.18
            if fraction < 1 && source.extent == previous.extent {
                let t = max(0,fraction)
                source = previous.applyingFilter("CIDissolveTransition",parameters:[
                    "inputTargetImage":source,"inputTime":t*t*(3-2*t)])
            } else { transition = nil; transitionStart = nil }
        }
        if index == 0 { measure(pixel,time:time.seconds) }
        let indices = outputs.count == 1 ? [0,1] : [index]
        for i in indices {
            images[i] = source
            times[i] = time
            if i == 0 || time.seconds - lastPreview[i] > 0.045 {
                lastPreview[i] = time.seconds
                let small = Frame(source.extent,vertical:i == 0,limit:i == 0 ? 1280 : 480).render(source)
                let graded = finishStyle.apply(small)
                feeds[i].send(i == 0 && options.pro ? assist.overlay(graded) : graded)
            }
        }
        if !movies.isEmpty {
            let frame = source, style = finishStyle
            encodeSample(slot:slots[index]) { [context] pair in
                for i in indices { try pair[i].push(frame,time:time,context:context,style:style) }
            }
        }
        if !reported, let primary = images[0], images[1] != nil {
            reported = true
            let ratio = primary.extent.width / primary.extent.height
            let description = images.enumerated().compactMap { i,image -> String? in
                guard let image else { return nil }
                let f = Frame(image.extent,vertical:i == 0)
                return "\(f.width)×\(f.height)"
            }.joined(separator:"  •  ")
            DispatchQueue.main.async {
                self.ready = true
                if self.note == "Preparing camera…" { self.note = "" }
                self.sensorRatio = ratio
                self.specs = description
            }
        }
        if pendingShot && abs((times[0] - times[1]).seconds) < 0.05,
           let a = images[0], let b = images[1] {
            pendingShot = false
            saveStill([a,b])
        }
    }


    // Keep both writers, audio, and the secondary camera active during a primary lens handoff.
    func changeLens(_ lens:Lens) {
        guard !switching, ready, lens != .front else { return }
        switching = true
        queue.async {
            defer { DispatchQueue.main.async { self.switching = false } }
            do { try self.handoff(lens) }
            catch { self.message(error.localizedDescription) }
        }
    }

    private func handoff(_ lens:Lens) throws {
        let unavailable = CaptureError("Lens unavailable for this pairing or frame rate.")
        guard let s = session, let prior = inputs.first,let out = outputs.first,
              let old = out.connection(with:.video),let d = lens.device,
              !prior.device.isVirtualDevice, prior.device.position == .back else { throw unavailable }
        if d.uniqueID == prior.device.uniqueID {
            setZoom(lens == .crop ? 2:1)
            options.lens = lens
            DispatchQueue.main.async { self.primaryLens = lens }
            return
        }
        guard options.video || inputs.count == 2 else { throw unavailable }
        let dual = inputs.count == 2
        if dual {
            let other = inputs[1].device
            let devices = AVCaptureDevice.DiscoverySession(deviceTypes:[.builtInWideAngleCamera,.builtInUltraWideCamera,.builtInTelephotoCamera],mediaType:.video,position:.unspecified)
            guard d.uniqueID != other.uniqueID, devices.supportedMultiCamDeviceSets.contains(where:{$0.contains(d) && $0.contains(other)}) else { throw unavailable }
        }
        let fps = options.video ? options.fps:30
        let dims = prior.device.activeFormat.formatDescription.dimensions
        guard let format = d.formats.first(where:{ f in
            let size = f.formatDescription.dimensions
            return size.width == dims.width && size.height == dims.height && (!dual || f.isMultiCamSupported)
                && CMFormatDescriptionGetMediaSubType(f.formatDescription) == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
                && f.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= Double(fps) && $0.maxFrameRate >= Double(fps) }
        }) else { throw unavailable }
        let input = try AVCaptureDeviceInput(device:d)
        guard let port = input.ports.first(where:{$0.mediaType == .video}) else { throw unavailable }
        let link = AVCaptureConnection(inputPorts:[port],output:out)
        let duration = CMTime(value:1,timescale:CMTimeScale(fps))
        s.beginConfiguration()
        s.removeConnection(old)
        s.removeInput(prior)
        do {
            guard s.canAddInput(input) else { throw unavailable }
            s.addInputWithNoConnections(input)
            try d.lockForConfiguration()
            d.activeFormat = format
            d.activeVideoMinFrameDuration = duration
            d.activeVideoMaxFrameDuration = duration
            d.videoZoomFactor = max(d.minAvailableVideoZoomFactor,min(d.maxAvailableVideoZoomFactor,lens == .crop ? 2:1))
            if d.isFocusModeSupported(.continuousAutoFocus) { d.focusMode = .continuousAutoFocus }
            if d.isExposureModeSupported(.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure }
            if d.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { d.whiteBalanceMode = .continuousAutoWhiteBalance }
            d.setExposureTargetBias(0,completionHandler:nil)
            d.unlockForConfiguration()
            if dual { input.videoMinFrameDurationOverride = duration }
            guard s.canAddConnection(link) else { throw unavailable }
            s.addConnection(link)
            try orient(link,lens)
            if options.stabilize && options.video && link.isVideoStabilizationSupported && format.isVideoStabilizationModeSupported(.standard) {
                link.preferredVideoStabilizationMode = .standard
            }
            if let m = s as? AVCaptureMultiCamSession, m.hardwareCost > 1 { throw unavailable }
        } catch {
            if s.connections.contains(link) { s.removeConnection(link) }
            if s.inputs.contains(input) { s.removeInput(input) }
            if s.canAddInput(prior) { s.addInputWithNoConnections(prior) }
            if s.inputs.contains(prior) && s.canAddConnection(old) { s.addConnection(old) }
            s.commitConfiguration()
            throw error
        }
        transition = images[0]; transitionStart = nil
        inputs[0] = input
        options.lens = lens
        lockedValues = [:]
        s.commitConfiguration()
        let newOptics = Optics(d,fps:fps)
        DispatchQueue.main.async {
            self.primaryLens = lens
            self.hasTorch = d.hasTorch; self.torch = false
            self.optics = newOptics; self.note = ""
        }
    }

    func shutter() {
        if start != nil {
            start = nil
            note = "Finishing…"
            queue.async { self.finish() }
            return
        }
        guard ready && !busy else { return }
        busy = true
        note = ""
        queue.async {
            guard let a = self.images[0], let b = self.images[1] else { self.end("Try again."); return }
            do {
                if self.options.video {
                    if let space = try? FileManager.default.attributesOfFileSystem(forPath:NSTemporaryDirectory())[.systemFreeSize] as? NSNumber,
                       space.int64Value < 250_000_000 {
                        throw CaptureError("Free some storage before recording.")
                    }
                    for (i,image) in [a,b].enumerated() {
                        let frame = Frame(image.extent,vertical:i == 0)
                        self.movies.append(try Movie(frame:frame,fps:self.options.fps,
                            hevc:self.options.hevc,sound:self.options.sound))
                    }
                    DispatchQueue.main.async { self.start = Date() }
                } else if let photo = self.still {
                    let settings = AVCapturePhotoSettings()
                    settings.maxPhotoDimensions = photo.maxPhotoDimensions
                    if photo.supportedFlashModes.contains(self.flashMode) { settings.flashMode = self.flashMode }
                    settings.photoQualityPrioritization = self.options.pro ? .balanced : .quality
                    photo.capturePhoto(with:settings,delegate:self)
                } else {
                    self.pendingShot = true
                    self.queue.asyncAfter(deadline:.now()+2) {
                        if self.pendingShot { self.abort("Cameras out of sync. Try again.") }
                    }
                }
            } catch { self.abort(error.localizedDescription) }
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let data = photo.fileDataRepresentation()
        queue.async {
            guard let data, let image = CIImage(data:data,options:[.applyOrientationProperty:true]) else {
                self.end(error?.localizedDescription ?? "Photo unavailable.")
                return
            }
            self.saveStill([image,image])
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        if let error { end(error.localizedDescription) }
    }

    private func saveStill(_ pair: [CIImage]) {
        let style = finishStyle
        processing.async {
            do { try self.encode(pair,style:style) }
            catch { self.end(error.localizedDescription) }
        }
    }

    private func encode(_ pair:[CIImage],style:Finish) throws {
        let data = try pair.enumerated().map { i,image -> Data in
            let result = style.apply(Frame(image.extent,vertical:i == 0).render(image))
            guard let jpeg = context.jpegRepresentation(of:result,colorSpace:CGColorSpace(name:CGColorSpace.sRGB)!,
                options:[CIImageRepresentationOption(rawValue:kCGImageDestinationLossyCompressionQuality as String):0.95])
            else { throw CaptureError("Couldn't encode photo.") }
            return jpeg
        }
        save([],data)
    }

    private func finish() {
        let pair = movies
        guard !pair.isEmpty else { return }
        // Drain only on stop. Frames and audio share the same FIFO.
        writing.sync {}
        guard pair.allSatisfy({$0.started}) else { abort("Clip too short."); return }
        movies = []
        DispatchQueue.main.async { self.start = nil }
        let group = DispatchGroup()
        for movie in pair {
            group.enter()
            movie.close { group.leave() }
        }
        group.notify(queue:queue) {
            let urls = pair.map { $0.writer.outputURL }
            if let bad = pair.first(where: {$0.writer.status != .completed}) {
                self.end(bad.writer.error?.localizedDescription ?? "Video failed.")
            } else { self.save(urls,[]) }
        }
    }

    private func save(_ urls:[URL], _ photos:[Data]) {
        PHPhotoLibrary.shared().performChanges {
            for data in photos { PHAssetCreationRequest.forAsset().addResource(with:.photo,data:data,options:nil) }
            for url in urls { PHAssetCreationRequest.forAsset().addResource(with:.video,fileURL:url,options:nil) }
        } completionHandler: { success,error in
            if success { for url in urls { try? FileManager.default.removeItem(at:url) } }
            self.end(success ? "Saved both to Photos" : (error?.localizedDescription ?? "Save failed."))
        }
    }

    private func abort(_ text:String) {
        pendingShot = false
        writing.sync {}
        for m in movies {
            if m.writer.status == .writing { m.writer.cancelWriting() }
            try? FileManager.default.removeItem(at:m.writer.outputURL)
        }
        movies = []
        end(text)
    }

    private func end(_ text:String) {
        DispatchQueue.main.async { self.busy = false; self.start = nil; self.note = text }
    }
    private func message(_ text:String) { DispatchQueue.main.async { self.note = text } }
}
