import SwiftUI
import AVFoundation
import AVKit
import CoreMotion

final class Horizon: ObservableObject {
    private let motion = CMMotionManager()
    @Published var angle = 0.0
    func start() {
        guard motion.isDeviceMotionAvailable else { return }
        motion.deviceMotionUpdateInterval = 0.1
        motion.startDeviceMotionUpdates(to:.main) { [weak self] reading,_ in
            guard let g = reading?.gravity else { return }
            self?.angle = atan2(g.x,-g.y)
        }
    }
    func stop() { motion.stopDeviceMotionUpdates() }
}
struct LevelView: View {
    @StateObject private var horizon = Horizon()
    var body: some View {
        ZStack {
            Rectangle().frame(width:116,height:1).opacity(0.56)
            Rectangle().frame(width:72,height:2).rotationEffect(.radians(horizon.angle))
        }
        .foregroundStyle(abs(horizon.angle)<0.025 ? .yellow:.white)
        .onAppear { horizon.start() }.onDisappear { horizon.stop() }
        .allowsHitTesting(false)
    }
}

struct HardwareCapture: UIViewRepresentable {
    var shoot: () -> Void
    func makeUIView(context:Context) -> UIView {
        let v = UIView()
        if #available(iOS 17.2,*) {
            let action = shoot
            v.addInteraction(AVCaptureEventInteraction { e in if e.phase == .ended { action() } })
        }
        return v
    }
    func updateUIView(_ uiView:UIView,context:Context) {}
}

struct Scope: View {
    let reading: Readout
    let sound: Bool
    var body: some View {
        VStack(alignment:.leading,spacing:5) {
            Canvas { ctx,size in
                let bins = reading.histogram
                guard let top = bins.max(),top > 0 else { return }
                let step = size.width/CGFloat(bins.count)
                for (i,n) in bins.enumerated() {
                    let h = size.height*sqrt(Double(n)/Double(top))
                    let rect = CGRect(x:Double(i)*step,y:size.height-h,width:step,height:h)
                    ctx.fill(Path(rect),with:.color(i > 45 ? .orange : .white.opacity(0.9)))
                }
            }.frame(width:98,height:31)
            if sound {
                HStack(spacing:1) {
                    ForEach(0..<20,id:\.self) { i in
                        Rectangle().fill(i>17 ? Color.red : i>14 ? .yellow : .green)
                            .opacity(reading.db >= Double(i*3-60) ? 1:0.17)
                    }
                }.frame(width:98,height:4)
            }
            Text(String(format:"%.0f fps",reading.actualFPS)).font(.caption2.monospaced())
        }.padding(8).background(.black.opacity(0.56),in:RoundedRectangle(cornerRadius:12))
    }
}

struct ProPanel: View {
    @ObservedObject var c: Camera
    @ObservedObject var state: Controls
    var body: some View {
        VStack(spacing:5) {
            if let dial = state.dial, let r = c.optics.controls[dial], r.upperBound > r.lowerBound {
                HStack {
                    Button("AUTO") { reset(dial) }.foregroundStyle(.yellow)
                    Slider(value:binding(dial,r),in:0...1).tint(.yellow)
                    Button { state.dial = nil } label: { Image(systemName:"checkmark.circle.fill").font(.title3) }
                }.padding(.horizontal,10)
            }
            HStack(spacing:2) {
                ForEach(Dial.allCases,id:\.self) { dial in
                    Button {
                        state.dial = state.dial == dial ? nil : dial
                    } label: {
                        VStack(spacing:3) {
                            Text(dial.rawValue).font(.system(size:9,weight:.semibold)).opacity(0.8)
                            Text(c.optics.controls[dial] == nil ? "—" : dial.label(state.values[dial] ?? dial.value(c.meter)))
                                .font(.system(size:12,weight:.medium,design:.monospaced)).lineLimit(1).minimumScaleFactor(0.65)
                        }.frame(maxWidth:.infinity,minHeight:40)
                        .foregroundStyle(state.values[dial] != nil || state.dial == dial ? .yellow:.white)
                        .background(.white.opacity(state.dial == dial ? 0.14:0),in:RoundedRectangle(cornerRadius:10))
                    }.disabled(c.optics.controls[dial] == nil)
                }
            }
        }.padding(5).background(.ultraThinMaterial,in:RoundedRectangle(cornerRadius:17)).padding(.horizontal,12)
    }
    func reset(_ dial:Dial) {
        state.values[dial] = nil
        if dial == .iso || dial == .shutter { state.values[.shutter] = nil; state.values[.iso] = nil }
        if dial == .kelvin || dial == .tint { state.values[.kelvin] = nil; state.values[.tint] = nil }
        c.tune(state.values)
    }
    func binding(_ d:Dial,_ r:ClosedRange<Double>) -> Binding<Double> {
        let logScale = d == .iso || d == .shutter
        let lo = logScale ? log(max(1,r.lowerBound)) : r.lowerBound
        let hi = logScale ? log(r.upperBound) : r.upperBound
        return Binding(get:{
            let v = state.values[d] ?? d.value(c.meter)
            return min(1,max(0,((logScale ? log(max(1,v)):v)-lo)/(hi-lo)))
        },set:{ t in
            if d == .iso || d == .shutter {
                state.values[.ev] = nil
                for k in [Dial.iso,.shutter] where state.values[k] == nil {
                    if let bounds = c.optics.controls[k] {
                        state.values[k] = max(bounds.lowerBound,min(bounds.upperBound,k.value(c.meter)))
                    }
                }
            }
            if d == .ev { state.values[.iso] = nil; state.values[.shutter] = nil }
            if d == .tint && state.values[.kelvin] == nil { state.values[.kelvin] = c.meter.kelvin }
            let v = lo+t*(hi-lo)
            state.values[d] = logScale ? exp(v) : v
            c.tune(state.values)
        })
    }
}

