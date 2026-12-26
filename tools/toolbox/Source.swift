import Cocoa
import MetalKit

// Procedural, deterministic SDR workloads. Integer pixels keep the tag legible at 1:1.
let shader = """
  #include <metal_stdlib>
  using namespace metal;
  vertex float4 vertexMain(uint i [[vertex_id]]) {
      return float4(i == 1 ? 3 : -1, i == 2 ? 3 : -1, 0, 1);
  }
  float hash21(float2 p) {
      uint x = uint(p.x)*1597334677u ^ uint(p.y)*3812015801u;
      x ^= x >> 16; x *= 0x7feb352du; x ^= x >> 15;
      return float(x & 65535u)/65535.f;
  }
  fragment float4 fragmentMain(float4 pos [[position]], constant float4 &u [[buffer(0)]],
                               constant float2 &size [[buffer(1)]]) {
      float2 p = pos.xy, uv = p/size;
      float t = u.x;
      int mode = int(u.y);
      if (mode == 5) mode = int(t*3) % 5;
      float3 col = float3(.045,.074,.13);
      if (mode <= 1) {
          // Fixed editor-like rows, with and without scrolling.
          p.y += mode == 1 ? t*630 : 0;
          float row = floor(p.y/24);
          float x = p.x - 64 - 24*fmod(row,5.f);
          if (x>0 && x < size.x*(.25+.6*hash21(float2(row,0))) && fmod(p.y,24.f)<15 &&
              hash21(floor(float2(x,p.y)/float2(3,4)))>.31)
              col = mix(float3(.3,.68,.94),float3(.98,.76,.46),hash21(float2(row,4)));
      } else if (mode == 2) {
          for(int i=1;i<=4;i++)
              if (int(uv.y*4)==i-1 && fract(uv.x-t*i*.21)<.034)
                  col = float3(.36,1,.74);
      } else if (mode == 3) {
          float2 q = p + float2(t*1120,t*330);
          col = .18 + .72*cos(float3(.01*q.x,.013*q.y,.007*(q.x+q.y))) * .5 + .32;
          if (min(fmod(q.x,96.f), fmod(q.y,96.f))<3) col = float3(1);
      } else {
          float2 q = floor((p + float2(t*840,t*312))/2);
          col = float3(hash21(q),hash21(q+17),hash21(q+41));
      }
      // 24-bit frame number, LSB first, with black and white reference cells.
      if (pos.y < 28 && pos.x < 416) {
          uint cell = uint(pos.x/16);
          col = float3(cell < 2 ? cell : ((uint(u.z) >> (cell-2)) & 1u));
      }
      return float4(col,1);
  }
  """

func emit(_ value: [String: Any]) {
  if var data = try? JSONSerialization.data(withJSONObject: value) {
    data.append(10)
    FileHandle.standardOutput.write(data)
  }
}
func displayID(_ s: NSScreen) -> UInt32 {
  (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as! NSNumber).uint32Value
}
func pipeline(_ device: MTLDevice) throws -> MTLRenderPipelineState {
  let library = try device.makeLibrary(source: shader, options: nil)
  let d = MTLRenderPipelineDescriptor()
  d.vertexFunction = library.makeFunction(name: "vertexMain")
  d.fragmentFunction = library.makeFunction(name: "fragmentMain")
  d.colorAttachments[0].pixelFormat = .bgra8Unorm
  return try device.makeRenderPipelineState(descriptor: d)
}

final class Source: NSObject, MTKViewDelegate {
  let queue: MTLCommandQueue
  let pipelineState: MTLRenderPipelineState
  let duration: Double
  let mode: Int
  var start: Double?
  var frame = 0
  var lastTick = -1
  var batch = [Double]()
  let fps: Int
  init(device: MTLDevice, state: MTLRenderPipelineState, seconds: Double, scene: Int, rate: Int) {
    queue = device.makeCommandQueue()!
    pipelineState = state
    duration = seconds
    mode = scene
    fps = rate
  }
  func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
  func draw(in view: MTKView) {
    let now = CACurrentMediaTime()
    if start == nil {
      start = now
      emit(["ready": true, "width": view.drawableSize.width, "height": view.drawableSize.height])
    }
    let elapsed = now - start!
    let tick = Int(elapsed * Double(fps) + 0.25)
    guard tick > lastTick else { return }
    lastTick = tick
    let t = elapsed - 3
    if t >= duration {
      emit(["times": batch, "done": true])
      NSApp.terminate(nil)
      return
    }
    guard let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
      let buffer = queue.makeCommandBuffer(),
      let encoder = buffer.makeRenderCommandEncoder(descriptor: pass)
    else { return }
    let scene = mode == 6 ? Int(max(0, t) / duration * 6) : mode
    var args = SIMD4<Float>(Float(max(0, t)), Float(scene), Float(frame), 0)
    var size = SIMD2<Float>(Float(view.drawableSize.width), Float(view.drawableSize.height))
    encoder.setRenderPipelineState(pipelineState)
    encoder.setFragmentBytes(&args, length: 16, index: 0)
    encoder.setFragmentBytes(&size, length: 8, index: 1)
    encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    encoder.endEncoding()
    buffer.present(drawable)
    buffer.commit()
    frame += 1
    if t >= 0 {
      batch.append((CACurrentMediaTime() - start! - 3) * 1000)
      if batch.count >= 12 {
        emit(["times": batch])
        batch.removeAll(keepingCapacity: true)
      }
    }
  }
}

