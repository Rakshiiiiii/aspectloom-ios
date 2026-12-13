import CoreImage
import Foundation

enum CollectionName: String, CaseIterable {
    case dazzling = "Dazz Cam", digital = "ProCCD", originals = "ONE CAM"
    var items: [Look] { Look.allCases.filter { $0 == .clean || $0.collection == self } }
}

enum Look: String, CaseIterable, Identifiable {
    case clean = "Original"
    case amber = "Classic 35", pastel = "CPM Soft", ruby = "FXN Rose", pop = "Flash 02"
    case half = "Half Sun", c400 = "C 400", toy = "Toy 120", paper = "Print 90"
    case vivid = "Z30 Pop", sea = "U300 Sea", faded = "M532 Air", ix = "IX Pearl"
    case night = "Night CCD", peach = "Peach 04", steel = "Cool 08", honey = "Gold 01"
    case daylight = "Sun 100", tungsten = "Neon 800", chrome = "Slide 64"
    case milk = "Instant", olive = "Field 200", noir = "Silver", sepia = "Archive"
    case aqua = "Pool 03", pink = "Blush 05", flash = "Party 07", icy = "Ice 09"
    case grit = "Pocket", bloom = "Halo", dusk = "Dusk", mono = "Ink"
    var id: String { rawValue }
    var collection: CollectionName {
        switch self {
        case .amber,.pastel,.ruby,.pop,.half,.c400,.toy,.paper: return .dazzling
        case .vivid,.sea,.faded,.ix,.night,.peach,.steel,.honey: return .digital
        default: return .originals
        }
    }
    var family: String {
        if collection != .originals { return "INSPIRED" }
        switch self {
        case .clean: return "NATURAL"
        case .aqua,.pink,.flash,.icy,.grit: return "CCD"
        case .bloom,.dusk,.mono: return "CINE"
        default: return "FILM"
        }
    }

