import AppKit
import ScreenCaptureKit

/// A reusable sampling plan. Each display is mapped into the same logical
/// coordinate space, including screens above or left of the primary display.
final class RegionSampler {
    struct Part {
        let filter: SCContentFilter
        let configuration: SCStreamConfiguration
        let target: CGRect
    }
    let size: CGSize
    let parts: [Part]

    private init(size: CGSize, parts: [Part]) { self.size = size; self.parts = parts }

    static func make(rect: CGRect, scale: CGFloat, excluding windowIDs: [CGWindowID] = [],
                     excludeSelf: Bool = true) async -> RegionSampler? {
        guard rect.width > 0, rect.height > 0, scale > 0, rect.width * rect.height * scale * scale <= 100_000_000,
              let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) else { return nil }
        let me = content.applications.filter { $0.processID == getpid() }
        var plans: [Part] = []
        for screen in NSScreen.screens {
            let source = screen.frame.intersection(rect)
            guard source.width > 0, source.height > 0,
                  let id = screen.deviceDescription[.init("NSScreenNumber")] as? CGDirectDisplayID,
                  let display = content.displays.first(where: { $0.displayID == id }) else { continue }
            let filter: SCContentFilter
            if excludeSelf, !me.isEmpty {
                filter = SCContentFilter(display: display, excludingApplications: me, exceptingWindows: [])
            } else {
                filter = SCContentFilter(display: display, excludingWindows: content.windows.filter { windowIDs.contains($0.windowID) })
            }
            let config = SCStreamConfiguration()
            config.sourceRect = CGRect(x: source.minX - screen.frame.minX, y: screen.frame.maxY - source.maxY,
                                       width: source.width, height: source.height)
            config.width = max(1, Int((source.width * scale).rounded()))
            config.height = max(1, Int((source.height * scale).rounded()))
            config.showsCursor = false
            config.captureResolution = .best
            config.scalesToFit = true
            let target = CGRect(x: ((source.minX - rect.minX) * scale).rounded(), y: ((source.minY - rect.minY) * scale).rounded(),
                                width: CGFloat(config.width), height: CGFloat(config.height))
            plans.append(Part(filter: filter, configuration: config, target: target))
        }
        guard !plans.isEmpty else { return nil }
        return RegionSampler(size: CGSize(width: (rect.width * scale).rounded(), height: (rect.height * scale).rounded()), parts: plans)
    }

    func capture() async -> CGImage? {
        if parts.count == 1, let p = parts.first, p.target == CGRect(origin: .zero, size: size) {
            return try? await SCScreenshotManager.captureImage(contentFilter: p.filter, configuration: p.configuration)
        }
        guard let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        for p in parts {
            guard let cg = try? await SCScreenshotManager.captureImage(contentFilter: p.filter, configuration: p.configuration) else { return nil }
            ctx.draw(cg, in: p.target)
        }
        return ctx.makeImage()
    }
}
