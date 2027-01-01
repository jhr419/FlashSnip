import AppKit
import SwiftUI

enum RegionStyle:String,CaseIterable {
    case box="矩形",lasso="自由选区",polygon="多边形",windows="多窗口",color="取色"
    var icon:String {
        switch self {case .box:return "rectangle.dashed";case .lasso:return "lasso";case .polygon:return "pentagon";case .windows:return "macwindow.on.rectangle";case .color:return "eyedropper"}
    }
}
enum CaptureOutput:Equatable {
    case toolbar,copy,pin,board,read(ReadingMode),copyText,live,print,save,quickSave,editor,long,movie,copyCodes,airDrop,returnOnly,discard
    var name:String {
        switch self {
        case .toolbar:return "显示工具栏"
        case .pin:return "贴到屏幕"
        case .board:return "加入拼图"
        case .read(let mode):return mode == .translate ? "翻译" : mode.rawValue+"识别"
        case .live:return "实时窗口贴图"
        case .copy:return "复制"
        case .copyText:return "识别文字并复制"
        case .print:return "打印"
        case .save:return "另存为"
        case .quickSave:return "快速保存"
        case .editor:return "进入编辑"
        case .long:return "滚动截长图"
        case .movie:return "开始录屏设置"
        case .copyCodes:return "复制条码内容"
        case .airDrop:return "隔空投送"
        case .returnOnly:return "返回图像"
        case .discard:return "关闭"
        }
    }
    static var choices:[Self] { [.toolbar,.copy,.pin,.quickSave,.save,.editor,.board,.read(.text),.read(.translate),.read(.table),.read(.formula),.read(.document),.read(.codes),.live,.copyText,.long,.movie,.copyCodes,.airDrop,.print] }
    func deliver(image:NSImage,area:CGRect = .zero,windowID:CGWindowID?=nil) {
        switch self {
        case .long,.movie,.discard,.returnOnly:break
        case .airDrop:
            if let service=NSSharingService(named:.sendViaAirDrop){service.perform(withItems:[image])}
            else{Loom.warn("当前设备未启用隔空投送。")}
        case .copyCodes:
            guard let cg=image.loomCG else{return}
            Task{
                let text=await Task.detached(priority:.userInitiated){
                    VisionOCR.detectQRCodes(cgImage:cg).map(\.value).joined(separator:"\n")
                }.value
                if !text.isEmpty{Loom.paste(text);Loom.warn("已复制条码内容")}else{Loom.warn("未识别到条码。")}
            }
        case .board: BoardSession.shared.open([image])
        case .read(let mode): ReadingSession.open(image,mode,copyWhenScanned:mode == .text && UserDefaults.standard.integer(forKey:"ocrAction")==0)
        case .live:WindowRelay.open(area:area,preview:image,preferredID:windowID)
        case .print:Loom.printImage(image)
        case .pin:PinLibrary.shared.add(PinPayload(image:image))
        case .copy:ImageEncoder.copyToClipboard(image)
        case .save:ImageSaveService.save(image,using:.askWhereToSave)
        case .quickSave:ImageSaveService.save(image,using:.saveToFolder)
        case .editor,.toolbar:DetachedEditorWindowController.open(image:image,disableBeautify:true)
        case .copyText:
            guard let cg=image.loomCG else {return}
            Task {
                do {
                    let page=try await PageReader.recognize(cg)
                    let result=PageReader.order(page.lines).map { $0.map(\.text).joined(separator:" ") }.joined(separator:"\n")
                    guard !result.isEmpty else { ReadingSession.open(image,.text);return }
                    Loom.paste(ReadingOptions().apply(result))
                    Loom.warn("已复制 \(result.count) 个字符")
                } catch {Loom.warn("文字识别失败，请重试。")}
            }
        }
    }
}
struct CapturePlan {
    var style:RegionStyle = .box
    var output:CaptureOutput = .toolbar
    var delay:Double?
    var rect:CGRect?
    var screen:NSScreen?
    var ratio:CGFloat?
}
struct CustomCapturePanel:View {
    static func open(){LoomWindow.present(id:"custom",title:"自定义与延时截图",size:.init(width:538,height:482)){CustomCapturePanel()}}
    @AppStorage("customDelay") private var delay:Double=3
    @AppStorage("customAfter") private var after=0
    @AppStorage("customScope") private var scope=0
    @AppStorage("customX") private var x=0
    @AppStorage("customY") private var y=0
    @AppStorage("customWidth") private var width=720
    @AppStorage("customHeight") private var height=480
    @State private var screenIndex=0
    @State private var style=RegionStyle.box
    @State private var displays=NSScreen.screens
    private var screen:NSScreen? {
        displays.indices.contains(screenIndex) ? displays[screenIndex] : displays.first
    }
    @AppStorage("customLock") private var locked=false
    @State private var ratio:Double?
    private var dims:CGSize {
        guard let screen else{return .zero}
        return CGSize(width:screen.frame.width*screen.backingScaleFactor,height:screen.frame.height*screen.backingScaleFactor)
    }
    private var factor:CGFloat {
        guard scope==2 || scope==3 else{return 1}
        return min(1,dims.width/CGFloat(max(1,width)),dims.height/CGFloat(max(1,height)))
    }
    private var rect:CGRect {
        guard let screen else {return .zero}
        let bounds=screen.frame
        if scope==1 {return CGRect(origin:.zero,size:bounds.size)}
        let m=screen.backingScaleFactor
        let w=(CGFloat(width)*factor).rounded(),h=(CGFloat(height)*factor).rounded()
        let xx=scope==3 ? floor((dims.width-w)/2):CGFloat(x)
        let yy=scope==3 ? floor((dims.height-h)/2):CGFloat(y)
        return CGRect(x:xx/m,y:bounds.height-(yy+h)/m,width:w/m,height:h/m)
    }
    private var valid:Bool {
        guard let screen else {return false}
        return (0...3600).contains(delay) && (scope<2 || (preset.valid && rect.width>0 && rect.height>0 && CGRect(origin:.zero,size:screen.frame.size).contains(rect)))
    }
    private var preset:SizePreset {
        SizePreset(name:"截图",width:width,height:height,lock:locked,x:scope==2 ? x:0,y:scope==2 ? y:0,anchored:scope==2,delay:delay,display:screen?.localizedName ?? "")
    }
    private func apply(_ p:SizePreset) {
        scope=p.anchored ? 2:3;width=p.width;height=p.height;locked=p.lock;ratio=nil
        x=p.x;y=p.y;delay=p.delay
        if let i=displays.firstIndex(where:{$0.localizedName==p.display}){screenIndex=i}
    }
    private func dimension(_ horizontal:Bool)->Binding<Int>{
        Binding(get:{horizontal ? width:height},set:{v in
            let r=ratio ?? Double(max(1,width))/Double(max(1,height))
            ratio=r
            let n=max(1,min(100000,v))
            if horizontal {width=n;if locked{height=min(100000,max(1,Int((Double(n)/r).rounded())))}}
            else {height=n;if locked{width=min(100000,max(1,Int((Double(n)*r).rounded())))}}
            if !locked{ratio=nil}
        })
    }
    var body:some View {
        VStack(spacing:0){
            HStack { StudioTitle(title:"自定义与延时截图");Spacer();SizeMenu(preset:preset,apply:apply).padding(.trailing,19) }
            Divider()
            Form {
                Picker("区域",selection:$scope){
                    Text("手动选择").tag(0);Text("全屏").tag(1);Text("固定尺寸").tag(3);Text("指定坐标").tag(2)
                }.pickerStyle(.segmented)
                if scope==0 {
                    Picker("选区形状",selection:$style){ForEach(RegionStyle.allCases.filter{$0 != .color},id:\.self){s in Text(s.rawValue).tag(s)}}
                } else {
                    Picker("显示器",selection:$screenIndex){
                        ForEach(Array(displays.enumerated()),id:\.offset){i,d in
                            Text("\(d.localizedName) · \(Int(d.frame.width*d.backingScaleFactor)) × \(Int(d.frame.height*d.backingScaleFactor))").tag(i)
                        }
                    }
                }
                if scope>=2 {
                    HStack(spacing:10){
                        if scope==2{field("X",$x);field("Y",$y)}
                        Spacer(minLength:0)
                        field("宽",dimension(true))
                        Button{locked.toggle();ratio=nil}label:{Image(systemName:locked ? "lock":"lock.open")}.buttonStyle(.borderless).help("锁定纵横比")
                        field("高",dimension(false))
                        Button{let w=width;width=height;height=w;ratio=nil}label:{Image(systemName:"arrow.left.arrow.right")}.buttonStyle(.borderless).help("交换宽高")
                    }
                    Text(factor<1 ? "已按屏幕缩小到 \(Int((CGFloat(width)*factor).rounded())) × \(Int((CGFloat(height)*factor).rounded())) px":scope==3 ? "选区居中，可拖动。单位为实际像素。":"从此显示器左上角起算，单位为实际像素。").font(.caption).foregroundStyle(.secondary)
                }
                HStack{
                    Text("倒计时")
                    Spacer()
                    ForEach([0.0,0.5,1,3,5,10],id:\.self){d in Button(d==0 ? "无":d.formatted()){delay=d}.buttonStyle(.bordered)}
                    TextField("",value:$delay,format:.number.grouping(.never)).labelsHidden().multilineTextAlignment(.trailing).frame(width:45)
                    Text("秒").foregroundStyle(.secondary)
                }
                Picker("完成后",selection:$after){ForEach(Array(CaptureOutput.choices.enumerated()),id:\.offset){i,c in Text(c.name).tag(i)}}
                if scope==0{
                    Label("倒计时结束后可拖动框选，也可直接点击窗口。按 Esc 取消倒计时。",systemImage:"timer").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }
            }.formStyle(.grouped).scrollContentBackground(.hidden)
            Divider()
            HStack{
                if !valid {Text(displays.isEmpty ? "请连接显示器":"请检查尺寸、坐标和倒计时").font(.caption).foregroundStyle(.orange)}
                Spacer()
                Button("取消"){LoomWindow.active["custom"]?.window?.close()}.keyboardShortcut(.cancelAction)
                Button(delay==0 ? "开始截图":"开始倒计时"){
                    let output=CaptureOutput.choices[min(CaptureOutput.choices.count-1,max(0,after))]
                    let plan=CapturePlan(style:scope==0 ? style:.box,output:output,delay:delay,rect:scope==0 ? nil:rect,screen:scope==0 ? nil:screen)
                    if Loom.delegate?.startStudio(plan)==true {LoomWindow.active["custom"]?.window?.close()}
                }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).disabled(!valid)
            }.controlSize(.large).padding(16)
        }.background(Color(nsColor:.windowBackgroundColor))
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didChangeScreenParametersNotification)){_ in
            displays=NSScreen.screens
            if !displays.indices.contains(screenIndex){screenIndex=0}
        }
    }
    private func field(_ key:String,_ binding:Binding<Int>)->some View {
        HStack(spacing:4){Text(key);TextField("",value:binding,format:.number.grouping(.never)).labelsHidden().multilineTextAlignment(.trailing).frame(width:55)}
    }
}

extension OverlayView {
    func performOutput(_ out:CaptureOutput) {
        guard out != .toolbar else {return}
        capturePlan.output = .toolbar
        switch out {
        case .long:overlayDelegate?.overlayViewDidRequestScrollCapture(rect:selectionRect)
        case .movie:overlayDelegate?.overlayViewDidRequestEnterRecordingMode()
        case .discard:overlayDelegate?.overlayViewDidCancel()
        case .pin:overlayDelegate?.overlayViewDidRequestPin()
        case .copy:overlayDelegate?.overlayViewDidConfirm()
        case .save:overlayDelegate?.overlayViewDidRequestSaveAs()
        case .quickSave:overlayDelegate?.overlayViewDidRequestFileSave()
        case .editor:overlayDelegate?.overlayViewDidRequestDetach()
        default:
            if let controller=overlayDelegate as? OverlayWindowController {controller.exportStudio(out)}
            else if let img=captureSelectedRegion(){out.deliver(image:img)}
        }
    }
}
