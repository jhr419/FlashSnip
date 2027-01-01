import AppKit
import Foundation
import CoreFoundation
import Combine
import Carbon

struct LocalAction:Codable,Identifiable,Equatable {
    var id=UUID()
    var title:String
    var script:String
    var code:UInt32?
    var modifiers:UInt32?
    var hint:String{
        guard let code,let modifiers else{return ""}
        return HotkeyManager.modifierString(from:modifiers)+HotkeyManager.keyString(from:code)
    }
    static var examples:[Self]{[
        LocalAction(title:"框选后贴图",script:"flashsnip.screenShot(ShotAction.Pin);"),
        LocalAction(title:"活动窗口复制",script:"flashsnip.directScreenShotSpRect(PixConst.SpRectActiveWindow, ShotAction.Copy);"),
        LocalAction(title:"延时三秒",script:"flashsnip.delayScreenShotWithTips(3);"),
        LocalAction(title:"提取文字",script:"flashsnip.screenShotAndCopyOcr();"),
        LocalAction(title:"固定比例选区",script:"if (flashsnip.screenShotAndEdit()) {\n    flashsnip.setScreenShotRect(100, 100, 720, 450);\n    flashsnip.setScreenShotRectRadius(16 / 10);\n}"),
        LocalAction(title:"贴图收起为缩略图",script:"flashsnip.setAllPinToRoiMode();"),
        LocalAction(title:"显示或隐藏全部贴图",script:"flashsnip.hideOrShowAllPin();"),
        LocalAction(title:"快速保存鼠标附近区域",script:"const area = flashsnip.genRectUnderCursor(480, 320);\nconst result = flashsnip.directScreenShot(area, ShotAction.QuickSave);\nconsole.log(result.filePath);")
    ]}
}

final class ScriptCatalog:ObservableObject {
    static let shared=ScriptCatalog()
    @Published private(set) var actions:[LocalAction]=[]
    @Published var conflicts=Set<UUID>()
    let file:URL
    init(at location:URL?=nil){
        file=location ?? Loom.storage.appendingPathComponent("Actions.json")
        if let data=try? Data(contentsOf:file),let stored=try? JSONDecoder().decode([LocalAction].self,from:data){
            var seen=Set<UUID>()
            actions=stored.filter{!$0.title.isEmpty && $0.script.utf8.count<=262144 && seen.insert($0.id).inserted}
        }
    }
    func save(_ item:LocalAction) {
        guard !item.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty, !item.script.isEmpty,item.script.utf8.count<=262144 else{return}
        if let i=actions.firstIndex(where:{$0.id==item.id}){actions[i]=item}else{actions.append(item)}
        persist()
    }
    func remove(_ id:UUID){actions.removeAll{$0.id==id};persist()}
    func replaceAll(_ items:[LocalAction]) throws {
        try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
        try JSONEncoder().encode(items).write(to:file,options:.atomic)
        actions=items
    }
    func persist(){
        do{
            try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
            try JSONEncoder().encode(actions).write(to:file,options:.atomic)
            Loom.delegate?.rebindStudio()
        }catch{Loom.warn("脚本没有保存成功。")}
    }
    func item(_ id:UUID)->LocalAction?{actions.first{$0.id==id}}
    func clearKey(_ id:UUID){
        guard let i=actions.firstIndex(where:{$0.id==id}) else{return}
        actions[i].code=nil;actions[i].modifiers=nil;persist()
    }
    func conflicting(_ code:UInt32,_ mods:UInt32,excluding:UUID?=nil)->LocalAction?{
        actions.first{$0.id != excluding && $0.code==code && $0.modifiers==mods}
    }
}

nonisolated private final class ScriptPipe:@unchecked Sendable {
    let process=Process()
    let input=Pipe()
    let output=Pipe()
    init()throws{
        guard let bin=Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("FlashSnipScript"),
              FileManager.default.isExecutableFile(atPath:bin.path),
              let api=Bundle.main.url(forResource:"ScriptPrelude",withExtension:"js") else{throw StudioError("脚本组件缺失，请使用完整安装包。")}
        _=fcntl(input.fileHandleForWriting.fileDescriptor,F_SETNOSIGPIPE,1)
        process.executableURL=bin
        process.arguments=[api.path]
        process.standardInput=input;process.standardOutput=output;process.standardError=FileHandle.nullDevice
    }
    func exact(_ count:Int)throws->Data{
        var packet=Data()
        while packet.count<count {
            guard let data=try output.fileHandleForReading.read(upToCount:count-packet.count),!data.isEmpty else{throw StudioError("脚本已停止或达到执行时间上限。")}
            packet+=data
        }
        return packet
    }
    func receive()throws->Data{
        let length=try exact(4).reduce(0){$0*256+Int($1)}
        guard length>0,length<=1048576 else{throw StudioError("脚本数据过长。")}
        return try exact(length)
    }
    func send(_ data:Data)throws{
        guard data.count<=1048576 else{throw StudioError("返回结果过长。")}
        var size=UInt32(data.count).bigEndian
        let bytes=withUnsafeBytes(of:&size){Data($0)}
        try input.fileHandleForWriting.write(contentsOf:bytes+data)
    }
    func stop(){
        if process.isRunning{process.terminate()}
    }
    func execute(_ script:String,router:ScriptRouter)async throws->String {
        guard !script.isEmpty,script.utf8.count<=262144 else{throw StudioError("请将脚本长度控制在 256 KB 内。")}
        try Task.checkCancellation()
        try process.run()
        defer{
            try? input.fileHandleForWriting.close()
            try? output.fileHandleForReading.close()
            stop()
        }
        try send(Data(script.utf8))
        for _ in 0..<4096{
            try Task.checkCancellation()
            let payload=try receive()
            guard let dictionary=try JSONSerialization.jsonObject(with:payload) as? [String:Any] else{throw StudioError("无效的命令。")}
            if dictionary["finished"] as? Bool == true{
                let message=dictionary["message"] as? String ?? ""
                if dictionary["ok"] as? Bool == true{return message}
                throw StudioError(message)
            }
            let response=await router.reply(payload)
            try Task.checkCancellation()
            try send(response)
        }
        throw StudioError("单个脚本已达到操作次数上限。")
    }
}

