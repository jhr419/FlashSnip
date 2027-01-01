import AppKit
import UniformTypeIdentifiers
import CPage
import Darwin

/// The private file has no path after creation. Abandoning a session, cancelling
/// an export or quitting closes the last descriptor and frees the temporary data.
nonisolated final class ScrollSpool:@unchecked Sendable {
    let width:Int
    let handle:FileHandle
    private(set) var rows=0
    init(width:Int)throws{
        guard width>0,width<=100000 else{throw CocoaError(.fileWriteUnknown)}
        self.width=width
        let location=FileManager.default.temporaryDirectory.appendingPathComponent("page-"+UUID().uuidString)
        let fd=location.withUnsafeFileSystemRepresentation{ptr in ptr.map{Darwin.open($0,O_CREAT|O_EXCL|O_RDWR|O_CLOEXEC,S_IRUSR|S_IWUSR)} ?? -1}
        guard fd>=0 else{throw CocoaError(.fileWriteNoPermission)}
        let result=location.withUnsafeFileSystemRepresentation{ptr in ptr.map{Darwin.unlink($0)} ?? -1}
        guard result==0 else{Darwin.close(fd);throw CocoaError(.fileWriteNoPermission)}
        handle=FileHandle(fileDescriptor:fd,closeOnDealloc:true)
    }
    func append(_ image:CGImage,lines:Int?=nil)throws{
        let count=lines ?? image.height
        guard image.width==width,count>0,count<=image.height else{throw CocoaError(.fileWriteUnknown)}
        let offset=UInt64(rows)*UInt64(width)*4
        let available=try? FileManager.default.temporaryDirectory.resourceValues(forKeys:[.volumeAvailableCapacityKey]).volumeAvailableCapacity
        if let available,available<Int64(count*width*4)+256*1024*1024 {throw CocoaError(.fileWriteOutOfSpace)}
        do {
            var y=0
            while y<count{
                let n=min(count-y,max(1,min(2048,4_000_000/width)))
                try autoreleasepool {
                    guard let band=image.cropping(to:CGRect(x:0,y:y,width:width,height:n)),
                          let context=CGContext(data:nil,width:width,height:n,bitsPerComponent:8,bytesPerRow:width*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedFirst.rawValue|CGBitmapInfo.byteOrder32Little.rawValue),
                          let address=context.data else{throw CocoaError(.fileWriteUnknown)}
                    context.setFillColor(CGColor(gray:1,alpha:1));context.fill(CGRect(x:0,y:0,width:width,height:n))
                    context.interpolationQuality = .none
                    context.draw(band,in:CGRect(x:0,y:0,width:width,height:n))
                    try handle.write(contentsOf:Data(bytesNoCopy:address,count:n*width*4,deallocator:.none))
                }
                y+=n
            }
            rows+=count
        }catch{
            try? handle.truncate(atOffset:offset)
            try? handle.seek(toOffset:offset)
            throw error
        }
    }
}

nonisolated struct LongPage:Sendable {
    let file:ScrollSpool
    let range:Range<Int>
    let horizontal:Bool
    let reversed:Bool
    var size:CGSize{horizontal ? .init(width:range.count,height:file.width):.init(width:file.width,height:range.count)}
    var jpegAvailable:Bool {max(size.width,size.height)<=65000}
    struct Problem:LocalizedError,Sendable {
        var code:Int32
        var errorDescription:String?{
            switch code {
            case 1:return "尺寸超出了格式限制，PNG 最长 200 万像素，JPEG 最长 65000 像素。"
            case 2:return "系统无法读取临时图像。"
            case 3:return "无法写入目标位置，请检查空间和文件夹权限。"
            default:return "超长图编码失败，请重试。"
            }
        }
    }
    private final class Reporter {
        let cancel:MediaExportCancellation
        let callback:@Sendable (Double)->Void
        init(_ c:MediaExportCancellation,_ p:@escaping @Sendable(Double)->Void){cancel=c;callback=p}
    }
    func write(to url:URL,jpeg:Bool,quality:Double=1,replace:Bool=true,cancel:MediaExportCancellation=MediaExportCancellation(),progress:@escaping @Sendable(Double)->Void={_ in})throws {
        try cancel.check()
        guard range.lowerBound>=0,range.upperBound<=file.rows,range.count>0,range.count<=2_000_000,(!jpeg || jpegAvailable) else{throw Problem(code:1)}
        let tx=try AtomicMediaSave(destinationURL:url)
        let reporter=Reporter(cancel,progress)
        let start=reversed ? file.rows-range.upperBound:range.lowerBound
        let result=withExtendedLifetime(reporter) {
            tx.stagingURL.withUnsafeFileSystemRepresentation{path in
                LPWritePage(file.handle.fileDescriptor,path,Int32(file.width),Int32(start),Int32(start+range.count),horizontal ? 1:0,reversed ? 1:0,jpeg ? 1:0,Int32(max(1,min(100,(quality*100).rounded()))),{arg,done in
                    guard let arg else{return 0}
                    let report=Unmanaged<Reporter>.fromOpaque(arg).takeUnretainedValue()
                    guard !report.cancel.isCancelled else{return 0}
                    report.callback(done);return 1
                },Unmanaged.passUnretained(reporter).toOpaque())
            }
        }
        try cancel.check()
        guard result==0 else{throw Problem(code:result)}
        try tx.commit(overwritingExisting:replace,beforePublish:cancel.beginPublication)
        progress(1)
    }
}

