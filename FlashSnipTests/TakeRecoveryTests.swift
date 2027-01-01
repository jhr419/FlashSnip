import Foundation
import XCTest

final class TakeRecoveryTests: XCTestCase {
    func testAbandonRequiresAnUnmodifiedCompletedCurrentSession() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let take = try RecordingSessionStore(filename: "Demo", root: root)
        try Data([1, 2, 3]).write(to: take.mediaURL)
        XCTAssertFalse(take.canRecycle(root: root))
        try take.update(status: "complete", error: nil)
        XCTAssertTrue(take.canRecycle(root: root))
        XCTAssertFalse(take.canRecycle(root: root.deletingLastPathComponent()))
        let unknown = take.directoryURL.appendingPathComponent("user.txt")
        try Data([0]).write(to: unknown)
        XCTAssertFalse(take.canRecycle(root: root))
        try FileManager.default.removeItem(at: unknown)
        try FileManager.default.createSymbolicLink(at: take.directoryURL.appendingPathComponent("camera.mp4"), withDestinationURL: take.mediaURL)
        XCTAssertFalse(take.canRecycle(root: root))
        XCTAssertEqual(try Data(contentsOf: take.mediaURL), Data([1, 2, 3]))
    }
}

import AVFoundation

extension TakeRecoveryTests {
    func testInterruptedMovieLoadsAndDamagedManifestsAreIgnored() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let take = try RecordingSessionStore(filename: "示例", root: root)
        let file = try await RecordingMediaFixture.mixedMovie(in: root)
        try FileManager.default.moveItem(at: file, to: take.mediaURL)
        let damaged = try RecordingSessionStore(filename: "损坏", root: root)
        try Data("broken".utf8).write(to: damaged.directoryURL.appendingPathComponent("session.plist"))
        let redirected = try RecordingSessionStore(filename: "指向其他文件", root: root)
        try FileManager.default.createSymbolicLink(at: redirected.mediaURL, withDestinationURL: take.mediaURL)
        let scanned = LocalTake.list(root: root)
        XCTAssertEqual(scanned.count, 1)
        let first = try XCTUnwrap(scanned.first)
        XCTAssertTrue(first.interrupted)
        let asset = AVURLAsset(url: first.file)
        let playable = try await asset.load(.isPlayable)
        XCTAssertTrue(playable)
        let duration = try await asset.load(.duration)
        XCTAssertEqual(duration.seconds, 2, accuracy: 0.04)
        try take.update(status: "complete", error: nil)
        XCTAssertFalse(try XCTUnwrap(LocalTake.list(root: root).first).interrupted)
    }
}

extension TakeRecoveryTests {
    /// Capture the real AVAssetWriter file before it gets a final index.
    private func unfinishedMovie(in root:URL,seconds:Int=34) async throws ->Data{
        let url=root.appendingPathComponent("active.mp4")
        let queue=DispatchQueue(label:"pinloom.tests.fragments")
        let writer=try MP4WriterSession.make(queue:queue,url:url,width:64,height:64,fps:30,recordSystemAudio:false,recordMicAudio:false)
        let samples=try (0..<16).map{try RecordingMediaFixture.pixels(red:UInt8(14*$0),green:120)}
        for frame in 0..<(seconds*30){
            let input=samples[frame%samples.count]
            let time=CMTime(value:3000+Int64(frame),timescale:30)
            let deadline=ProcessInfo.processInfo.systemUptime+4
            while !queue.sync(execute:{writer.handleFrame(pixelBuffer:input,presentationTime:time)}){
                guard ProcessInfo.processInfo.systemUptime<deadline else{throw CocoaError(.fileWriteUnknown)}
                try await Task.sleep(nanoseconds:1_000_000)
            }
        }
        let end=ProcessInfo.processInfo.systemUptime+4
        while ProcessInfo.processInfo.systemUptime<end{
            let boxes=try MP4Boxes.topLevel(url)
            if boxes.contains("moov") && (seconds<10 || boxes.filter({$0=="moof"}).count>=2){break}
            try await Task.sleep(nanoseconds:20_000_000)
        }
        let bytes=try Data(contentsOf:url)
        writer.requestStop(atSourceTime:.init(value:Int64(100+seconds),timescale:1))
        try await writer.finish()
        return bytes
    }
    func testRealTruncationBeforeFinalization()async throws{
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let take=try RecordingSessionStore(filename:"中断的样本",root:root)
        let bytes=try await unfinishedMovie(in:root)
        try bytes.write(to:take.mediaURL)
        var off=0,ends=[Int]()
        while off+8<=bytes.count{
            let type=String(decoding:bytes[off+4..<off+8],as:UTF8.self)
            var n=bytes[off..<off+4].reduce(0){$0*256+Int($1)}
            if n==1,off+16<=bytes.count{n=bytes[off+8..<off+16].reduce(0){$0*256+Int($1)}}
            if n<8 || n>bytes.count-off{break}
            off+=n
            if type=="mdat"{ends.append(off)}
        }
        XCTAssertGreaterThanOrEqual(ends.count,2)
        guard ends.count>=2 else{return}
        let damaged=bytes.prefix(ends.last!-21)
        try damaged.write(to:take.mediaURL,options:.atomic)
        let item=try XCTUnwrap(LocalTake.list(root:root).first)
        XCTAssertTrue(item.interrupted)
        let movie=AVURLAsset(url:item.file)
        let duration=try await movie.load(.duration)
        XCTAssertGreaterThan(duration.seconds,8)
        let generator=AVAssetImageGenerator(asset:movie)
        let frame=try await generator.image(at:CMTime(value:3,timescale:1))
        XCTAssertEqual(frame.image.width,64)
        let nearEnd=try await generator.image(at:CMTime(seconds:duration.seconds-0.2,preferredTimescale:600))
        XCTAssertEqual(nearEnd.image.height,64)
        XCTAssertEqual(try Data(contentsOf:item.file),Data(damaged))
    }
}

extension TakeRecoveryTests{
    func testInterruptedShortTakeGetsAnEarlyIndex()async throws{
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let take=try RecordingSessionStore(filename:"首个片段",root:root)
        let bytes=try await unfinishedMovie(in:root,seconds:7)
        try bytes.write(to:take.mediaURL)
        let item=try XCTUnwrap(LocalTake.list(root:root).first)
        let original=AVURLAsset(url:item.file)
        let time=try await original.load(.duration)
        print("Short take committed",time.seconds)
        XCTAssertTrue(item.interrupted)
        XCTAssertGreaterThanOrEqual(time.seconds,1.9)
        let image=try await AVAssetImageGenerator(asset:original).image(at:.init(value:1,timescale:1))
        XCTAssertEqual(image.image.width,64)
        XCTAssertEqual(try Data(contentsOf:item.file),bytes)
    }
}
