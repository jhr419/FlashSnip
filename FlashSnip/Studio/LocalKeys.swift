import AppKit
import Carbon
import Combine
import SwiftUI

enum KeyZone:String,CaseIterable {
    case common="截图与贴图",capture="截图",scroll="长截图",pin="贴图窗口",image="图像贴图",motion="动态贴图",text="文本贴图",live="窗口贴图"
    static var screen:[Self]{[.capture,.common]}
    static var long:[Self]{[.scroll]}
}
struct KeyChord:Codable,Equatable,Hashable {
    static let standalone=240
    static let none=KeyChord(65535)
    var code:Int
    var mods:Int
    init(_ key:Int,_ flags:Int=0){code=key;mods=flags}
    init(_ event:NSEvent){code=Int(event.keyCode);mods=Int(ShortcutProfiles.carbonModifiers(event.modifierFlags))}
    static let pad:[Int:Int]=[
        kVK_ANSI_Keypad0:kVK_ANSI_0,kVK_ANSI_Keypad1:kVK_ANSI_1,kVK_ANSI_Keypad2:kVK_ANSI_2,
        kVK_ANSI_Keypad3:kVK_ANSI_3,kVK_ANSI_Keypad4:kVK_ANSI_4,kVK_ANSI_Keypad5:kVK_ANSI_5,
        kVK_ANSI_Keypad6:kVK_ANSI_6,kVK_ANSI_Keypad7:kVK_ANSI_7,kVK_ANSI_Keypad8:kVK_ANSI_8,
        kVK_ANSI_Keypad9:kVK_ANSI_9,kVK_ANSI_KeypadEnter:kVK_Return,kVK_ANSI_KeypadPlus:kVK_ANSI_Equal,
        kVK_ANSI_KeypadMinus:kVK_ANSI_Minus,kVK_ANSI_KeypadDecimal:kVK_ANSI_Period,kVK_ANSI_KeypadDivide:kVK_ANSI_Slash,
        kVK_ANSI_KeypadEquals:kVK_ANSI_Equal
    ]
    func normalized(_ merged:Bool)->Self{merged ? KeyChord(Self.pad[code] ?? code,mods):self}
    var flags:NSEvent.ModifierFlags{
        var result=NSEvent.ModifierFlags()
        if mods & optionKey != 0{result.insert(.option)}
        if mods & controlKey != 0{result.insert(.control)}
        if mods & shiftKey != 0{result.insert(.shift)}
        if mods & cmdKey != 0{result.insert(.command)}
        return result
    }
    var label:String {
        if self == .none{return "未设置"}
        let prefix=HotkeyManager.modifierString(from:UInt32(clamping:mods))
        if code==Self.standalone{return prefix}
        if let regular=Self.pad[code]{
            return prefix+"Num "+(code==kVK_ANSI_KeypadPlus ? "+":HotkeyManager.keyString(from:UInt32(regular)))
        }
        return prefix+HotkeyManager.keyString(from:UInt32(clamping:code))
    }
    func substitute(_ source:NSEvent,up:Bool=false)->NSEvent {
        let values:[Int:String]=[kVK_ANSI_C:"c",kVK_ANSI_Z:"z",kVK_ANSI_V:"v",kVK_ANSI_S:"s",kVK_ANSI_W:"w",kVK_ANSI_A:"a",kVK_ANSI_E:"e",kVK_ANSI_Q:"q",kVK_ANSI_D:"d",kVK_ANSI_T:"t",kVK_ANSI_P:"p",kVK_ANSI_R:"r",kVK_Space:" ",kVK_Tab:"\t",kVK_Escape:"\u{1B}",kVK_Return:"\r"]
        let text=values[code] ?? ""
        return NSEvent.keyEvent(with:up ? .keyUp:.keyDown,location:source.locationInWindow,modifierFlags:flags,timestamp:source.timestamp,
                                 windowNumber:source.windowNumber,context:nil,characters:text,charactersIgnoringModifiers:text,isARepeat:source.type == .keyDown && source.isARepeat,keyCode:UInt16(clamping:code)) ?? source
    }
}

