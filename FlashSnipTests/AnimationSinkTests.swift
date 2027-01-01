import XCTest
import AVFoundation
import ImageIO

final class AnimationSinkTests:XCTestCase {
    private var dir:URL!
    override func setUpWithError() throws {
        dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
    }
    override func tearDownWithError() throws {try FileManager.default.removeItem(at:dir)}
    private func inspect(_ url:URL,width:Int,height:Int) throws->([Double],[Int]){
        let web=url.pathExtension=="webp"
        let src=try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL,nil))
        let tag=web ? kCGImagePropertyWebPDictionary:kCGImagePropertyPNGDictionary
        let meta=try XCTUnwrap(CGImageSourceCopyProperties(src,nil) as? [CFString:Any])
        let props=try XCTUnwrap(meta[tag] as? [CFString:Any])
        XCTAssertEqual(props[web ? kCGImagePropertyWebPLoopCount:kCGImagePropertyAPNGLoopCount] as? Int,0)
        var delays=[Double](),colors=[Int]()
        for i in 0..<CGImageSourceGetCount(src) {
            let values=try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(src,i,nil) as? [CFString:Any])
            let f=try XCTUnwrap(values[tag] as? [CFString:Any])
            let t=try XCTUnwrap(f[web ? kCGImagePropertyWebPUnclampedDelayTime:kCGImagePropertyAPNGUnclampedDelayTime] as? Double)
            delays.append(t)
            let cg=try XCTUnwrap(CGImageSourceCreateImageAtIndex(src,i,nil))
            XCTAssertEqual(cg.width,width);XCTAssertEqual(cg.height,height)
            let ctx=try XCTUnwrap(CGContext(data:nil,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.draw(cg,in:CGRect(x:0,y:0,width:1,height:1))
            let b=ctx.data!.assumingMemoryBound(to:UInt8.self)
            colors.append((0...2).max(by:{b[$0]<b[$1]})!)
        }
        return (delays,colors)
    }
    func testColorAndTimingWithPaddingAndStaticTail()throws{
        for (web,q) in [(false,VideoQuality.high),(true,.high),(true,.medium),(true,.low)] {
            let url=dir.appendingPathComponent(UUID().uuidString+(web ? ".webp":".png"))
            let encoder=try AnimationSink(url:url,web:web,quality:q)
            let buffer=try GIFTestMedia.pixels(color:0,width:37,height:19)
            for (i,c) in [0,0,1,2,2,2].enumerated(){
                GIFTestMedia.fill(buffer,color:c)
                try encoder.addFrame(buffer,at:CMTime(value:Int64(i),timescale:15))
            }
            try encoder.finish(at:CMTime(value:1,timescale:1))
            let (times,colors)=try inspect(url,width:37,height:19)
            XCTAssertEqual(colors,[0,1,2])
            XCTAssertEqual(times.reduce(0,+),1,accuracy:0.0011)
            XCTAssertEqual(times.last ?? 0,0.8,accuracy:0.0011)
        }
    }
    func testVideoCompositionTrimSpeedAndCancellation()async throws{
        let source=try await RecordingMediaFixture.mixedMovie(in:dir,pixelsForFrame:{i in try GIFTestMedia.pixels(color:i<30 ? 0:2,width:64,height:64)})
        let kept=VideoCuts.keptRanges(trimStart:0.2,trimEnd:1.8,cuts:[])
        let pieces=VideoSpeeds.pieces(keptRanges:kept,speeds:[VideoSpeedSegment(startTime:0.2,endTime:1.8,speedFactor:2)],freezes:[])
        let asset=try VideoCompositionBuilder.build(asset:AVAsset(url:source),pieces:pieces,includeAudio:false)
        for web in [false,true]{
            let url=dir.appendingPathComponent(web ? "clip.webp":"clip.png")
            let comp=try VideoCompositionRendering.scaleComposition(track:asset.videoTrack,renderSize:.init(width:48,height:48),duration:asset.composition.duration,frameDuration:CMTime(value:1,timescale:15))
            let req=GIFExporter.Request(asset:asset.composition,videoTrack:asset.videoTrack,composition:comp,timeRange:.init(start:.zero,duration:asset.composition.duration),outputURL:url,sourceLease:nil)
            try await GIFExporter.export(req)
            let (times,colors)=try inspect(url,width:48,height:48)
            XCTAssertEqual(times.reduce(0,+),0.8,accuracy:0.002)
            XCTAssertEqual(colors.first,0);XCTAssertEqual(colors.last,2)
            let original=try Data(contentsOf:url)
            let cancel=MediaExportCancellation()
            do{try await GIFExporter.export(req,cancellation:cancel,progress:{_ in cancel.cancel()});XCTFail("should cancel")}catch is CancellationError{}
            XCTAssertEqual(try Data(contentsOf:url),original)
        }
    }
    func testNoPartialOutputAndNoClobber()throws{
        let url=dir.appendingPathComponent("old.webp")
        try Data("original".utf8).write(to:url)
        XCTAssertThrowsError(try AnimationSink(url:url,web:true,quality:.high))
        XCTAssertEqual(try Data(contentsOf:url),Data("original".utf8))
        let other=dir.appendingPathComponent("partial.png")
        do{
            let sink=try AnimationSink(url:other,web:false,quality:.high)
            XCTAssertThrowsError(try sink.finish(at:.zero))
            try sink.addFrame(GIFTestMedia.pixels(color:1),at:CMTime(value:2,timescale:3))
            XCTAssertThrowsError(try sink.addFrame(GIFTestMedia.pixels(color:0),at:.zero))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath:other.path))
    }
}