    // Apply after scaling each output so grain and bloom follow the frame size.
    func apply(_ image: CIImage, strength: Double) -> CIImage {
        guard self != .clean, strength > 0 else { return image }
        var x = image
        let bounds = x.extent
        let unit = max(bounds.width,bounds.height) / 1920
        func grade(_ sat: Double,_ contrast: Double,_ lift: Double,
                   _ r: CGFloat,_ g: CGFloat,_ b: CGFloat) {
            x = x.applyingFilter("CIColorControls",parameters:["inputSaturation":sat,"inputContrast":contrast,"inputBrightness":lift])
                .applyingFilter("CIColorMatrix",parameters:[
                    "inputRVector":CIVector(x:r,y:0,z:0,w:0),
                    "inputGVector":CIVector(x:0,y:g,z:0,w:0),
                    "inputBVector":CIVector(x:0,y:0,z:b,w:0)])
        }
        func glow(_ amount: Double) {
            x = x.clampedToExtent().applyingFilter("CIBloom",parameters:["inputIntensity":amount,"inputRadius":12*unit]).cropped(to:bounds)
        }
        func grain(_ amount: CGFloat) {
            guard let n = CIFilter(name:"CIRandomGenerator")?.outputImage else { return }
            let noise = n.cropped(to:bounds).applyingFilter("CIColorControls",parameters:["inputSaturation":0])
                .applyingFilter("CIColorMatrix",parameters:["inputAVector":CIVector(x:0,y:0,z:0,w:amount)])
            x = noise.applyingFilter("CISoftLightBlendMode",parameters:[kCIInputBackgroundImageKey:x])
        }
        switch self {
        case .clean: break
        case .amber:
            grade(1.06,1.07,0.028,1.15,1.03,0.79); grain(0.21)
        case .pastel:
            grade(0.84,0.91,0.054,1.075,1.05,1.02); glow(0.13)
        case .ruby:
            grade(1.13,1.04,0.013,1.12,0.99,1.01)
            x = x.applyingFilter("CIHueAdjust",parameters:["inputAngle":-0.085]); grain(0.14)
        case .pop:
            grade(1.19,1.2,0.07,1.06,1.02,1.13)
            x = x.applyingFilter("CIVignette",parameters:["inputIntensity":1.8,"inputRadius":1.1])
        case .half:
            grade(1.28,1.09,0.02,1.14,1.07,0.83)
            x = x.applyingFilter("CIVignette",parameters:["inputIntensity":0.85,"inputRadius":1.3]); grain(0.32)
        case .c400:
            grade(0.95,1.04,0.02,1.08,1.065,1.0)
            x = x.applyingFilter("CIToneCurve",parameters:["inputPoint0":CIVector(x:0,y:0.045),"inputPoint1":CIVector(x:0.25,y:0.235),"inputPoint3":CIVector(x:0.75,y:0.815),"inputPoint4":CIVector(x:1,y:0.98)]); grain(0.18)
        case .toy:
            grade(1.42,1.14,0.02,0.94,1.1,0.91)
            x = x.applyingFilter("CIVignette",parameters:["inputIntensity":2.25,"inputRadius":0.85]); glow(0.22)
        case .paper:
            grade(0.72,0.87,0.05,1.17,1.02,0.94); grain(0.16)
        case .vivid:
            grade(1.38,1.14,0.027,1.03,1.04,1.08)
            x = x.applyingFilter("CIPixellate",parameters:["inputScale":max(1.0,1.95*unit)]); grain(0.14)
        case .sea:
            grade(0.99,1.03,0.015,0.75,1.09,1.19)
            x = x.applyingFilter("CIHueAdjust",parameters:["inputAngle":0.06])
        case .faded:
            grade(0.68,0.89,0.042,1.045,1.018,0.96); grain(0.11)
        case .ix:
            grade(0.95,1.04,0.043,1.055,0.99,1.08)
            x = x.applyingFilter("CISharpenLuminance",parameters:["inputSharpness":0.55])
        case .night:
            grade(1.23,1.21,0.013,0.89,0.96,1.26); glow(0.42)
        case .peach:
            grade(1.02,0.99,0.036,1.18,0.98,0.89); glow(0.12)
        case .steel:
            grade(0.62,1.16,0.01,0.89,1,1.15)
            x = x.applyingFilter("CISharpenLuminance",parameters:["inputSharpness":0.8])
        case .honey:
            grade(1.17,1.08,0.03,1.23,1.055,0.76)
            x = x.applyingFilter("CIColorPosterize",parameters:["inputLevels":24.0])
        case .daylight: grade(1.09,0.96,0.026,1.12,1.03,0.87); grain(0.19)
        case .tungsten: grade(1.24,1.12,0.018,0.96,1.07,1.28); glow(0.28)
        case .chrome: x = x.applyingFilter("CIPhotoEffectChrome"); grade(1.08,1.04,0,1.05,1,0.95)
        case .milk: x = x.applyingFilter("CIPhotoEffectInstant"); glow(0.18)
        case .olive: grade(0.81,0.94,0.028,1.01,1.11,0.84); grain(0.23)
        case .noir: x = x.applyingFilter("CIPhotoEffectNoir"); grain(0.29)
        case .sepia: x = x.applyingFilter("CISepiaTone",parameters:["inputIntensity":0.79]); grain(0.3)
        case .aqua: grade(1.32,1.08,0.025,0.82,1.14,1.19)
        case .pink: grade(1.09,0.92,0.042,1.21,0.94,1.11); glow(0.15)
        case .flash: grade(1.35,1.18,0.05,1.18,1.04,0.89)
            x = x.applyingFilter("CIVignette",parameters:["inputIntensity":1.45,"inputRadius":1.3])
        case .icy: grade(0.85,1.05,0.02,0.89,1.01,1.23)
            x = x.applyingFilter("CISharpenLuminance",parameters:["inputSharpness":0.7])
        case .grit: grade(1.18,1.1,0.025,1.1,1.09,0.96)
            x = x.applyingFilter("CIPixellate",parameters:["inputScale":max(1.5,3*unit)]); grain(0.41)
        case .bloom: grade(0.88,0.97,0,1.1,1,0.95); glow(0.63)
        case .dusk: x = x.applyingFilter("CIPhotoEffectProcess"); grade(0.84,1.06,0.01,1.13,0.94,0.92)
        case .mono: grade(0,1.24,0.01,1,1,1)
        }
        if strength < 1 {
            x = image.applyingFilter("CIDissolveTransition",parameters:["inputTargetImage":x,"inputTime":strength])
        }
        return x.cropped(to:bounds)
    }
}