struct KeySpec:Identifiable,Equatable {
    let id:String
    let title:String
    let zone:KeyZone
    var standard:KeyChord
    var scroll:Bool {["exit","close","copy","pin","save","quick","text","undo","accept"].contains(id)}
    var modifier:Bool {id=="lens" || id=="format"}
    static let all:[Self]={
        var specs=[Self]()
        var z=KeyZone.common
        func add(_ id:String,_ name:String,_ key:Int,_ mods:Int=0){
            specs.append(Self(id:id,title:name,zone:z,standard:KeyChord(key,mods)))
        }
        let digits=[kVK_ANSI_0,kVK_ANSI_1,kVK_ANSI_2,kVK_ANSI_3,kVK_ANSI_4,kVK_ANSI_5,kVK_ANSI_6,kVK_ANSI_7,kVK_ANSI_8,kVK_ANSI_9]
        let directions=[("up","上",kVK_UpArrow,kVK_ANSI_W),("down","下",kVK_DownArrow,kVK_ANSI_S),("left","左",kVK_LeftArrow,kVK_ANSI_A),("right","右",kVK_RightArrow,kVK_ANSI_D)]
        add("exit","关闭",kVK_Escape)
        add("close","关闭 · 备用",kVK_ANSI_W,cmdKey)
        add("copy","复制",kVK_ANSI_C,cmdKey)
        add("save","另存为",kVK_ANSI_S,cmdKey)
        add("quick","快速保存",kVK_ANSI_S,cmdKey|shiftKey)
        add("print","打印",kVK_ANSI_P,cmdKey)
        add("text","识别文字并复制",kVK_ANSI_C,shiftKey)
        add("translate","翻译",kVK_ANSI_Q,optionKey)
        add("document","文档识别",kVK_ANSI_E,shiftKey)
        add("table","表格识别",kVK_ANSI_Q,shiftKey)
        add("formula","公式识别",kVK_ANSI_F,shiftKey)
        add("board","加入拼图",kVK_ANSI_D,optionKey)
        add("undo","撤销标注",kVK_ANSI_Z,cmdKey)
        add("redo","重做标注",kVK_ANSI_Y,cmdKey)
        add("clear","清除所有标注",kVK_ANSI_Z,cmdKey|shiftKey)
        add("reedit","启用或禁用二次编辑",kVK_ANSI_E,cmdKey)
        for (n,label) in ["几何图形","折线","箭头","序号","铅笔","荧光笔","马赛克","文本","橡皮擦","聚光灯"].enumerated(){
            let i=(n+1)%10;add("mark\(i)",label,digits[i],shiftKey)
        }
        add("background","移除背景",kVK_ANSI_B,shiftKey)
        add("water","水印",kVK_ANSI_Minus,shiftKey)
        add("loupe","放大镜标注",kVK_ANSI_Equal,shiftKey)
        add("privacy","自动马赛克",kVK_ANSI_LeftBracket,shiftKey)
        add("lens","显示放大镜与辅助线",KeyChord.standalone,optionKey)
        add("color","复制颜色",kVK_ANSI_C)
        add("point","复制鼠标坐标",kVK_ANSI_C,optionKey)
        add("format","下一个颜色格式",KeyChord.standalone,shiftKey)
        for (d,name,_,key) in directions{add("cursor."+d,"向"+name+"微移光标",key)}
        add("wheelUp","模拟滚轮上滚",kVK_ANSI_Equal)
        add("wheelDown","模拟滚轮下滚",kVK_ANSI_Minus)
        z = .capture
        for (d,name,key,_) in directions{add("move."+d,"向"+name+"移动选区",key)}
        for (d,name,key,_) in directions{add("shrink."+d,"收缩选区"+name+"边缘",key,shiftKey)}
        for (d,name,key,_) in directions{add("expand."+d,"扩展选区"+name+"边缘",key,cmdKey)}
        add("all","选择显示器或全部屏幕",kVK_ANSI_A,cmdKey)
        add("snap","切换窗口与元素检测",kVK_Tab)
        add("nextMode","下一个截图模式",kVK_Tab,controlKey)
        add("prevMode","上一个截图模式",kVK_Tab,controlKey|shiftKey)
        add("olderArea","上一个选区",kVK_ANSI_R)
        add("newerArea","下一个选区",kVK_ANSI_R,shiftKey)
        add("older","上一张截图",kVK_ANSI_Comma)
        add("newer","下一张截图",kVK_ANSI_Period)
        add("pin","贴到屏幕",kVK_ANSI_T,cmdKey)
        add("accept","复制图像并结束",kVK_Return)
        add("include","保留或隐藏光标",kVK_ANSI_Grave)
        add("detect","条码检测或增加选区",kVK_ANSI_Q)
        add("subtract","减去选区",kVK_ANSI_E)
        add("showBar","切换标注栏",kVK_Space)
        add("help","按键提示",kVK_F1)
        add("coord","切换坐标模式",kVK_ANSI_P)
        add("refresh","按住刷新画面",kVK_F5)
        add("long","滚动截长图",kVK_ANSI_L)
        add("movie","屏幕录制",kVK_ANSI_G)
        add("pause","暂停或继续录制",65535)
        add("window","实时窗口贴图",kVK_ANSI_W,optionKey)
        add("codes","条码识别",65535)
        z = .scroll
        add("auto","自动滚动",kVK_ANSI_A)
        add("trimA","裁剪上方或左侧",kVK_ANSI_J)
        add("trimB","裁剪下方或右侧",kVK_ANSI_K)
        add("restart","重新开始或调整范围",kVK_ANSI_L)
        add("edit","编辑长图",kVK_ANSI_E)
        z = .pin
        add("destroy","销毁贴图",kVK_ANSI_D,cmdKey)
        add("destroyAlt","销毁贴图 · 备用",kVK_Escape,shiftKey)
        add("lock","锁定",kVK_ANSI_L)
        add("paste","替换剪贴板内容",kVK_ANSI_V,cmdKey)
        add("top","置顶",kVK_ANSI_T)
        add("annotate","编辑标注",kVK_Space)
        add("shadow","显示或隐藏蓝色边框与阴影",kVK_ANSI_Y)
        add("prefs","偏好设置",kVK_ANSI_P,cmdKey|shiftKey)
        for (d,name,key,_) in directions{add("nudge."+d,"向"+name+"移动窗口",key)}
        add("plain","复制纯文本",kVK_ANSI_C,shiftKey|cmdKey)
        add("html","复制 HTML",kVK_ANSI_C,optionKey|cmdKey)
        add("thumb","缩略图",kVK_ANSI_R)
        add("name","重命名",kVK_F2)
        add("hideMarks","隐藏或显示标注",kVK_ANSI_H)
        add("newGroup","移到新分组",kVK_ANSI_G)
        add("others","隐藏其他贴图",kVK_ANSI_V)
        add("hide","隐藏所选贴图",kVK_ANSI_B)
        add("selectPins","全选可见贴图",kVK_ANSI_A,shiftKey)
        add("next","下一张贴图",kVK_Tab)
        let operations=["重置处理","右转 90°","左转 90°","水平翻转","垂直翻转","灰度","反色","亮度增加 10%","亮度减少 10%"]
        z = .image
        add("selectReading","全选识别文字",kVK_ANSI_A,cmdKey)
        for (n,label) in operations.enumerated(){add("image\(n)",label,digits[n])}
        add("brighter","增加不透明度",kVK_ANSI_RightBracket)
        add("dimmer","减少不透明度",kVK_ANSI_LeftBracket)
        add("selection","选择图中文字",kVK_ANSI_E)
        add("scan","识别条码",kVK_ANSI_D,shiftKey)
        z = .motion
        add("play","播放与暂停",kVK_Space)
        add("step","下一帧",kVK_RightArrow)
        add("back","上一帧",kVK_LeftArrow)
        add("faster","提高速度",kVK_UpArrow)
        add("slower","降低速度",kVK_DownArrow)
        add("normal","恢复原速",kVK_ANSI_R)
        z = .text
        add("selectionText","切换文字选择",kVK_ANSI_E)
        add("noFormat","忽略格式",kVK_ANSI_F)
        add("selectText","选择全部文字",kVK_ANSI_A,cmdKey)
        z = .live
        add("freeze","停止跟随并转为图片",kVK_ANSI_P)
        for (n,label) in operations.prefix(5).enumerated(){add("window\(n)",label,digits[n])}
        return specs
    }()
    static let index=Dictionary(uniqueKeysWithValues:all.map{($0.id,$0)})
}

