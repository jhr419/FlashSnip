import AppKit
import SwiftUI

enum LoomTheme {
    static let keys = ["loomTheme","loomUIFont","loomAccent","loomLockColor","loomPassColor","loomMaskColor","loomToolbarSize","loomClassicSave","loomStrokeColor","loomCustomStroke","loomBorderWidth","loomAnchorStyle","loomAnimateFrame","hudAppearance","toolbarAccentColor","loomStatusStyle","loomStatusTint"]
    static func color(_ key:String,_ fallback:NSColor) -> NSColor {
        PinColor(UserDefaults.standard.string(forKey:key) ?? "")?.color ?? fallback
    }
    static func code(_ color:NSColor,alpha:Bool=true)->String {
        guard let rgb=color.usingColorSpace(.sRGB) else{return ""}
        var c=[rgb.redComponent,rgb.greenComponent,rgb.blueComponent]
        if alpha && rgb.alphaComponent < 1{c.append(rgb.alphaComponent)}
        return "#"+c.map{String(format:"%02X",Int(max(0,min(255,$0*255)).rounded()))}.joined()
    }
    static var stroke:NSColor {
        UserDefaults.standard.bool(forKey:"loomCustomStroke") ? color("loomStrokeColor",ToolbarLayout.accentColor) : ToolbarLayout.accentColor
    }
    static var mask:NSColor {color("loomMaskColor",NSColor.black.withAlphaComponent(0.45))}
    static var lock:NSColor {color("loomLockColor",.systemOrange)}
    static var pass:NSColor {color("loomPassColor",.systemGreen.withAlphaComponent(0.72))}
    static var buttons:Int {min(2,max(0,UserDefaults.standard.object(forKey:"loomToolbarSize") as? Int ?? 1))}
    static var handles:Int {
        switch UserDefaults.standard.integer(forKey:"loomAnchorStyle"){case 1:return 4;case 2:return 0;default:return 8}
    }
    static func width(_ view:NSView) -> CGFloat {
        let pixels=UserDefaults.standard.object(forKey:"loomBorderWidth") as? Int ?? 4
        return CGFloat(max(0,min(20,pixels))) / max(1,view.window?.backingScaleFactor ?? 2)
    }
    static func apply(){
        switch UserDefaults.standard.string(forKey:"loomTheme"){
        case "light":NSApp.appearance=NSAppearance(named:.aqua)
        case "dark":NSApp.appearance=NSAppearance(named:.darkAqua)
        default:NSApp.appearance=nil
        }
        for window in NSApp.windows {
            if let canvas=window.contentView as? PinCanvas{canvas.updateHUD()}
        }
    }
    static func font(_ name:String, size:CGFloat=13, weight:Font.Weight = .regular) -> Font {
        if !name.isEmpty,let f=NSFontManager.shared.font(withFamily:name,traits:[],weight:5,size:size) {
            return Font(f).weight(weight)
        }
        return .system(size:size,weight:weight)
    }
}

/// Keep Cocoa's own controls and the document being edited separate from
/// changes to the SwiftUI panel font and accent.
struct StudioSkin: ViewModifier {
    @AppStorage("loomUIFont") var face=""
    @AppStorage("loomAccent") var accent=""
    func body(content:Content)->some View{
        content.tint(Color(nsColor: PinColor(accent)?.color ?? ToolbarLayout.defaultAccentColor))
            .font(face.isEmpty ? nil:LoomTheme.font(face))
    }
}