struct LookStrip: View {
    @ObservedObject var state:Controls
    @ObservedObject var camera:Camera
    var body: some View {
        VStack(spacing:8) {
            HStack {
                Text(state.look.family).font(.caption2.bold()).foregroundStyle(.yellow)
                Text(camera.customTitle ?? state.look.rawValue).lineLimit(1)
                Spacer()
                Button("Original") { camera.setLook(.clean,state.mix); state.look = .clean }
                Button { state.gallery = false } label: { Image(systemName:"checkmark.circle.fill").font(.title2).foregroundStyle(.yellow) }
                    .accessibilityLabel("Keep look")
            }.padding(.horizontal,14)
            HStack(spacing:4) {
                ForEach(CollectionName.allCases,id:\.self) { pack in
                    Button {
                        state.collection = pack
                        let first = pack.items[1]
                        camera.setLook(first,state.mix)
                        state.look = first
                    } label: {
                        Text(pack.rawValue).font(.system(size:13,weight:.semibold))
                            .frame(maxWidth:.infinity,minHeight:34)
                            .foregroundStyle(state.collection == pack ? .black:.white)
                            .background(state.collection == pack ? .white:.clear,in:Capsule())
                    }
                }
            }.padding(3).background(.black.opacity(0.32),in:Capsule()).padding(.horizontal,10)
            ScrollViewReader { reader in
                ScrollView(.horizontal,showsIndicators:false) {
                    HStack(spacing:9) {
                        ForEach(state.collection.items) { l in
                            Button { camera.setLook(l,state.mix); state.look = l } label: {
                                VStack(spacing:4) {
                                    Group {
                                        if let thumb = camera.samples[l] {
                                            Image(decorative:thumb,scale:1).resizable().scaledToFill()
                                        } else { Color.gray.opacity(0.22) }
                                    }.frame(width:60,height:66).clipped()
                                        .clipShape(RoundedRectangle(cornerRadius:10))
                                        .overlay(RoundedRectangle(cornerRadius:10).stroke(l == state.look && camera.customTitle == nil ? .yellow:.clear,lineWidth:2))
                                    Text(l.rawValue).font(.system(size:10,weight:.medium))
                                }.foregroundStyle(l == state.look && camera.customTitle == nil ? .yellow:.white)
                            }.id(l)
                        }
                    }.padding(.horizontal,14).padding(.top,2)
                }.onAppear { camera.sampleLooks(state.collection); reader.scrollTo(state.look,anchor:.center) }
                .onChange(of:state.collection) { _,pack in camera.sampleLooks(pack) }
                .onChange(of:state.look) { _,l in withAnimation { reader.scrollTo(l,anchor:.center) } }
            }
            if state.look != .clean || camera.customTitle != nil {
                HStack {
                    Text("Mix")
                    Slider(value:$state.mix,in:0...1).tint(.yellow)
                    Text(state.mix,format:.percent.precision(.fractionLength(0))).monospacedDigit().frame(width:48)
                }.padding(.horizontal,14)
            }
        }.font(.footnote.weight(.semibold)).padding(.vertical,10)
            .background(.ultraThinMaterial,in:RoundedRectangle(cornerRadius:21)).padding(.horizontal,10)
    }
}

extension Camera {
    func importCube(_ url:URL) {
        DispatchQueue.global(qos:.userInitiated).async {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            do {
                let size = try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
                guard size <= 18_000_000 else { throw Cube.Problem.invalid }
                let cube = try Cube(data:Data(contentsOf:url,options:.mappedIfSafe),title:url.deletingPathExtension().lastPathComponent)
                self.queue.async {
                    self.finishStyle.cube = cube
                    DispatchQueue.main.async { self.customTitle = cube.title; self.note = "" }
                }
            } catch {
                DispatchQueue.main.async { self.note = error.localizedDescription }
            }
        }
    }
    func dateStamp(_ enabled:Bool) {
        var image:CIImage?
        if enabled {
            let date = DateFormatter()
            date.locale = Locale(identifier:"en_US_POSIX")
            date.dateFormat = "yy MM dd"
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let renderer = UIGraphicsImageRenderer(size:CGSize(width:550,height:100),format:format)
            let text = renderer.image { ctx in
                ctx.cgContext.setShadow(offset:.zero,blur:6,color:UIColor.red.cgColor)
                ("’"+date.string(from:Date()) as NSString).draw(at:CGPoint(x:8,y:0),withAttributes:[
                    .font:UIFont.monospacedSystemFont(ofSize:88,weight:.medium),
                    .foregroundColor:UIColor(red:1,green:0.66,blue:0.22,alpha:1)])
            }
            image = CIImage(image:text)
        }
        let result = image
        queue.async { self.finishStyle.stamp = result }
    }
}
