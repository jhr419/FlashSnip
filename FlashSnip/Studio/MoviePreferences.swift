import AppKit
import SwiftUI
import AVFoundation

enum CameraOptions {
    static let sidecar = "camera-style.json"
    static let extraID = "loomSecondCameraID"
    static func key(_ field: String, extra: Bool) -> String { (extra ? "loomCameraB." : "loomCameraA.") + field }

    static func style(extra: Bool = false, defaults: UserDefaults = .standard) -> VideoCameraStyle {
        func k(_ s: String) -> String { key(s, extra: extra) }
        var camera = VideoCameraStyle()
        camera.border = VideoProjectLimits.clamp(defaults.object(forKey: k("border")) as? Double ?? 2, 0...18, 2)
        if let data = defaults.data(forKey: k("color")), let c = try? JSONDecoder().decode(VideoRGBA.self, from: data) {
            camera.borderColor = c
        }
        camera.turns = max(0, min(3, defaults.integer(forKey: k("turns"))))
        camera.mirror = defaults.object(forKey: k("mirror")) as? Bool ?? true
        let raw = defaults.string(forKey: extra ? k("shape") : "webcamShape")
        camera.shape = raw == WebcamShape.roundedRect.rawValue ? .roundedSquare : .circle
        return camera
    }

    static func save(_ camera: VideoCameraStyle, extra: Bool) {
        let d = UserDefaults.standard
        func k(_ s: String) -> String { key(s, extra: extra) }
        d.set(camera.border, forKey: k("border"))
        d.set(try? JSONEncoder().encode(camera.borderColor), forKey: k("color"))
        d.set(camera.turns, forKey: k("turns"))
        d.set(camera.mirror, forKey: k("mirror"))
        d.set(camera.shape == .circle ? "circle" : "roundedRect", forKey: extra ? k("shape") : "webcamShape")
    }

    static var secondaryCenter: CGPoint? {
        guard let a = UserDefaults.standard.array(forKey: "loomCameraB.center") as? [Double], a.count == 2,
              a.allSatisfy({ (0...1).contains($0) }) else { return nil }
        return CGPoint(x: a[0], y: a[1])
    }
    static var secondarySize: CGFloat {
        let n = UserDefaults.standard.double(forKey: "loomCameraB.points")
        return n.isFinite && n >= 80 ? min(480, n) : 120
    }
}

struct MoviePreferences: View {
    @State var tab = 0
    @AppStorage("recordingFPS") private var fps = 24
    @AppStorage("recordingOnStop") private var mode = "editor"
    @AppStorage("loomRecordDelay") private var delay = 0
    @AppStorage("loomQuickMovieQuality") private var quality = "medium"
    @AppStorage("loomSoftwareVideo") private var software = false
    @AppStorage("hideRecordingHUD") private var hideHUD = false
    @AppStorage("loomRecordHUD") private var includeHUD = false
    @AppStorage("recordEditablePointer") private var pointer = true
    @AppStorage("loomCloseAfterExport") private var closeAfter = false
    @AppStorage("recordMicAudio") private var mic = false
    @AppStorage("recordSystemAudio") private var systemSound = false
    @AppStorage("recordWebcam") private var camera = false
    @AppStorage("loomSecondCameraID") private var extraID = ""
    @AppStorage("selectedCameraDeviceUID") private var primary = ""
    @State private var cameras = [(id: String, name: String)]()
    @State private var checked = false
    @State private var mainStyle = CameraOptions.style()
    @State private var extraStyle = CameraOptions.style(extra: true)
    @State private var mainSize = Double(WebcamSize.savedPoints)
    @State private var extraSize = Double(CameraOptions.secondarySize)

    var body: some View {
        VStack(spacing: 0) {
            Picker("录制设置", selection: $tab) {
                Text("录屏与导出").tag(0)
                Text("声音与设备").tag(1)
                Text("摄像头样式").tag(2)
            }.labelsHidden().pickerStyle(.segmented).padding(.horizontal,19).padding(.top,14)
            Form {
                switch tab {
                case 0: captureOptions
                case 1: devices
                default:
                    style("摄像头 1", options: $mainStyle, size: $mainSize)
                    style("摄像头 2", options: $extraStyle, size: $extraSize)
                }
            }.formStyle(.grouped)
        }
        .onChange(of: mainStyle) { _, new in CameraOptions.save(new, extra: false) }
        .onChange(of: extraStyle) { _, new in CameraOptions.save(new, extra: true) }
        .onChange(of: mainSize) { _, new in WebcamSize.save(points: new) }
        .onChange(of: extraSize) { _, new in UserDefaults.standard.set(new, forKey: "loomCameraB.points") }
    }

