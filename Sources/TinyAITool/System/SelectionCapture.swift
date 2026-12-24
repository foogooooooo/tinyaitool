import AppKit
import ApplicationServices
import Foundation

final class SelectionCapture {
    static let shared = SelectionCapture()

    private init() {}

    func captureSelectedContext(completion: @escaping (CapturedContext) -> Void) {
        let sourceApp = NSWorkspace.shared.frontmostApplication?.localizedName

        // 1. Try Accessibility API first (non-invasive, instant)
        if AXIsProcessTrusted(), let axText = readSelectedTextViaAX(), !axText.isEmpty {
            completion(CapturedContext(
                text: axText,
                sourceApp: sourceApp,
                autoCommandId: nil
            ))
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

    private func readSelectedTextViaAX() -> String? {
        let systemWide = AXUIElementCreateSystemWide()
        var focusedObj: AnyObject?
        guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedObj) == .success,
              let focusedObj
        else { return nil }

        let element = focusedObj as! AXUIElement
        var selectedObj: AnyObject?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &selectedObj) == .success,
              let selected = selectedObj as? String
        else { return nil }

        let trimmed = selected.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : selected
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