enum Assist: String, CaseIterable {
    case off = "Off", zebra = "Zebra", peak = "Focus peaking", falseColor = "False colour"
    func overlay(_ image: CIImage) -> CIImage {
        guard self != .off else { return image }
        let grey = image.applyingFilter("CIColorControls",parameters:["inputSaturation":0])
        if self == .falseColor {
            return grey.applyingFilter("CIFalseColor",parameters:["inputColor0":CIColor(red:0.03,green:0.06,blue:0.35),"inputColor1":CIColor(red:1,green:0.85,blue:0)])
        }
        let layer:CIImage
        let mask:CIImage
        if self == .zebra {
            guard let stripes = CIFilter(name:"CIStripesGenerator",parameters:["inputWidth":6.0,"inputSharpness":1.0])?.outputImage else { return image }
            layer = stripes.transformed(by:.init(rotationAngle:.pi/4))
            mask = grey.applyingFilter("CIColorThreshold",parameters:["inputThreshold":0.88])
        } else {
            layer = CIImage(color:CIColor(red:0.2,green:1,blue:0.3))
            mask = grey.applyingFilter("CIEdges",parameters:["inputIntensity":3.0]).applyingFilter("CIColorThreshold",parameters:["inputThreshold":0.45])
        }
        return layer.cropped(to:image.extent).applyingFilter("CIBlendWithMask",parameters:["inputBackgroundImage":image,"inputMaskImage":mask])
    }
}

struct Cube {
    let dimension:Int
    let bytes:Data
    let title:String
    enum Problem: LocalizedError {
        case invalid
        var errorDescription:String? { "Choose a standard RGB .cube LUT with 2–65 points per axis and a 0–1 input domain." }
    }
    init(data:Data,title:String) throws {
        guard data.count <= 18_000_000, let string = String(data:data,encoding:.utf8) else { throw Problem.invalid }
        var size = 0, floats = [Float]()
        for line in string.split(whereSeparator:{$0.isNewline}) {
            let parts = line.prefix(while:{$0 != "#"}).split(whereSeparator:{$0.isWhitespace})
            guard let first = parts.first else { continue }
            switch first {
            case "TITLE":continue
            case "LUT_3D_SIZE":
                guard size == 0, parts.count == 2, let n = Int(parts[1]), (2...65).contains(n) else { throw Problem.invalid }
                size = n; floats.reserveCapacity(n*n*n*4)
            case "DOMAIN_MIN","DOMAIN_MAX":
                guard parts.count == 4, parts.dropFirst().allSatisfy({Float($0) == (first == "DOMAIN_MIN" ? 0:1)}) else { throw Problem.invalid }
            default:
                guard parts.count == 3 && floats.count < size*size*size*4 else { throw Problem.invalid }
                for p in parts {
                    guard let x = Float(p), x.isFinite else { throw Problem.invalid }
                    floats.append(min(1,max(0,x)))
                }
                floats.append(1)
            }
        }
        guard size >= 2 && floats.count == size*size*size*4 else { throw Problem.invalid }
        self.dimension = size
        self.title = title
        self.bytes = floats.withUnsafeBytes { Data($0) }
    }
    func apply(_ source:CIImage,strength:Double) -> CIImage {
        guard strength > 0 else { return source }
        let mapped = source.applyingFilter("CIColorCubeWithColorSpace",parameters:[
            "inputCubeDimension":dimension,"inputCubeData":bytes,
            "inputColorSpace":CGColorSpace(name:CGColorSpace.sRGB)!])
        if strength >= 1 { return mapped }
        return source.applyingFilter("CIDissolveTransition",parameters:["inputTargetImage":mapped,"inputTime":strength])
    }
}

struct Finish {
    var look = Look.clean
    var strength = 1.0
    var cube:Cube?
    var stamp:CIImage?
    func apply(_ source:CIImage) -> CIImage {
        let image = cube?.apply(source,strength:strength) ?? look.apply(source,strength:strength)
        guard let stamp else { return image }
        let bounds = image.extent
        let scale = min(bounds.width,bounds.height)*0.31/stamp.extent.width
        let label = stamp.transformed(by:.init(scaleX:scale,y:scale))
        return label.transformed(by:.init(translationX:bounds.maxX-label.extent.width-bounds.width*0.045,
                                          y:bounds.minY+bounds.height*0.052))
            .composited(over:image).cropped(to:bounds)
    }
}
