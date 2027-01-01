import Foundation
import AppKit

enum ArchiveAction:String,CaseIterable {
    case copy="复制",pin="贴图",read="识别",translate="翻译",save="保存",scroll="长截图",edit="进入编辑器"
    var enabled:Bool{(UserDefaults.standard.object(forKey:"loomArchive."+rawValue) as? Bool) ?? true}
    static func forOutput(_ output:CaptureOutput)->Self?{
        switch output{
        case .read(.translate):return .translate
        case .read,.copyText:return .read
        case .save,.quickSave:return .save
        case .pin,.live:return .pin
        case .copy:return .copy
        case .editor,.board:return .edit
        default:return nil
        }
    }
}

enum CaptureArchive {
    static let defaultName="FlashSnip_$yyyy-MM-dd_HH-mm-ss$"
    static var defaultDirectory:URL {
        let base=FileManager.default.urls(for:.picturesDirectory,in:.userDomainMask).first ?? FileManager.default.homeDirectoryForCurrentUser
        let legacy=base.appendingPathComponent("拾屏自动保存",isDirectory:true)
        if (try? legacy.resourceValues(forKeys:[.isDirectoryKey]).isDirectory)==true{return legacy}
        return base.appendingPathComponent("FlashSnip 自动保存",isDirectory:true)
    }
    static var directory:URL {
        let path=UserDefaults.standard.string(forKey:"loomArchiveRoot") ?? ""
        guard path.hasPrefix("/") else{return defaultDirectory}
        return URL(fileURLWithPath:path,isDirectory:true)
    }
    static var format:ImageEncoder.Format{
        if let raw=UserDefaults.standard.string(forKey:"loomArchiveFormat"),let f=ImageEncoder.Format(rawValue:raw),ImageEncoder.isFormatAvailable(f){return f}
        return .png
    }
    @discardableResult static func store(_ action:ArchiveAction,_ image:NSImage,window:String?=nil,app:String?=nil,after:((URL)->Void)?=nil)->Bool {
        let d=UserDefaults.standard
        guard d.bool(forKey:"loomArchiveEnabled"),action.enabled else{return false}
        guard var prepared=try? ImageEncoder.PreparedImage(image) else{return false}
        let folder=directory
        do{try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)}
        catch{Loom.warn("自动留档失败，请检查文件夹权限。");return false}
        let fileFormat=format
        prepared.format=fileFormat
        let template=d.string(forKey:"loomArchiveTemplate") ?? defaultName
        let name=FilenameFormatter.formatRelativePath(template:template,windowTitle:window,appName:app,size:image.loomPixelSize).joined(separator:"/")+"."+fileFormat.fileExtension
        let target=folder.appendingPathComponent(name)
        let prune=d.bool(forKey:"loomPruneArchive") ? max(1,min(365,d.object(forKey:"loomArchiveDays") as? Int ?? 7)):nil
        let ledger=Loom.storage.appendingPathComponent("ArchivedImages.json")
        ImageSaveService.writePreparedImage(prepared,to:target,chooseAvailableName:!d.bool(forKey:"loomArchiveOverwrite"),subfoldersBelow:folder,copyPathToClipboard:false,published:{url in
            ArchiveIndex.update(url,within:folder,ledger:ledger,days:prune)
            after?(url)
        },completion:nil)
        return true
    }
}