final class ScriptRunner:ObservableObject {
    static let shared=ScriptRunner()
    @Published var active=false
    @Published var output=""
    @Published var error=false
    private var task:Task<String,Error>?
    private var channel:ScriptPipe?
    private var router:ScriptRouter?
    func stop(){
        router?.cancel()
        task?.cancel()
        channel?.stop()
    }
    func log(_ text:String){output=String((output+text+"\n").suffix(8000))}
    @discardableResult func execute(_ source:String,visible:Bool=true)async->Bool{
        guard !active else{if visible{Loom.warn("上一个脚本尚未结束。")};return false}
        error=false;output="";active=true
        defer{channel=nil;router=nil;task=nil;active=false}
        do{
            let pipe=try ScriptPipe();channel=pipe
            let service=ScriptRouter();router=service
            let child=Task.detached(priority:.userInitiated){try await pipe.execute(source,router:service)}
            task=child
            let status=try await child.value
            log(status)
            return true
        }catch{
            let msg=task?.isCancelled==true ? "已停止":error.localizedDescription
            self.error=true;log(msg)
            if visible{Loom.warn(msg)}
            return false
        }
    }
    func launch(_ source:String){Task{await execute(source)}}
}

/// Commands from another instance are never interpreted as URLs. An unknown
/// local invocation always goes through the native review dialog.
enum ScriptCLI {
    static let portName="local.pinloom.actions."+String(geteuid())
    static var port:CFMessagePort?
    static var source:String?{
        parse(Array(CommandLine.arguments.dropFirst()))
    }
    static func parse(_ args:[String])->String?{
        guard args.count>=2,args[0]=="-r" || args[0]=="-f" else{return nil}
        if args[0]=="-r"{return args[1]}
        let path=(args[1] as NSString).expandingTildeInPath
        guard let file=try? FileHandle(forReadingFrom:URL(fileURLWithPath:path)) else{return ""}
        defer{try? file.close()}
        guard let bytes=try? file.read(upToCount:262145),bytes.count<=262144,let text=String(data:bytes,encoding:.utf8) else{return ""}
        return text.first=="\u{FEFF}" ? String(text.dropFirst()):text
    }
    static func listen(){
        var context=CFMessagePortContext(version:0,info:nil,retain:nil,release:nil,copyDescription:nil)
        guard let local=CFMessagePortCreateLocal(nil,portName as CFString,{ _,id,data,_ in
            guard id==7,let data,CFDataGetLength(data)<=262144,let text=String(data:data as Data,encoding:.utf8) else{return nil}
            DispatchQueue.main.async{ScriptCLI.review(text)}
            return nil
        },&context,nil) else{return}
        port=local
        CFMessagePortSetDispatchQueue(local,DispatchQueue.main)
    }
    static func forward(_ source:String)->Bool{
        guard source.utf8.count<=262144,let remote=CFMessagePortCreateRemote(nil,portName as CFString) else{return false}
        return CFMessagePortSendRequest(remote,7,Data(source.utf8) as CFData,2,0,nil,nil)==kCFMessagePortSuccess
    }
    static func review(_ code:String) {
        guard !code.isEmpty,code.utf8.count<=262144 else{Loom.warn("脚本为空、过长或无法读取。请使用 UTF-8 文件。");return}
        guard !ScriptRunner.shared.active,!isReviewing else{Loom.warn("已有动作正在进行。");return}
        isReviewing=true;defer{isReviewing=false}
        let alert=NSAlert()
        alert.messageText="运行来自本机命令行的脚本？"
        alert.informativeText="代码可调用已授权的截图、剪贴板和文件操作。请只运行你信任的内容。"
        let scroll=NSScrollView(frame:CGRect(x:0,y:0,width:470,height:200))
        let text=NSTextView(frame:scroll.bounds)
        text.isEditable=false;text.string=code;text.font=NSFont.monospacedSystemFont(ofSize:12,weight:.regular)
        text.isVerticallyResizable=true;text.textContainer?.widthTracksTextView=true
        scroll.documentView=text;scroll.hasVerticalScroller=true
        alert.accessoryView=scroll;alert.addButton(withTitle:"取消");alert.addButton(withTitle:"运行一次")
        NSApp.activate(ignoringOtherApps:true)
        if alert.runModal()==NSApplication.ModalResponse.alertSecondButtonReturn{ScriptRunner.shared.launch(code)}
    }
    private static var isReviewing=false
}
