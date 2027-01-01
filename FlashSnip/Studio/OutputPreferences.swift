import AppKit
import SwiftUI

struct CapturePreferences:View {
    @AppStorage("loomAutomaticCodes") var barcodes=false
    @AppStorage("loomLensMode") var lens=0
    @AppStorage("loomLensStep") var zoom=10
    @AppStorage("loomScrollTyping") var typing=false
    @AppStorage("loomScrollAutoTrim") var trim=false
    @AppStorage("loomThirds") var thirds=false
    @AppStorage("loomGuidesMode") var guides=0
    @AppStorage("loomColorTemplates") var templates=Data()
    @AppStorage("loomColorFormat") var format=0
    @AppStorage("loomCoordMode") var coord=0
    @AppStorage("polygonCorner") var rounding:Double=2
    @AppStorage("loomEditEraser") var editErase=false
    @AppStorage("loomNumberZero") var numberZero=false
    @AppStorage("loomNumberGlobal") var numberGlobal=false
    @AppStorage("loomNumberCompact") var numberCompact=true
    @AppStorage("loomNoReedit") var disableSelect=false
    @AppStorage("hideCaptureInstructions") var hideBar=false
    @AppStorage("showFloatingThumbnail") var showPreview=true
    @AppStorage("overlayOnPointerDisplayOnly") var onlyPointer=false
    @AppStorage("doubleClickToCopy") var doubleClick=true
    var body:some View {
        Form{
            Section("取色与辅助线") {
                mode("像素放大镜",$lens)
                Stepper("每个像素放大到 \(zoom) 点",value:$zoom,in:6...15)
                mode("十字辅助线",$guides)
                Picker("默认颜色格式",selection:$format) {
                    ForEach(Array((ColorTemplate.decode(templates) ?? ColorTemplate.builtin).filter(\.enabled).enumerated()),id:\.offset){i,s in Text(s.label).tag(i)}
                }
                Button("管理颜色格式…"){ColorTemplatePanel.open()}
                Picker("坐标",selection:$coord){Text("本屏像素").tag(0);Text("本屏逻辑点").tag(1);Text("全局坐标").tag(2);Text("选区像素").tag(3)}
                Toggle("在选区内显示三分线",isOn:$thirds)
                Toggle("自动标出二维码与条形码",isOn:$barcodes)
            }
            Section("长截图"){
                Toggle("回滚时自动裁剪",isOn:$trim)
                Toggle("允许在网页输入文字，暂停长截图快捷键",isOn:$typing)
                Text("自动滚动与跨应用快捷键需要辅助功能权限。鼠标移出选区可暂停滚动。").font(.caption).foregroundStyle(.secondary)
            }
            Section("截图与标注"){
                Toggle("只在鼠标所在的显示器上截图",isOn:$onlyPointer)
                Toggle("隐藏选区模式栏与提示",isOn:$hideBar)
                Toggle("双击选区复制",isOn:$doubleClick)
                Toggle("完成后显示缩略图",isOn:$showPreview)
                Toggle("框选擦除后保持可编辑，按住 ⌥ 直接擦除",isOn:$editErase)
                Toggle("绘制时跳过已有标注的选中与移动",isOn:$disableSelect)
                HStack{Text("多边形圆角");Spacer();Slider(value:$rounding,in:0...50,step:1).frame(width:142);Text("\(Int(rounding))  pt").monospacedDigit().frame(width:43)}
                Button("管理截图与保存预设…"){SizeShelf.open()}
            }
            Section("序号"){
                Toggle("删除后为同一格式的连续序号补号",isOn:$numberCompact)
                Toggle("阿拉伯数字从 0 开始",isOn:$numberZero)
                Toggle("跨截图和贴图接续计数",isOn:$numberGlobal)
                if numberGlobal {Button("重置所有格式的起始序号"){NumberSequence.resetShared()}}
                Text("序号工具中按 Z 增加、X 减少，或点击下一个序号输入数字。双击已有序号可修改这一项和说明文字。").font(.caption).foregroundStyle(.secondary)
            }
        }.formStyle(.grouped)
    }
    private func mode(_ label:String,_ value:Binding<Int>)->some View{
        Picker(label,selection:value){Text("按住 ⌥").tag(0);Text("一直显示").tag(1);Text("隐藏").tag(2)}
    }
}

