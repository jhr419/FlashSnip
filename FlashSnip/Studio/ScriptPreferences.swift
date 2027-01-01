import SwiftUI
import AppKit
import Combine
import UniformTypeIdentifiers

/// Avoid smart quotes and automatic replacements in JavaScript, even with a
/// Chinese input method or system-wide text substitutions turned on.
struct CodePad:NSViewRepresentable {
    @Binding var source:String
    final class Coordinator:NSObject,NSTextViewDelegate {
        var cell:Binding<String>
        init(_ cell:Binding<String>){self.cell=cell}
        func textDidChange(_ note:Notification){
            if let v=note.object as? NSTextView{cell.wrappedValue=v.string}
        }
    }
    func makeCoordinator()->Coordinator{Coordinator($source)}
    func makeNSView(context:Context)->NSScrollView{
        let container=NSTextView.scrollableTextView()
        let view=container.documentView as! NSTextView
        view.isRichText=false
        view.allowsUndo=true
        view.isAutomaticQuoteSubstitutionEnabled=false
        view.isAutomaticTextReplacementEnabled=false
        view.isAutomaticDashSubstitutionEnabled=false
        view.isAutomaticSpellingCorrectionEnabled=false
        view.isContinuousSpellCheckingEnabled=false
        view.isGrammarCheckingEnabled=false
        view.isAutomaticLinkDetectionEnabled=false
        view.textContainerInset=NSSize(width:10,height:13)
        view.font = .monospacedSystemFont(ofSize:13,weight:.regular)
        view.delegate=context.coordinator
        view.string=source
        view.setAccessibilityLabel("JavaScript 代码")
        return container
    }
    func updateNSView(_ ns:NSScrollView,context:Context){
        context.coordinator.cell=$source
        if let view=ns.documentView as? NSTextView,view.string != source{
            view.string=source;view.undoManager?.removeAllActions(withTarget:view)
        }
    }
}

