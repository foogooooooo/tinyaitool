import AppKit
import ApplicationServices
import Foundation

@MainActor
final class SelectionCapture {
    static let shared = SelectionCapture()

    private init() {}

    func captureSelectedContext(completion: @escaping (CapturedContext) -> Void) {
        let sourceApp = NSWorkspace.shared.frontmostApplication?.localizedName

        // 1. Try Accessibility API first (non-invasive, instant)
        if AXIsProcessTrusted(), let (axText, rect) = readSelectionViaAX() {
            completion(CapturedContext(text: axText, sourceApp: sourceApp, anchorRect: rect))
            return
        }

        // 2. Fallback: safe ⌘C + clipboard restore (only if Accessibility is trusted so CGEventPost works)
        guard AXIsProcessTrusted() else {
            completion(CapturedContext(
                text: nil,
                sourceApp: sourceApp,
                autoCommandId: nil
            ))
            return
        }

        captureViaSafeCopy(sourceApp: sourceApp, completion: completion)
    }

    private func readSelectionViaAX() -> (String, CGRect?)? {
        let systemWide = AXUIElementCreateSystemWide()
        // 对方 App 卡住时别跟着卡
        AXUIElementSetMessagingTimeout(systemWide, 0.35)
        var focused: AnyObject?
        guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID()
        else { return nil }
        let element = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.35)

        var selected: AnyObject?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &selected) == .success,
              let text = selected as? String, !text.trimmed.isEmpty
        else { return nil }
        return (text, selectionRect(of: element))
    }

    /// 选中文字在屏幕上的位置（Cocoa 坐标）；很多 App 给不出来或给错，对不上光标就不用
    private func selectionRect(of element: AXUIElement) -> CGRect? {
        var range: AnyObject?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &range) == .success, let range else { return nil }
        var bounds: AnyObject?
        guard AXUIElementCopyParameterizedAttributeValue(element, kAXBoundsForRangeParameterizedAttribute as CFString, range, &bounds) == .success,
              let bounds, CFGetTypeID(bounds) == AXValueGetTypeID()
        else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(bounds as! AXValue, .cgRect, &rect) else { return nil }
        return Self.usableAnchor(axRect: rect, primaryHeight: NSScreen.screens.first?.frame.height ?? 0, mouse: NSEvent.mouseLocation)
    }

    /// AX 用左上角原点；换成 Cocoa 坐标，并丢掉明显不对的结果
    nonisolated static func usableAnchor(axRect r: CGRect, primaryHeight: CGFloat, mouse: CGPoint) -> CGRect? {
        guard r.width > 0, r.height > 0, r.height < 600, r.width.isFinite, r.height.isFinite else { return nil }
        let rect = CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
        return rect.insetBy(dx: -260, dy: -260).contains(mouse) ? rect : nil
    }

    private func captureViaSafeCopy(sourceApp: String?, completion: @escaping (CapturedContext) -> Void) {
        let pb = NSPasteboard.general
        let savedItems = snapshotPasteboard(pb)
        let beforeCount = pb.changeCount

        // Small delay so the user's hotkey modifier keys (e.g. Option) settle before posting ⌘C
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
            self.postCommandC()
            self.pollPasteboard(pb: pb, beforeCount: beforeCount, attempt: 0, maxAttempts: 12) { capturedText, image in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                    self.restorePasteboard(pb, items: savedItems)
                }
                completion(CapturedContext(
                    text: capturedText,
                    images: image.flatMap { ImageAttachment(imageData: $0, source: sourceApp) }.map { [$0] } ?? [],
                    sourceApp: sourceApp,
                    autoCommandId: nil
                ))
            }
        }
    }

    private func pollPasteboard(
        pb: NSPasteboard,
        beforeCount: Int,
        attempt: Int,
        maxAttempts: Int,
        completion: @escaping (String?, Data?) -> Void
    ) {
        if pb.changeCount != beforeCount {
            if let str = pb.string(forType: .string), !str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                completion(str, nil)
                return
            }
            if let png = pb.data(forType: .png) {
                completion(nil, png)
                return
            }
            if let tiff = pb.data(forType: .tiff), let png = Self.convertTIFFToPNG(tiff) {
                completion(nil, png)
                return
            }
            completion(nil, nil)
            return
        }

        if attempt >= maxAttempts {
            completion(nil, nil)
            return
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.025) {
            self.pollPasteboard(pb: pb, beforeCount: beforeCount, attempt: attempt + 1, maxAttempts: maxAttempts, completion: completion)
        }
    }

    private func postCommandC() {
        guard let src = CGEventSource(stateID: .hidSystemState),
              let down = CGEvent(keyboardEventSource: src, virtualKey: 8, keyDown: true),
              let up = CGEvent(keyboardEventSource: src, virtualKey: 8, keyDown: false)
        else { return }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    private func snapshotPasteboard(_ pb: NSPasteboard) -> [[(NSPasteboard.PasteboardType, Data)]] {
        guard let items = pb.pasteboardItems else { return [] }
        return items.map { item in
            item.types.compactMap { type in
                guard let data = item.data(forType: type) else { return nil }
                return (type, data)
            }
        }
    }

    private func restorePasteboard(_ pb: NSPasteboard, items: [[(NSPasteboard.PasteboardType, Data)]]) {
        pb.clearContents()
        guard !items.isEmpty else { return }
        let pbItems: [NSPasteboardItem] = items.map { entries in
            let item = NSPasteboardItem()
            for (type, data) in entries {
                item.setData(data, forType: type)
            }
            return item
        }
        pb.writeObjects(pbItems)
    }

    static func convertTIFFToPNG(_ tiffData: Data) -> Data? {
        guard let rep = NSBitmapImageRep(data: tiffData) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }
}
