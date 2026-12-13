import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

final class Controls: ObservableObject {
    @Published var config = Options()
    @Published var focusPoint: CGPoint?
    @Published var offset = CGSize.zero
    var pinch: CGFloat?
    @Published var dial: Dial?
    @Published var values = [Dial:Double]()
    @Published var assist = Assist.off
    @Published var gallery = false
    @Published var look = Look.clean
    @Published var collection = CollectionName.dazzling
    @Published var mix = 1.0
    @Published var stamp = false
    @Published var importing = false
    @Published var delay = 0
    @Published var countdown = 0
    @Published var flash = AVCaptureDevice.FlashMode.off
    var timerTask: Task<Void,Never>?
    func stopTimer() { timerTask?.cancel(); countdown = 0 }
}

struct ContentView: View {
    @StateObject private var s = Controls()
    @StateObject private var camera = Camera()
    @Environment(\.scenePhase) private var phase
    @AppStorage("grid") private var grid = false
    @AppStorage("level") private var level = false
    @AppStorage("inset") private var inset = true
    @GestureState private var drag = CGSize.zero
    var locked: Bool { camera.busy || s.countdown > 0 }
    var video: Bool { s.config.video }
    var pro: Bool { s.config.pro }
    var active: Bool { camera.start != nil }

    var body: some View {
        GeometryReader { geo in
            let w = min(geo.size.width,geo.size.height*9/16)
            let h = w*16/9
            ZStack {
                Color.black.ignoresSafeArea()
                finder(w,h)
                if inset && camera.ready { pip(geo.size) }
                VStack(spacing:0) {
                    top
                    if pro {
                        HStack {
                            Scope(reading:camera.meter,sound:video && s.config.sound)
                            Spacer()
                        }.padding(.horizontal,14).allowsHitTesting(false)
                    }
                    Spacer()
                    bottom
                }
                if !camera.ready && !camera.note.isEmpty {
                    VStack(spacing:16) {
                        Text(camera.note).multilineTextAlignment(.center)
                        if camera.note != "Preparing camera…" {
                            Button("Retry") { camera.configure(s.config) }.foregroundStyle(.yellow)
                        } else { ProgressView() }
                    }.padding(24).background(.ultraThinMaterial,in:RoundedRectangle(cornerRadius:22)).padding()
                }
                if s.countdown > 0 { Text("\(s.countdown)").font(.system(size:90,weight:.thin)).shadow(radius:10).allowsHitTesting(false) }
            }
            .background(HardwareCapture { shoot() })
        }
        .preferredColorScheme(.dark).statusBarHidden().tint(.white)
        .fileImporter(isPresented:$s.importing,allowedContentTypes:[UTType(filenameExtension:"cube") ?? .data]) { result in
            if case .success(let url) = result { s.collection = .originals; camera.importCube(url); s.gallery = true }
        }
        .onChange(of:s.stamp) { _,enabled in camera.dateStamp(enabled) }
        .onAppear { camera.configure(s.config) }
        .onChange(of:s.config) { _,new in
            s.values.removeAll(); s.dial = nil; s.gallery = false; s.pinch = nil
            camera.configure(new)
        }
        .onChange(of:camera.primaryLens) { _,_ in
            s.values.removeAll(); s.dial = nil
        }
        .onChange(of:s.look) { _,l in camera.setLook(l,s.mix) }
        .onChange(of:s.mix) { _,m in camera.queue.async { camera.finishStyle.strength = m } }
        .onChange(of:s.assist) { _,a in camera.monitor(a) }
        .onChange(of:s.flash) { _,f in camera.setFlash(f) }
        .onChange(of:phase) { old,new in
            if new == .background { s.stopTimer(); camera.pause() }
            if new == .active && !camera.busy && (old == .background || !camera.ready) {
                s.values.removeAll(); camera.configure(s.config)
            }
        }
        .onChange(of:camera.start) { _,date in UIApplication.shared.isIdleTimerDisabled = date != nil }
        .sensoryFeedback(.selection,trigger:s.look)
        .animation(.easeInOut(duration:0.2),value:s.gallery)
    }

