import AppKit
import SwiftUI
import Combine

struct PinPreferences:View {
    @State var tab=0
    @AppStorage("pinPlacement") private var placement=1
    @AppStorage("pinOpacity") private var opacity=1.0
    @AppStorage("pinPassOpacity") private var passAlpha=0.5
    @AppStorage("pinRetention") private var retention=100
    @AppStorage("pinDuplicate") private var duplicate=0
    @AppStorage("pinReplaceMode") private var replace=0
    @AppStorage("pinCenterZoom") private var centerZoom=0
    @AppStorage("pinCenterReset") private var centerReset=1
    @AppStorage("pinZoomStep") private var zoom=10
    @AppStorage("pinFineStep") private var fine=1
    @AppStorage("pinAlphaStep") private var alpha=5
    @AppStorage("pinTransparentMode") private var alphaMode=0
    @AppStorage("pinFontName") private var font="Helvetica Neue"
    @AppStorage("pinFontSize") private var fontSize=16
    @AppStorage("pinMaxTextWidth") private var maxTextWidth=800
    @AppStorage("pinMaxHTMLWidth") private var maxHTMLWidth=0
    @AppStorage("pinTextInset") private var inset=6
    @AppStorage("pinTitleTop") private var titleTop=false
    @AppStorage("pinTextFG") private var textFG=""
    @AppStorage("pinTextBG") private var textBG=""
    @State private var updated=0
    var body:some View{
        VStack(spacing:0){
            Picker("贴图偏好",selection:$tab){
                Text("基础").tag(0);Text("交互").tag(1);Text("缩放").tag(2);Text("外观").tag(3);Text("文字").tag(4)
            }.labelsHidden().pickerStyle(.segmented).padding(.horizontal,19).padding(.top,14)
            Form {
                switch tab{
                case 0:basic
                case 1:behavior
                case 2:sizing
                case 3:appearance
                default:text
                }
            }.formStyle(.grouped)
        }
    }
    private func check(_ label:String,_ name:String,_ defaultValue:Bool=true,after:((Bool)->Void)?=nil)->some View{
        let _=updated
        return Toggle(label,isOn:Binding(get:{PinOption.flag(name,defaultValue)},set:{new in
            UserDefaults.standard.set(new,forKey:name)
            updated+=1;after?(new)
        }))
    }
    @ViewBuilder private var basic:some View{
        Section("启动与显示"){
            check("启动时显示 FlashSnip 主窗口","loomLaunchHome")
            check("重开上次未关闭的贴图","reopenPins")
            Picker("贴图打开位置",selection:$placement){
                Text("截图原位置").tag(1);Text("鼠标位置").tag(2);Text("主屏幕中心").tag(3);Text("鼠标所在屏幕中心").tag(0)
            }
            Picker("发现重复内容时",selection:$duplicate){
                Text("提示已有贴图").tag(0);Text("忽略").tag(1);Text("恢复已关闭的贴图").tag(2);Text("仍然新建").tag(3)
            }
            Picker("粘贴或拖入替换时",selection:$replace){
                Text("将原贴图存入历史").tag(0);Text("保留原贴图并另开一张").tag(1);Text("移除原贴图").tag(2)
            }
            check("新贴图保留其他贴图的隐藏状态","pinKeepHidden",false)
        }
        Section("剪贴板识别类型"){
            HStack{
                ForEach([PinKind.image,.text,.files,.color,.formula],id:\.self){kind in
                    check(kind.rawValue,"pinKind"+kind.rawValue)
                }
            }.toggleStyle(.checkbox)
        }
        Section("历史记录"){
            check("依照创建顺序恢复贴图","restoreByCreation",false)
            number("每组保留上限",$retention,0...99999,"张")
            Text("设为 0 后，关闭贴图会永久移除它。下次关闭贴图时将按新上限清理历史。").font(.caption).foregroundStyle(.secondary)
        }
    }
    @ViewBuilder private var behavior:some View{
        Section("操作"){
            check("默认可选择文字","pinSelectable")
            check("菜单中显示快捷键","pinMenuKeys")
            check("来回晃动贴图隐藏其他贴图","pinShake")
            check("通过窗口边缘调整大小","pinResizeEdge")
        }
        Section("锁定时禁止"){
            HStack{check("移动","pinLockMove");check("鼠标关闭","pinLockClick");check("按键关闭","pinLockKey");check("接受拖入","pinLockDrop")}.toggleStyle(.checkbox)
            check("受锁定限制时显示提示","pinLockHint")
        }
        Section("操作前确认"){
            HStack{
                check("双击关闭","pinAskDoubleClose",false)
                check("右键菜单关闭","pinAskClickClose")
                check("按键关闭","pinAskKeyClose")
            }.toggleStyle(.checkbox)
            HStack{
                check("鼠标销毁","pinAskClickDestroy")
                check("按键销毁","pinAskKeyDestroy")
            }.toggleStyle(.checkbox)
        }
        Section("鼠标穿透"){
            slider("穿透时最大不透明度",$passAlpha)
            Text("穿透后，点菜单栏的 FlashSnip 图标，在「贴图」中恢复单张或解除所有穿透。").font(.caption).foregroundStyle(.secondary)
        }
    }
    @ViewBuilder private var sizing:some View{
        Section("鼠标滚轮"){
            number("缩放步长",$zoom,1...100,"%")
            number("精细缩放步长",$fine,1...100,"%")
            number("不透明度步长",$alpha,1...100,"%")
            anchor("缩放基准",$centerZoom)
            anchor("重置基准",$centerReset)
        }
        Section("缩略图"){
            check("允许滚轮缩放","pinThumbWheel")
            check("缩放时仅调整内容大小","pinOnlyScaleContent",false)
            check("缩略图中可选择文字","pinThumbText",false)
        }
        Section("屏幕"){
            check("大图自动缩小以适应屏幕","pinFit")
            check("保持贴图在可见区域","pinOnScreen")
            check("在所有桌面显示新贴图","pinEverySpace")
        }
    }
    @ViewBuilder private var appearance:some View{
        Section("窗口外观"){
            check("新贴图保持置顶","pinTop")
            check("新贴图显示蓝色边框与阴影","pinShadow")
            check("平滑缩放","pinSmooth")
            slider("默认不透明度",$opacity)
            Picker("自定义标题位置",selection:$titleTop){Text("顶部居中").tag(true);Text("底部居中").tag(false)}
            Picker("透明区域",selection:$alphaMode){Text("显示棋盘格").tag(0);Text("让鼠标穿过").tag(1);Text("透明且可点击").tag(2)}
                .onChange(of:alphaMode){_,v in
                    UserDefaults.standard.set(v==1,forKey:"pinAlphaPass")
                    PinLibrary.shared.configureWatcher()
                    for p in PinLibrary.shared.visible{p.canvas.needsDisplay=true}
                }
        }
        Section("保存与复制"){
            check("始终导出完整原图","pinOriginalOutput",false)
            Text("关闭时保留当前缩放、变换、不透明度和缩略图范围。两种方式都保留已完成的标注。").font(.caption).foregroundStyle(.secondary)
        }
        Section("实时窗口贴图"){
            check("跟随时将原窗口移到屏幕外","pinHideSource",false)
            Text("需辅助功能权限。只移动精确匹配的窗口，关闭贴图后恢复原位。部分应用会限制窗口移动。").font(.caption).foregroundStyle(.secondary)
        }
    }
    @ViewBuilder private var text:some View{
        Section("新建文字贴图"){
            Picker("字体",selection:$font){ForEach(NSFontManager.shared.availableFontFamilies.sorted(),id:\.self){f in Text(f).tag(f)}}
            number("字号",$fontSize,7...144,"pt")
            number("纯文本最大宽度",$maxTextWidth,0...9999,"pt")
            number("内边距",$inset,0...100,"pt")
            HStack{
                ColorPicker("文字",selection:color($textFG,.labelColor),supportsOpacity:false)
                ColorPicker("背景",selection:color($textBG,.textBackgroundColor),supportsOpacity:false)
                Spacer();Button("跟随主题"){textFG="";textBG=""}
            }
            Text("蓝莓与苹果 · FlashSnip  123").font(.custom(font,size:CGFloat(min(30,fontSize))))
                .foregroundStyle(color($textFG,.labelColor).wrappedValue).frame(maxWidth:.infinity,alignment:.leading).padding(CGFloat(min(15,inset)))
                .background(color($textBG,.textBackgroundColor).wrappedValue,in:RoundedRectangle(cornerRadius:5))
        }
        Section("粘贴选项"){
            check("保留 HTML 和富文本样式","pinRichText")
            number("HTML 最大宽度",$maxHTMLWidth,0...9999,"pt")
            check("超过 2048 个字符时先询问","pinLongTextConfirm")
            check("使用屏幕像素倍率渲染文字","pinScaleText")
            Text("最大宽度设为 0 时按内容排版。超长文字可在贴图内选择并滚动阅读。").font(.caption).foregroundStyle(.secondary)
        }
    }
    private func color(_ key:Binding<String>,_ base:NSColor)->Binding<Color>{
        Binding(get:{Color(nsColor:PinColor(key.wrappedValue)?.color ?? base)},set:{c in
            guard let rgb=NSColor(c).usingColorSpace(.sRGB) else{return}
            key.wrappedValue=String(format:"#%02X%02X%02X",Int((rgb.redComponent*255).rounded()),Int((rgb.greenComponent*255).rounded()),Int((rgb.blueComponent*255).rounded()))
        })
    }
    private func anchor(_ title:String,_ value:Binding<Int>)->some View{
        Picker(title,selection:value){
            Text("左上角").tag(0);Text("鼠标位置").tag(1);Text("中心").tag(2)
            Text("右上角").tag(3);Text("左下角").tag(4);Text("右下角").tag(5);Text("禁用").tag(6)
        }
    }
    private func slider(_ label:String,_ binding:Binding<Double>)->some View{
        HStack{Text(label);Spacer();Slider(value:binding,in:0.1...1,step:0.05).frame(width:174);Text("\(Int((binding.wrappedValue*100).rounded()))%").monospacedDigit().frame(width:47)}
    }
    private func number(_ label:String,_ binding:Binding<Int>,_ range:ClosedRange<Int>,_ unit:String)->some View{
        HStack{
            Text(label);Spacer()
            TextField("",value:binding,format:.number.grouping(.never)).frame(width:72).multilineTextAlignment(.trailing)
                .onSubmit{binding.wrappedValue=min(range.upperBound,max(range.lowerBound,binding.wrappedValue))}
            Stepper("",value:binding,in:range).labelsHidden();Text(unit).foregroundStyle(.secondary).frame(width:22)
        }
    }
}
