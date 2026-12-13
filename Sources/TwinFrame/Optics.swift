import AVFoundation
import CoreImage

struct Readout {
    var ev = 0.0, iso = 100.0, reciprocal = 60.0, focus = 0.5, kelvin = 5000.0
    var histogram = [Int]()
    var db = -80.0
    var actualFPS = 0.0
}
enum Dial: String,CaseIterable {
    case ev = "EV", iso = "ISO", shutter = "SPEED", focus = "FOCUS", kelvin = "WB", tint = "TINT"
    func value(_ r:Readout) -> Double {
        switch self {
        case .ev:return r.ev
        case .iso:return r.iso
        case .shutter:return r.reciprocal
        case .focus:return r.focus
        case .kelvin:return r.kelvin
        case .tint:return 0
        }
    }
    func label(_ v:Double) -> String {
        switch self {
        case .ev,.tint: return String(format:"%+.1f",v)
        case .iso: return "\(Int(v.rounded()))"
        case .shutter:return "1/\(Int(v.rounded()))"
        case .focus:return String(format:"%.2f",v)
        case .kelvin:return "\(Int(v.rounded()))K"
        }
    }
}
struct Optics {
    var zoom = 1.0
    var range = 1.0...1.0
    var virtual = false
    var controls = [Dial:ClosedRange<Double>]()
    var flash = false
    var stabilizing = false
    static func rear() -> AVCaptureDevice? {
        for kind:AVCaptureDevice.DeviceType in [.builtInTripleCamera,.builtInDualWideCamera,.builtInDualCamera] {
            if let d = AVCaptureDevice.default(kind,for:.video,position:.back) { return d }
        }
        return nil
    }
    static func scale(_ d:AVCaptureDevice) -> Double {
        guard d.isVirtualDevice else { return 1 }
        if #available(iOS 18,*) { return d.displayVideoZoomFactorMultiplier }
        return d.constituentDevices.contains(where:{$0.deviceType == .builtInUltraWideCamera}) ?
            1 / (d.virtualDeviceSwitchOverVideoZoomFactors.first?.doubleValue ?? 2) : 1
    }
    init() {}
    init(_ d:AVCaptureDevice,fps:Int) {
        let scale = Self.scale(d)
        zoom = d.videoZoomFactor * scale
        virtual = d.isVirtualDevice
        let lo = d.minAvailableVideoZoomFactor * scale
        range = lo...max(lo,min(15,d.maxAvailableVideoZoomFactor * scale))
        let f = d.activeFormat
        controls[.ev] = Double(d.minExposureTargetBias)...Double(d.maxExposureTargetBias)
        if d.isExposureModeSupported(.custom) {
            let slow = max(Double(fps),1/f.maxExposureDuration.seconds)
            let fast = min(16000,1/f.minExposureDuration.seconds)
            if slow < fast { controls[.shutter] = slow...fast }
            controls[.iso] = Double(f.minISO)...Double(f.maxISO)
        }
        if d.isLockingFocusWithCustomLensPositionSupported { controls[.focus] = 0...1 }
        if d.isLockingWhiteBalanceWithCustomDeviceGainsSupported {
            controls[.kelvin] = 2500...9000
            controls[.tint] = -100...100
        }
    }
}

