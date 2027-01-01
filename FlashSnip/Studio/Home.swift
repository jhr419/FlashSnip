import SwiftUI
import AppKit
import Combine
import UniformTypeIdentifiers

typealias StudioKey = HotkeyManager.HotkeySlot

extension HotkeyManager.HotkeySlot {
    var glyph:String {
        switch self {
        case .captureArea:return "viewfinder"
        case .captureFullScreen:return "desktopcomputer"
        case .pinFromClipboard:return "pin"
        case .restorePin:return "arrow.uturn.backward"
        case .historyOverlay:return "clock.arrow.circlepath"
        case .togglePins:return "eye"
        case .closePins:return "xmark.rectangle"
        case .togglePass:return "cursorarrow.rays"
        case .toggleOthers:return "eye.slash"
        case .nextGroup:return "arrow.left.arrow.right"
        case .captureOCR:return "text.viewfinder"
        case .captureFormula:return "function"
        case .captureDoc:return "doc.richtext"
        case .captureTable:return "tablecells"
        case .captureTranslate:return "translate"
        case .captureLive:return "macwindow"
        case .scrollCapture:return "rectangle.arrowtriangle.2.outward"
        case .recordArea:return "record.circle"
        case .recordGIF:return "photo.stack"
        case .recordScreen:return "rectangle.inset.filled.and.person.filled"
        case .captureLastArea:return "arrow.counterclockwise"
        case .quickCapture:return "doc.on.doc"
        case .pinSelection:return "pin.square"
        case .openFromClipboard:return "doc.on.clipboard"
        case .pickColor:return "eyedropper"
        case .showLibrary:return "square.grid.2x2"
        case .showBoard:return "rectangle.split.3x1"
        case .customArea:return "timer"
        case .showHome:return "house"
        case .pauseKeys:return "keyboard"
        case .pinFinder:return "folder"
        case .showBall:return "circle.circle"
        case .lasso:return "lasso"
        case .polygon:return "pentagon"
        case .windows:return "macwindow.on.rectangle"
        case .clearHistory:return "trash"
        }
    }
    var keyHint:String {
        let value=HotkeyManager.readHotkey(for:self)
        return value==(0,0) ? "" : HotkeyManager.displayString(for:self)
    }
    func start(){Loom.delegate?.performStudio(self)}
}

extension Notification.Name {
    static let loomChanged=Notification.Name("local.pinloom.optionsChanged")
}

enum ImportAction:String,CaseIterable {
    case edit = "编辑", read = "识别", pin = "贴图", board = "拼图"
    var symbol:String {
        switch self {case .edit:return "pencil.and.outline";case .read:return "text.viewfinder";case .pin:return "pin";case .board:return "rectangle.split.3x1"}
    }
    func open(_ images:[NSImage],mode:ReadingMode = .text){
        guard !images.isEmpty else { Loom.warn("没有找到可用的图片。");return }
        switch self {
        case .edit:for img in images {DetachedEditorWindowController.open(image:img,disableBeautify:true)}
        case .read:for img in images {ReadingSession.open(img,mode)}
        case .pin:for img in images { PinLibrary.shared.add(PinPayload(image:img)) }
        case .board:BoardSession.shared.open(images)
        }
    }
    func choose(_ mode:ReadingMode = .text) {
        if self == .edit {Loom.delegate?.openLocalImage();return}
        let urls=Loom.pick(many:true)
        guard !urls.isEmpty else {return}
        if self == .pin {
            for url in urls {
                if let d=try? Data(contentsOf:url,options:.mappedIfSafe),let clip=PinPayload.animated(d){ PinLibrary.shared.add(clip) }
                else if let image=NSImage(contentsOf:url){PinLibrary.shared.add(PinPayload(image:image)) }
            }
        } else {open(urls.compactMap{NSImage(contentsOf:$0)},mode:mode)}
    }
}

enum Home {
    static func open() {
        LoomWindow.present(id:"home",title:"FlashSnip",size:.init(width:858,height:574),minimum:.init(width:775,height:528)) { HomePanel() }
    }
}