extension LongPage {
    @MainActor func offer(quick:Bool=false) {
        let name=FilenameFormatter.defaultImageFilename(fileExtension:"png")
        if quick,let folder=SaveDirectoryAccess.directoryHint(),FileManager.default.isWritableFile(atPath:folder.path){
            var target=folder.appendingPathComponent(name)
            var n=2
            while FileManager.default.fileExists(atPath:target.path){
                target=folder.appendingPathComponent((name as NSString).deletingPathExtension+" \(n).png")
                n+=1
            }
            export(to:target,jpeg:false,replace:false)
            return
        }
        let save=NSSavePanel()
        NSApp.activate(ignoringOtherApps:true)
        save.allowedContentTypes=[.png]
        save.directoryURL=SaveDirectoryAccess.directoryHint()
        save.canCreateDirectories=true
        save.nameFieldStringValue=name;save.isExtensionHidden=false
        save.message="超长截图  ·  \(Int(size.width)) × \(Int(size.height)) 像素\n\(jpegAvailable ? "请选择保存格式。":"长边超过 65000 像素，请保存为 PNG。")"
        let chooser=LongPagePicker(panel:save)
        if jpegAvailable {save.accessoryView=chooser.popup}
        save.begin{result in
            guard result == .OK,let url=save.url else{return}
            export(to:url,jpeg:chooser.jpeg,replace:true)
        }
    }
    @MainActor private func export(to url:URL,jpeg:Bool,replace:Bool){
        let quality=ImageEncoder.quality
        let job=MediaExportCoordinator.shared.start(title:url.lastPathComponent,status:"保存超长图…",operation:{cancel,report in
            try await MediaExportIO.perform {try write(to:url,jpeg:jpeg,quality:quality,replace:replace,cancel:cancel,progress:report)}
        },completion:{result in
            switch result{
            case .success:ImageSaveService.afterPublish(url);Loom.warn("超长图已保存至 "+url.lastPathComponent)
            case .failure(let error):
                if error is CancellationError{return}
                let alert=NSAlert()
                alert.messageText="保存超长图失败";alert.informativeText=error.localizedDescription
                alert.addButton(withTitle:"换个位置");alert.addButton(withTitle:"关闭")
                if alert.runModal() == .alertFirstButtonReturn {offer()}
            }
        })
        MediaExportProgressController.show(for:job)
    }
}

@MainActor private final class LongPagePicker:NSObject{
    weak var panel:NSSavePanel?
    let popup=NSPopUpButton(frame:.init(x:0,y:0,width:238,height:30))
    var jpeg:Bool{popup.indexOfSelectedItem==1}
    init(panel:NSSavePanel){
        self.panel=panel;super.init()
        popup.addItems(withTitles:["PNG · 无损","JPEG · 压缩"])
        popup.target=self;popup.action = #selector(change)
    }
    @objc private func change(){
        guard let panel else{return}
        let prefix=(panel.nameFieldStringValue as NSString).deletingPathExtension
        panel.allowedContentTypes=jpeg ? [.jpeg]:[.png]
        panel.nameFieldStringValue=prefix+(jpeg ? ".jpg":".png")
    }
}