    func finder(_ w:CGFloat,_ h:CGFloat) -> some View {
        ZStack {
            preview(0)
            if grid { guides }
            if level { LevelView() }
            if let point = s.focusPoint {
                RoundedRectangle(cornerRadius:5).stroke(.yellow,lineWidth:1.5).frame(width:65,height:65).position(point)
            }
        }
        .frame(width:w,height:h).clipped().contentShape(Rectangle())
        .onTapGesture { p in
            if s.gallery { s.gallery = false; return }
            let fraction = (w/h)/max(0.01,camera.sensorRatio)
            camera.focus(CGPoint(x:0.5+(p.x/w-0.5)*fraction,y:p.y/h))
            s.focusPoint = p
            DispatchQueue.main.asyncAfter(deadline:.now()+1) { if s.focusPoint == p { s.focusPoint = nil } }
        }
        .simultaneousGesture(MagnifyGesture().onChanged { value in
            if s.pinch == nil { s.pinch = camera.optics.zoom }
            let range = camera.optics.range
            let target = min(range.upperBound,max(range.lowerBound,(s.pinch ?? 1)*value.magnification))
            camera.setZoom(target,rate:10)
        }.onEnded { _ in s.pinch = nil })
        .simultaneousGesture(DragGesture(minimumDistance:32).onEnded { gesture in
            guard !locked, camera.ready, s.pinch == nil else { return }
            let d = gesture.translation
            if abs(d.height) > abs(d.width) {
                if d.height > 42 { cycle(1) }
                else if d.height < -42 && s.gallery { cycle(-1) }
            } else if abs(d.width) > 60 && !s.gallery { s.config.video = d.width < 0 }
        })
    }

    func cycle(_ delta:Int) {
        let all = s.collection.items
        let n = all.firstIndex(of:s.look) ?? 0
        s.look = all[(n+delta+all.count)%all.count]
        s.gallery = true
    }
    func pip(_ size:CGSize) -> some View {
        let pw = min(size.width*0.38,168)
        let x = max(0,(size.width-pw)/2-14)
        let y = max(0,size.height/2-pw*9/32-79)
        let travel = max(0,2*y-(pro ? 245:161))
        return preview(1).frame(width:pw,height:pw*9/16).clipped()
            .overlay(alignment:.bottomLeading) {
                Text("16:9" + (s.config.second.map { "  " + $0.rawValue } ?? ""))
                    .font(.caption2.bold()).padding(5).background(.black.opacity(0.6),in:Capsule()).padding(5)
            }
            .clipShape(RoundedRectangle(cornerRadius:15))
            .overlay(RoundedRectangle(cornerRadius:15).stroke(.white.opacity(0.72),lineWidth:1))
            .shadow(radius:6)
            .offset(x:min(x,max(-x,x+s.offset.width+drag.width)),y:-y+min(travel,max(0,s.offset.height+drag.height)))
            .gesture(DragGesture().updating($drag) { value,state,_ in state = value.translation }
                .onEnded { v in
                    s.offset.width = min(0,max(-2*x,s.offset.width+v.translation.width))
                    s.offset.height = min(travel,max(0,s.offset.height+v.translation.height))
                })
    }
    @ViewBuilder func preview(_ i:Int) -> some View {
        LiveView(feed:camera.feeds[i],inset:i == 1).allowsHitTesting(false)
    }
    var guides: some View {
        Canvas { context,size in
            for f in [1.0/3,2.0/3] {
                var p = Path()
                p.move(to:CGPoint(x:size.width*f,y:0))
                p.addLine(to:CGPoint(x:size.width*f,y:size.height))
                p.move(to:CGPoint(x:0,y:size.height*f))
                p.addLine(to:CGPoint(x:size.width,y:size.height*f))
                context.stroke(p,with:.color(.white.opacity(0.45)),lineWidth:0.7)
            }
        }
    }

