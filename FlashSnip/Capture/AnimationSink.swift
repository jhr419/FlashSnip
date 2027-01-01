import Foundation
import CoreVideo
import CoreMedia
import CWebP
import zlib
import Darwin

nonisolated protocol AnimationFrameSink:AnyObject {
    func addFrame(_ buffer:CVPixelBuffer,at presentationTime:CMTime) throws
    func finish(at endTime:CMTime) throws
}
extension GIFEncoder:AnimationFrameSink {}

/// One worker per output. Keep only the pending compressed frame and patch the container
/// length/count after the last write. The time base of both containers is milliseconds.
nonisolated final class AnimationSink:AnimationFrameSink {
    enum Problem:LocalizedError {
        case invalid,tooLarge,timing,compression
        var errorDescription:String?{
            switch self{
            case .invalid:return "无法读取动图帧。"
            case .tooLarge:return "动图超出格式的最大尺寸或文件大小。请缩短录制，或降低导出分辨率。"
            case .timing:return "录制的帧时间无效。"
            case .compression:return "动图帧编码失败。"
            }
        }
    }
    let url:URL
    let web:Bool
    let file:FileHandle
    let quality:VideoQuality
    var completed=false
    private var width=0,height=0,frameCount=0,serial=0,stamp=0,lastTick = -1
    private var previous:Data?
    init(url:URL,web:Bool,quality:VideoQuality) throws {
        self.url=url; self.web=web;self.quality=quality
        guard url.isFileURL else{throw CocoaError(.fileWriteInvalidFileName)}
        let fd=url.withUnsafeFileSystemRepresentation{p in p.map{Darwin.open($0,O_WRONLY|O_CREAT|O_EXCL|O_CLOEXEC,S_IRUSR|S_IWUSR)} ?? -1}
        guard fd>=0 else{throw NSError(domain:NSPOSIXErrorDomain,code:Int(errno))}
        file=FileHandle(fileDescriptor:fd,closeOnDealloc:true)
    }
    deinit { if !completed {try? file.close();try? FileManager.default.removeItem(at:url)} }
    func addFrame(_ buffer:CVPixelBuffer,at t:CMTime)throws{
        let w=CVPixelBufferGetWidth(buffer),h=CVPixelBufferGetHeight(buffer),stride=CVPixelBufferGetBytesPerRow(buffer)
        guard !completed,CVPixelBufferGetPixelFormatType(buffer)==kCVPixelFormatType_32BGRA,w>0,h>0,stride>=4*w else{throw Problem.invalid}
        guard w<=100000,h<=100000,w*h<=100_000_000,(!web || max(w,h)<=16383) else{throw Problem.tooLarge}
        guard t.isNumeric,t.seconds>=0,t.seconds<1e10 else{throw Problem.timing}
        let tick=Int((t.seconds*1000).rounded())
        guard tick>=lastTick else{throw Problem.timing}
        if tick==lastTick{return}
        lastTick=tick
        if width==0 {width=w;height=h;try header()}
        guard w==width,h==height else{throw Problem.invalid}
        guard CVPixelBufferLockBaseAddress(buffer,.readOnly)==kCVReturnSuccess else{throw Problem.invalid}
        defer {CVPixelBufferUnlockBaseAddress(buffer,.readOnly)}
        guard let addr=CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to:UInt8.self) else {throw Problem.invalid}
        let data=try web ? webPicture(addr,stride):pngPicture(addr,stride)
        if let previous {
            if data==previous {return}
            try flush(previous,hold:max(1,tick-stamp))
            stamp=tick
        }
        previous=data
    }
    func finish(at end:CMTime)throws{
        guard !completed,let previous,end.isNumeric,end.seconds>0,end.seconds<1e10 else{throw Problem.invalid}
        let tick=Int((end.seconds*1000).rounded())
        guard tick>=lastTick else{throw Problem.timing}
        try flush(previous,hold:max(1,tick-stamp))
        if web{
            let size=try file.offset()
            guard size<0xfffffff0 else{throw Problem.tooLarge}
            try file.seek(toOffset:4)
            try write(le(Int(size)-8))
        }else{
            try pngChunk("IEND",Data())
            try file.seek(toOffset:33)
            try pngChunk("acTL",be(frameCount)+be(0))
        }
        try file.synchronize()
        try file.close()
        completed=true
    }
    private func write(_ bytes:Data)throws{try file.write(contentsOf:bytes)}
    private func le(_ n:Int,_ count:Int=4)->Data{Data((0..<count).map{UInt8(truncatingIfNeeded:n>>($0*8))})}
    private func be(_ n:Int,_ count:Int=4)->Data{Data(le(n,count).reversed())}
    private func text(_ s:String)->Data{Data(s.utf8)}
    private func pngChunk(_ kind:String,_ payload:Data)throws{
        let tag=text(kind)
        let first=tag.withUnsafeBytes{crc32(0,$0.bindMemory(to:Bytef.self).baseAddress,4)}
        let crc=payload.isEmpty ? first:payload.withUnsafeBytes{crc32(first,$0.bindMemory(to:Bytef.self).baseAddress,uInt(payload.count))}
        try write(be(payload.count)+tag)
        if !payload.isEmpty {try write(payload)}
        try write(be(Int(crc)))
    }
    private func riffChunk(_ kind:String,_ bytes:Data)throws{
        try write(text(kind)+le(bytes.count))
        try write(bytes)
        if !bytes.count.isMultiple(of:2){try write(Data([0]))}
    }
    private func header()throws{
        if web{
            try write(text("RIFF")+le(0)+text("WEBP"))
            try riffChunk("VP8X",Data([2,0,0,0])+le(width-1,3)+le(height-1,3))
            try riffChunk("ANIM",Data([0,0,0,255,0,0]))
        }else{
            try write(Data([137,80,78,71,13,10,26,10]))
            try pngChunk("IHDR",be(width)+be(height)+Data([8,2,0,0,0]))
            try pngChunk("acTL",be(1)+be(0))
        }
    }
    private func flush(_ bytes:Data,hold:Int)throws{
        var remaining=hold
        while remaining>0{
            let length=min(remaining,web ? 0xffffff:65535)
            if web{
                let rect=le(0,3)+le(0,3)+le(width-1,3)+le(height-1,3)
                let body=rect+le(length,3)+Data([2])
                try write(text("ANMF")+le(bytes.count+body.count)+body)
                try write(bytes)
                if try file.offset()>0xfffffff0 {throw Problem.tooLarge}
            }else{
                let geometry=be(serial)+be(width)+be(height)+be(0)+be(0)
                try pngChunk("fcTL",geometry+be(length,2)+be(1000,2)+Data([0,0]))
                serial+=1
                if frameCount==0{try pngChunk("IDAT",bytes)}
                else{try pngChunk("fdAT",be(serial)+bytes);serial+=1}
            }
            frameCount+=1;remaining-=length
        }
    }
    private func webPicture(_ p:UnsafePointer<UInt8>,_ stride:Int)throws->Data{
        // Video is opaque. Drop the unused X byte before encoding, even if the
        // incoming BGRA buffer does not initialize its alpha channel.
        var bgr=Data(count:width*height*3)
        var dest:UnsafeMutablePointer<UInt8>?
        let length=bgr.withUnsafeMutableBytes{raw->Int in
            let out=raw.bindMemory(to:UInt8.self).baseAddress!
            for y in 0..<height {
                let input=p+y*stride,output=out+y*width*3
                for x in 0..<width{
                    output[x*3]=input[x*4];output[x*3+1]=input[x*4+1];output[x*3+2]=input[x*4+2]
                }
            }
            let w=Int32(width),h=Int32(height)
            if quality == .high {return WebPEncodeLosslessBGR(out,w,h,w*3,&dest)}
            return WebPEncodeBGR(out,w,h,w*3,quality == .low ? 54:84,&dest)
        }
        guard let dest else{throw Problem.compression}
        defer{WebPFree(dest)}
        guard length>20,memcmp(dest,"RIFF",4)==0,memcmp(dest+8,"WEBP",4)==0,
              memcmp(dest+12,"VP8 ",4)==0 || memcmp(dest+12,"VP8L",4)==0 else{throw Problem.compression}
        return Data(bytes:dest+12,count:length-12)
    }
    private func pngPicture(_ p:UnsafePointer<UInt8>,_ stride:Int)throws->Data{
        let row=width*3+1
        var pixels=Data(count:row*height)
        pixels.withUnsafeMutableBytes{raw in
            let out=raw.bindMemory(to:UInt8.self).baseAddress!
            for y in 0..<height{
                let input=p+y*stride,output=out+y*row
                output[0]=1
                var b:UInt8=0,g:UInt8=0,r:UInt8=0
                for x in 0..<width{
                    let i=x*4,j=x*3
                    output[j+1]=input[i+2] &- r;output[j+2]=input[i+1] &- g;output[j+3]=input[i] &- b
                    r=input[i+2];g=input[i+1];b=input[i]
                }
            }
        }
        let n=uLong(pixels.count)
        var length=compressBound(n)
        var compressed=Data(count:Int(length))
        let status=compressed.withUnsafeMutableBytes{d in
            pixels.withUnsafeBytes{s in
                compress2(d.bindMemory(to:Bytef.self).baseAddress,&length,s.bindMemory(to:Bytef.self).baseAddress,n,4)
            }
        }
        guard status==Z_OK else{throw Problem.compression}
        compressed.count=Int(length)
        return compressed
    }
}