struct HomePanel:View {
    @Environment(\.colorScheme) private var scheme
    @State private var granted = CGPreflightScreenCaptureAccess()
    @State private var entries:[HistoryEntry]=Array(ScreenshotHistory.shared.entries.prefix(8))
    @State private var hover:StudioKey?
    @State private var targeting=false
    @State private var updateID=0
    @AppStorage("loomLaunchHome") private var openOnLaunch=true
    @AppStorage("loomDropAction") private var handling=ImportAction.edit
    @AppStorage("loomPauseKeys") private var paused=false
    @ObservedObject var pins=PinLibrary.shared
    var previewPermission:Bool?
    private var hasAccess:Bool {previewPermission ?? granted}
    private var subtle:Color {Color(nsColor:.separatorColor).opacity(0.58)}
    private var bg:Color {Color(nsColor:.windowBackgroundColor)}
    private var surface:Color {Color(nsColor:.textBackgroundColor).opacity(scheme == .dark ? 0.64:0.92)}
    private var shortcuts:[StudioKey] {[.scrollCapture,.recordArea,.captureOCR,.showBoard]}
    var body:some View {
        VStack(spacing:0) {
            toolbar
            Divider()
            HStack(spacing:0) {
                VStack(alignment:.leading,spacing:15) {
                    if !hasAccess {gate}
                    HStack(spacing:12) {
                        feature(.captureArea,title:"截图",detail:"框选、标注与取色",primary:true)
                        feature(.pinFromClipboard,title:"贴图",detail:"贴出剪贴板内容",primary:false)
                    }.frame(minHeight:92,idealHeight:106,maxHeight:128)
                    HStack(spacing:9){ForEach(shortcuts,id:\.rawValue){button($0)}}.frame(height:76)
                    fileArea
                    HStack(spacing:11){
                        Toggle("启动时打开此窗口",isOn:$openOnLaunch).toggleStyle(.checkbox).font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        if paused {
                            Button("快捷键已暂停 · 恢复"){StudioKey.pauseKeys.start()}.foregroundStyle(.orange)
                        } else if HotkeyManager.shared.failedSlots.isEmpty {
                            Button {StudioPrefs.open()} label:{Label("快捷键与偏好",systemImage:"keyboard")}
                        } else {Button("处理快捷键冲突"){StudioPrefs.open()}.foregroundStyle(.orange)}
                    }.buttonStyle(.link).font(.callout)
                }.id(updateID).padding(.horizontal,24).padding(.top,20).padding(.bottom,19).frame(maxWidth:.infinity)
                Divider()
                recent.frame(width:248).background(bg.opacity(0.68))
            }
        }
        .background(surface)
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)){_ in refresh()}
        .onReceive(NotificationCenter.default.publisher(for:.loomChanged)){_ in refresh()}
        .onReceive(NotificationCenter.default.publisher(for:ScreenshotHistory.didChange)){_ in entries=Array(ScreenshotHistory.shared.entries.prefix(8))}
    }
    private func refresh(){
        granted=CGPreflightScreenCaptureAccess()
        entries=Array(ScreenshotHistory.shared.entries.prefix(8))
        updateID+=1
    }
    private var toolbar:some View {
        HStack(spacing:11){
            Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:30,height:30)
            Text("FlashSnip").font(.system(size:17,weight:.semibold))
            
            Spacer()
            Menu { captureRoutes } label:{Label("更多截图",systemImage:"viewfinder")}.fixedSize()
            Divider().frame(height:16)
            Menu {
                Button("打开视频…"){Loom.delegate?.openLocalVideo()}
                Button("录制库与恢复"){TakeLibrary.open()}
                Button("编辑剪贴板图片"){StudioKey.openFromClipboard.start()}
                Divider()
                Button("新建文字或公式贴图"){pins.makeText()}
                Button("新建文件贴图…"){pins.pickFiles()}
                Button("恢复上次贴图"){pins.restoreLast()}
                Divider()
                Button("显示或隐藏悬浮球"){StudioKey.showBall.start()}
                Button("快捷键与偏好…"){StudioPrefs.open()}
                Button("使用指南"){LocalGuide.open()}
            } label:{Image(systemName:"ellipsis.circle")}.menuIndicator(.hidden).fixedSize()
            Button {StudioPrefs.open()} label:{Image(systemName:"gearshape")}.help("快捷键与偏好").keyboardShortcut(",")
        }.buttonStyle(.borderless).font(.system(size:14)).padding(.leading,82).padding(.trailing,21).frame(height:54).background(bg.opacity(0.68))
    }
    private var gate:some View {
        HStack(spacing:10) {
            Image(systemName:"lock.shield").font(.system(size:16,weight:.medium)).foregroundStyle(.orange)
            Text("截取屏幕需要系统授权。导入图片和贴图可直接使用。").font(.system(size:12)).foregroundStyle(.primary)
            Spacer(minLength:2)
            Button("设置权限"){Loom.delegate?.askForCapture()}.buttonStyle(.link).font(.callout.bold())
        }.padding(.horizontal,13).frame(height:42).background(.orange.opacity(0.1),in:RoundedRectangle(cornerRadius:11))
    }
    @ViewBuilder private var captureRoutes:some View {
        ForEach([StudioKey.captureFullScreen,.captureLastArea,.quickCapture,.pinSelection,.customArea,.pickColor],id:\.rawValue){route($0)}
        Divider()
        ForEach([StudioKey.lasso,.polygon,.windows,.captureLive],id:\.rawValue){route($0)}
        Divider()
        ForEach([StudioKey.captureTable,.captureDoc,.captureFormula,.captureTranslate],id:\.rawValue){route($0)}
        Divider()
        route(.recordGIF);route(.recordScreen)
    }
    private func route(_ key:StudioKey)->some View {
        Button { key.start() } label:{Label(key.label,systemImage:key.glyph)}
    }
    private func feature(_ key:StudioKey,title:String,detail:String,primary:Bool)->some View {
        let fg:Color=primary ? .white : .primary
        return Button { key.start() } label:{
            VStack(alignment:.leading,spacing:0){
                HStack {
                    Image(systemName:key.glyph).font(.system(size:23,weight:.semibold)).foregroundStyle(primary ? .white:Loom.blue)
                    Spacer(); if !key.keyHint.isEmpty {
                        Text(key.keyHint).font(.system(size:13,weight:.medium,design:.rounded)).foregroundStyle(fg.opacity(0.93)).padding(.horizontal,7).padding(.vertical,4)
                            .background(fg.opacity(primary ? 0.16:0.06),in:RoundedRectangle(cornerRadius:6))
                    }
                }
                Spacer(minLength:8)
                HStack(alignment:.firstTextBaseline,spacing:8) {
                    Text(title).font(.system(size:20,weight:.semibold))
                    Text(detail).font(.system(size:12)).foregroundStyle(fg.opacity(primary ? 0.85:0.65)).lineLimit(1)
                    Spacer(minLength:0)
                }.foregroundStyle(fg)
            }.padding(.horizontal,18).padding(.vertical,16).frame(maxWidth:.infinity,maxHeight:.infinity)
                .background(primary ? Loom.blue.gradient:Color.accentColor.opacity(scheme == .dark ? 0.22:0.105).gradient,in:RoundedRectangle(cornerRadius:16))
                .overlay(RoundedRectangle(cornerRadius:16).fill(hover==key ? Color.primary.opacity(0.05):Color.clear)).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover{ hover=$0 ? key:nil }.contextMenu {
            if primary {captureRoutes}
            else {Button("新建文字或公式"){pins.makeText()};Button("文件或文件夹…"){pins.pickFiles()};route(.pinFinder);route(.showLibrary)}
        }
    }
    private func button(_ key:StudioKey)->some View {
        let label:[StudioKey:String]=[.captureOCR:"文字识别",.showBoard:"拼图",.recordArea:"录屏"]
        return Button {key.start()} label:{
            VStack(spacing:8){
                Image(systemName:key.glyph).font(.system(size:20,weight:.medium)).foregroundStyle(key == .recordArea ? Color.red:Loom.blue).frame(height:22)
                Text(label[key] ?? key.label).font(.system(size:13,weight:.medium))
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
                .background((hover==key ? Loom.blue.opacity(0.075):.clear),in:RoundedRectangle(cornerRadius:12))
                .overlay(RoundedRectangle(cornerRadius:12).stroke(subtle,lineWidth:1)).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover{hover=$0 ? key:nil}.help([key.label,key.keyHint].joined(separator:" "))
            .contextMenu {
                switch key {
                case .recordArea:route(.recordGIF);route(.recordScreen);Button("编辑视频…"){Loom.delegate?.openLocalVideo()}
                case .captureOCR:route(.captureTable);route(.captureFormula);route(.captureDoc);route(.captureTranslate)
                case .showBoard:Button("拼接可见贴图"){BoardSession.shared.open(pins.visible.map(\.image))};Button("选择图片…"){ImportAction.board.choose()}
                default:route(.customArea)
                }
            }
    }
    private var fileArea:some View {
        VStack(spacing:0){
            Spacer(minLength:5)
            Image(systemName:targeting ? "tray.and.arrow.down.fill":"photo.on.rectangle.angled")
                .font(.system(size:29,weight:.light)).foregroundStyle(targeting ? Loom.blue:.secondary).padding(.bottom,9)
            HStack(spacing:5){
                Text("将图片拖到这里").foregroundStyle(.secondary)
                Menu {ForEach(ImportAction.allCases,id:\.self){a in Button(a.rawValue){handling=a}}} label:{Text(handling.rawValue)}
                    .menuStyle(.borderlessButton).fixedSize().tint(Loom.blue)
            }.font(.callout)
            Spacer(minLength:5)
            HStack(spacing:15){
                Button {ImportAction.edit.choose()} label:{Label("打开图片",systemImage:"folder")}.keyboardShortcut("o")
                Menu {
                    ForEach(ReadingMode.allCases){mode in Button {ImportAction.read.choose(mode)} label:{Label(mode.rawValue,systemImage:mode.icon)}}
                    Divider()
                    Button("识别剪贴板图片"){
                        if let img=NSImage(pasteboard:.general){ReadingSession.open(img)}
                        else {Loom.warn("剪贴板中没有图片。")}
                    }
                } label:{Label("识别图片",systemImage:"text.viewfinder")}.fixedSize()
                Button {Loom.delegate?.openLocalVideo()} label:{Label("编辑视频",systemImage:"film")}
            }.buttonStyle(.borderless).font(.callout).foregroundStyle(Loom.blue)
            Spacer(minLength:5)
        }.padding(8).frame(maxWidth:.infinity,maxHeight:.infinity)
            .background((targeting ? Loom.blue.opacity(0.08):Color.primary.opacity(0.016)),in:RoundedRectangle(cornerRadius:14))
            .overlay(RoundedRectangle(cornerRadius:14).stroke(targeting ? Loom.blue:Color.secondary.opacity(0.37),style:StrokeStyle(lineWidth:1,dash:[5,4])))
            .onDrop(of:[UTType.image,.fileURL],isTargeted:$targeting){providers in ImageIntake.load(providers){handling.open($0)};return true}
    }
    private var recent:some View {
        VStack(alignment:.leading,spacing:0) {
            HStack{
                Text("最近截图").font(.headline)
                Spacer()
                Button("全部"){StudioKey.historyOverlay.start()}.buttonStyle(.link).font(.callout)
            }.padding(.horizontal,19).padding(.top,20).padding(.bottom,14)
            if entries.isEmpty {
                VStack(spacing:11) {
                    Image(systemName:"clock.arrow.circlepath").font(.system(size:26,weight:.light)).foregroundStyle(.tertiary)
                    Text("还没有截图").font(.callout).foregroundStyle(.secondary)
                    Text("截图后可以在这里重新编辑").font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                ScrollView{
                    LazyVStack(spacing:6){
                        ForEach(entries,id:\.id){entry in
                            Button {Loom.delegate?.editHistory(entry.id)} label:{
                                HStack(spacing:11) {
                                    if let t=ScreenshotHistory.shared.loadThumbnail(for:entry){
                                        Image(nsImage:t).resizable().scaledToFill().frame(width:74,height:50).clipShape(RoundedRectangle(cornerRadius:6))
                                    }
                                    VStack(alignment:.leading,spacing:5) {
                                        Text(entry.timeAgoString).font(.system(size:12,weight:.medium))
                                        Text("\(entry.pixelWidth) × \(entry.pixelHeight)").monospacedDigit().foregroundStyle(.secondary).font(.caption)
                                    };Spacer()
                                }.padding(6).contentShape(Rectangle())
                            }.buttonStyle(.plain).contextMenu {
                                Button("打开编辑"){Loom.delegate?.editHistory(entry.id)}
                                Button("复制"){if let image=ScreenshotHistory.shared.loadImage(for:entry){ImageEncoder.copyToClipboard(image)}}
                                ForEach([ImportAction.read,.pin,.board],id:\.self){a in Button(a.rawValue){if let i=ScreenshotHistory.shared.loadImage(for:entry){a.open([i])}}}
                                Divider()
                                Button("移除记录"){ScreenshotHistory.shared.removeEntry(id:entry.id)}
                            }
                        }
                    }.padding(.horizontal,12)
                }
            }
            Divider()
            Button{StudioKey.showLibrary.start()} label:{
                HStack(spacing:12) {
                    Image(systemName:"pin.square").font(.title).foregroundStyle(Color(nsColor:pins.activeGroup.color))
                    VStack(alignment:.leading,spacing:4){
                        Text("贴图管理").fontWeight(.medium)
                        Text("\(pins.activeGroup.name) · \(pins.current.filter{$0.closed==nil}.count) 张").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer();Image(systemName:"chevron.right").foregroundStyle(.tertiary)
                }.padding(19).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
    }
}
