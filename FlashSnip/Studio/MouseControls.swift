import UniformTypeIdentifiers
import AppKit
import SwiftUI
import Carbon
import Combine

enum MouseVerb:String,Codable,CaseIterable {
    case wheel="滚轮",click="单击",twice="双击",drag="拖动"
}
struct MouseBinding:Codable,Equatable {
    var button:Int
    var mods:Int
    var verb:MouseVerb
    init(_ button:Int = -1,_ mods:Int=0,_ verb:MouseVerb = .click){self.button=button;self.mods=mods;self.verb=verb}
    static let buttonNames=["左键","右键","中键","X1","X2"]
    var selected:Bool {button>=0}
    var label:String {
        guard selected else{return "无"}
        if verb == .wheel{return "滚轮"}
        return Self.buttonNames.indices.contains(button) ? Self.buttonNames[button]+verb.rawValue:"无"
    }
    var text:String{HotkeyManager.modifierString(from:UInt32(clamping:mods))+label}
    var tag:Int{button<0 ? -1:button+(verb == .twice ? 5:0)}
    func collides(_ b:Self)->Bool{
        guard selected,b.selected,button==b.button,mods==b.mods else{return false}
        if verb==b.verb{return true}
        return [.click,.twice].contains(verb) && [.click,.twice].contains(b.verb)
    }
}
struct MouseCommand:Identifiable {
    let id:String
    let title:String
    let standard:MouseBinding
    let output:CaptureOutput?
    init(_ key:String,_ title:String,_ binding:MouseBinding,_ output:CaptureOutput?=nil){id=key;self.title=title;standard=binding;self.output=output}
    var global:Bool{output != nil}
    static let pin:[Self]=[
        .init("scale","缩放",.init(0,0,.wheel)),
        .init("fine","精细缩放",.init(0,optionKey,.wheel)),
        .init("alpha","调节不透明度",.init(0,cmdKey,.wheel)),
        .init("reset","重置大小与不透明度",.init(2)),
        .init("close","关闭",.init(0,0,.twice)),
        .init("copyClose","复制并关闭",.init()),
        .init("destroy","销毁",.init()),
        .init("copy","复制内容",.init()),
        .init("plain","复制文字",.init(1,shiftKey)),
        .init("crop","选择缩略图范围",.init(1,0,.drag)),
        .init("thumb","缩略图",.init(0,shiftKey,.twice)),
        .init("pan","移动缩略图范围",.init(0,shiftKey,.drag)),
        .init("menu","显示菜单",.init(1)),
        .init("annotate","原位标注",.init()),
        .init("move","移动或缩放窗口",.init(0,0,.drag)),
        .init("force","忽略文字移动窗口",.init(0,optionKey,.drag)),
        .init("drag","将内容拖到其他应用",.init(0,cmdKey,.drag)),
        .init("multi","多选贴图",.init(0,cmdKey))
    ]
    static let global:[Self]=[
        .init("gPin","截图并贴图",.init(-1,0,.drag),.pin),
        .init("gCopy","截图并复制",.init(-1,0,.drag),.copy),
        .init("gText","识别文字并复制",.init(-1,0,.drag),.copyText),
        .init("gQuick","截图并快速保存",.init(-1,0,.drag),.quickSave),
        .init("gTranslate","截图并翻译",.init(-1,0,.drag),.read(.translate)),
        .init("gEdit","截图并编辑",.init(-1,0,.drag),.toolbar),
        .init("gSave","截图并另存为",.init(-1,0,.drag),.save),
        .init("gScroll","滚动截长图",.init(-1,0,.drag),.long),
        .init("gRecord","录屏或录动图",.init(-1,0,.drag),.movie),
        .init("gFormula","公式识别",.init(-1,0,.drag),.read(.formula))
    ]
    static let all=pin+global
    static let index=Dictionary(uniqueKeysWithValues:all.map{($0.id,$0)})
}
final class MouseBook:ObservableObject {
    static let shared=MouseBook()
    static let storage="loomMouseMap1"
    @Published private(set) var changes=[String:MouseBinding]()
    @Published private(set) var ignore=[String]()
    private let prefs:UserDefaults
    init(_ defaults:UserDefaults = .standard){
        prefs=defaults;reload()
    }
    func reload(){
        let raw=prefs.data(forKey:Self.storage).flatMap{try? JSONDecoder().decode([String:MouseBinding].self,from:$0)} ?? [:]
        changes=raw.filter{id,b in
            guard let item=MouseCommand.index[id],(-1...4).contains(b.button),b.mods & ~(cmdKey|controlKey|optionKey|shiftKey)==0 else{return false}
            return b.verb==item.standard.verb || [.click,.twice].contains(b.verb) && [.click,.twice].contains(item.standard.verb)
        }
        ignore=prefs.stringArray(forKey:"loomMouseIgnore") ?? []
    }
    func get(_ item:MouseCommand)->MouseBinding{changes[item.id] ?? item.standard}
    func set(_ item:MouseCommand,_ new:MouseBinding){
        if new==item.standard{changes.removeValue(forKey:item.id)}else{changes[item.id]=new}
        save(global:item.global)
    }
    func save(global:Bool){
        if let data=try? JSONEncoder().encode(changes){prefs.set(data,forKey:Self.storage)}
        prefs.set(ignore,forKey:"loomMouseIgnore")
        if global && self === MouseBook.shared {GlobalSnip.shared.configure()}
    }
    func exception(_ value:String,remove:Bool=false){
        let term=value.trimmingCharacters(in:.whitespacesAndNewlines)
        if remove{ignore.removeAll{$0==term}}
        else if !term.isEmpty && !ignore.contains(term){ignore.append(term)}
        save(global:false)
    }
    func clear(_ global:Bool,restore:Bool){
        var updated=changes
        for item in global ? MouseCommand.global:MouseCommand.pin {
            if restore{updated.removeValue(forKey:item.id)}else{updated[item.id]=MouseBinding(-1,0,item.standard.verb)}
        }
        if restore && global{ignore=[];prefs.set(false,forKey:"loomMouseMask")}
        changes=updated;save(global:global)
    }
    func conflict(_ spec:MouseCommand)->MouseCommand?{
        let binding=get(spec)
        return (spec.global ? MouseCommand.global:MouseCommand.pin).first{$0.id != spec.id && binding.collides(get($0))}
    }
    func issue(_ spec:MouseCommand)->String?{
        let b=get(spec)
        guard b.selected else{return nil}
        if spec.global && b.mods==0{return "请至少选择一个辅助键"}
        if !spec.global && b.verb == .click && b.button==0 && b.mods==0{return "左键单击需要辅助键"}
        if let conflict=conflict(spec){return "与「"+conflict.title+"」冲突"}
        return nil
    }
    func action(button:Int,mods:Int,verb:MouseVerb,global:Bool=false)->MouseCommand?{
        guard button>=0,!(global && mods==0) else{return nil}
        let query=MouseBinding(button,mods,verb)
        let entries=global ? MouseCommand.global:MouseCommand.pin
        guard let match=entries.first(where:{get($0)==query}),issue(match)==nil else{return nil}
        return match
    }
    var configured:Bool{MouseCommand.global.contains{get($0).selected && issue($0)==nil}}
}
enum ProcessFilter {
    static func matches(_ patterns:[String],values:[String])->Bool{
        for key in patterns where !key.isEmpty && key.count<1024{
            let p=key.lowercased()
            for name in values {
                let text=name.lowercased()
                if p==text || text.hasSuffix("/"+p){return true}
                if !p.contains("*"){continue}
                let chunks=p.split(separator:"*",omittingEmptySubsequences:true)
                if chunks.isEmpty{return true}
                var tail=text[...],matched=true
                if !p.hasPrefix("*") && !text.hasPrefix(String(chunks[0])){continue}
                for token in chunks{
                    guard let range=tail.range(of:String(token)) else{matched=false;break}
                    tail=tail[range.upperBound...]
                }
                if matched && (p.hasSuffix("*") || text.hasSuffix(String(chunks.last!))){return true}
            }
        }
        return false
    }
    static func excludes(_ patterns:[String],app:NSRunningApplication?)->Bool{
        guard let app else{return false}
        return matches(patterns,values:[app.bundleIdentifier,app.localizedName,app.bundleURL?.path,app.executableURL?.path,app.executableURL?.lastPathComponent].compactMap{$0})
    }
}
struct MousePreferences:View {
    let global:Bool
    @ObservedObject private var book=MouseBook.shared
    @ObservedObject private var snip=GlobalSnip.shared
    @AppStorage("loomMouseMask") private var mask=false
    @State private var expanded=false
    @State private var trusted=AXIsProcessTrusted()
    @State private var captureReady=CGPreflightScreenCaptureAccess()
    var body:some View{
        VStack(alignment:.leading,spacing:11){
            if global{
                HStack{
                    Toggle("拖动时显示遮罩",isOn:$mask)
                    Spacer()
                    Button("忽略程序 · \(book.ignore.count)"){expanded.toggle()}.popover(isPresented:$expanded){exceptions}
                }
                if !trusted || !captureReady {
                    HStack{
                        Image(systemName:"hand.raised").foregroundStyle(.orange)
                        Text("全局拖动需要屏幕录制和辅助功能权限。").font(.callout)
                        Spacer()
                        if !captureReady{Button("屏幕录制"){Loom.delegate?.askForCapture()}}
                        if !trusted{Button("辅助功能"){if let link=URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"){NSWorkspace.shared.open(link)}}}
                    }.controlSize(.small)
                }else if book.configured {
                    Label(snip.running ? "已启用。暂停全局快捷键时也会暂停鼠标动作。":"全局鼠标未启用，检查快捷键暂停状态。",systemImage:snip.running ? "checkmark.circle":"pause.circle").font(.callout)
                }
            }
            HStack{
                Text(global ? "先勾选辅助键，再选择拖动的鼠标按键。":"可组合多个辅助键。左键单击需要至少一个辅助键。").font(.callout).foregroundStyle(.secondary)
                Spacer()
            }
            ScrollView{
                LazyVStack(spacing:0){
                    ForEach(global ? MouseCommand.global:MouseCommand.pin){item in
                        row(item)
                        Divider().padding(.leading,12)
                    }
                }
            }.background(Color(nsColor:.controlBackgroundColor),in:RoundedRectangle(cornerRadius:10)).clipShape(RoundedRectangle(cornerRadius:10))
            HStack{
                Text("⌃ Control   ⌥ Option   ⇧ Shift   ⌘ Command").foregroundStyle(.secondary).font(.caption)
                Spacer()
                if global{Button("清除全部"){book.clear(true,restore:false)}}
                Button("恢复默认…"){
                    if Loom.confirm("恢复本页设置？",global ? "清空手势和忽略程序，关闭遮罩。":"恢复 18 项贴图手势，保留缩放、锁定和确认规则。",ok:"恢复"){book.clear(global,restore:true)}
                }
            }
        }.padding(17).onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)){_ in
            trusted=AXIsProcessTrusted();captureReady=CGPreflightScreenCaptureAccess()
            if global{snip.configure()}
        }
    }
    private func row(_ item:MouseCommand)->some View{
        let b=book.get(item),issue=book.issue(item)
        return HStack(spacing:7){
            Text(item.title).fontWeight(book.changes[item.id] != nil ? .medium:.regular).lineLimit(2)
            Spacer(minLength:0)
            ForEach([controlKey,optionKey,shiftKey,cmdKey],id:\.self){flag in
                let active=b.mods & flag != 0
                Button{
                    var changed=b;changed.mods ^= flag
                    book.set(item,changed)
                }label:{
                    Text(HotkeyManager.modifierString(from:UInt32(flag))).font(.system(size:14,weight:.medium))
                        .frame(width:26,height:24).background(active ? Color.accentColor:Color.secondary.opacity(0.1),in:RoundedRectangle(cornerRadius:5))
                        .foregroundStyle(active ? Color.white:Color.primary)
                }.buttonStyle(.plain)
            }
            Picker("",selection:Binding(get:{b.tag},set:{n in
                var val=b;val.button=n<0 ? -1:n%5
                if b.verb == .click || b.verb == .twice{val.verb=n>=5 ? .twice:.click}
                book.set(item,val)
            })){
                Text("无").tag(-1)
                if b.verb == .wheel {Text("滚轮").tag(0)}
                else{ForEach(0..<5,id:\.self){i in
                    if b.verb == .drag {Text(MouseBinding.buttonNames[i]+"拖动").tag(i)}
                    else{Text(MouseBinding.buttonNames[i]+"单击").tag(i);Text(MouseBinding.buttonNames[i]+"双击").tag(i+5)}
                }}
            }.labelsHidden().frame(width:119)
            Image(systemName:issue != nil ? "exclamationmark.triangle.fill":b.selected ? "checkmark.circle.fill":"minus.circle")
                .foregroundStyle(issue != nil ? Color.orange:b.selected ? Color.green:Color.secondary)
                .help(issue ?? (b.selected ? "可用":"未设置")).frame(width:19)
        }.padding(.horizontal,12).padding(.vertical,8)
    }
    private var exceptions:some View{
        VStack(alignment:.leading,spacing:10){
            Text("忽略前台程序").font(.headline)
            Text("接受应用标识、应用名称和路径。可用 * 匹配多个程序。").font(.caption).foregroundStyle(.secondary)
            List{
                ForEach(book.ignore,id:\.self){key in
                    HStack{Text(key).lineLimit(1);Spacer();Button{book.exception(key,remove:true)}label:{Image(systemName:"minus.circle")}.buttonStyle(.plain)}
                }
            }
            HStack{
                Menu("运行中的应用"){
                    ForEach(NSWorkspace.shared.runningApplications.filter{$0.activationPolicy == .regular && $0.bundleIdentifier != nil},id:\.processIdentifier){app in
                        Button(app.localizedName ?? ""){book.exception(app.bundleIdentifier ?? "")}
                    }
                }.fixedSize()
                Button("选择应用…"){if let app=Loom.pick([.applicationBundle]).first{book.exception(app.path)}}
                Button("手动输入…"){if let text=Loom.prompt("忽略的程序或路径",hint:"多个条目用英文逗号分隔"){for key in text.components(separatedBy:","){book.exception(key)}}}
            }
        }.padding(15).frame(width:410,height:310)
    }
}
