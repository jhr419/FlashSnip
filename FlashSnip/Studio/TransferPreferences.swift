import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct TransferPreferences: View {
    @ObservedObject var bridge = PreferenceBridge.shared
    @ObservedObject private var catalog = ScriptCatalog.shared
    @State private var includeScripts=false
    @State private var pending: PreferenceFile?
    @State private var source=""
    @State private var actionIndex=0
    private var fileType: UTType { UTType(filenameExtension:"pinloomconfig") ?? .data }
    var body: some View {
        Form {
            Section {
                HStack(spacing:12) {
                    Button{exportFile()}label:{Label("导出配置…",systemImage:"square.and.arrow.up")}
                    Button{importFile()}label:{Label("导入配置…",systemImage:"square.and.arrow.down")}
                    Spacer()
                    if !bridge.undoLabel.isEmpty{
                        Button(bridge.undoLabel){
                            if Loom.confirm("恢复更改前的配置？","只恢复这次更新的项目。已编辑的新增动作将保留。",ok:"撤销"){
                                do{try bridge.rollback(catalog)}catch{bridge.issue=error.localizedDescription}
                            }
                        }
                    }
                }
                Toggle("导出时附带自定义动作源码（\(catalog.actions.count) 个）",isOn:$includeScripts).disabled(catalog.actions.isEmpty)
                if includeScripts{Label("源码可能包含私人信息，请妥善保存。动作快捷键留在本机。",systemImage:"exclamationmark.triangle").foregroundStyle(.orange).font(.callout)}
                Text("迁移选区预设、按键、鼠标和显示等偏好。导入只更新文件中包含的项。截图、贴图、历史、路径、设备与隐私设置均留在本机。")
                    .font(.callout).foregroundStyle(.secondary)
                if !bridge.message.isEmpty{Label(bridge.message,systemImage:"checkmark.circle").foregroundStyle(.green).font(.callout)}
            }header:{Text("迁移与备份")}
            Section {
                HStack{
                    if let url=bridge.folder {
                        Image(systemName:"folder").foregroundStyle(.secondary)
                        Text(url.path(percentEncoded:false)).lineLimit(1).truncationMode(.middle).help(url.path)
                        Spacer()
                        Button("断开"){bridge.choose(nil)}
                    }
                    Button(bridge.folder==nil ? "选择同步文件夹…":"更改…"){selectFolder()}
                }
                if bridge.folder != nil{
                    HStack{
                        Toggle("每两分钟自动同步",isOn:Binding(get:{bridge.automatic},set:{bridge.setAuto($0)}))
                        Spacer()
                        Button(bridge.busy ? "同步中…":"立即同步"){Task{await bridge.sync()}}
                    }
                    if !bridge.status.isEmpty{Text(bridge.status).font(.callout).foregroundStyle(.secondary)}
                }
                Text("在你指定的文件夹同步外观、缩放和标注偏好。首次连接以文件中的同名项为准，之后逐项采用较新的值。快捷键、脚本和内容不参与同步。").font(.callout).foregroundStyle(.secondary)
            }header:{Text("文件夹同步")}
            if !bridge.issue.isEmpty{Label(bridge.issue,systemImage:"exclamationmark.triangle.fill").foregroundStyle(.orange)}
            Section{
                Button("恢复可迁移项目的默认值…"){
                    if Loom.confirm("还原可迁移设置？","将恢复按键、预设和界面等配置。自定义动作、历史和本机专属设置会保留。",ok:"还原"){
                        do{try bridge.reset()}catch{bridge.issue=error.localizedDescription}
                    }
                }
            }
        }.formStyle(.grouped)
            .disabled(bridge.busy)
            .sheet(isPresented:Binding(get:{pending != nil},set:{if !$0{pending=nil}})){
                if let file=pending{ TransferPreview(file:file,source:source,bridge:bridge,catalog:catalog){pending=nil} }
            }
    }
    private func selectFolder(){
        let p=NSOpenPanel()
        p.canChooseDirectories=true;p.canChooseFiles=false;p.canCreateDirectories=true
        p.prompt="选择";p.message="仅修改所选文件夹内的 "+PreferenceSync.fileName
        guard p.runModal() == .OK,let url=p.url else{return}
        bridge.choose(url)
    }
    private func exportFile(){
        bridge.issue="";bridge.message=""
        let p=NSSavePanel()
        p.nameFieldStringValue="FlashSnip.pinloomconfig";p.allowedContentTypes=[fileType];p.canCreateDirectories=true
        guard p.runModal() == .OK,let url=p.url else{return}
        do{
            let file=PortableSettings().export(includeScripts ? catalog.actions:[])
            let data=try file.encode()
            _=try PreferenceFile.decode(data)
            try data.write(to:url,options:.atomic)
            bridge.message="配置已导出 · \(file.values.count) 项设置，\(file.actions.count) 个动作"
        }catch{bridge.issue=error.localizedDescription}
    }
    private func importFile(){
        bridge.issue="";bridge.message=""
        let p=NSOpenPanel();p.prompt="查看";p.allowedContentTypes=[fileType]
        guard p.runModal() == .OK,let url=p.url else{return}
        do{let data=try PreferenceFile.read(at:url);source=url.lastPathComponent;pending=try PreferenceFile.decode(data)}
        catch{bridge.issue=error.localizedDescription}
    }
}