extension Camera {
    func setLook(_ preset:Look, _ mix:Double) {
        customTitle = nil
        queue.async { self.finishStyle.look = preset; self.finishStyle.strength = mix; self.finishStyle.cube = nil }
    }
    func monitor(_ mode:Assist) { queue.async { self.assist = mode } }
    func setFlash(_ mode:AVCaptureDevice.FlashMode) { queue.async { self.flashMode = mode } }
    func setZoom(_ amount:Double, rate:Float = 3.6) {
        queue.async {
            guard let d = self.inputs.first?.device, (try? d.lockForConfiguration()) != nil else { return }
            defer { d.unlockForConfiguration() }
            let factor = min(d.maxAvailableVideoZoomFactor,max(d.minAvailableVideoZoomFactor,amount/Optics.scale(d)))
            if d.isRampingVideoZoom { d.cancelVideoZoomRamp() }
            d.ramp(toVideoZoomFactor:factor,withRate:rate)
        }
    }
    func tune(_ values:[Dial:Double]) {
        queue.async {
            guard let d = self.inputs.first?.device, (try? d.lockForConfiguration()) != nil else { return }
            defer { d.unlockForConfiguration() }
            let old = self.lockedValues
            self.lockedValues = values
            if values[.iso] != nil || values[.shutter] != nil {
                if d.isExposureModeSupported(.custom), old[.iso] != values[.iso] || old[.shutter] != values[.shutter] {
                    let f = d.activeFormat
                    let t = values[.shutter].map { CMTime(seconds:1/$0,preferredTimescale:1_000_000_000) } ?? d.exposureDuration
                    let duration = max(f.minExposureDuration,min(f.maxExposureDuration,min(t,d.activeVideoMaxFrameDuration)))
                    let iso = min(f.maxISO,max(f.minISO,Float(values[.iso] ?? Double(d.iso))))
                    d.setExposureModeCustom(duration:duration,iso:iso,completionHandler:nil)
                }
            } else {
                if d.isExposureModeSupported(.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure }
                let ev = Float(values[.ev] ?? 0)
                d.setExposureTargetBias(max(d.minExposureTargetBias,min(ev,d.maxExposureTargetBias)),completionHandler:nil)
            }
            if let focus = values[.focus], d.isLockingFocusWithCustomLensPositionSupported {
                d.setFocusModeLocked(lensPosition:Float(focus),completionHandler:nil)
            } else if old[.focus] != nil && d.isFocusModeSupported(.continuousAutoFocus) { d.focusMode = .continuousAutoFocus }
            if values[.kelvin] != nil || values[.tint] != nil {
                if d.isLockingWhiteBalanceWithCustomDeviceGainsSupported {
                    let temp = AVCaptureDevice.WhiteBalanceTemperatureAndTintValues(temperature:Float(values[.kelvin] ?? 5000),tint:Float(values[.tint] ?? 0))
                    var g = d.deviceWhiteBalanceGains(for:temp)
                    func limit(_ n:Float)->Float { min(d.maxWhiteBalanceGain,max(1,n)) }
                    g.redGain = limit(g.redGain); g.blueGain = limit(g.blueGain); g.greenGain = limit(g.greenGain)
                    d.setWhiteBalanceModeLocked(with:g,completionHandler:nil)
                }
            } else if d.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                d.whiteBalanceMode = .continuousAutoWhiteBalance
            }
        }
    }

    func measure(_ pixel:CVPixelBuffer, time:Double) {
        guard let d = inputs.first?.device else { return }
        frames += 1
        if previousTime == 0 { previousTime = time; frames = 0 }
        guard time-previousTime >= 0.2 else { return }
        var r = Readout()
        r.actualFPS = Double(frames)/(time-previousTime)
        frames = 0; previousTime = time
        r.ev = Double(d.exposureTargetBias); r.iso = Double(d.iso)
        r.reciprocal = 1 / max(0.000001,d.exposureDuration.seconds)
        r.focus = Double(d.lensPosition)
        r.db = microphoneLevel
        if options.pro {
            let temp = d.temperatureAndTintValues(for:d.deviceWhiteBalanceGains).temperature
            if temp.isFinite { r.kelvin = Double(temp) }
            if CVPixelBufferGetPlaneCount(pixel) == 2 && CVPixelBufferLockBaseAddress(pixel,.readOnly) == kCVReturnSuccess {
                defer { CVPixelBufferUnlockBaseAddress(pixel,.readOnly) }
                if let data = CVPixelBufferGetBaseAddressOfPlane(pixel,0)?.assumingMemoryBound(to:UInt8.self) {
                    let w = CVPixelBufferGetWidthOfPlane(pixel,0), h = CVPixelBufferGetHeightOfPlane(pixel,0)
                    let row = CVPixelBufferGetBytesPerRowOfPlane(pixel,0)
                    var bins = Array(repeating:0,count:48)
                    for y in stride(from:0,to:h,by:max(1,h/72)) {
                        for x in stride(from:0,to:w,by:max(1,w/96)) { bins[Int(data[y*row+x])*48/256] += 1 }
                    }
                    r.histogram = bins
                }
            }
        }
        let z = d.videoZoomFactor * Optics.scale(d)
        let snapshot = r
        DispatchQueue.main.async { self.meter = snapshot; self.optics.zoom = z }
    }
}
