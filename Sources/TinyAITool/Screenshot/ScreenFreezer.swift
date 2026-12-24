import AppKit
import ScreenCaptureKit

/// 屏幕布局快照；流程中途变了就要收场
struct ScreenLayout: Equatable, Sendable {
    struct Item: Equatable, Sendable {
        var id: CGDirectDisplayID
        var space: ScreenSpace
        /// 菜单栏 / 刘海占掉的高度，提示胶囊要让开
        var topInset: CGFloat
    }

    var items: [Item]
    /// CG 坐标以主屏左上角为原点
    var primaryHeight: CGFloat

    @MainActor static func current() -> ScreenLayout {
        let screens = NSScreen.screens
        return .init(items: screens.compactMap { s in
            guard let id = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return nil }
            return .init(id: id, space: .init(frame: s.frame, scale: s.backingScaleFactor),
                         topInset: max(s.safeAreaInsets.top, s.frame.maxY - s.visibleFrame.maxY))
        }, primaryHeight: screens.first?.frame.height ?? 0)
    }

    /// 只比位置和缩放。菜单栏自动隐藏、HDR 余量变化也会触发系统的屏幕变化通知，那些不算
    func isSameGeometry(as o: ScreenLayout) -> Bool {
        items.count == o.items.count && zip(items, o.items).allSatisfy { $0.id == $1.id && $0.space == $1.space }
    }
}

enum FreezeError: Error {
    case noDisplay
    case timeout
    case badPixels
}

/// 用 ScreenCaptureKit 定住每一块屏幕
enum ScreenFreezer {
    /// 截图里包含哪些内容
    enum Scope: Sendable {
        /// 正常使用：除了本 App 之外的一切
        case everythingButSelf
        /// 验收专用：只有本 App 的窗口，截不到用户的屏幕内容
        case onlySelf
    }

    static func freeze(_ layout: ScreenLayout, scope: Scope, timeout: Duration = .seconds(3)) async throws -> [FrozenFrame] {
        try await withTimeout(timeout) {
            var content = try await SharedContent.shared.get(fresh: scope == .onlySelf)
            // 缓存之后又接了显示器：重新问一次系统
            if !layout.items.allSatisfy({ item in content.displays.contains { $0.displayID == item.id } }) {
                content = try await SharedContent.shared.get(fresh: true, includesHidden: true)
            }
            let known = content
            return try await withThrowingTaskGroup(of: (Int, FrozenFrame).self) { group in
                for (i, item) in layout.items.enumerated() {
                    guard let display = known.displays.first(where: { $0.displayID == item.id }) else {
                        throw FreezeError.noDisplay
                    }
                    let filter = known.filter(display: display, scope: scope)
                    group.addTask { (i, try await capture(filter, size: item.space.size)) }
                }
                var out: [Int: FrozenFrame] = [:]
                for try await (i, f) in group { out[i] = f }
                return try layout.items.indices.map {
                    guard let f = out[$0] else { throw FreezeError.noDisplay }
                    return f
                }
            }
        }
    }

    /// 提前问好系统有哪些屏幕，真正截图时少等 30ms 左右。调用前要确认有权限，否则系统会弹窗
    static func prewarm() {
        Task.detached(priority: .utility) { _ = try? await SharedContent.shared.get(fresh: false, includesHidden: true) }
    }

    static func invalidate() {
        Task { await SharedContent.shared.invalidate() }
    }

    private static func capture(_ filter: SCContentFilter, size: PixelSize) async throws -> FrozenFrame {
        let cfg = SCStreamConfiguration()
        cfg.width = size.width
        cfg.height = size.height
        cfg.captureResolution = .best
        cfg.pixelFormat = kCVPixelFormatType_32BGRA
        cfg.showsCursor = false
        // HDR 内容由系统压到 SDR；colorSpaceName 不设 = 显示器自己的色彩空间
        cfg.captureDynamicRange = .SDR
        let buffer = try await SCScreenshotManager.captureSampleBuffer(contentFilter: filter, configuration: cfg)
        guard let px = buffer.imageBuffer, let frame = FrozenFrame(pixelBuffer: px), frame.size == size else {
            throw FreezeError.badPixels
        }
        return frame
    }

    /// SCK 偶尔会一直不回话（系统服务卡住）。到点就放弃，不能让调用方一直等
    static func withTimeout<T: Sendable>(_ limit: Duration, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        let once = OnceContinuation<T>()
        return try await withCheckedThrowingContinuation { c in
            once.set(c)
            Task.detached(priority: .userInitiated) {
                do { once.resume(.success(try await work())) } catch { once.resume(.failure(error)) }
            }
            Task.detached {
                try? await Task.sleep(for: limit)
                once.resume(.failure(FreezeError.timeout))
            }
        }
    }
}

/// 只会恢复一次的 continuation
final class OnceContinuation<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var c: CheckedContinuation<T, Error>?

    func set(_ c: CheckedContinuation<T, Error>) { lock.withLock { self.c = c } }

    func resume(_ r: Result<T, Error>) {
        let taken = lock.withLock { () -> CheckedContinuation<T, Error>? in
            defer { c = nil }
            return c
        }
        taken?.resume(with: r)
    }
}

/// 可截取内容的缓存。屏幕列表和「自己」在运行期间基本不变，缓存之后省掉一次系统往返
actor SharedContent {
    static let shared = SharedContent()

    struct Snapshot: @unchecked Sendable {
        var displays: [SCDisplay]
        var selfApp: SCRunningApplication?
        /// 自己在菜单栏上的图标：它属于菜单栏，排除浮窗时要留着，否则定住的瞬间图标会消失
        var statusItems: [SCWindow]

        func filter(display: SCDisplay, scope: ScreenFreezer.Scope) -> SCContentFilter {
            switch scope {
            case .everythingButSelf:
                return SCContentFilter(display: display, excludingApplications: selfApp.map { [$0] } ?? [], exceptingWindows: statusItems)
            case .onlySelf:
                return SCContentFilter(display: display, including: selfApp.map { [$0] } ?? [], exceptingWindows: [])
            }
        }
    }

    private var cached: Snapshot?

    /// `includesHidden`：连没显示的窗口一起列出来，慢一点，但浮窗收着时也能找到自己
    func get(fresh: Bool, includesHidden: Bool = false) async throws -> Snapshot {
        if !fresh, let cached { return cached }
        let c = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: !includesHidden)
        let pid = ProcessInfo.processInfo.processIdentifier
        let snap = Snapshot(
            displays: c.displays,
            selfApp: c.applications.first { $0.processID == pid },
            statusItems: c.windows.filter {
                $0.owningApplication?.processID == pid && $0.windowLayer == Int(CGWindowLevelForKey(.statusWindow))
            }
        )
        // 列表里没有自己（一个窗口都没开）时不能缓存：之后开了浮窗就会被拍进去
        if snap.selfApp != nil { cached = snap }
        return snap
    }

    func invalidate() { cached = nil }
}