final class LocalKeys:ObservableObject {
    static let shared=LocalKeys()
    static let dataKey="loomActionKeys",padKey="loomCombineKeypad"
    @Published private(set) var map=[String:KeyChord]()
    @Published private(set) var combined=true
    private var table=[KeyZone:[KeyChord:KeySpec]]()
    private var blocked=[KeyZone:Set<KeyChord>]()
    private let prefs:UserDefaults
    init(_ defaults:UserDefaults = .standard){
        prefs=defaults
        reload()
    }
    func reload(){
        let stored=prefs.data(forKey:Self.dataKey).flatMap{try? JSONDecoder().decode([String:KeyChord].self,from:$0)} ?? [:]
        map=stored.filter{key,entry in
            guard KeySpec.index[key] != nil else{return false}
            return entry == .none || ((0...127).contains(entry.code) || (entry.code==KeyChord.standalone && entry.mods != 0)) && entry.mods & ~(cmdKey|controlKey|optionKey|shiftKey)==0
        }
        combined=prefs.object(forKey:Self.padKey) as? Bool ?? true
        rebuild()
    }
    private func rebuild(){
        table.removeAll(keepingCapacity:true);blocked.removeAll(keepingCapacity:true)
        for entry in KeySpec.all{
            let chord=get(entry.id).normalized(combined)
            let zones=entry.scroll ? [entry.zone,.scroll]:[entry.zone]
            for z in zones {
                if chord != .none {table[z,default:[:]][chord]=entry}
                if chord != entry.standard && entry.standard != .none{blocked[z,default:[]].insert(entry.standard)}
            }
        }
    }
    private func store(){
        if let data=try? JSONEncoder().encode(map){prefs.set(data,forKey:Self.dataKey)}
        prefs.set(combined,forKey:Self.padKey)
        rebuild()
        if self === LocalKeys.shared {HotkeyManager.shared.bindRecordingKey()}
    }
    func get(_ name:String)->KeyChord{map[name] ?? KeySpec.index[name]?.standard ?? .none}
    func label(_ name:String)->String{let c=get(name);return c == .none ? "—":c.normalized(combined).label}
    func lookup(_ chord:KeyChord,in zones:[KeyZone])->KeySpec?{
        let k=chord.normalized(combined)
        for z in zones {if let match=table[z]?[k]{return match}}
        return nil
    }
    func matches(_ event:NSEvent,in zones:[KeyZone])->KeySpec?{lookup(KeyChord(event),in:zones)}
    func suppressed(_ chord:KeyChord,in zones:[KeyZone])->Bool{
        let k=chord.normalized(combined)
        if !combined && KeyChord.pad[chord.code] != nil{return true}
        return zones.contains{blocked[$0]?.contains(k) == true}
    }
    func conflicts(_ entry:KeySpec,chord:KeyChord,merged:Bool?=nil)->[KeySpec]{
        if chord == .none{return []}
        let merge=merged ?? combined
        return KeySpec.all.filter{other in
            guard other.id != entry.id,get(other.id).normalized(merge)==chord.normalized(merge) else{return false}
            if entry.zone == other.zone{return true}
            if other.zone == .scroll{return entry.scroll}
            if entry.zone == .scroll{return other.scroll}
            if entry.zone == .common || other.zone == .common{return true}
            // A pin type deliberately takes precedence over a generic pin action.
            return false
        }
    }
    func assign(_ entry:KeySpec,_ chord:KeyChord){
        var changes=map
        for other in conflicts(entry,chord:chord){changes[other.id] = KeyChord.none}
        let normalized=chord.normalized(combined)
        if normalized==entry.standard{changes.removeValue(forKey:entry.id)}else{changes[entry.id]=normalized}
        map=changes;store()
    }
    func setCombined(_ value:Bool){
        combined=value
        if combined{
            var adjusted=map
            for (id,k) in adjusted{
                guard let item=KeySpec.index[id] else{continue}
                let c=k.normalized(true)
                if k != c && !conflicts(item,chord:c).isEmpty{adjusted[id] = KeyChord.none}
                else{adjusted[id]=c}
            }
            map=adjusted
        }
        store()
    }
    func reset(){map=[:];combined=true;store()}
}

