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

    private func handle(pboard: NSPasteboard, autoCommandId: String?) {
        let sourceApp = NSWorkspace.shared.frontmostApplication?.localizedName
        var ctx = CapturedContext(text: nil, sourceApp: sourceApp, autoCommandId: autoCommandId)
        if let str = pboard.string(forType: .string),
           !str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            ctx.text = str
        } else if let data = pboard.data(forType: .png) ?? pboard.data(forType: .tiff),
                  let image = ImageAttachment(imageData: data, source: sourceApp) {
            ctx.images = [image]
        }
        guard !ctx.isEmpty else { return }
        DispatchQueue.main.async { self.onReceiveContext?(ctx) }
    }
}
