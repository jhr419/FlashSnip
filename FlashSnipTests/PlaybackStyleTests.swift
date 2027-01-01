import CoreImage
import XCTest

final class PlaybackStyleTests: XCTestCase {
    func testProgressCountsKeptFramesNotCutOutTime() throws {
        var style = PlaybackProgress()
        style.visible = true
        style.foreground = VideoRGBA(1, 0, 0)
        style.background = VideoRGBA(0, 0, 1)
        let meter = PlaybackMeter(style, from: 5, to: 12)
        let map = VideoTimelineMapping(entries: [
            .init(compStart: 0, compEnd: 5, sourceStart: 0, factor: 1),
            .init(compStart: 5, compEnd: 7, sourceStart: 5, factor: 2),
            .init(compStart: 7, compEnd: 8, sourceStart: 11, factor: 1),
            .init(compStart: 8, compEnd: 9, sourceStart: 12, factor: 0)
        ])
        XCTAssertEqual(meter.position(7, map).0, 2)
        XCTAssertEqual(meter.position(7, map).1, 4)
        let source = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 100, height: 100))
        let frame = meter.draw(on: source, at: 7, map: map)
        let context = CIContext()
        func color(_ x:Int, _ y:Int) -> [UInt8] {
            var pixel = [UInt8](repeating: 0, count: 4)
            context.render(frame, toBitmap: &pixel, rowBytes: 4, bounds: .init(x: x, y: y, width: 1, height: 1),
                           format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            return pixel
        }
        XCTAssertEqual(color(49, 0), [255, 0, 0, 255])
        XCTAssertEqual(color(50, 0), [0, 0, 255, 255])
        XCTAssertEqual(color(2, 50), [0, 0, 0, 255])
        XCTAssertEqual(PlaybackMeter.clock(3625), "1:00:25")
        XCTAssertEqual(PlaybackMeter.clock(33), "00:33")
    }
    @MainActor
    func testCopySavesLookAndMixerWhileOldProjectsRetainDefaults() throws {
        let old = Data(#"{"sourceDuration":100,"look":{}}"#.utf8)
        let p = try XCTUnwrap(VideoProject.decode(old))
        XCTAssertFalse(p.hasEdits)
        p.look.progress.visible = true
        p.look.progress.kind = .countdown
        p.mix[1].gain = 0.63
        p.mix[0].muted = true
        XCTAssertTrue(p.hasEdits)
        let copy = try XCTUnwrap(p.copy())
        XCTAssertEqual(copy.look.progress, p.look.progress)
        XCTAssertEqual(copy.mix, p.mix)
        XCTAssertEqual(copy.mix.levels(2), [0, 0.63])
    }
}

extension PlaybackStyleTests {
    func testInputDisplayRequiresPermissionAndRespectsChosenTypes() {
        XCTAssertFalse(KeystrokeOverlay.permits(flags: [], showAll: false, secure: false))
        XCTAssertFalse(KeystrokeOverlay.permits(flags: [.shift], showAll: false, secure: false))
        XCTAssertTrue(KeystrokeOverlay.permits(flags: [.command], showAll: false, secure: false))
        XCTAssertFalse(KeystrokeOverlay.permits(flags: [.command], showAll: true, secure: true))
        let input: [CursorRecording.Key] = [
            .init(time: 0.2, keyCode: UInt16.max, modifiers: 0, characters: "⌘"),
            .init(time: 0.3, keyCode: 8, modifiers: KeystrokeTimeline.commandMask, characters: "c"),
            .init(time: 0.6, keyCode: 0, modifiers: 0, characters: "a"),
            .init(time: 0.8, keyCode: 1, modifiers: 0, characters: "b"),
            .init(time: 1.1, keyCode: 53, modifiers: 0, characters: "⎋")
        ]
        var style = VideoKeystrokeStyle()
        style.modifiers = false; style.special = false; style.characters = false
        XCTAssertEqual(KeystrokeTimeline.labels(from: input, style: style).map(\.text), ["⌘ C"])
        style.combinations = false; style.characters = true
        XCTAssertEqual(KeystrokeTimeline.labels(from: input, style: style).map(\.text), ["a", "ab"])
        style.joinLimit = 1; style.history = 2
        XCTAssertEqual(KeystrokeTimeline.labels(from: input, style: style).last?.text, "a   ·   b")
        var pointer = VideoCursorStyle()
        pointer.showWheel = false; pointer.showLeft = false
        XCTAssertFalse(pointer.shows(.scrollUp)); XCTAssertFalse(pointer.shows(.scrollDown))
        XCTAssertFalse(pointer.shows(.left)); XCTAssertTrue(pointer.shows(.right)); XCTAssertTrue(pointer.shows(.other))
    }
    @MainActor
    func testGlobalRateCompoundsWithTrimAndLocalSpeed() throws {
        let p = VideoProject(sourceDuration: 3, look: .init())
        p.trimStart = 0.25; p.trimEnd = 2.75
        p.speeds = [.init(startTime: 1.25, endTime: 2.25, speedFactor: 2)]
        p.playbackRate = 0.2
        XCTAssertEqual(VideoRenderPlanner.outputDuration(project: p), 10, accuracy: 0.0001)
        p.playbackRate = 2
        XCTAssertEqual(VideoRenderPlanner.outputDuration(project: p), 1, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(p.copy()).playbackRate, 2)
    }
}
