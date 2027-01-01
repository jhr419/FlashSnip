import Foundation
import AppKit
import Carbon

@MainActor final class ScriptRouter {
    var cancelled=false
    var waiting:ScriptTake?
    var images=[String:NSImage]()
    var order=[String]()
    var totalPixels:CGFloat=0
    private var job:Process?
    func cancel(){cancelled=true;waiting?.done();if let job,job.isRunning{job.terminate()}}
    func reply(_ packet:Data)async->Data{
        do{
            guard !cancelled,let object=try JSONSerialization.jsonObject(with:packet) as? [String:Any],
                  let method=object["method"] as? String,let args=object["args"] as? [Any] else{throw StudioError("命令格式不正确。")}
            let value=try await invoke(method,args)
            return try JSONSerialization.data(withJSONObject:["value":value])
        }catch{return (try? JSONSerialization.data(withJSONObject:["error":error.localizedDescription])) ?? Data("{}".utf8)}
    }
    func invoke(_ method:String,_ args:[Any])async throws->Any{
        func arg(_ index:Int)->Any?{args.indices.contains(index) ? args[index]:nil}
        func num(_ index:Int)->Double{(arg(index) as? NSNumber)?.doubleValue ?? 0}
        func text(_ index:Int)->String{arg(index) as? String ?? ""}
        func flag(_ index:Int)->Bool{arg(index) as? Bool ?? false}
        let lib=PinLibrary.shared
        let app=Loom.delegate
        let d=UserDefaults.standard
        switch method{
        case "log":ScriptRunner.shared.log(text(0));return true
        case "getSpRect":
            if let area=await Self.special(text(0)){return Self.dictionary(area)}
            return NSNull()
        case "genRectUnderCursor":
            guard let area=Self.around(num(0),num(1)) else{throw StudioError("请使用正数宽高。")}
            return Self.dictionary(area)
        case "screenShot":return try start(text(0))
        case "screenShotSync":return await waitForShot()
        case "openCustomScreenShot":CustomCapturePanel.open()
        case "setScreenShotRect","setScreenShotRectRadius","switchScreenshotMode":
            for _ in 0..<120{
                if cancelled || app?.scriptCaptureActive != true{return false}
                if let v=app?.scriptAdjustOverlay(method,values:(0..<4).map(num)){return v}
                try? await Task.sleep(for:.milliseconds(20))
            }
            return false
        case "directScreenShot":return try await take(Self.region(arg(0)),action:text(1),path:nil)
        case "directScreenShotAndSaveTo":return try await take(Self.region(arg(0)),action:"Save",path:text(1))
        case "copyResult","pinResult","saveResult":
            guard let pic=images[text(0)] else{throw StudioError("截图已释放。")}
            if method=="copyResult"{ImageEncoder.copyToClipboard(pic)}
            else if method=="pinResult"{PinLibrary.shared.add(PinPayload(image:pic))}
            else{_=try await saveFile(pic,path:text(1))}
        case "longScreenShot","gifScreenShot":
            return try start(method=="longScreenShot" ? "LongShot":"GifShot",rect:Self.region(arg(0)))
        case "delayScreenShotWithTips":
            return try start("Edit",rect:args.count>1 ? Self.region(arg(1)):nil,delay:max(1,num(0).rounded(.down)))
        case "delayScreenShot":
            var frame:CGRect?
            if flag(4){
                guard num(5)>0,num(6)>0 else{return false}
                frame=flag(1) ? Self.local(.init(x:num(2),y:num(3),width:num(5),height:num(6))):Self.around(num(5),num(6))
            }
            return try start("Edit",rect:frame,delay:max(0.2,num(0)),aspect:num(8))
        case "hasLongShotWidget":return app?.scriptScrollActive ?? false
        case "gifShotPause":return app?.scriptPause() ?? false
        case "pinFromClipBoard":
            if app?.scriptPinSelection()==true{return true}
            guard let payload=await PinPayload.read() else{return false}
            return lib.add(payload) != nil
        case "pinFromFiles":
            let urls=(arg(0) as? [String] ?? []).map{($0 as NSString).expandingTildeInPath}.filter{$0.hasPrefix("/") && FileManager.default.fileExists(atPath:$0)}.map{URL(fileURLWithPath:$0)}
            var count=0
            for url in urls.prefix(100){
                if let payload=PinPayload.files([url]),lib.add(payload) != nil {count+=1}
            }
            return count>0
        case "pinText":
            guard let payload=await PinPayload.fromText(text(0)) else{return false}
            return lib.add(payload) != nil
        case "pinSelectedFile":
            let count=lib.activeWindows.count
            lib.finderSelection();return lib.activeWindows.count>count
        case "restoreLastClosedPin":
            guard lib.current.contains(where:{$0.closed != nil}) else{return false}
            let count=lib.activeWindows.count
            lib.restoreLast();return lib.activeWindows.count>count
        case "closeAllPin":lib.closeCurrent()
        case "hideOrShowAllPin":lib.toggleAll()
        case "isAllPinHide":return !lib.hasWindows
        case "hideOrShowPinsExceptSelected":
            guard !lib.selected.isEmpty else{return false}
            lib.toggleOthers()
        case "switchPinGroup":lib.cycleGroup()
        case "trigMousePenetration":lib.togglePass()
        case "setAllPinToRoiMode","unsetAllPinToRoiMode":
            let small=method=="setAllPinToRoiMode"
            for w in lib.activeWindows.values where (w.thumbnailFrame != nil) != small{w.toggleThumbnail()}
        case "saveAllPinImageTo","saveAllPinImageWithDialog":
            let dir:URL
            if method=="saveAllPinImageWithDialog"{
                let panel=NSOpenPanel();panel.canChooseDirectories=true;panel.canChooseFiles=false;panel.canCreateDirectories=true
                guard panel.runModal() == .OK,let destination=panel.url else{return false}
                dir=destination
            }else{
                guard text(0).hasPrefix("/") else{throw StudioError("保存目录应为绝对路径。")}
                dir=URL(fileURLWithPath:text(0),isDirectory:true)
            }
            let images=lib.current.compactMap{lib.activeWindows[$0.id]?.image}
            for (i,image) in images.enumerated(){
                _=try await saveFile(image,path:dir.appendingPathComponent("FlashSnip-贴图-\(i+1).png").path)
            }
            return !images.isEmpty
        case "destoryAllPin":
            let ids=Array(lib.activeWindows.keys)
            guard !ids.isEmpty,Loom.confirm("从当前组永久移除 \(ids.count) 张贴图？","此脚本操作无法撤销。",ok:"永久移除") else{return false}
            for id in ids{lib.remove(id,destroy:true)}
        case "openBoard":BoardSession.shared.open()
        case "translateClipboard":
            if let picture=NSImage(pasteboard:.general){ReadingSession.open(picture,.translate);return true}
            guard let value=NSPasteboard.general.string(forType:.string),!value.isEmpty,let visual=ClipboardTextPinRenderer.render(ClipboardTextPinRenderer.plainAttributedString(value),fallbackBackground:.white) else{return false}
            let m=ReadingSession(image:visual,mode:.translate);m.text=value
            let w=LoomWindow.present(id:"reader-"+m.id.uuidString,title:"FlashSnip · 文字翻译",size:.init(width:930,height:590),minimum:.init(width:745,height:450)){ReadingPanel(model:m)}
            w.closed={m.cancel()};m.translate()
        case "isDisableShortcuts":return d.bool(forKey:"loomPauseKeys")
        case "disableShortcuts":
            d.set(flag(0),forKey:"loomPauseKeys");HotkeyManager.shared.updateScope();NotificationCenter.default.post(name:.loomChanged,object:nil)
        case "moveCursorBy":
            let p=NSEvent.mouseLocation
            let point=CGPoint(x:p.x+num(0),y:Self.top-p.y+num(1))
            guard Self.local(.init(origin:point,size:.init(width:1,height:1))).intersects(Self.desktop) else{return false}
            return CGWarpMouseCursorPosition(point) == .success
        case "toggleWindowTopmostUnderMouse":
            let p=NSEvent.mouseLocation
            if let pin=lib.visible.first(where:{$0.panel.frame.contains(p)}){pin.toggleTop();return true}
            guard let win=NSApp.orderedWindows.first(where:{$0.isVisible && $0.styleMask.contains(.titled) && $0.frame.contains(p)}) else{return false}
            win.level=win.level == .floating ? .normal:.floating
        case "openConfigurationWindow":StudioPrefs.open()
        case "openDoc":ScriptHelp.open()
        case "runSystem","runSystemSync":return try await program(text(0),wait:method.hasSuffix("Sync"))
        case "quit":
            guard Loom.confirm("允许此脚本退出 FlashSnip？","未保存的编辑可能会丢失。",ok:"退出") else{return false}
            DispatchQueue.main.asyncAfter(deadline:.now()+0.25){NSApp.terminate(nil)}
        default:throw StudioError("未知命令 "+method)
        }
        return true
    }
    nonisolated static func arguments(_ command:String)throws->[String]{
        var parts=[String](),word="",quote:Character?
        var escaping=false,started=false
        for c in command{
            if escaping{word.append(c);escaping=false;started=true;continue}
            if c=="\\" && quote != "'" {escaping=true;continue}
            if let q=quote {if c==q{quote=nil}else{word.append(c)};continue}
            if c=="\"" || c=="'" {quote=c;started=true}
            else if c.isWhitespace{if started{parts.append(word);word="";started=false}}
            else{word.append(c);started=true}
        }
        if started{parts.append(word)}
        guard quote==nil,!escaping,parts.first?.isEmpty==false,!command.contains("\u{0}") else{throw StudioError("请检查命令和引号。")}
        return parts
    }
    private func program(_ command:String,wait:Bool)async throws->Any{
        let argv=try Self.arguments(command)
        let first=(argv[0] as NSString).expandingTildeInPath
        let candidates=first.hasPrefix("/") ? [first]:["/usr/bin/","/bin/","/usr/sbin/","/sbin/","/opt/homebrew/bin/"].map{$0+first}
        guard let exe=candidates.first(where:{FileManager.default.isExecutableFile(atPath:$0)}) else{throw StudioError("找不到可执行文件。")}
        let alert=NSAlert();alert.alertStyle = .warning;alert.messageText="允许脚本启动外部程序？"
        alert.informativeText="程序将在你的账户权限下运行。请确认路径和所有参数。\n\n"+([exe]+Array(argv.dropFirst())).map{String(reflecting:$0)}.joined(separator:"\n")
        alert.addButton(withTitle:"取消");alert.addButton(withTitle:"仅此次运行")
        NSApp.activate(ignoringOtherApps:true)
        guard alert.runModal() == .alertSecondButtonReturn else{throw StudioError("已取消外部命令。")}
        let child=Process()
        child.executableURL=URL(fileURLWithPath:exe);child.arguments=Array(argv.dropFirst());child.standardInput=FileHandle.nullDevice
        if !wait {
            child.standardOutput=FileHandle.nullDevice;child.standardError=FileHandle.nullDevice
            try child.run();return true
        }
        let out=Pipe(),err=Pipe()
        child.standardOutput=out;child.standardError=err
        job=child;defer{job=nil}
        try child.run()
        let task=Task.detached{Self.readBounded(out.fileHandleForReading)}
        let errors=Task.detached{Self.readBounded(err.fileHandleForReading)}
        let cutoff=ProcessInfo.processInfo.systemUptime+30
        while child.isRunning && ProcessInfo.processInfo.systemUptime<cutoff && !cancelled {try? await Task.sleep(for:.milliseconds(35))}
        if child.isRunning{child.terminate();throw StudioError("命令已停止或运行超过 30 秒。")}
        let output=await task.value,stderr=await errors.value
        return ["code":child.terminationStatus,"output":output,"error":stderr] as [String:Any]
    }
    nonisolated static func readBounded(_ handle:FileHandle)->String {
        var data=Data()
        while let next=try? handle.read(upToCount:16384),!next.isEmpty{data.append(next.prefix(max(0,65536-data.count)))}
        return String(decoding:data,as:UTF8.self)
    }
}
