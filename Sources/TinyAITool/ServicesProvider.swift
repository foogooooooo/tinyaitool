import AppKit
import Foundation

final class ServicesProvider: NSObject {
    var onReceiveContext: ((CapturedContext) -> Void)?

    @objc func askWithSelection(
        _ pboard: NSPasteboard,
        userData: String?,
        error: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        handle(pboard: pboard, autoCommandId: nil)
    }

    @objc func translateSelection(
        _ pboard: NSPasteboard,
        userData: String?,
        error: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        handle(pboard: pboard, autoCommandId: "translate")
    }

    private func handle(pboard: NSPasteboard, autoCommandId: String?) {
        let sourceApp = NSWorkspace.shared.frontmostApplication?.localizedName

        if let str = pboard.string(forType: .string), !str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let ctx = CapturedContext(
                text: str,
                imageBase64: nil,
                imageMimeType: nil,
                sourceApp: sourceApp,
                autoCommandId: autoCommandId
            )
            DispatchQueue.main.async {
                self.onReceiveContext?(ctx)
            }
            return
        }

        if let png = pboard.data(forType: .png) {
            let scaled = SelectionCapture.downscalePNGDataIfNeeded(png) ?? png
            let ctx = CapturedContext(
                text: nil,
                imageBase64: scaled.base64EncodedString(),
                imageMimeType: "image/png",
                sourceApp: sourceApp,
                autoCommandId: autoCommandId
            )
            DispatchQueue.main.async {
                self.onReceiveContext?(ctx)
            }
            return
        }

        if let tiff = pboard.data(forType: .tiff), let png = SelectionCapture.convertTIFFToPNG(tiff) {
            let scaled = SelectionCapture.downscalePNGDataIfNeeded(png) ?? png
            let ctx = CapturedContext(
                text: nil,
                imageBase64: scaled.base64EncodedString(),
                imageMimeType: "image/png",
                sourceApp: sourceApp,
                autoCommandId: autoCommandId
            )
            DispatchQueue.main.async {
                self.onReceiveContext?(ctx)
            }
        }
    }
}