struct ArchiveSwitch:View {
    let action:ArchiveAction
    @AppStorage var enabled:Bool
    init(_ action:ArchiveAction) {
        self.action=action;_enabled=AppStorage(wrappedValue:true,"loomArchive."+action.rawValue)
    }
    var body:some View{Toggle(action.rawValue,isOn:$enabled).toggleStyle(.checkbox)}
}
struct OutputPreferences:View {
    @AppStorage("imageQuality") var quality:Double=1
    @AppStorage("loomCopyFile") var file=false
    @AppStorage("copyPathAfterSave") var path=false
    @AppStorage("loomSaveMetadata") var metadata=false
    @AppStorage("loomManualName") var manual=CaptureArchive.defaultName
    @AppStorage("loomRememberSaveFormat") var remember=true
    @AppStorage("imageFormat") var format="png"
    @AppStorage("loomOverwriteQuick") var overwrite=false
    @AppStorage("filenameTemplate") var quick="FlashSnip_{timestamp}"
    @AppStorage("loomArchiveEnabled") var auto=false
    @AppStorage("loomArchiveTemplate") var archive=CaptureArchive.defaultName
    @AppStorage("loomArchiveRoot") var archiveRoot=CaptureArchive.defaultDirectory.path
    @AppStorage("loomArchiveFormat") var archiveFormat="png"
    @AppStorage("loomArchiveOverwrite") var archiveOverwrite=false
    @AppStorage("loomPruneArchive") var prune=false
    @AppStorage("loomArchiveDays") var days=7
    @AppStorage("downscaleRetina") var downscale=false
    @AppStorage("clipboardIncludesImageFormat") var additional=false
    @AppStorage("loomClipboardFile") var clipboard="auto"
    @AppStorage("recordingFilenameTemplate") var movie="录制_{timestamp}"
    @State private var quickFolder=SaveDirectoryAccess.directoryHint()
    @State private var movieFolder=SaveDirectoryAccess.recordingDirectoryHint()
    @State private var help=false
    @ViewBuilder private var mainOptions:some View {
        Section("图像"){
            HStack{
                Text("有损编码质量")
                Spacer()
                Slider(value:$quality,in:0.1...1,step:0.01).frame(width:180)
                Text("\(Int((quality*100).rounded()))%").monospacedDigit().frame(width:47)
            }
            Toggle("将 Retina 截图缩放到逻辑尺寸",isOn:$downscale)
            Toggle("复制时额外提供当前图像格式",isOn:$additional)
            Picker("复制图像时附带文件",selection:$clipboard){
                Text("自动 · 透明图片附带 PNG").tag("auto")
                ForEach(ImageEncoder.availableFormats.filter{ClipboardFile.choices.contains($0.rawValue)},id:\.rawValue){f in Text(f.displayName).tag(f.rawValue)}
                Text("禁用").tag("none")
            }
            if clipboard != "none"{
                Text("在访达可将文件直接粘贴到文件夹。临时副本保存在 FlashSnip 专用目录，超过一天后会在下次启动清理。").font(.caption).foregroundStyle(.secondary)
            }
            Toggle("写入保存日期、软件和像素尺寸等元数据",isOn:$metadata)
            HStack{Text("手动或快速保存后");Spacer();Toggle("复制文件",isOn:$file);Toggle("复制路径",isOn:$path)}.toggleStyle(.checkbox)
            DisclosureGroup("文件名变量说明",isExpanded:$help){
                Text("名称不包含扩展名。$yyyy-MM-dd_HH-mm-ss$ 为日期时间，%title#10% 为标题前十字，%process% 为来源应用。支持 %width% × %height%、%os%、%uuid%、%uuidv7%、%timestampMS%、{random}。快速与自动保存可以使用 $yyyy$/$MM$/ 作为子目录。").font(.callout).textSelection(.enabled)
            }
        }
        Section("手动保存"){
            TextField("名称",text:$manual)
            preview(manual,ext:ImageEncoder.format.fileExtension,manual:true)
            Toggle("记住上次在保存窗口选择的格式",isOn:$remember)
        }
        Section("快速保存"){
            directory(quickFolder){folder in SaveDirectoryAccess.save(url:folder);quickFolder=folder}
            TextField("名称",text:$quick)
            typeChooser($format)
            preview(quick,ext:ImageEncoder.Format(rawValue:format)?.fileExtension ?? "png")
            Toggle("覆盖同名文件",isOn:$overwrite)
        }
        Section("直接保存录制"){
            directory(movieFolder){folder in SaveDirectoryAccess.saveRecordingDirectory(url:folder);movieFolder=folder}
            TextField("名称",text:$movie)
            preview(movie,ext:"mp4")
            Text("在录制工具栏中将结束动作设为直接保存。回放编辑器仍可另选保存位置。").font(.caption).foregroundStyle(.secondary)
        }
    }
    var body:some View {
        Form{
            mainOptions
            Section("自动保存"){
                Toggle("为选择的截图操作额外保留一份图像",isOn:$auto)
                Group{
                    directory(URL(fileURLWithPath:archiveRoot)){folder in archiveRoot=folder.path}
                    TextField("名称",text:$archive)
                    typeChooser($archiveFormat)
                    preview(archive,ext:ImageEncoder.Format(rawValue:archiveFormat)?.fileExtension ?? "png")
                    Toggle("覆盖同名的自动保存文件",isOn:$archiveOverwrite)
                    LazyVGrid(columns:[.init(.adaptive(minimum:100),alignment:.leading)],alignment:.leading,spacing:9){
                        ForEach(ArchiveAction.allCases,id:\.self){a in ArchiveSwitch(a)}
                    }
                    Toggle("自动整理以前的留档",isOn:$prune)
                    if prune{Stepper("保留最近 \(days) 天",value:$days,in:1...365)}
                }.disabled(!auto)
                Text("每次截图最多留档一次。取消手动保存不会撤销已有的自动留档。整理只会将 FlashSnip 在同一目录创建、未经修改的同格式过期文件移到废纸篓。").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
        }.formStyle(.grouped)
    }
    private func typeChooser(_ selection:Binding<String>)->some View {
        Picker("格式",selection:selection){
            ForEach(ImageEncoder.availableFormats,id:\.rawValue){f in Text(f.displayName).tag(f.rawValue)}
        }
    }
    private func directory(_ folder:URL?,assign:@escaping (URL)->Void)->some View{
        HStack{
            Image(systemName:"folder").foregroundStyle(.secondary)
            Text(((folder?.path ?? "") as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle).help(folder?.path ?? "")
            Spacer()
            Button("打开"){
                guard let folder,FileManager.default.fileExists(atPath:folder.path) else{Loom.warn("该目录尚未创建。");return}
                NSWorkspace.shared.open(folder)
            }
            Button("更改…"){
                let panel=NSOpenPanel()
                panel.directoryURL=folder;panel.canChooseDirectories=true;panel.canChooseFiles=false;panel.canCreateDirectories=true
                panel.prompt="选择文件夹"
                if panel.runModal() == .OK,let url=panel.url{assign(url)}
            }
        }
    }
    private func preview(_ name:String,ext:String,manual:Bool=false)->some View{
        let components=FilenameFormatter.formatRelativePath(template:name,windowTitle:"项目计划",appName:"FlashSnip",size:.init(width:1280,height:720))
        let base=manual ? (components.last ?? ""):components.joined(separator:"/")
        return Text("预览   "+base+"."+ext).font(.caption).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(2)
    }
}