    var top: some View {
        HStack(spacing:8) {
            Button { camera.light() } label: {
                Image(systemName:camera.torch ? "flashlight.on.fill":"flashlight.off.fill")
                    .foregroundStyle(camera.torch ? .yellow:.white).frame(width:40,height:44)
            }.disabled(!camera.hasTorch).opacity(camera.hasTorch ? 1:0.34).accessibilityLabel("Torch")
            Spacer()
            if let date = camera.start {
                Text(date,style:.timer).monospacedDigit().fixedSize().padding(7).background(.red,in:Capsule())
            } else {
                Menu {
                    Button("One camera · two crops") { s.config.second = nil }
                    ForEach(camera.partners(for:camera.primaryLens),id:\.self) { lens in
                        Button("16:9 from " + lens.rawValue) { s.config.lens = camera.primaryLens; s.config.second = lens }
                    }
                } label: {
                    Label(s.config.second == nil ? "ONE" : "DUAL",systemImage:"rectangle.on.rectangle")
                        .padding(9).background(.thinMaterial,in:Capsule())
                }.disabled(locked)
            }
            Spacer()
            Button { s.config.pro.toggle() } label: {
                Text("PRO").padding(.horizontal,10).frame(height:34)
                    .foregroundStyle(pro ? .black:.white).background(pro ? .yellow:.white.opacity(0.17),in:Capsule())
            }.disabled(locked)
            settings
        }
        .font(.subheadline.bold()).padding(.horizontal,12).padding(.bottom,12)
        .background(LinearGradient(colors:[.black.opacity(0.82),.clear],startPoint:.top,endPoint:.bottom))
    }