    @ViewBuilder private var captureOptions: some View {
        Section("默认录制") {
            Picker("录制完成时", selection: $mode) {
                Text("普通录制 · 回放编辑").tag("editor")
                Text("快速录制 · 保存 MP4").tag("quick")
                Text("在访达中显示").tag("finder")
                Text("复制到剪贴板").tag("clipboard")
                Text("保存并复制").tag("save")
            }
            Picker("帧率", selection: $fps) {
                ForEach([5,15,16,24,30,60,120],id:\.self) { n in Text("\(n) fps").tag(n) }
            }
            Picker("倒计时", selection: $delay) {
                ForEach([0,1,2,3,5,10,30],id:\.self) { n in Text(n == 0 ? "无延迟" : "\(n) 秒").tag(n) }
            }
            Toggle("回放时可编辑光标和键鼠提示", isOn: $pointer)
            Text("仅在普通录制时生效。录制开始前可从工具栏选择是否记录按键或点击。").font(.callout).foregroundStyle(.secondary)
        }
        Section("控制条") {
            Toggle("隐藏控制条，使用菜单栏或快捷键停止", isOn: $hideHUD)
            Toggle("将控制条一起录入画面", isOn: $includeHUD).disabled(hideHUD)
        }
        Section("编码") {
            Picker("快速录制画质", selection: $quality) {
                Text("轻量").tag("low"); Text("标准").tag("medium"); Text("高画质").tag("high")
            }.pickerStyle(.segmented)
            Toggle("允许硬件加速", isOn: Binding(get: { !software }, set: { software = !$0 }))
            Toggle("导出成功后关闭回放窗口", isOn: $closeAfter)
            Button("打开录制库与中断恢复…") { TakeLibrary.open() }
        }
    }
    @ViewBuilder private var devices: some View {
        Section("分别录音") {
            Toggle("系统声音", isOn: $systemSound)
            Toggle("麦克风", isOn: $mic)
            Text("普通录制保留分轨，回放时可调节各轨音量。快速录制将声音混入一条立体声音轨。").font(.callout).foregroundStyle(.secondary)
        }
        Section("摄像头") {
            Toggle("录制时叠加摄像头", isOn: $camera)
            Button(checked ? "刷新设备" : "列出可选摄像头") {
                cameras = WebcamOverlay.availableCameras.map { ($0.uniqueID, $0.localizedName) }
                checked = true
            }
            if checked {
                Picker("摄像头 1", selection: $primary) {
                    Text("系统默认").tag("")
                    ForEach(cameras, id: \.id) { d in Text(d.name).tag(d.id) }
                }
                Picker("摄像头 2", selection: $extraID) {
                    Text("关闭").tag("")
                    ForEach(cameras.filter { $0.id != primary }, id: \.id) { d in Text(d.name).tag(d.id) }
                }
                .onChange(of: primary) { _, value in if extraID == value { extraID = "" } }
                if cameras.isEmpty { Text("未检测到摄像头。").foregroundStyle(.secondary) }
            } else if !extraID.isEmpty {
                Button("停用第二路摄像头") { extraID = "" }
            }
            Text("拖动预览调整位置，拖动圆点调整大小。普通录制会尝试将第一路单独保存以供回放编辑。第二路直接录入画面。").font(.callout).foregroundStyle(.secondary)
        }
    }
    private func style(_ title: String, options: Binding<VideoCameraStyle>, size: Binding<Double>) -> some View {
        Section(title) {
            Picker("形状", selection: options.shape) {
                Text("圆形").tag(VideoCameraStyle.Shape.circle)
                Text("圆角矩形").tag(VideoCameraStyle.Shape.roundedSquare)
            }.pickerStyle(.segmented)
            HStack {
                Text("大小"); Spacer()
                Slider(value: size, in: 80...480, step: 2).frame(width: 180)
                Text("\(Int(size.wrappedValue)) pt").monospacedDigit().frame(width: 58)
            }
            HStack {
                ColorPicker("边框", selection: Binding(get: { Color(nsColor: NSColor(options.wrappedValue.borderColor)) },
                                                    set: { options.wrappedValue.borderColor = NSColor($0).videoRGBA }))
                Spacer()
                Slider(value: options.border, in: 0...18, step: 1).frame(width: 150)
                Text("\(Int(options.wrappedValue.border)) pt").monospacedDigit().frame(width: 58)
            }
            Picker("顺时针旋转", selection: options.turns) {
                ForEach(0..<4) { n in Text("\(n * 90)°").tag(n) }
            }.pickerStyle(.segmented)
            Toggle("左右镜像", isOn: options.mirror)
        }
    }
}
