import AppKit
import ScreenCaptureKit

/// 抓图那一刻的窗口列表（从前到后）
enum WindowCatalog {
    static func snapshot(primaryHeight: CGFloat) -> [WindowInfo] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[CFString: Any]] else { return [] }
        return list.compactMap { d in
            guard let id = d[kCGWindowNumber] as? CGWindowID, let pid = d[kCGWindowOwnerPID] as? pid_t,
                  let layer = d[kCGWindowLayer] as? Int, let b = d[kCGWindowBounds],
                  let cg = CGRect(dictionaryRepresentation: b as! CFDictionary) else { return nil }
            return WindowInfo(
                id: id, pid: pid, app: d[kCGWindowOwnerName] as? String, layer: layer,
                alpha: d[kCGWindowAlpha] as? CGFloat ?? 1,
                frame: ScreenSpace.cocoaRect(fromCG: cg, primaryHeight: primaryHeight),
                isShareable: d[kCGWindowSharingState] as? Int != 0
            )
        }
    }
}

/// 别的 App 的窗口圆角没有公开接口，而新系统里不同窗口圆角不一样（有没有工具栏就差 10pt）。
/// 所以悬停到某个窗口时，后台单独截它左上角一小块，从透明度量出半径。量不出来就用默认值。
actor CornerProbe {
    static let defaultRadius: CGFloat = 16
    private static let sidePoints: CGFloat = 36

    private var windows: [CGWindowID: SCWindow]?
    private var done: [CGWindowID: CGFloat] = [:]

    func radius(of id: CGWindowID, scale: CGFloat) async -> CGFloat? {
        if let r = done[id] { return r }
        if windows == nil {
            guard let c = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) else { return nil }
            windows = Dictionary(c.windows.map { ($0.windowID, $0) }, uniquingKeysWith: { a, _ in a })
        }
        guard let w = windows?[id] else { return nil }
        let side = Int(Self.sidePoints * scale)
        let cfg = SCStreamConfiguration()
        cfg.sourceRect = CGRect(x: 0, y: 0, width: Self.sidePoints, height: Self.sidePoints)
        cfg.width = side
        cfg.height = side
        cfg.showsCursor = false
        cfg.ignoreShadowsSingleWindow = true
        cfg.shouldBeOpaque = false
        cfg.backgroundColor = .clear
        cfg.pixelFormat = kCVPixelFormatType_32BGRA
        guard let buffer = try? await SCScreenshotManager.captureSampleBuffer(
            contentFilter: SCContentFilter(desktopIndependentWindow: w), configuration: cfg
        ), let px = buffer.imageBuffer, let alpha = Self.alpha(px, side: side) else { return nil }
        guard let r = WindowPicking.cornerRadius(alpha: alpha, side: side, scale: scale), r < Self.sidePoints else { return nil }
        done[id] = r
        return r
    }

    private static func alpha(_ px: CVPixelBuffer, side: Int) -> [UInt8]? {
        guard CVPixelBufferGetWidth(px) >= side, CVPixelBufferGetHeight(px) >= side,
              CVPixelBufferLockBaseAddress(px, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(px, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(px)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let stride = CVPixelBufferGetBytesPerRow(px)
        var out = [UInt8](repeating: 0, count: side * side)
        for y in 0..<side { for x in 0..<side { out[y * side + x] = base[y * stride + x * 4 + 3] } }
        return out
    }
}