    var settings: some View {
        Menu {
            if UIApplication.shared.supportsAlternateIcons {
                Menu("App icon") {
                    ForEach(["Sunset","Aurora","Prism","Silver"],id:\.self) { item in
                        Button(item) {
                            let name = item == "Sunset" ? nil : item
                            if UIApplication.shared.alternateIconName != name {
                                UIApplication.shared.setAlternateIconName(name) { error in
                                    if let error { DispatchQueue.main.async { camera.note = error.localizedDescription } }
                                }
                            }
                        }
                    }
                }
            }
            Button("Import .cube LUT") { s.importing = true }
            Toggle("Date stamp",isOn:$s.stamp)
            Toggle("Grid",isOn:$grid)
            Toggle("Level",isOn:$level)
            Toggle("Landscape preview",isOn:$inset)
            Toggle("Mirror selfie",isOn:$s.config.mirror)
            Picker("Timer",selection:$s.delay) {
                Text("Off").tag(0)
                ForEach([3,5,10],id:\.self) { Text("\($0) seconds").tag($0) }
            }
            if camera.optics.flash && !video {
                Picker("Photo flash",selection:$s.flash) {
                    Text("Off").tag(AVCaptureDevice.FlashMode.off)
                    Text("Auto").tag(AVCaptureDevice.FlashMode.auto)
                    Text("On").tag(AVCaptureDevice.FlashMode.on)
                }
            }
            if pro {
                if s.config.second == nil && s.config.lens != .front {
                    Toggle("Physical lens · full manual",isOn:$s.config.physical)
                }
                Picker("Monitor only",selection:$s.assist) {
                    ForEach(Assist.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }
                Button("Reset manual controls") { s.values.removeAll(); camera.tune([:]); s.dial = nil }
            }
            if video {
                Toggle("Microphone",isOn:$s.config.sound)
                Toggle("Stabilize when available",isOn:$s.config.stabilize)
                Picker("Source limit",selection:$s.config.limit) {
                    Text("HD").tag(1280)
                    Text("Full HD").tag(1920)
                    Text("4K").tag(3840)
                }
                Picker("Frames per second",selection:$s.config.fps) {
                    ForEach([24,30,60],id:\.self) { Text("\($0) fps").tag($0) }
                }
                Picker("Codec",selection:$s.config.hevc) {
                    Text("HEVC").tag(true)
                    Text("H.264").tag(false)
                }
            }
        } label: {
            Image(systemName:"slider.horizontal.3").frame(width:42,height:44)
        }.disabled(locked).accessibilityLabel("Capture settings")
    }

    var bottom: some View {
        VStack(spacing:9) {
            if camera.ready && !camera.note.isEmpty {
                Text(camera.note).font(.footnote).padding(7).background(.black.opacity(0.7),in:Capsule())
            }
            if s.gallery {
                LookStrip(state:s,camera:camera)
            } else {
                if pro { ProPanel(c:camera,state:s) }
                zoomRow
            }
            HStack(spacing:26) {
                ForEach([false,true],id:\.self) { v in
                    Button(v ? "VIDEO":"PHOTO") { s.config.video = v }
                        .foregroundStyle(video == v ? .yellow:.white).frame(minHeight:32)
                }
            }.disabled(locked)
            shutterBar
            Text(details).lineLimit(1).minimumScaleFactor(0.7)
                .font(.caption2.monospaced()).foregroundStyle(.white.opacity(0.76))
        }
        .font(.subheadline.bold()).padding(.vertical,10)
        .background(LinearGradient(colors:[.clear,.black.opacity(0.67),.black],startPoint:.top,endPoint:.bottom))
    }
    var details:String {
        let setting = camera.customTitle ?? (s.look == .clean ? "ONE CAM":s.look.rawValue.uppercased())
        if video { return "\(camera.specs) · \(s.config.fps) FPS" + (s.config.sound ? "":" · MUTE") + (camera.optics.stabilizing ? " · IS":"") }
        return setting + "   ·   9:16 + 16:9" + (s.delay > 0 ? "   ·   \(s.delay)s":"")
    }
    var zoomRow: some View {
        HStack(spacing:4) {
            if camera.optics.virtual {
                ForEach([0.5,1,2,5],id:\.self) { z in
                    let selected = abs(camera.optics.zoom-z) < 0.045
                    Button(z == 0.5 ? "0.5×":"\(Int(z))×") { camera.setZoom(z) }
                        .frame(width:40,height:40).background(.white.opacity(selected ? 0.2:0),in:Circle())
                        .foregroundStyle(selected ? .yellow:.white)
                        .disabled(!camera.optics.range.contains(z))
                }
            } else if s.config.lens != .front {
                ForEach(camera.lenses.filter { allowed($0) },id:\.self) { lens in
                    Button(lens.rawValue) {
                        if s.config.second != nil || video { camera.changeLens(lens) }
                        else { select(lens) }
                    }
                        .frame(width:41,height:40)
                        .foregroundStyle(camera.primaryLens == lens ? .yellow:.white)
                        .disabled(camera.switching || (camera.busy && !active))
                }
            }
            Text(String(format:"%.1f×",camera.optics.zoom)).monospacedDigit().foregroundStyle(.yellow).frame(width:58)
        }.padding(3).background(.black.opacity(0.62),in:Capsule())
    }
    var shutterBar: some View {
        HStack {
            Button { s.gallery.toggle() } label: {
                Image(systemName:"camera.filters").frame(width:48,height:48)
                    .foregroundStyle(s.look == .clean && camera.customTitle == nil && !s.gallery ? .white:.yellow)
                    .background(.thinMaterial,in:Circle())
            }.disabled(locked || !camera.ready).accessibilityLabel("Looks")
            Spacer()
            Button { shoot() } label: {
                ZStack {
                    Circle().stroke(.white,lineWidth:4).frame(width:76,height:76)
                    RoundedRectangle(cornerRadius:active || s.countdown > 0 ? 7:34)
                        .fill(video ? Color.red:.white)
                        .frame(width:active || s.countdown > 0 ? 32:64,height:active || s.countdown > 0 ? 32:64)
                }
            }.accessibilityLabel(active ? "Stop" : video ? "Record" : "Take photo")
                .disabled(!active && (!camera.ready || camera.busy))
            Spacer()
            Button { select(s.config.lens == .front ? .wide:.front) } label: {
                Image(systemName:"arrow.triangle.2.circlepath.camera").frame(width:48,height:48).background(.thinMaterial,in:Circle())
            }.disabled(locked).accessibilityLabel("Flip camera")
        }.font(.title2).padding(.horizontal,34)
    }
    func shoot() {
        if s.countdown > 0 { s.stopTimer(); return }
        s.gallery = false
        if s.stamp && !active { camera.dateStamp(true) }
        if active || s.delay == 0 { camera.shutter(); return }
        guard camera.ready && !locked else { return }
        s.timerTask = Task { @MainActor in
            for t in (1...s.delay).reversed() {
                s.countdown = t
                do { try await Task.sleep(for:.seconds(1)) } catch { return }
            }
            s.countdown = 0
            camera.shutter()
        }
    }
    func allowed(_ lens:Lens) -> Bool {
        guard lens != .front else { return false }
        guard let other = s.config.second else { return true }
        return camera.partners(for:lens).contains(other)
    }
    func select(_ lens:Lens) {
        if let other = s.config.second {
            let candidate = other.physical == lens.physical ? s.config.lens.physical : other
            s.config.second = camera.partners(for:lens).contains(candidate) ? candidate : nil
        }
        s.config.lens = lens
    }
}
