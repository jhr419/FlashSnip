#if DEBUG
import AppKit
import AVFoundation
import CoreGraphics
import CoreImage

extension LoomQA {
    static func snapshot(_ view: NSView, named name: String) throws {
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw StudioError(name) }
        view.cacheDisplay(in: view.bounds, to: rep)
        try save(name + ".png", rep.representation(using: .png, properties: [:]))
    }

    static func synthVideo() async throws -> RecordingSessionStore {
        let session = try RecordingSessionStore(filename: "FlashSnip · 示例录制")
        let size = CGSize(width: 800, height: 480)
        let queue = DispatchQueue(label: "local.pinloom.video-ui-qa")
        let movie = try MP4WriterSession.make(queue: queue, url: session.mediaURL, width: 800, height: 480, fps: 24,
                                              recordSystemAudio: false, recordMicAudio: false)
        let log = try CursorTelemetryWriter(url: session.directoryURL.appendingPathComponent(CursorTelemetry.filename),
            header: .init(sourcePointSize: size, pixelSize: size, frameRate: 24, cursorHiddenInVideo: true, overlaysInTelemetry: true))
        log.append(.start(time: 100))
        let pic = overlayFixture().loomCG!
        var pixelBuffer: CVPixelBuffer?
        guard CVPixelBufferCreate(nil, 800, 480, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary,
                                  &pixelBuffer) == kCVReturnSuccess, let buffer = pixelBuffer else { throw StudioError("像素缓冲") }
        CIContext().render(CIImage(cgImage: pic).transformed(by: .init(scaleX: 800 / CGFloat(pic.width), y: 480 / CGFloat(pic.height))), to: buffer)
        for i in 0..<72 {
            let time = CMTime(value: Int64(2400 + i), timescale: 24)
            let x = Float(0.25 + 0.45 * (Double(i) / 72))
            log.append(.move(time: time.seconds, x: x, y: 0.45))
            if i == 12 || i == 26 {
                log.append(.button(time: time.seconds, button: i == 12 ? .right : .scrollDown, down: true, x: x, y: 0.45))
                log.append(.button(time: time.seconds + 0.01, button: i == 12 ? .right : .scrollDown, down: false, x: x, y: 0.45))
            }
            if i == 19 { log.append(.key(time: time.seconds, down: true, keyCode: 8, modifiers: KeystrokeTimeline.commandMask, characters: "c")) }
            let deadline = Date().addingTimeInterval(3)
            while !queue.sync(execute: { movie.handleFrame(pixelBuffer: buffer, presentationTime: time) }) {
                guard Date() < deadline else { throw StudioError("写入超时") }
                try await Task.sleep(for: .milliseconds(5))
            }
        }
        log.close()
        movie.requestStop(atSourceTime: CMTime(value: 103, timescale: 1))
        try await movie.finish()
        try session.update(status: "complete", error: nil)
        return session
    }

    static func testVideo() async throws {
        let session = try await synthVideo()
        let source = try VideoSourceSnapshot.prepare(url: session.mediaURL, deleteOnClose: false)
        let prepared = try await PreparedVideoSource.load(source)
        let controller = VideoEditorWindowController(window: nil)
        guard controller.qaOpen(prepared), let window = controller.window, let content = window.contentView,
              let doc = controller.editorDocument else { throw StudioError("打开剪辑器") }
        defer { window.close() }
        check(doc.hasPointerData && doc.hasKeystrokes && doc.recording?.clicks.last?.button == .scrollDown, "回放读取合成的鼠标、按键和滚轮图层")
        doc.edit([.render,.timing,.segments]) { p in
            p.look.frame.enabled = true
            p.look.progress.visible = true
            p.look.progress.kind = .countdown
            p.look.progress.foreground = .white
            p.look.keystrokes.customColors = true
            p.trimStart = 0.25; p.trimEnd = 2.75
            p.speeds = [VideoSpeedSegment(startTime: 1.25, endTime: 2.25, speedFactor: 2)]
            p.captions = [VideoCaptionSegment(startTime: 0.4, endTime: 2.0, text: "本地剪辑示例")]
        }
        let hud = RecordingHUDPanel()
        hud.alphaValue = 0
        hud.setFrameOrigin(.init(x: -12000, y: -12000)); hud.update(elapsedSeconds: 3703)
        hud.animationBehavior = .none;hud.orderBack(nil)
        try snapshot(hud.contentView!, named: "record-hud"); hud.close()
        for i in 0...2 {
            try await render(MoviePreferences(tab: i), size: .init(width: 661, height: 558), name: "movie-prefs-\(i)")
        }
        try await render(TakeLibrary(), size: .init(width: 740, height: 520), name: "takes")
        controller.playback.seek(toSource: 1.3)
        try await Task.sleep(for: .milliseconds(500))
        let item = controller.playback.player.currentItem
        check(item?.status == .readyToPlay && abs((item?.currentTime().seconds ?? 0) - 1.275) < 0.1,
              "AVPlayer 预览就绪且可跳转到局部变速片段")
        check(controller.probeSnapshot(to: root.appendingPathComponent("movie-player.png")), "读取合成视频预览帧")
        for section in [VideoInspectorView.Section.sound, .keystrokes, .cursor, .background] {
            controller.qaInspector(section)
            try await Task.sleep(for: .milliseconds(250))
            try snapshot(content, named: "movie-\(section.rawValue)")
        }
        for format in VideoExportSettings.Format.allCases {
            var settings = VideoExportSettings()
            settings.format = format
            settings.quality = .medium; settings.gifFPS = 16
            let panel = VideoExportPanel(settings: settings, controller: controller)
            let host = NSWindow(contentRect: NSRect(origin: .zero, size: panel.fittingSize), styleMask: [.borderless], backing: .buffered, defer: false)
            host.isReleasedWhenClosed = false; host.alphaValue = 0; host.backgroundColor = VideoEditorStyle.panel
            host.appearance = NSAppearance(named: .darkAqua)
            panel.wantsLayer = true
            panel.layer?.backgroundColor = VideoEditorStyle.panel.cgColor
            host.contentView = panel
            host.setFrameOrigin(.init(x: -12000, y: -12000)); host.animationBehavior = .none;host.orderBack(nil)
            try await Task.sleep(for: .milliseconds(100))
            try snapshot(panel, named: "deliver-" + format.suffix); host.close()
            let file = root.appendingPathComponent("edited." + format.suffix)
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
            if format == .mp4 {
                let job = try controller.exporter.mp4Job(settings, outputURL: file)
                try await job.export(to: file)
                let asset = AVURLAsset(url: file)
                let duration = try await asset.load(.duration).seconds
                check(abs(duration - 2) < 0.06, "MP4 裁剪及局部变速，时长 \(duration)")
                let render = AVAssetImageGenerator(asset: asset)
                let still = try await render.image(at: CMTime(value: 1, timescale: 1))
                try save("movie-decoded.png", NSBitmapImageRep(cgImage: still.image).representation(using: .png, properties: [:]))
            } else {
                let request = try controller.exporter.gifRequest(settings, outputURL: file)
                try await GIFExporter.export(request)
                if let images = CGImageSourceCreateWithURL(file as CFURL, nil) {
                    let frames = CGImageSourceGetCount(images)
                    check(frames > 4 && CGImageSourceCreateImageAtIndex(images,frames - 1,nil) != nil, "\(format.title) 合成动图 \(frames) 帧")
                } else { check(false, format.title + " 解码") }
            }
        }
    }
}
#endif
