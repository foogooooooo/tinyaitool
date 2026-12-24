// 只录指定进程自己的窗口（SCK 按窗口过滤），所以演示窗口可以压在用户窗口底下，不打扰也不会录到别的内容。
// 用法：scene-recorder <pid> <秒数> <输出目录>  → frames/00001.png … + times.txt
import AppKit
import CoreImage
import ScreenCaptureKit

final class Sink: NSObject, SCStreamOutput, @unchecked Sendable {
    var frames: [(Double, CGImage)] = []
    let ctx = CIContext()
    var t0: Double?
    func stream(_ s: SCStream, didOutputSampleBuffer b: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let px = b.imageBuffer,
              let info = (CMSampleBufferGetSampleAttachmentsArray(b, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              let raw = info[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete else { return }
        let t = b.presentationTimeStamp.seconds
        if t0 == nil { t0 = t }
        let ci = CIImage(cvPixelBuffer: px)
        if let cg = ctx.createCGImage(ci, from: ci.extent) { frames.append((t - t0!, cg)) }
    }
}

let args = CommandLine.arguments
guard args.count >= 4, let pid = Int32(args[1]), let secs = Double(args[2]) else { print("usage"); exit(1) }
let out = URL(fileURLWithPath: args[3])
_ = NSApplication.shared
Task {
    do {
        var windows: [SCWindow] = []
        var display: SCDisplay!
        for _ in 0..<100 {
            let c = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            windows = c.windows.filter { $0.owningApplication?.processID == pid && $0.frame.width > 60 && $0.frame.height > 60 }
            if !windows.isEmpty {
                let mid = CGPoint(x: windows[0].frame.midX, y: windows[0].frame.midY)
                display = c.displays.first { $0.frame.contains(mid) } ?? c.displays[0]
                break
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        guard !windows.isEmpty else { print("no windows"); exit(2) }
        let apps = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true).applications.filter { $0.processID == pid }
        let filter = SCContentFilter(display: display, including: apps, exceptingWindows: [])
        let cfg = SCStreamConfiguration()
        let u = windows.reduce(CGRect.null) { $0.union($1.frame) }.intersection(display.frame)
        cfg.sourceRect = u.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        cfg.width = Int(u.width * 2); cfg.height = Int(u.height * 2)
        cfg.minimumFrameInterval = CMTime(value: 1, timescale: 120)
        cfg.showsCursor = false
        cfg.queueDepth = 8
        let sink = Sink()
        let stream = SCStream(filter: filter, configuration: cfg, delegate: nil)
        try stream.addStreamOutput(sink, type: .screen, sampleHandlerQueue: DispatchQueue(label: "rec"))
        try await stream.startCapture()
        try await Task.sleep(for: .seconds(secs))
        try await stream.stopCapture()
        try? FileManager.default.removeItem(at: out)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        var times = ""
        for (i, f) in sink.frames.enumerated() {
            let name = String(format: "%05d.png", i + 1)
            try NSBitmapImageRep(cgImage: f.1).representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name))
            times += String(format: "%@ %.4f\n", name, f.0)
        }
        try times.write(to: out.appendingPathComponent("times.txt"), atomically: true, encoding: .utf8)
        print("frames \(sink.frames.count) rect \(u)")
        exit(0)
    } catch { print("error \(error)"); exit(3) }
}
RunLoop.main.run()