final class ScriptDraft:ObservableObject {
    static let shared=ScriptDraft()
    @Published var item=ScriptCatalog.shared.actions.first ?? LocalAction.examples[0]
    @Published var dirty=false
    func select(_ value:LocalAction){item=value;dirty=false}
}
struct ScriptPreferences:View{
    @ObservedObject private var catalog=ScriptCatalog.shared
    @ObservedObject private var runner=ScriptRunner.shared
    @ObservedObject private var draft=ScriptDraft.shared
    @StateObject private var listener=KeyListener()
    private var action:LocalAction{draft.item}
    private var saved:Bool{catalog.item(action.id) != nil}
    private var canRun:Bool{!action.script.isEmpty && action.script.utf8.count<=262144}
    private var canSave:Bool{canRun && !action.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && (draft.dirty || !saved)}
    var body:some View{
        VStack(alignment:.leading,spacing:13){
            HStack(spacing:9){
                Menu{
                    if catalog.actions.isEmpty {Text("尚未保存动作")}
                    ForEach(catalog.actions){a in
                        Button{choose(a)}label:{
                            if a.id==action.id{Label(a.title,systemImage:"checkmark")}else{Text(a.title)}
                        }
                    }
                }label:{Label("我的动作 · \(catalog.actions.count)",systemImage:"tray.full")}.fixedSize()
                Menu("从示例新建"){
                    ForEach(LocalAction.examples){example in Button(example.title){choose(example)}}
                }.fixedSize()
                Button{choose(LocalAction(title:"未命名动作",script:""))}label:{Image(systemName:"plus")}.help("新建空白脚本")
                Spacer()
                Menu{
                    Button("导入脚本…"){load()}
                    Button("导出为 .js…"){Loom.save(data:action.script.data(using:.utf8),title:action.title.replacingOccurrences(of:"/",with:"-"),ext:"js")}.disabled(!canRun)
                    Divider()
                    Button("删除动作…",role:.destructive){remove()}.disabled(!saved)
                }label:{Image(systemName:"ellipsis")}.fixedSize().help("导入、导出或删除")
                Button{ScriptHelp.open()}label:{Image(systemName:"questionmark.circle")}.buttonStyle(.borderless).help("脚本接口与例子")
            }
            HStack(spacing:9){
                TextField("动作名称",text:Binding(get:{action.title},set:{draft.item.title=String($0.prefix(70));draft.dirty=true})).textFieldStyle(.roundedBorder)
                Button(listener.recording != nil ? "请按下组合键" : action.hint.isEmpty ? "设置快捷键" : action.hint){record()}.frame(minWidth:90)
                if !action.hint.isEmpty {
                    Button{draft.item.code=nil;draft.item.modifiers=nil;draft.dirty=true}label:{Image(systemName:"xmark.circle.fill")}.buttonStyle(.borderless).help("解除快捷键")
                }
            }
            if catalog.conflicts.contains(action.id){
                Label("组合键已被占用，请重新设置。",systemImage:"exclamationmark.triangle").foregroundStyle(.orange).font(.caption)
            }
            CodePad(source:Binding(get:{action.script},set:{draft.item.script=$0;draft.dirty=true})).id(action.id)
                .clipShape(RoundedRectangle(cornerRadius:9)).overlay{RoundedRectangle(cornerRadius:9).stroke(.quaternary)}
                .frame(minHeight:90,maxHeight:.infinity)
            HStack{
                Label(action.script.utf8.count>262144 ? "脚本超过 256 KB":draft.dirty ? "有未保存的更改":"JavaScript · 本机执行",systemImage:"curlybraces").foregroundStyle(.secondary).font(.callout)
                Spacer()
                Button("保存动作"){persist()}.disabled(!canSave).keyboardShortcut("s")
                if runner.active {
                    Button(role:.destructive){runner.stop()}label:{Label("停止",systemImage:"stop.fill")}
                }else{
                    Button{listener.stop();runner.launch(action.script)}label:{Label("运行",systemImage:"play.fill")}.buttonStyle(.borderedProminent).disabled(!canRun)
                }
            }
            ScrollView{
                Text(runner.output.isEmpty ? runner.active ? "正在执行…":"控制台输出将显示在这里。请仅运行可信脚本。":runner.output)
                    .textSelection(.enabled).font(.system(size:12,design:.monospaced))
                    .foregroundStyle(runner.error ? Color.red:Color.secondary)
                    .frame(maxWidth:.infinity,alignment:.leading).padding(11)
            }.frame(height:79).background(.quaternary.opacity(0.55),in:RoundedRectangle(cornerRadius:8))
        }.padding(20).onDisappear{listener.stop()}
        .onChange(of:catalog.actions){_,actions in
            if !draft.dirty,let current=actions.first(where:{$0.id==action.id}){draft.select(current)}
        }
    }
    private func choose(_ new:LocalAction){
        listener.stop()
        if draft.dirty && !Loom.confirm("放弃未保存的更改？","「\(action.title)」的编辑内容会被替换。",ok:"放弃"){return}
        draft.select(new)
    }
    private func persist(){
        listener.stop()
        if let c=action.code,let m=action.modifiers {
            if let key=StudioKey.allCases.first(where:{HotkeyManager.readHotkey(for:$0)==(c,m)}){
                Loom.warn("该组合键已用于「\(key.label)」，请更换。");return
            }
            if let custom=catalog.conflicting(c,m,excluding:action.id){
                Loom.warn("该组合键已用于动作「\(custom.title)」。");return
            }
        }
        draft.item.title=action.title.trimmingCharacters(in:.whitespacesAndNewlines)
        catalog.save(action)
        draft.dirty=false
    }
    private func remove(){
        listener.stop()
        guard Loom.confirm("删除「\(action.title)」？","该动作及其全局按键将被移除。",ok:"删除") else{return}
        catalog.remove(action.id);draft.select(catalog.actions.first ?? LocalAction.examples[0])
    }
    private func record(){
        listener.begin("script"){code,mods in
            draft.item.code=code;draft.item.modifiers=mods;draft.dirty=true
        }
    }
    private func load(){
        guard let url=Loom.pick([.javaScript,.plainText]).first else{return}
        guard let size=try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize,size<=262144,
              var text=try? String(contentsOf:url,encoding:.utf8) else{Loom.warn("请使用不超过 256 KB 的 UTF-8 脚本。");return}
        if text.first=="\u{FEFF}"{text.removeFirst()}
        choose(LocalAction(title:url.deletingPathExtension().lastPathComponent,script:text))
    }
}
struct ScriptHelp:View {
    static func open(){
        LoomWindow.present(id:"jsHelp",title:"FlashSnip · 动作脚本",size:.init(width:625,height:535),minimum:.init(width:485,height:380)){ScriptHelp()}
    }
    var body:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:15){
                Text("编写自定义动作").font(.title2.bold())
                Text("从示例开始，保存后可在菜单栏或全局快捷键中调用。脚本在单独的 JavaScriptCore 进程中运行。使用 console.log 查看结果。")
                Text("截图与返回值").font(.headline)
                sample("const shot = flashsnip.screenShotSync();\nif (shot.hasImage) shot.pin();\nconsole.log(shot.type, shot.filePath);")
                Text("screenShot 立即启动，screenShotSync 等待手动操作。直接截图可用 genRect 或 getSpRect，坐标按主屏左上角的逻辑点计算。")
                sample("const box = flashsnip.genRectUnderCursor(320, 200);\nconst r = flashsnip.directScreenShot(box, ShotAction.OnlyReturnResult);\nr.copy();")
                Text("本地脚本").font(.headline)
                Text("使用 flashsnip 调用本地操作。每个脚本最多 4096 次调用、8 秒 CPU 时间。图片结果只在本次运行内有效。选择导入不会自动运行脚本。")
                sample("/Applications/FlashSnip.app/Contents/MacOS/FlashSnip -f ~/Desktop/action.js")
                Text("命令行支持 -f 文件和 -r 脚本。收到请求时会显示完整内容供你确认。外部命令 runSystem 和 runSystemSync 每次都需要单独批准。")
                Text("可用的接口").font(.headline)
                if let u=Bundle.main.url(forResource:"ScriptPrelude",withExtension:"js"),let src=try? String(contentsOf:u,encoding:.utf8){sample(src)}
            }.textSelection(.enabled).padding(22).frame(maxWidth:.infinity,alignment:.leading)
        }
    }
    private func sample(_ text:String)->some View {
        Text(text).font(.system(size:12,design:.monospaced)).fixedSize(horizontal:false,vertical:true)
            .frame(maxWidth:.infinity,alignment:.leading).padding(13).background(.quaternary.opacity(0.6),in:RoundedRectangle(cornerRadius:8))
    }
}
