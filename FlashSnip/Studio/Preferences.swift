import SwiftUI
import AppKit
import Carbon
import Combine
import UniformTypeIdentifiers

enum ShortcutProfiles {
    /// Physical keys on the Mac. Global shortcuts use Control. Commands inside
    /// a capture or a pin have their own modifier choices in KeySpec.
    static let primary:[(StudioKey,KeyChord)] = [
        (.captureArea,.init(kVK_ANSI_1,controlKey)),
        (.customArea,.init(kVK_ANSI_1,optionKey)),
        (.quickCapture,.init(kVK_ANSI_1,controlKey|optionKey)),
        (.pinFromClipboard,.init(kVK_ANSI_2,controlKey)),
        (.restorePin,.init(kVK_ANSI_3,controlKey)),
        (.nextGroup,.init(kVK_ANSI_Grave,controlKey)),
        (.closePins,.init(kVK_ANSI_2,optionKey)),
        (.togglePins,.init(kVK_ANSI_2,controlKey|shiftKey))
    ]
    static let pixpin=Dictionary(uniqueKeysWithValues:primary)
    static let order=primary.map{$0.0}+StudioKey.allCases.filter{pixpin[$0]==nil}
    /// A separate opt-in preset for running the two applications at once.
    static let parallel:[StudioKey:KeyChord] = {
        let keys=[kVK_ANSI_1,kVK_ANSI_2,kVK_ANSI_3,kVK_ANSI_4,kVK_ANSI_5,kVK_ANSI_6,
                  kVK_ANSI_7,kVK_ANSI_8,kVK_ANSI_9,kVK_ANSI_0,kVK_ANSI_Grave]
        let slots:[StudioKey]=[.captureArea,.pinFromClipboard,.restorePin,.togglePins,.captureOCR,
                               .scrollCapture,.recordArea,.customArea,.captureFullScreen,.historyOverlay,.nextGroup]
        return Dictionary(uniqueKeysWithValues:zip(slots,keys).map{($0.0,KeyChord($0.1,controlKey|shiftKey))})
    }()
    static func apply(_ original:Bool,defaults d:UserDefaults = .standard){
        for key in StudioKey.allCases {
            [key.keyCodeKey,key.modifiersKey,key.disabledKey].forEach{d.removeObject(forKey:$0)}
            guard !original else{continue}
            if let chord=parallel[key] {
                d.set(chord.code,forKey:key.keyCodeKey)
                d.set(chord.mods,forKey:key.modifiersKey)
            }else{d.set(true,forKey:key.disabledKey)}
        }
    }
    /// 1.0.0's optional six-key preset wrote out every slot. Only upgrade
    /// an exact preset, leaving individual user changes, including clears, intact.
    @discardableResult static func upgrade(_ d:UserDefaults = .standard)->Bool {
        for key in StudioKey.allCases {
            if let chord=pixpin[key],key != .closePins,key != .togglePins {
                guard d.object(forKey:key.keyCodeKey) as? Int == chord.code,
                      d.object(forKey:key.modifiersKey) as? Int == chord.mods,
                      !d.bool(forKey:key.disabledKey) else{return false}
            }else{
                guard d.bool(forKey:key.disabledKey),d.object(forKey:key.keyCodeKey)==nil,
                      d.object(forKey:key.modifiersKey)==nil else{return false}
            }
        }
        apply(true,defaults:d)
        return true
    }
    static func carbonModifiers(_ flags:NSEvent.ModifierFlags)->UInt32 {
        var value=0
        if flags.contains(.control){value |= controlKey}
        if flags.contains(.shift){value |= shiftKey}
        if flags.contains(.command){value |= cmdKey}
        if flags.contains(.option){value |= optionKey}
        return UInt32(value)
    }
}
@MainActor final class KeyListener:ObservableObject {
    @Published var recording:String?
    private var token:Any?
    private var windowObserver:Any?
    private var held=HeldModifier()
    func stop(){
        if let token {NSEvent.removeMonitor(token);self.token=nil;HotkeyManager.shared.resume()}
        if let windowObserver{NotificationCenter.default.removeObserver(windowObserver);self.windowObserver=nil}
        recording=nil;held.cancel()
    }
    func begin(_ id:String,allowPlain:Bool=false,onChange:@escaping (UInt32,UInt32)->Void){
        let was=recording;stop()
        if was==id{return}
        recording=id
        HotkeyManager.shared.suspend()
        windowObserver=NotificationCenter.default.addObserver(forName:NSWindow.didResignKeyNotification,object:NSApp.keyWindow,queue:.main){[weak self] _ in
            MainActor.assumeIsolated {self?.stop()}
        }
        token=NSEvent.addLocalMonitorForEvents(matching:allowPlain ? [.keyDown,.flagsChanged]:.keyDown){[weak self] event in
            guard let self else {return event}
            if event.type == .flagsChanged{
                if let key=self.held.change(event.modifierFlags){
                    self.stop();onChange(UInt32(key.code),UInt32(key.mods))
                }
                return nil
            }
            self.held.cancel()
            let code=UInt32(event.keyCode)
            let mods=ShortcutProfiles.carbonModifiers(event.modifierFlags)
            if !allowPlain && mods==0 && code==kVK_Escape {self.stop();return nil}
            if !allowPlain && mods==0 && !HotkeyManager.isFunctionKey(code){NSSound.beep();return nil}
            self.stop()
            onChange(code,mods)
            return nil
        }
    }
}
struct StudioPrefs:View {
    enum Page:String,CaseIterable {
        case global="全局快捷键",local="内置快捷键",mouse="贴图鼠标",gestures="全局鼠标",capture="截图与标注",movies="录屏",pins="贴图",save="保存",orb="悬浮球",ignore="应用例外",scripts="自定义动作",appearance="外观",recognition="识别与翻译",transfer="导入与导出"
        var icon:String{
            switch self {case .global:return "keyboard";case .local:return "command";case .mouse:return "computermouse";case .gestures:return "cursorarrow.motionlines";case .capture:return "viewfinder";case .movies:return "record.circle";case .pins:return "pin";case .save:return "folder";case .orb:return "circle.grid.2x2";case .ignore:return "app.badge";case .scripts:return "curlybraces";case .appearance:return "paintpalette";case .recognition:return "text.viewfinder";case .transfer:return "arrow.left.arrow.right"}
        }
    }
    static func open(_ tab:Page = .global) {
        let win=LoomWindow.present(id:"preferences",title:"FlashSnip · 快捷键与偏好",size:.init(width:826,height:610),minimum:.init(width:734,height:476)){StudioPrefs(page:tab)}
        if win.window?.isVisible==true { NotificationCenter.default.post(name:NSNotification.Name("local.pinloom.prefTab"),object:tab.rawValue) }
    }
    @State var page:Page
    @State private var search=""
    @State private var refreshed=0
    @StateObject private var listener=KeyListener()
    @AppStorage("loomPauseKeys") private var paused=false
    @State private var ignored=UserDefaults.standard.stringArray(forKey:"loomIgnoredApps") ?? []
    private var selected:[StudioKey] {ShortcutProfiles.order.filter{search.isEmpty || $0.label.localizedCaseInsensitiveContains(search) || $0.keyHint.localizedCaseInsensitiveContains(search)}}
    var body:some View {
        VStack(spacing:0){
            HStack{
                StudioTitle(title:"快捷键与偏好")
                Spacer()
                Button{Loom.delegate?.openSettings()}label:{Label("更多设置",systemImage:"gearshape")}.buttonStyle(.borderless)
            }.padding(.trailing,19)
            Divider()
            HStack(spacing:0){
                ScrollView {
                    VStack(spacing:5){
                        ForEach(Page.allCases,id:\.self){tab in
                            Button{page=tab}label:{
                                HStack(spacing:9) {
                                    Image(systemName:tab.icon).frame(width:20).foregroundStyle(tab==page ? Color.accentColor:.secondary)
                                    Text(tab.rawValue).lineLimit(1).font(.system(size:13,weight:page==tab ? .medium:.regular)).fixedSize()
                                    Spacer()
                                }.padding(.horizontal,11).frame(height:32).background(page==tab ? Color.accentColor.opacity(0.15):.clear,in:RoundedRectangle(cornerRadius:8))
                            }.buttonStyle(.plain)
                        }
                    }.padding(11)
                }.frame(width:161)
                Divider()
                Group{
                    switch page {
                    case .global:globalPanel
                    case .local:KeyPreferences()
                    case .mouse:MousePreferences(global:false)
                    case .gestures:MousePreferences(global:true)
                    case .capture:CapturePreferences()
                    case .movies:MoviePreferences()
                    case .save:OutputPreferences()
                    case .pins:PinPreferences()
                    case .orb:OrbPreferences()
                    case .ignore:ignorePanel
                    case .scripts:ScriptPreferences()
                    case .recognition:RecognitionPreferences()
                    case .appearance:AppearancePreferences()
                    case .transfer:TransferPreferences()
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }.background(Color(nsColor:.windowBackgroundColor))
            .onDisappear{listener.stop()}
            .onChange(of:page){_,_ in listener.stop()}
            .onReceive(NotificationCenter.default.publisher(for:Notification.Name("local.pinloom.prefTab"))){n in if let raw=n.object as? String,let p=Page(rawValue:raw){page=p}}
            .onReceive(NotificationCenter.default.publisher(for:.loomChanged)){_ in refreshed+=1;ignored=UserDefaults.standard.stringArray(forKey:"loomIgnoredApps") ?? []}
    }
    private var globalPanel:some View {
        VStack(spacing:0){
            HStack {
                Toggle("暂停全局快捷键",isOn:Binding(get:{paused},set:{_ in StudioKey.pauseKeys.start()}))
                Spacer()
                HStack {
                    Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                    TextField("查找操作或按键",text:$search).textFieldStyle(.plain).frame(width:162)
                    if !search.isEmpty {Button {search=""}label:{Image(systemName:"xmark.circle.fill")}.buttonStyle(.plain)}
                }.padding(7).background(Color.primary.opacity(0.055),in:RoundedRectangle(cornerRadius:8))
            }.padding(.horizontal,20).padding(.vertical,10)
            let busy=HotkeyManager.shared.failedSlots
            if !busy.isEmpty {
                HStack{
                    Image(systemName:"exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text("\(busy.count) 个快捷键被占用，请更改标黄的按键或退出冲突应用。").font(.callout)
                    Spacer()
                    Button("重新检测"){Loom.delegate?.rebindStudio()}
                }.padding(.horizontal,20).padding(.bottom,10)
            }
            Divider()
            ScrollView{
                LazyVStack(spacing:0){
                    ForEach(selected,id:\.rawValue){key in
                        HStack(spacing:12){
                            Image(systemName:key.glyph).frame(width:22).foregroundStyle(.secondary)
                            Text(key.label)
                            Spacer()
                            if busy.contains(key){Text("已占用").foregroundStyle(.orange).font(.callout)}
                            let id="global-\(key.rawValue)"
                            let current=listener.recording==id
                            Button{
                                listener.begin(id){code,mods in assign(key,code,mods)}
                            }label:{
                                Text(current ? "请按下组合键":(key.keyHint.isEmpty ? "点击设置":key.keyHint))
                                    .font(.system(size:12.5,weight:.medium,design:.rounded)).frame(width:124,height:23)
                            }.tint(current ? Loom.blue:nil)
                            Button{listener.stop();HotkeyManager.disableHotkey(for:key);Loom.delegate?.rebindStudio()}
                            label:{Image(systemName:"xmark.circle").foregroundStyle(.secondary)}.buttonStyle(.borderless).help("移除快捷键")
                        }.padding(.horizontal,22).frame(height:43)
                            .background(busy.contains(key) ? Color.orange.opacity(0.085):.clear)
                        Divider().padding(.leading,55)
                    }
                }.id(refreshed)
            }.background(Color(nsColor:.textBackgroundColor))
            Divider()
            HStack{
                Text(listener.recording==nil ? "点击按键框后按下组合键，或单独使用功能键。":"按 Esc 取消。").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Menu("切换方案"){
                    Button("恢复默认快捷键…"){changeProfile(true,includingLocal:true)}
                    Button("恢复全局快捷键…"){changeProfile(true)}
                    Divider()
                    Button("旧版键位 · ⌃⇧1 截图，⌃⇧2 贴图…"){changeProfile(false)}
                }.fixedSize()
            }.padding(16)
        }
    }
    private func assign(_ key:StudioKey,_ code:UInt32,_ mods:UInt32){
        if let other=StudioKey.allCases.first(where:{$0 != key && HotkeyManager.readHotkey(for:$0)==(code,mods)}) {
            guard Loom.confirm("这个按键用于「\(other.label)」","是否取消原来的绑定，改为「\(key.label)」？",ok:"更改") else {return}
        }
        if let custom=ScriptCatalog.shared.conflicting(code,mods) {
            guard Loom.confirm("此按键已用于「\(custom.title)」","要把它改为「\(key.label)」吗？",ok:"更改") else{return}
            ScriptCatalog.shared.clearKey(custom.id)
        }
        HotkeyManager.assignHotkey(for:key,keyCode:code,modifiers:mods)
        Loom.delegate?.rebindStudio()
    }
    private func changeProfile(_ original:Bool,includingLocal:Bool=false) {
        listener.stop()
        let message=original ? (includingLocal
            ? "恢复全局和八组内置快捷键。自定义按键将被替换，鼠标设置和自定义动作会保留。"
            : "恢复全局快捷键，包括 ⌃1 截图、⌃2 贴图、⌃3 恢复。内置快捷键和鼠标设置会保留。")
            : "替换全局快捷键，启用旧版的 ⌃⇧ 组合键。内置快捷键和鼠标设置会保留。"
        guard Loom.confirm("要替换当前按键吗？",message,ok:original ? "恢复":"切换") else{return}
        ShortcutProfiles.apply(original)
        if includingLocal{
            LocalKeys.shared.reset()
            ToolShortcutManager.reset()
            EditorCommandShortcutManager.Action.allCases.forEach{EditorCommandShortcutManager.reset($0)}
        }
        Loom.delegate?.rebindStudio()
    }
    private var ignorePanel:some View {
        VStack(alignment:.leading,spacing:14) {
            Text("当下列应用处于前台时，FlashSnip 会暂时释放全局快捷键。切换到其他应用后自动恢复。").font(.callout).foregroundStyle(.secondary)
            List {
                ForEach(ignored,id:\.self){id in
                    HStack{
                        if let u=NSWorkspace.shared.urlForApplication(withBundleIdentifier:id) {
                            Image(nsImage:NSWorkspace.shared.icon(forFile:u.path)).resizable().frame(width:26,height:26)
                            Text(u.deletingPathExtension().lastPathComponent)
                        }
                        Text(id).foregroundStyle(.secondary)
                        Spacer();Button{ignored.removeAll{$0==id};persistIgnore()}label:{Image(systemName:"minus.circle")}.buttonStyle(.plain)
                    }.padding(.vertical,6)
                }
            }.clipShape(RoundedRectangle(cornerRadius:10))
            HStack {
                Button("选择应用…"){
                    let panel=NSOpenPanel();panel.allowedContentTypes=[.applicationBundle];panel.allowsMultipleSelection=true
                    panel.directoryURL=URL(fileURLWithPath:"/Applications")
                    if panel.runModal() == .OK { for url in panel.urls { if let id=Bundle(url:url)?.bundleIdentifier {add(id)} } }
                }
                Menu("正在运行的应用"){
                    ForEach(NSWorkspace.shared.runningApplications.filter{$0.activationPolicy == .regular},id:\.processIdentifier){app in
                        if let id=app.bundleIdentifier,id != Bundle.main.bundleIdentifier {Button(app.localizedName ?? id){add(id)}}
                    }
                }.fixedSize()
            }
        }.padding(22)
    }
    private func add(_ id:String){if !ignored.contains(id) && id != Bundle.main.bundleIdentifier {ignored.append(id);persistIgnore()}}
    private func persistIgnore(){UserDefaults.standard.set(ignored,forKey:"loomIgnoredApps");HotkeyManager.shared.updateScope()}
}