/// A modifier used by itself is sent on release. Pressing another key or the
/// mouse in the meantime turns it into an ordinary modifier.
struct HeldModifier {
    private var down=0
    mutating func cancel(){down=0}
    mutating func change(_ flags:NSEvent.ModifierFlags)->KeyChord?{
        let bits=Int(ShortcutProfiles.carbonModifiers(flags))
        defer{if bits==0{down=0}else if down == 0 && bits.nonzeroBitCount == 1{down=bits}else{down = -1}}
        return bits==0 && down>0 ? KeyChord(KeyChord.standalone,down):nil
    }
}
struct KeyPreferences:View {
    @ObservedObject private var keys=LocalKeys.shared
    @StateObject private var listener=KeyListener()
    @State private var zone=KeyZone.common
    @State private var search=""
    private var results:[KeySpec]{
        let term=search.trimmingCharacters(in:.whitespaces)
        return KeySpec.all.filter{term.isEmpty ? $0.zone==zone:$0.title.localizedCaseInsensitiveContains(term) || keys.label($0.id).localizedCaseInsensitiveContains(term)}
    }
    var body:some View{
        VStack(spacing:12){
            HStack(spacing:14){
                Picker("场景",selection:$zone){ForEach(KeyZone.allCases,id:\.self){z in Text(z.rawValue).tag(z)}}
                    .fixedSize().onChange(of:zone){_,_ in search="";listener.stop()}
                TextField("按名称或按键搜索全部场景",text:$search).textFieldStyle(.roundedBorder)
            }
            HStack{
                Text(listener.recording==nil ? "点击按键进行录入。类型专用按键优先于通用贴图按键。":"按下组合键，或单独按下再松开一个修饰键。").foregroundStyle(.secondary).font(.callout)
                Spacer()
                if listener.recording != nil {Button("取消录入"){listener.stop()}.controlSize(.small)}
            }
            ScrollView{
                LazyVStack(alignment:.leading,spacing:0){
                    ForEach(results){spec in
                        HStack(spacing:10){
                            if !search.isEmpty{Text(spec.zone.rawValue).font(.caption).foregroundStyle(.secondary).frame(width:70,alignment:.leading)}
                            Text(spec.title).fontWeight(keys.map[spec.id] != nil ? .semibold:.regular).lineLimit(2)
                            Spacer(minLength:6)
                            if keys.map[spec.id] != nil{
                                Button{assign(spec,spec.standard)}label:{Image(systemName:"arrow.uturn.backward")}.buttonStyle(.borderless).help("恢复默认按键 "+spec.standard.label)
                            }
                            Button{listen(spec)}label:{
                                Text(listener.recording==spec.id ? "请按键":keys.label(spec.id))
                                    .foregroundStyle(listener.recording==spec.id ? Color.accentColor:Color.primary).frame(width:92)
                            }.monospacedDigit().help("默认按键 "+spec.standard.label)
                            Button{listener.stop();keys.assign(spec,.none)}label:{Image(systemName:"xmark.circle.fill")}
                                .buttonStyle(.borderless).help("清除按键").disabled(keys.get(spec.id) == .none)
                        }.padding(.vertical,8).padding(.horizontal,12)
                        Divider().padding(.leading,12)
                    }
                    if results.isEmpty{Text("没有匹配的操作").foregroundStyle(.secondary).padding(16)}
                }
            }.background(Color(nsColor:.controlBackgroundColor),in:RoundedRectangle(cornerRadius:10)).clipShape(RoundedRectangle(cornerRadius:10))
            HStack{
                Toggle("混用小键盘和主键盘",isOn:Binding(get:{keys.combined},set:{value in
                    listener.stop()
                    if value && keys.map.contains(where:{KeyChord.pad[$0.value.code] != nil}) && !Loom.confirm("要合并数字键吗？","若两个数字键冲突，保留主键盘绑定。",ok:"合并"){return}
                    keys.setCombined(value)
                }))
                Spacer()
                Button("恢复全部内置按键…"){
                    listener.stop()
                    if Loom.confirm("恢复 8 个场景的内置按键？","保留全局快捷键、动作脚本和鼠标设置。",ok:"恢复"){keys.reset()}
                }
            }
        }.padding(17).onDisappear{listener.stop()}
    }
    private func listen(_ spec:KeySpec){
        listener.begin(spec.id,allowPlain:true){code,mod in assign(spec,KeyChord(Int(code),Int(mod)))}
    }
    private func assign(_ spec:KeySpec,_ chord:KeyChord){
        listener.stop()
        let conflicts=keys.conflicts(spec,chord:chord)
        if !conflicts.isEmpty && !Loom.confirm("「\(chord.label)」已被占用",conflicts.map{$0.zone.rawValue+" · "+$0.title}.joined(separator:"\n")+"\n要将按键改给「\(spec.title)」吗？",ok:"更改"){return}
        keys.assign(spec,chord)
    }
}