/// We only trash our own older, unchanged files. Newly saved files never trigger a directory walk.
nonisolated enum ArchiveIndex {
    private static let io=DispatchQueue(label:"local.pinloom.archived-files",qos:.utility)
    struct Record:Codable,Equatable {
        var url:URL
        var inode:UInt64
        var device:UInt64
        var size:UInt64
        var changed:TimeInterval
        init?(_ url:URL){
            guard url.isFileURL,let d=try? FileManager.default.attributesOfItem(atPath:url.path),
                  d[.type] as? FileAttributeType == .typeRegular,let modified=d[.modificationDate] as? Date,
                  let id=d[.systemFileNumber] as? NSNumber,let device=d[.systemNumber] as? NSNumber,let bytes=d[.size] as? NSNumber else{return nil}
            self.url=url;inode=id.uint64Value;self.device=device.uint64Value;size=bytes.uint64Value;changed=modified.timeIntervalSince1970
        }
        func eligible(for new:URL,within folder:URL,limit:TimeInterval)->Bool {
            guard changed<limit,url != new,url.pathExtension==new.pathExtension,
                  url.deletingLastPathComponent().standardizedFileURL.path==new.deletingLastPathComponent().standardizedFileURL.path,
                  url.resolvingSymlinksInPath().path.hasPrefix(folder.resolvingSymlinksInPath().path+"/") else{return false}
            return Record(url)==self
        }
    }
    static func update(_ url:URL,within folder:URL,ledger:URL,days:Int?){
        io.async{
            let fm=FileManager.default
            guard let new=Record(url) else{return}
            var records=(try? JSONDecoder().decode([Record].self,from:Data(contentsOf:ledger))) ?? []
            let limit=Date().addingTimeInterval(-TimeInterval((days ?? 7)*86400)).timeIntervalSince1970
            records.removeAll{old in
                if old.url==url{return true}
                if days != nil && old.eligible(for:url,within:folder,limit:limit){
                    do{try fm.trashItem(at:old.url,resultingItemURL:nil);return true}catch{return false}
                }
                return false
            }
            records.append(new)
            try? fm.createDirectory(at:ledger.deletingLastPathComponent(),withIntermediateDirectories:true)
            try? JSONEncoder().encode(Array(records.suffix(20000))).write(to:ledger,options:.atomic)
        }
    }
}

extension FilenameFormatter {
    /// Both naming syntaxes share one pass. Text obtained from the foreground window is never re-interpreted.
    static func expand(_ template:String,values:[String:String],date:Date,size:CGSize?,shuffle:()->String)->String {
        var result="",i=template.startIndex
        while i<template.endIndex {
            let c=template[i]
            let next=template.index(after:i)
            guard c=="{" || c=="%" || c=="$" else{result.append(c);i=next;continue}
            let end:Character=c=="{" ? "}":c
            guard let j=template[next...].firstIndex(of:end) else{result.append(c);i=next;continue}
            let token=String(template[i...j])
            let key=String(template[next..<j])
            i=template.index(after:j)
            if c=="{" {result += token=="{random}" ? shuffle():(values[token] ?? token);continue}
            if key.isEmpty {result.append(c);continue}
            if c=="$"{
                guard key.count<=100 else{result+=token;continue}
                let df=DateFormatter()
                df.locale=Locale(identifier:"en_US_POSIX")
                df.dateFormat=key.replacingOccurrences(of:"zzz",with:"SSS")
                result+=df.string(from:date)
                continue
            }
            let parts=key.split(separator:"#",maxSplits:1,omittingEmptySubsequences:false)
            let strip=parts[0].hasSuffix("!")
            let name=String(parts[0].dropLast(strip ? 1:0))
            var value:String
            switch name {
            case "process":value=values["{app}"] ?? ""
            case "title":value=values["{window}"] ?? ""
            case "timestampS":value=String(Int(date.timeIntervalSince1970))
            case "timestampMS":value=String(Int(date.timeIntervalSince1970*1000))
            case "os":value="mac"
            case "width":value=String(Int(size?.width ?? 0))
            case "height":value=String(Int(size?.height ?? 0))
            case "USERNAME":value=NSUserName()
            case "COMPUTERNAME":value=ProcessInfo.processInfo.hostName
            case "uuid":value=UUID().uuidString.lowercased()
            case "uuidv7":
                let stamp=String(format:"%012llx",UInt64(max(0,date.timeIntervalSince1970*1000)))
                let base=UUID().uuidString.lowercased()
                value=String(stamp.prefix(8))+"-"+String(stamp.suffix(4))+"-7"+String(base.dropFirst(15))
            default:result+=token;continue
            }
            if value.isEmpty{value="FlashSnip"}
            if strip{value=(value as NSString).deletingPathExtension}
            if parts.count==2,let n=Int(parts[1]),n>=0{value=String(value.prefix(n))}
            result+=value.map{"\\/:*?\"<>|".contains($0) ? "-":String($0)}.joined()
        }
        return result
    }
}