struct AppearancePreferences:View {
    @AppStorage("loomTheme") private var mode="system"
    @AppStorage("loomUIFont") private var font=""
    @AppStorage("hudAppearance") private var hud="system"
    @AppStorage("loomAccent") private var accent=""
    @AppStorage("loomLockColor") private var lock=""
    @AppStorage("loomPassColor") private var pass=""
    @AppStorage("loomMaskColor") private var mask=""
    @AppStorage("loomStrokeColor") private var stroke=""
    @AppStorage("loomCustomStroke") private var custom=false
    @AppStorage("loomToolbarSize") private var tools=1
    @AppStorage("loomClassicSave") private var classic=false
    @AppStorage("loomAnimateFrame") private var animate=true
    @AppStorage("loomBorderWidth") private var width=4
    @AppStorage("loomAnchorStyle") private var anchors=0
    @AppStorage("loomStatusStyle") private var icon=0
    @AppStorage("loomStatusTint") private var tint=""
    @AppStorage("hideMenuBarIcon") private var hide=false
    private func shade(_ code:Binding<String>,fallback:NSColor,alpha:Bool=true)->Binding<Color> {
        Binding(get:{Color(nsColor:PinColor(code.wrappedValue)?.color ?? fallback)},set:{
            code.wrappedValue=LoomTheme.code(NSColor($0),alpha:alpha)
            LoomTheme.apply()
        })
    }
    private func theme(_ title:String,_ current:Binding<String>)->some View{
        Picker(title,selection:current){
            Text("跟随系统").tag("system");Text("浅色").tag("light");Text("深色").tag("dark")
        }
    }
    private func status(_ n:Int){
        if n==3 && !Loom.confirm("隐藏菜单栏图标？","重新打开 FlashSnip 或从桌面贴图的菜单进入偏好，可再次显示图标。",ok:"隐藏"){return}
        hide=n==3
        if !hide {icon=n}
        Loom.delegate?.setMenuBarIconVisible(!hide)
        Loom.delegate?.refreshStatusBarIcon()
    }
    var body:some View{
        Form {
            Section("界面") {
                theme("窗口主题",$mode).onChange(of:mode){_,_ in LoomTheme.apply()}
                Picker("界面字体",selection:$font) {
                    Text("系统字体").tag("")
                    ForEach(NSFontManager.shared.availableFontFamilies.sorted(),id:\.self){f in Text(f).tag(f)}
                }
                theme("工具栏主题",$hud)
                Picker("工具栏按钮大小",selection:$tools) {
                    Text("小").tag(0);Text("中").tag(1);Text("大").tag(2)
                }
                HStack{
                    Picker("菜单栏图标",selection:Binding(get:{hide ? 3:icon},set:status)){
                        Text("自动").tag(0);Text("彩色应用图标").tag(1);Text("自定义颜色").tag(2);Text("隐藏").tag(3)
                    }
                    if !hide && icon==2 {
                        ColorPicker("图标颜色",selection:shade($tint,fallback:.systemBlue,alpha:false),supportsOpacity:false)
                            .labelsHidden().onChange(of:tint){_,_ in Loom.delegate?.refreshStatusBarIcon()}
                    }
                }
                Picker("保存窗口",selection:$classic){
                    Text("预览、格式与尺寸").tag(false);Text("经典系统窗口").tag(true)
                }
            }
            Section("颜色"){
                HStack(spacing:24){
                    ColorPicker("主题",selection:shade($accent,fallback:ToolbarLayout.accentColor,alpha:false),supportsOpacity:false)
                    ColorPicker("锁定",selection:shade($lock,fallback:.systemOrange,alpha:false),supportsOpacity:false)
                    ColorPicker("穿透",selection:shade($pass,fallback:LoomTheme.pass))
                    ColorPicker("遮罩",selection:shade($mask,fallback:LoomTheme.mask))
                }
            }
            Section("选区"){
                HStack(spacing:18){
                    Stepper("边框  \(width) px",value:$width,in:0...20)
                    Toggle("独立颜色",isOn:$custom).toggleStyle(.checkbox)
                    ColorPicker("选区颜色",selection:shade($stroke,fallback:ToolbarLayout.accentColor,alpha:false),supportsOpacity:false).disabled(!custom).labelsHidden()
                }
                Picker("锚点显示",selection:$anchors){
                    Text("四角和边中点").tag(0);Text("仅四角").tag(1);Text("隐藏").tag(2)
                }
                Toggle("自动选区切换动画",isOn:$animate)
            }
            Section{
                Button("恢复外观默认值…"){
                    guard Loom.confirm("恢复外观默认值？","还原本页主题、颜色、菜单栏图标和选区样式。",ok:"恢复") else{return}
                    for key in LoomTheme.keys{UserDefaults.standard.removeObject(forKey:key)}
                    status(0);LoomTheme.apply()
                }
            }
        }.formStyle(.grouped)
    }
}

/// Animate only the hover feedback. A click always commits the actual hit
/// target even when the previous border is still moving.
final class HoverTransition {
    private var from=CGRect.zero, to=CGRect.zero
    private var start:TimeInterval=0
    private var pulse:Timer?
    var isRunning:Bool{pulse != nil}
    func display(_ target:CGRect,now:TimeInterval=ProcessInfo.processInfo.systemUptime)->CGRect{
        guard pulse != nil,to==target else{return target}
        let x=max(0,min(1,(now-start)/0.11))
        let t=CGFloat(1-pow(1-x,3))
        func scaled(_ a:CGFloat,_ b:CGFloat)->CGFloat{a+(b-a)*t}
        return CGRect(x:scaled(from.minX,to.minX),y:scaled(from.minY,to.minY),width:scaled(from.width,to.width),height:scaled(from.height,to.height))
    }
    func change(in view:NSView,old:CGRect?,new:CGRect?){
        if old==new{return}
        let previous=old.map{display($0)}
        pulse?.invalidate();pulse=nil
        guard let previous,let new,!previous.isEmpty,!new.isEmpty,PinOption.flag("loomAnimateFrame"),
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else{return}
        from=previous;to=new;start=ProcessInfo.processInfo.systemUptime
        pulse=Timer.scheduledTimer(withTimeInterval:1/60,repeats:true){[weak self,weak view] timer in
            MainActor.assumeIsolated{
                guard let self,let view else{timer.invalidate();return}
                view.needsDisplay=true
                if ProcessInfo.processInfo.systemUptime-self.start>=0.11{timer.invalidate();self.pulse=nil}
            }
        }
    }
}
