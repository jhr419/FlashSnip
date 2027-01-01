import SwiftUI
import AppKit

enum GuideTopic:String,CaseIterable,Identifiable{
    case start="快速入门",capture="截图与取色",ink="编辑与标注",pin="贴图与分组",long="长截图",record="录屏与动图",reader="识别与翻译",board="拼图",actions="快捷键与动作",files="存储与隐私",about="关于 FlashSnip"
    var id:String{rawValue}
    var glyph:String{
        switch self{
        case .start:return "sparkles"
        case .capture:return "viewfinder"
        case .ink:return "pencil.tip"
        case .pin:return "pin"
        case .long:return "rectangle.arrowtriangle.2.outward"
        case .record:return "record.circle"
        case .reader:return "text.viewfinder"
        case .board:return "square.grid.2x2"
        case .actions:return "keyboard"
        case .files:return "lock.shield"
        case .about:return "info.circle"
        }
    }
    var page:StudioPrefs.Page{
        switch self{
        case .capture,.ink,.long:return .capture
        case .record:return .movies
        case .reader:return .recognition
        case .actions:return .scripts
        case .pin:return .pins
        case .files:return .save
        default:return .global
        }
    }
    var keys:[String]{
        switch self{
        case .capture:return ["nextMode","snap","olderArea","all","accept","pin","color","point","format","help"]
        case .ink:return ["mark1","mark2","mark3","mark4","mark5","mark6","mark7","mark8","mark9","mark0","water","loupe","privacy","background","undo","redo","clear","save","quick"]
        case .pin:return ["top","lock","shadow","thumb","annotate","hideMarks","name","newGroup","next","hide","others","paste","exit"]
        case .long:return ["long","auto","trimA","trimB","restart","edit"]
        case .record:return ["movie","pause"]
        case .reader:return ["text","table","formula","document","scan","translate"]
        case .board:return ["board"]
        default:return []
        }
    }
    var body:[(String,String)]{
        switch self{
        case .start:return [
            ("截第一张图","在「FlashSnip」主窗口点「截图」，拖动鼠标选定范围。双击选区或按回车复制。要保留在桌面上，点右侧图钉。"),
            ("首次授权","截图和录屏需要在系统设置的「隐私与安全性」中允许屏幕录制。授权后若系统要求重新打开，请退出再启动。无需授权就能打开图片、校对文字、拼图和编辑视频。"),
            ("从菜单栏打开","主窗口关闭后，FlashSnip 仍在菜单栏运行。按 ⌃1 截图，按 ⌃2 贴出剪贴板内容。若出现占用，请退出冲突应用，在「全局快捷键」中重新检测。如果菜单栏图标已隐藏，从访达重新打开应用。")]
        case .capture:return [
            ("选区","截图开始后可切换矩形、自由轮廓、多边形和多窗口。多边形逐点点击，双击完成。多窗口模式可点选窗口，也可框住多个窗口的中心。"),
            ("自动选择和精调","矩形模式可检测窗口或界面元素。元素检测需要辅助功能权限。选区尺寸框可输入宽高并锁定比例。在「自定义与延时截图」中可保存坐标、延迟、宽高与完成动作。"),
            ("颜色和坐标","移动鼠标查看像素放大镜，在当前点复制颜色或坐标。可切换 HEX、RGB、HSL 等格式。剪贴板里的颜色字符串还能直接贴成色卡。")]
        case .ink:return [
            ("形状与说明","选中椭圆后拖动彩色控制点，调整起点、扇形角度和圆环内径。双击已有的箭头、序号、椭圆或放大镜，或选中后按 ⌥ 回车编辑。可为文字添加指向箭头。"),
            ("连续编号","按 ⇧4 切换到序号，按 Z 增加、X 减少或点击下一个编号输入数字。按 A 为选中的序号加说明。在截图设置中可开启跨图计数、补号和从 0 开始。"),
            ("选择和修改","用顶部工具栏添加图形、箭头、折线、文字、序号、荧光笔或聚光灯。选中已有标注可继续调整，右键查看更多选项。标注栏以外还有裁剪、效果、移除背景和水印等工具。"),
            ("打码后再检查","自动马赛克会尝试查找个人信息，可能漏识别。发送前请放大核对，必要时手工用实色覆盖敏感区域。"),
            ("保留可编辑版本","在独立编辑器的「文件」菜单保存 .pinloom 项目，可再次修改图层。项目可能包含未打码的原图，分享前请导出合成后的普通图像。")]
        case .pin:return [
            ("把内容贴到桌面","从选区或剪贴板贴出图片、文字、公式、动画、色卡和文件。右键提供按内容区分的操作。文件贴图引用原文件，原文件移动后需要重新贴出。"),
            ("双击与右键","双击未锁定的贴图可直接关闭。需要找回时按 ⌃3，实时窗口贴图不会进入历史。右键选择「原位标注」，再右键可换工具、改颜色和完成标注。蓝色边缘只在桌面显示，按 Y 可切换。"),
            ("选择文字和移动","直接在能识别的文字上拖动选择。拖动空白位置移动贴图。滚轮缩放，⌥ 加滚轮精调，⌘ 加滚轮调透明度。较长的文字默认滚动阅读。"),
            ("整理一组参考图","在贴图管理中切换分组、恢复已关闭的内容或选择多张图。穿透后可从菜单栏「贴图」里按张恢复或全部解除。关闭与彻底销毁是两种操作。"),
            ("实时窗口","通过「实时窗口贴图」选择窗口，保持原窗口可供系统采集。受系统保护或最小化的内容可能没有画面。停用后可将当前帧转成静态图片。")]
        case .long:return [
            ("连续滚动","选择网页或文档的内容区域，尽量避开播放中的视频和固定侧栏。开始后缓慢朝一个方向滚动，让相邻画面保留足够的相同内容。支持水平和垂直方向。"),
            ("检查拼接","观察预览边界。若重复或断开，回滚并裁剪后重试。可切换自动滚动。模拟滚动需要辅助功能权限。"),
            ("很长的图","超长页面会使用临时磁盘空间。优先导出 PNG。单张 JPEG 的长边有上限，部分查看器也无法显示超长画面。")]
        case .record:return [
            ("选择来源","在录制设置中选择帧率、倒计时和完成动作。麦克风、系统声音、摄像头和按键提示仅按需打开。在录入隐私内容前请暂停或关掉按键显示。"),
            ("录制与回放","可暂停、继续、停止，或确认后重新录制。普通录制进入回放编辑，可剪裁、变速、调整鼠标和键鼠提示，添加字幕或进度条。第二路摄像头直接录入场景。"),
            ("导出和恢复","选择 MP4 或 GIF、动态 PNG、动态 WebP 导出。快速模式直接生成视频。异常退出后，从「录制库与恢复」检查可读片段。过短或尚未封装的片段可能无法播放。")]
        case .reader:return [
            ("识别引擎","可自动选择，也可手动切换 Apple Vision 与随附的 PP-OCR。文档或表格分析较慢时可选择快速读取。两种识别都在本机完成。"),
            ("校对文字","在原图拖选文字，双击选择整行。选中右侧文字可对照原图。按住 ⌥ 拖动平移图片。排版支持分段、空格和标点转换，⌘L 切换段落。"),
            ("表格、公式和文档","表格可改行列并导出 Excel。在「识别与翻译」设置中下载并导入 models.zip 后，可从图片识别 LaTeX。手动排版无需模型。可复制 MathML 或导出矢量图。文档支持 Markdown、PDF 和 Word。识别结果需要校对。"),
            ("语言与翻译","可在「识别与翻译」选择识别语言、目标语和备用语言。翻译使用苹果系统语言包。译文与识别行能够对应时可切换为译图。macOS 26 及以上可利用系统的文档与表格结构识别。")]
        case .board:return [
            ("添加来源","在拼图窗口拖入多张图片，用 ⌘V 连续添加，或从截图和贴图菜单加入。"),
            ("排版与导出","选择排列方式，调整缩放、对齐、间距、边缘与背景。自由排列时拖动右下角缩放，按住 ⌘ 可以临时关闭吸附。完成后复制、保存或贴出。")]
        case .actions:return [
            ("处理冲突","全局快捷键在其他应用中也生效，标黄表示按键被占用。可以改键、暂停全局快捷键或为应用设置例外。截图与贴图内的按键、鼠标和全局拖动手势在不同页面设置。"),
            ("自定义动作","在动作编辑器查看示例并试运行。导入前检查代码。脚本可读取剪贴板和调用截图，启动外部程序需要单独确认。只运行可信的脚本。"),
            ("备份","导出 .pinloomconfig 保留偏好。脚本可单独勾选，导入后需要重新绑键。文件夹同步默认关闭，仅处理部分显示、缩放和标注设置。")]
        case .files:return [
            ("本地保存","截图历史、贴图记录、拼图草稿和录制原片使用单独的应用数据目录。选择快速保存和自动留档时请确认保存路径。剪贴板附带文件时会创建临时副本。"),
            ("按需授权","辅助功能用于识别界面元素、全局鼠标手势等。麦克风、摄像头、按键显示、语音转字幕需相应系统许可。权限可以在 macOS 的「隐私与安全性」中逐项管理。"),
            ("网络边界","FlashSnip 不要求账号，不内置图片上传或自动更新。打开二维码中的网址、外部应用、用户脚本、系统语言包和你自行选择的同步文件夹，可能通过其他服务访问网络。")]
        case .about:return [
            ("FlashSnip","独立的 macOS 截图、贴图和录屏工具。基于 sw33tLie 与贡献者的 macshot 开发。本项目由独立开发者维护。"),
            ("开源与许可","应用源码依照 GNU GPL 第 3 版提供。其他组件和模型适用各自许可。完整许可和修改说明随软件和源码一同提供。"),
            ("JPEG 组件","This software is based in part on the work of the Independent JPEG Group.")]
        }
    }
}

