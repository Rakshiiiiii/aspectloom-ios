import MetalKit
import SwiftUI
import CoreImage

// Only the newest frame is relevant at the next screen refresh.
final class LiveFeed: @unchecked Sendable {
    private let lock = NSLock()
    private var frame: CIImage?
    private var revision: UInt64 = 0
    func send(_ image:CIImage?) {
        lock.lock()
        frame = image
        revision &+= 1
        lock.unlock()
    }
    func read(after value:UInt64) -> (UInt64,CIImage)? {
        lock.lock()
        defer { lock.unlock() }
        guard value != revision, let frame else { return nil }
        return (revision,frame)
    }
}

struct LiveView: UIViewRepresentable {
    let feed: LiveFeed
    let inset: Bool
    final class Renderer: NSObject, MTKViewDelegate {
        let feed: LiveFeed
        var last: UInt64 = 0
        let gpu = MTLCreateSystemDefaultDevice()!
        lazy var commands = gpu.makeCommandQueue()!
        lazy var context = CIContext(mtlCommandQueue:commands,options:[.cacheIntermediates:false,.name:"ONE CAM preview"])
        let capacity = DispatchSemaphore(value:2)
        let color = CGColorSpace(name:CGColorSpace.sRGB)!
        init(_ feed:LiveFeed) { self.feed = feed }
        func mtkView(_ view:MTKView,drawableSizeWillChange size:CGSize) { last = 0 }
        func draw(in view:MTKView) {
            guard let (id,image) = feed.read(after:last), capacity.wait(timeout:.now()) == .success else { return }
            guard let buffer = commands.makeCommandBuffer(), let display = view.currentDrawable else { capacity.signal(); return }
            let size = CGSize(width:display.texture.width,height:display.texture.height)
            let scale = max(size.width/image.extent.width,size.height/image.extent.height)
            let scaled = image.transformed(by:.init(scaleX:scale,y:scale))
            let aligned = scaled.transformed(by:.init(translationX:size.width/2-scaled.extent.midX,y:size.height/2-scaled.extent.midY))
            let target = CIRenderDestination(mtlTexture:display.texture,commandBuffer:buffer)
            target.colorSpace = color
            target.isFlipped = true
            do {
                _ = try context.startTask(toRender:aligned,from:CGRect(origin:.zero,size:size),to:target,at:.zero)
                last = id
                buffer.present(display)
                buffer.addCompletedHandler { [capacity] _ in capacity.signal() }
                buffer.commit()
            } catch { capacity.signal() }
        }
    }
    func makeCoordinator() -> Renderer { Renderer(feed) }
    func makeUIView(context:Context) -> MTKView {
        let view = MTKView(frame:.zero,device:context.coordinator.gpu)
        view.framebufferOnly = false
        view.isUserInteractionEnabled = false
        view.autoResizeDrawable = false
        view.drawableSize = inset ? CGSize(width:480,height:270) : CGSize(width:720,height:1280)
        view.preferredFramesPerSecond = inset ? 30 : 60
        view.delegate = context.coordinator
        return view
    }
    func updateUIView(_ uiView:MTKView,context:Context) {}
}
