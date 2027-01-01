import AppKit
import Foundation
import UniformTypeIdentifiers

/// Add a Finder-readable file alongside the ordinary image flavours. The
/// file is unique per copy. It is not reused when the clipboard changes.
nonisolated enum ClipboardFile {
    static let key="loomClipboardFile"
    static let choices=["auto","png","jpeg","webp","bmp","avif","none"]
    static var current:String{UserDefaults.standard.string(forKey:key) ?? "auto"}
    static func containsTransparency(_ image:CGImage)->Bool{
        switch image.alphaInfo {
        case .none,.noneSkipFirst,.noneSkipLast: return false
        default:break
        }
        let w=image.width
        guard w>0,w<=100000 else{return true}
        let rows=max(1,min(image.height,1048576/w))
        guard let ctx=CGContext(data:nil,width:w,height:rows,bitsPerComponent:8,bytesPerRow:w*4,
                                space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue),
              let base=ctx.data?.assumingMemoryBound(to:UInt8.self) else{return true}
        ctx.setBlendMode(.copy);ctx.interpolationQuality = .none
        for y in stride(from:0,to:image.height,by:rows){
            let n=min(rows,image.height-y)
            guard let tile=image.cropping(to:.init(x:0,y:y,width:w,height:n)) else{return true}
            // Quartz draws from the lower-left, while the first memory row is
            // at the top. Clear the unused end of the last strip to opaque.
            if n<rows {ctx.setFillColor(gray:1,alpha:1);ctx.fill(CGRect(x:0,y:0,width:w,height:rows))}
            ctx.draw(tile,in:CGRect(x:0,y:0,width:w,height:n))
            for p in stride(from:3,to:w*rows*4,by:4) where base[p]<255{return true}
        }
        return false
    }
    static func make(_ prepared:ImageEncoder.PreparedImage,mode:String,png:Data,baseName:String,root:URL=TmpScratchDirectory.url) -> URL?{
        guard mode != "none",choices.contains(mode) else{return nil}
        var output=prepared
        if mode=="auto" {
            guard containsTransparency(prepared.image.pixels) else{return nil}
            output.format = .png
        }else{
            guard let format=ImageEncoder.Format(rawValue:mode),ImageEncoder.isFormatAvailable(format) else{return nil}
            output.format=format
        }
        output.extra=nil
        guard let bytes=output.format == .png ? png:output.encode(),!bytes.isEmpty else{return nil}
        let title=FilenameSanitizer.sanitize(baseName)
        let url=TmpScratchDirectory.makeURL(filename:(title.isEmpty ? "FlashSnip":title)+"."+output.format.fileExtension,in:root)
        do{try bytes.write(to:url,options:.withoutOverwriting);return url}catch{return nil}
    }
}