let args = CommandLine.arguments
if args.count == 2 && args[1] == "list" {
  emit([
    "screens": NSScreen.screens.map { s -> [String: Any] in
      [
        "id": displayID(s), "name": s.localizedName, "hz": s.maximumFramesPerSecond,
        "width": Int(s.frame.width * s.backingScaleFactor),
        "height": Int(s.frame.height * s.backingScaleFactor),
      ]
    }
  ])
  exit(0)
}
guard let device = MTLCreateSystemDefaultDevice() else { exit(2) }
let state = try pipeline(device)
if args.count == 2 && args[1] == "check" {
  // Exercise the same fragment shader without opening a window or capturing a screen.
  let description = MTLTextureDescriptor.texture2DDescriptor(
    pixelFormat: .bgra8Unorm, width: 512, height: 128, mipmapped: false)
  description.usage = .renderTarget
  description.storageMode = .shared
  let target = device.makeTexture(descriptor: description)!
  let pass = MTLRenderPassDescriptor()
  pass.colorAttachments[0].texture = target
  pass.colorAttachments[0].storeAction = .store
  let queue = device.makeCommandQueue()!
  var outputs = Set<Data>()
  for scene in 0..<6 {
    let command = queue.makeCommandBuffer()!
    let encoder = command.makeRenderCommandEncoder(descriptor: pass)!
    var params = SIMD4<Float>(0.51, Float(scene), 5, 0)
    var size = SIMD2<Float>(512, 128)
    encoder.setRenderPipelineState(state)
    encoder.setFragmentBytes(&params, length: 16, index: 0)
    encoder.setFragmentBytes(&size, length: 8, index: 1)
    encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    encoder.endEncoding()
    command.commit()
    command.waitUntilCompleted()
    guard command.status == .completed else { exit(4) }
    var bytes = [UInt8](repeating: 0, count: 512 * 128 * 4)
    target.getBytes(
      &bytes, bytesPerRow: 512 * 4, from: MTLRegionMake2D(0, 0, 512, 128), mipmapLevel: 0)
    guard (0..<5).map({ bytes[64 * $0] }) == [0, 255, 255, 0, 255] else { exit(5) }
    outputs.insert(Data(bytes))
  }
  // Hard cuts at 0.51 s reproduce the scrolling scene.
  guard outputs.count == 5 else { exit(6) }
  emit(["metal": true, "scenes": 6])
  exit(0)
}
let app = NSApplication.shared
guard args.count == 5,
  let screen = NSScreen.screens.first(where: { String(displayID($0)) == args[1] }),
  let seconds = Double(args[2]), (1...300).contains(seconds),
  let mode = Int(args[3]), (0...6).contains(mode),
  let rate = Int(args[4]), (1...240).contains(rate)
else { exit(3) }
app.setActivationPolicy(.accessory)
final class SourceWindow: NSWindow {
  override var canBecomeKey: Bool { true }
}
let window = SourceWindow(
  contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
let view = MTKView(frame: NSRect(origin: .zero, size: screen.frame.size), device: device)
let source = Source(device: device, state: state, seconds: seconds, scene: mode, rate: rate)
view.preferredFramesPerSecond =
  screen.maximumFramesPerSecond % rate == 0 ? rate : max(rate, screen.maximumFramesPerSecond)
view.delegate = source
window.contentView = view
window.level = .screenSaver
window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
window.setFrame(screen.frame, display: true)
window.makeKeyAndOrderFront(nil)
app.activate(ignoringOtherApps: true)
NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
  if event.keyCode == 53 { NSApp.terminate(nil) }
  return event
}
NotificationCenter.default.addObserver(
  forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
) { _ in NSApp.terminate(nil) }
FileHandle.standardInput.readabilityHandler = { handle in
  if handle.availableData.isEmpty { DispatchQueue.main.async { NSApp.terminate(nil) } }
}
Timer.scheduledTimer(withTimeInterval: seconds + 6, repeats: false) { _ in NSApp.terminate(nil) }
app.run()
