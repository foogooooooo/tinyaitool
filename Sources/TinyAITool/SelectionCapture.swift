import AppKit
import ApplicationServices
import Foundation

final class SelectionCapture {
    static let shared = SelectionCapture()

    private init() {}

    func permissionStatus() -> PermissionStatus {
        PermissionStatus(
            accessibility: AXIsProcessTrusted(),
            screenCapture: CGPreflightScreenCaptureAccess()
        )
    }

    func openSystemSettings(for kind: String) {
        let urlString: String
        switch kind {
        case "accessibility":
            urlString = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        case "screen":
            urlString = "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        default:
            urlString = "x-apple.systempreferences:com.apple.preference.security"
        }
        if let url = URL(string: urlString) {
            NSWorkspace.shared.open(url)
        }
    }

    func captureSelectedContext(completion: @escaping (CapturedContext) -> Void) {
        let sourceApp = NSWorkspace.shared.frontmostApplication?.localizedName

        // 1. Try Accessibility API first (non-invasive, instant)
        if AXIsProcessTrusted(), let axText = readSelectedTextViaAX(), !axText.isEmpty {
            completion(CapturedContext(
                text: axText,
                imageBase64: nil,
                imageMimeType: nil,
                sourceApp: sourceApp,
                autoCommandId: nil
            ))
            return
        }

        // 2. Fallback: safe ⌘C + clipboard restore (only if Accessibility is trusted so CGEventPost works)
        guard AXIsProcessTrusted() else {
            completion(CapturedContext(
                text: nil,
                imageBase64: nil,
                imageMimeType: nil,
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
            self.pollPasteboard(pb: pb, beforeCount: beforeCount, attempt: 0, maxAttempts: 12) { capturedText, imageBase64 in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                    self.restorePasteboard(pb, items: savedItems)
                }
                completion(CapturedContext(
                    text: capturedText,
                    imageBase64: imageBase64,
                    imageMimeType: imageBase64 != nil ? "image/png" : nil,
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
        completion: @escaping (String?, String?) -> Void
    ) {
        if pb.changeCount != beforeCount {
            if let str = pb.string(forType: .string), !str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                completion(str, nil)
                return
            }
            if let png = pb.data(forType: .png) {
                completion(nil, Self.downscalePNGDataIfNeeded(png)?.base64EncodedString())
                return
            }
            if let tiff = pb.data(forType: .tiff), let png = Self.convertTIFFToPNG(tiff) {
                completion(nil, Self.downscalePNGDataIfNeeded(png)?.base64EncodedString())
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

    // MARK: - Native Screenshot

    func captureScreenshot(beforeCapture: () -> Void, completion: @escaping (CapturedContext?) -> Void) {
        let sourceApp = NSWorkspace.shared.frontmostApplication?.localizedName
        beforeCapture()

        let tmpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("tinyai-shot-\(UUID().uuidString).png")

        DispatchQueue.global(qos: .userInitiated).async {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            proc.arguments = ["-i", "-x", tmpURL.path]

            do {
                try proc.run()
                proc.waitUntilExit()
            } catch {
                DispatchQueue.main.async { completion(nil) }
                return
            }

            guard proc.terminationStatus == 0,
                  FileManager.default.fileExists(atPath: tmpURL.path),
                  let rawData = try? Data(contentsOf: tmpURL)
            else {
                try? FileManager.default.removeItem(at: tmpURL)
                DispatchQueue.main.async { completion(nil) }
                return
            }

            try? FileManager.default.removeItem(at: tmpURL)
            let finalData = Self.downscalePNGDataIfNeeded(rawData) ?? rawData
            let ctx = CapturedContext(
                text: nil,
                imageBase64: finalData.base64EncodedString(),
                imageMimeType: "image/png",
                sourceApp: sourceApp,
                autoCommandId: nil
            )
            DispatchQueue.main.async { completion(ctx) }
        }
    }

    // MARK: - Image Utilities

    static func convertTIFFToPNG(_ tiffData: Data) -> Data? {
        guard let rep = NSBitmapImageRep(data: tiffData) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    static func downscalePNGDataIfNeeded(_ data: Data, maxEdge: CGFloat = 1920) -> Data? {
        guard let image = NSImage(data: data) else { return data }
        guard let rep = image.representations.first else { return data }
        let width = CGFloat(rep.pixelsWide > 0 ? rep.pixelsWide : Int(image.size.width))
        let height = CGFloat(rep.pixelsHigh > 0 ? rep.pixelsHigh : Int(image.size.height))
        let currentMax = max(width, height)
        if currentMax <= maxEdge || currentMax == 0 {
            return data
        }
        let scale = maxEdge / currentMax
        let targetW = max(1, Int(round(width * scale)))
        let targetH = max(1, Int(round(height * scale)))

        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: targetW,
            pixelsHigh: targetH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return data }

        bitmap.size = NSSize(width: targetW, height: targetH)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(in: NSRect(x: 0, y: 0, width: targetW, height: targetH))
        NSGraphicsContext.restoreGraphicsState()

        return bitmap.representation(using: .png, properties: [:]) ?? data
    }
}
