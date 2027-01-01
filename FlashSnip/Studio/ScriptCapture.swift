import Foundation
import AppKit
import ScreenCaptureKit

final class ScriptTake {
    static var active:ScriptTake?
    let id=UUID()
    private var continuation:CheckedContinuation<(NSImage?,String,String),Never>?
    init(_ pending:CheckedContinuation<(NSImage?,String,String),Never>){continuation=pending}
    func done(_ image:NSImage?=nil,_ type:String="Close",_ path:String=""){
        guard let pending=continuation else{return}
        continuation=nil
        if Self.active===self{Self.active=nil}
        pending.resume(returning:(image,type,path))
    }
}

extension ScriptRouter {
    static var top:CGFloat{NSScreen.screens.first?.frame.maxY ?? 0}
    static var desktop:CGRect {NSScreen.screens.reduce(CGRect.null){$0.union($1.frame)}}
    static func local(_ r:CGRect)->CGRect{CGRect(x:r.minX,y:top-r.maxY,width:r.width,height:r.height)}
    static func dictionary(_ r:CGRect)->[String:Any]{
        let rect=local(r)
        return ["__rect":true,"x":Double(rect.minX),"y":Double(rect.minY),"width":Double(rect.width),"height":Double(rect.height)]
    }
    static func region(_ raw:Any?)throws->CGRect{
        guard let o=raw as? [String:Any],o["__rect"] as? Bool==true,
              let x=o["x"] as? Double,let y=o["y"] as? Double,let w=o["width"] as? Double,let h=o["height"] as? Double,
              x.isFinite,y.isFinite,w>0,h>0,w<100000,h<100000,abs(x)<1e6,abs(y)<1e6 else{throw StudioError("选区超出有效范围。")}
        return local(.init(x:x,y:y,width:w,height:h))
    }
    static func around(_ w:Double,_ h:Double)->CGRect?{
        guard w>0,h>0,w<100000,h<100000,let screen=NSScreen.preferred else{return nil}
        let p=NSEvent.mouseLocation,f=screen.frame
        let scale=min(1,f.width/w,f.height/h)
        let width=max(1,floor(w*scale)),height=max(1,floor(h*scale))
        let x=max(f.minX,min(f.maxX-width,floor(p.x-width/2)))
        let y=max(f.minY,min(f.maxY-height,floor(p.y-height/2)))
        return CGRect(x:x,y:y,width:width,height:height)
    }
    static func special(_ type:String)async ->CGRect?{
        switch type{
        case "SpRectScreenUnderMouse":return NSScreen.preferred?.frame
        case "SpRectAllScreen":let b=desktop;return b.isEmpty ? nil:b
        case "SpRectLastShotRect":
            if let e=AreaHistoryEntry.recent.first{return e.rect.offsetBy(dx:e.screen.minX,dy:e.screen.minY)}
        case "SpRectWindowUnderMouse","SpRectActiveWindow":
            guard CGPreflightScreenCaptureAccess() else{return nil}
            let pid=NSWorkspace.shared.frontmostApplication?.processIdentifier
            let mouse=NSEvent.mouseLocation
            guard let content=try? await SCShareableContent.excludingDesktopWindows(true,onScreenWindowsOnly:true) else{return nil}
            let windows=content.windows.filter{$0.windowLayer==0 && $0.frame.width>2 && $0.frame.height>2 && $0.owningApplication?.processID != getpid()}
            return windows.first(where:{win in
                type=="SpRectWindowUnderMouse" ? local(win.frame).contains(mouse):win.owningApplication?.processID==pid
            }).map{local($0.frame)}
        default:break
        }
        return nil
    }
    static func filteredRegion(_ global:CGRect?)->(NSScreen,CGRect)?{
        guard let r=global,let screen=NSScreen.screens.first(where:{$0.frame.contains(r)}) else{return nil}
        return (screen,r.offsetBy(dx:-screen.frame.minX,dy:-screen.frame.minY))
    }
    static func output(_ name:String)throws->CaptureOutput{
        switch name{
        case "Edit":return .toolbar
        case "Copy":return .copy
        case "Pin":return .pin
        case "Save":return .save
        case "QuickSave":return .quickSave
        case "CopyOcrText":return .copyText
        case "Translate":return .read(.translate)
        case "OcrTable":return .read(.table)
        case "OcrDocument":return .read(.document)
        case "LatexRecognition":return .read(.formula)
        case "LongShot":return .long
        case "GifShot":return .movie
        case "WinRoi":return .live
        case "OnlyReturnResult":return .returnOnly
        case "Print":return .print
        case "CopyQRCodeText":return .copyCodes
        case "AirDrop":return .airDrop
        case "ImageEdit":return .editor
        case "Close":return .discard
        default:throw StudioError("未知的 ShotAction 参数。")
        }
    }
    func start(_ action:String,rect:CGRect?=nil,delay:Double=0,aspect:Double?=nil)throws->Bool{
        let out=try Self.output(action)
        guard !cancelled,CGPreflightScreenCaptureAccess() else{return false}
        let area=Self.filteredRegion(rect)
        if rect != nil && area == nil{throw StudioError("交互选区须完整位于一台显示器内。")}
        let ratio=aspect.flatMap{(0.01...100).contains($0) ? CGFloat($0):nil}
        return Loom.delegate?.startStudio(.init(output:out,delay:min(3600,max(0,delay)),rect:area?.1,screen:area?.0,ratio:ratio),menu:false)==true
    }
    func waitForShot()async ->[String:Any]{
        guard ScriptTake.active==nil,(try? start("Edit"))==true else{return result(nil,action:"Close")}
        let response:(NSImage?,String,String)=await withCheckedContinuation{c in
            let pending=ScriptTake(c);self.waiting=pending;ScriptTake.active=pending
        }
        waiting=nil
        return result(response.0,action:response.1,path:response.2)
    }
    func result(_ image:NSImage?,action:String,path:String="")->[String:Any]{
        var id=""
        if let image{
            id=UUID().uuidString
            let pixels=image.loomPixelSize.width*image.loomPixelSize.height
            while !order.isEmpty && (order.count>=12 || totalPixels+pixels>85_000_000){
                let key=order.removeFirst()
                if let removed=images.removeValue(forKey:key){totalPixels-=removed.loomPixelSize.width*removed.loomPixelSize.height}
            }
            images[id]=image;order.append(id);totalPixels+=pixels
        }
        return ["id":id,"type":action,"filePath":path,"hasImage":image != nil]
    }
    func take(_ rect:CGRect,action:String,path:String?)async throws->[String:Any]{
        let out=try Self.output(action)
        guard !cancelled,CGPreflightScreenCaptureAccess() else{throw StudioError("请先为 FlashSnip 开启屏幕录制权限。")}
        let area=rect.intersection(Self.desktop)
        guard !area.isEmpty,area.width>=1,area.height>=1,
              let scale=NSScreen.screens.filter({$0.frame.intersects(area)}).map(\.backingScaleFactor).max(),
              let sampler=await RegionSampler.make(rect:area,scale:scale),
              let cg=await sampler.capture(),!cancelled else{throw StudioError("无法读取该区域。")}
        let pic=NSImage(cgImage:cg,size:area.size)
        if let path{
            let actual=try await saveFile(pic,path:path)
            return result(pic,action:"Save",path:actual.path)
        }
        if let kind=ArchiveAction.forOutput(out){CaptureArchive.store(kind,pic)}
        switch out {
        case .quickSave,.save:
            let file=await withCheckedContinuation{(cont:CheckedContinuation<String,Never>) in
                var url=""
                let done:(Bool)->Void={success in cont.resume(returning:success ? url:"")}
                if out == .quickSave {ImageSaveService.saveToConfiguredFolder(pic,onURL:{url=$0.path},completion:done)}
                else{ImageSaveService.showSavePanel(for:pic,onURL:{url=$0.path},completion:done)}
            }
            return result(pic,action:file.isEmpty ? "Close":action,path:file)
        case .toolbar,.editor:CaptureOutput.editor.deliver(image:pic,area:area)
        case .long,.movie:
            guard try start(action,rect:area) else{throw StudioError("已有截图任务，请稍后再试。")}
        case .returnOnly:break
        case .discard:return result(nil,action:"Close")
        case .pin: PinLibrary.shared.add(PinPayload(image:pic,source:.init(rect:area)))
        default:out.deliver(image:pic,area:area)
        }
        return result(pic,action:action)
    }
    static func destination(_ input:String,size:CGSize)throws->(URL,ImageEncoder.Format){
        var path=(input as NSString).expandingTildeInPath
        let fm=FileManager.default
        let roots=["%MYDESKTOP%":fm.urls(for:.desktopDirectory,in:.userDomainMask).first,
                   "%MYDOCUMENTS%":fm.urls(for:.documentDirectory,in:.userDomainMask).first,
                   "%USERPROFILE%":Optional(fm.homeDirectoryForCurrentUser)]
        for (variable,url) in roots where path.hasPrefix(variable+"/"){
            if let url{path=url.path+String(path.dropFirst(variable.count))}
        }
        guard path.hasPrefix("/"),!path.contains("\u{0}"),path.utf8.count<4096 else{throw StudioError("请使用本机的绝对文件路径。")}
        let fmt=(path as NSString).pathExtension.lowercased()
        guard let format=ImageEncoder.availableFormats.first(where:{$0.fileExtension==fmt || $0.rawValue==fmt || $0 == .tiff && fmt=="tif"}) else{throw StudioError("不支持该文件扩展名。")}
        let raw=(path as NSString).deletingPathExtension
        let factors=raw.split(separator:"/")
        guard !factors.contains(".."),!factors.isEmpty else{throw StudioError("请使用完整路径。")}
        var target=URL(fileURLWithPath:"/",isDirectory:true)
        for name in factors {
            let piece=String(name)
            target=target.appendingPathComponent(piece.contains("$") || piece.contains("%") || piece.contains("{") ? FilenameFormatter.format(template:piece,size:size):piece)
        }
        return (target.appendingPathExtension(fmt),format)
    }
    func saveFile(_ image:NSImage,path:String)async throws->URL{
        guard !cancelled else{throw CancellationError()}
        let (destination,format)=try Self.destination(path,size:image.loomPixelSize)
        let folder=destination.deletingLastPathComponent()
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        var prepared=try ImageEncoder.PreparedImage(image)
        prepared.format=format
        return try await withCheckedThrowingContinuation{c in
            var written:URL?
            ImageSaveService.writePreparedImage(prepared,to:destination,chooseAvailableName:true,copyPathToClipboard:false,published:{written=$0},completion:{success in
                if success,let written{c.resume(returning:written)}else{c.resume(throwing:StudioError("无法创建图片文件。"))}
            })
        }
    }
}

extension CaptureOutput {
    var scriptName:String {
        switch self {
        case .toolbar:return "Edit"
        case .pin:return "Pin"
        case .save:return "Save"
        case .quickSave:return "QuickSave"
        case .copy:return "Copy"
        case .read(.translate):return "Translate"
        case .read(.table):return "OcrTable"
        case .read(.document):return "OcrDocument"
        case .read(.formula):return "LatexRecognition"
        case .read(.codes),.copyCodes:return "CopyQRCodeText"
        case .read(.text),.copyText:return "CopyOcrText"
        case .editor,.board:return "ImageEdit"
        case .live:return "WinRoi"
        case .airDrop:return "AirDrop"
        case .movie:return "GifShot"
        case .long:return "LongShot"
        case .discard:return "Close"
        case .returnOnly:return "OnlyReturnResult"
        case .print:return "Print"
        }
    }
}
