import CoreGraphics
import Foundation
import ScreenCaptureKit

public enum WindowPreview {
    public enum Failure: LocalizedError {
        case noAccess
        case windowGone

        public var errorDescription: String? {
            switch self {
            case .noAccess: "Previews need Screen Recording access."
            case .windowGone: "That window is no longer open."
            }
        }
    }

    public static func image(of id: CGWindowID, maxPixelWidth: Int) async throws -> CGImage {
        // Asking ScreenCaptureKit without access can raise a system prompt, so check first.
        guard CGPreflightScreenCaptureAccess() else { throw Failure.noAccess }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        guard let window = content.windows.first(where: { $0.windowID == id }) else { throw Failure.windowGone }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let size = filter.contentRect.size
        guard size.width > 0, size.height > 0 else { throw Failure.windowGone }
        let scale = min(CGFloat(filter.pointPixelScale), CGFloat(max(maxPixelWidth, 1)) / size.width)
        let configuration = SCStreamConfiguration()
        configuration.width = max(1, Int(size.width * scale))
        configuration.height = max(1, Int(size.height * scale))
        configuration.showsCursor = false
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }
}