struct LocalGuide: View {
    @State var topic:GuideTopic
    @State private var search=""
    @ObservedObject var keys=LocalKeys.shared
    static func open(_ item:GuideTopic = .start){
        let c=LoomWindow.present(id:"guide",title:"FlashSnip 使用指南",size:.init(width:784,height:602),minimum:.init(width:676,height:420)){LocalGuide(topic:item)}
        if c.window?.isVisible==true{NotificationCenter.default.post(name:Notification.Name("local.pinloom.helpTopic"),object:item.rawValue)}
    }
    private func show(_ file:String) {
        guard let root=Bundle.main.resourceURL else{return}
        let url=root.appendingPathComponent("Documentation").appendingPathComponent(file)
        if !NSWorkspace.shared.open(url){Loom.warn("未能打开随附的说明文件。")}
    }
    private var visible:[GuideTopic]{
        GuideTopic.allCases.filter{item in
            search.isEmpty || item.rawValue.localizedCaseInsensitiveContains(search) ||
            item.body.contains{($0.0+$0.1).localizedCaseInsensitiveContains(search)}
        }
    }
    var body:some View{
        VStack(spacing:0){
            HStack{
                StudioTitle(title:"使用指南")
                Spacer()
                HStack{
                    Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜索指南",text:$search).textFieldStyle(.plain).frame(width:144)
                    if !search.isEmpty{Button{search=""}label:{Image(systemName:"xmark.circle.fill")}.buttonStyle(.plain)}
                }.padding(.horizontal,10).frame(height:28).background(.quaternary,in:RoundedRectangle(cornerRadius:8))
            }.padding(.trailing,18)
            Divider()
            HStack(spacing:0){
                ScrollView{
                    VStack(spacing:4){
                        ForEach(visible){item in
                            Button{topic=item}label:{
                                HStack(spacing:10){
                                    Image(systemName:item.glyph).frame(width:20).foregroundStyle(topic==item ? Loom.blue:.secondary)
                                    Text(item.rawValue);Spacer()
                                }.padding(.horizontal,12).frame(height:33).background(item==topic ? Loom.blue.opacity(0.13):.clear,in:RoundedRectangle(cornerRadius:8))
                            }.buttonStyle(.plain)
                        }
                        if visible.isEmpty{Text("没有匹配的主题").foregroundStyle(.secondary).padding(.top,16)}
                    }.padding(11)
                }.frame(width:173)
                Divider()
                ScrollView {
                    VStack(alignment:.leading,spacing:18){
                        HStack(spacing:12){
                            if topic == .about{Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:60,height:60)}
                            VStack(alignment:.leading,spacing:4){
                                Text(topic.rawValue).font(.system(size:22,weight:.semibold))
                                if topic == .about{Text("版本 "+(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.1.1")+"   ·   Apple Silicon").foregroundStyle(.secondary)}
                            }
                            Spacer()
                        }
                        ForEach(Array(topic.body.enumerated()),id:\.offset){_,section in
                            VStack(alignment:.leading,spacing:5){
                                Text(section.0).font(.headline)
                                Text(section.1).lineSpacing(4).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                            }
                        }
                        if topic == .start || !topic.keys.isEmpty{
                            Divider()
                            Text("当前快捷键").font(.headline)
                            if topic == .start{
                                ForEach(ShortcutProfiles.order.filter{!$0.keyHint.isEmpty},id:\.rawValue){key in
                                    pair(key.label,key.keyHint)
                                }
                            }else{
                                ForEach(topic.keys,id:\.self){name in
                                    if let spec=KeySpec.index[name]{pair(spec.title,keys.label(name))}
                                }
                            }
                        }
                        Spacer(minLength:4)
                        if topic == .about{
                            HStack{
                                Button("完整使用指南"){show("使用指南.html")}
                                Button("开源声明与许可"){show("Licenses")}
                                Button("功能对照"){show("功能对照.html")}
                            }
                        }else{
                            Button("打开「"+topic.page.rawValue+"」"){StudioPrefs.open(topic.page)}
                        }
                    }.padding(26).frame(maxWidth:.infinity,alignment:.leading)
                }.id(topic.id).background(Color(nsColor:.textBackgroundColor))
            }
        }.background(Color(nsColor:.windowBackgroundColor))
            .onChange(of:search){_,_ in if let item=visible.first,!visible.contains(topic){topic=item}}
            .onReceive(NotificationCenter.default.publisher(for:Notification.Name("local.pinloom.helpTopic"))){n in
                if let raw=n.object as? String,let t=GuideTopic(rawValue:raw){search="";topic=t}
            }
    }
    private func pair(_ title:String,_ key:String)->some View{
        HStack{Text(title);Spacer();LoomKey(key.isEmpty ? "未设置":key)}.padding(.vertical,-3)
    }
}
