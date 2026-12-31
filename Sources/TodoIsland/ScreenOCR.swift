import AppKit
import ScreenCaptureKit
import Vision

/// Captures a sampled front window and runs Vision text recognition on it.
/// Text stays in memory only; nothing is written to disk.
enum ScreenOCR {
    private static let maxLines = 40
    private static let maxCaptureWidth = 1600.0

    static func recognizeWindow(
        _ windowID: CGWindowID,
        pid: pid_t,
        isAppFrontmost: @MainActor @Sendable () -> Bool
    ) async -> [String]? {
        guard !Task.isCancelled, await isAppFrontmost(), Permissions.isScreenCaptureGranted else { return nil }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            guard !Task.isCancelled, let window = content.windows.first(where: { $0.windowID == windowID }),
                  window.frame.width > 0, window.frame.height > 0,
                  frontWindowID(pid: pid) == windowID,
                  await isAppFrontmost() else { return nil }
            let filter = SCContentFilter(desktopIndependentWindow: window)
            let config = SCStreamConfiguration()
            let scale = min(1, maxCaptureWidth / max(window.frame.width, 1)) * 2
            config.width = Int(window.frame.width * scale)
            config.height = Int(window.frame.height * scale)
            config.showsCursor = false
            try Task.checkCancellation()
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            try Task.checkCancellation()
            let lines = try recognize(image)
            guard !Task.isCancelled, frontWindowID(pid: pid) == windowID else { return nil }
            return lines
        } catch {
            return nil
        }
    }

    /// CGWindowList is ordered front-to-back, so the first normal-layer window of the pid is the front one.
    static func frontWindowID(pid: pid_t) -> CGWindowID? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] else { return nil }
        for info in list {
            guard (info[kCGWindowOwnerPID as String] as? pid_t) == pid,
                  (info[kCGWindowLayer as String] as? Int) == 0,
                  let bounds = info[kCGWindowBounds as String] as? [String: CGFloat],
                  (bounds["Width"] ?? 0) > 120, (bounds["Height"] ?? 0) > 80,
                  let id = info[kCGWindowNumber as String] as? CGWindowID else { continue }
            return id
        }
        return nil
    }

    private static func recognize(_ image: CGImage) throws -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate  // .fast has no Chinese support
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = false
        request.minimumTextHeight = 0.012
        try VNImageRequestHandler(cgImage: image).perform([request])
        let observations = (request.results ?? []).filter { $0.confidence >= 0.4 }
        // Reading order: top-to-bottom (Vision's y axis points up), then left-to-right.
        let sorted = observations.sorted {
            abs($0.boundingBox.midY - $1.boundingBox.midY) > 0.01
                ? $0.boundingBox.midY > $1.boundingBox.midY
                : $0.boundingBox.minX < $1.boundingBox.minX
        }
        return sorted
            .compactMap { $0.topCandidates(1).first?.string.trimmingCharacters(in: .whitespaces) }
            .filter { $0.count >= 2 }
            .prefix(maxLines)
            .map { $0 }
    }
}