struct TransferPreview:View {
    let file:PreferenceFile
    let source:String
    let bridge:PreferenceBridge
    let catalog:ScriptCatalog
    var close:()->Void
    @State private var scripts=false
    @State private var index=0
    @State private var error=""
    var body:some View {
        VStack(alignment:.leading,spacing:14){
            Label("导入配置",systemImage:"square.and.arrow.down").font(.title2.bold())
            Text(source).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            let diff=PortableSettings().differences(from:file.values)
            let global=diff.update.keys.filter{$0.hasPrefix("global.")}.count
            let other=diff.update.keys.filter{$0.hasPrefix("local.") || $0.hasPrefix("mouse.") || $0.hasPrefix("tool.")}.count
            HStack(spacing:26) {
                Group{Text("全局快捷键  \(global)");Text("按键与鼠标  \(other)");Text("偏好  \(diff.count-global-other)")}
                    .font(.body.weight(.medium))
            }.padding(14).frame(maxWidth:.infinity).background(Color.secondary.opacity(0.1),in:RoundedRectangle(cornerRadius:10))
            if global>0{Text("同一按键会转给新动作。请在导入后检查全局快捷键冲突。").foregroundStyle(.secondary)}
            if !file.actions.isEmpty{
                Toggle("附加文件中的自定义动作",isOn:$scripts)
                Text("请先检查脚本。新动作没有快捷键，不会覆盖原有动作或自动运行。").font(.callout).foregroundStyle(.secondary)
                Picker("查看源码",selection:$index){
                    ForEach(file.actions.indices,id:\.self){i in Text(file.actions[i].title).tag(i)}
                }
                ScrollView([.vertical,.horizontal]){Text(file.actions[index].script).font(.system(size:12,design:.monospaced)).textSelection(.enabled).padding(10)}
                    .frame(maxWidth:.infinity,minHeight:132,maxHeight:190,alignment:.topLeading)
                    .background(Color(nsColor:.textBackgroundColor),in:RoundedRectangle(cornerRadius:7))
            }
            if !error.isEmpty{Text(error).foregroundStyle(.orange)}
            HStack{
                Spacer()
                Button("取消",action:close).keyboardShortcut(.cancelAction)
                Button("导入"){
                    do{try bridge.importFile(file,includeActions:scripts,catalog:catalog);close()}
                    catch{self.error=error.localizedDescription}
                }.keyboardShortcut(.defaultAction).disabled(bridge.busy || (diff.count==0 && !scripts))
            }
        }.padding(22).frame(width:496)
    }
}
