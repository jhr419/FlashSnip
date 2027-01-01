import AppKit
import SwiftUI

extension ReadingMode {
    var sizeKey:String{
        switch self{
        case .text:return "Text"
        case .table:return "Table"
        case .formula:return "Formula"
        case .codes:return "Codes"
        case .document:return "Document"
        case .translate:return "Translate"
        }
    }
    var remember:String{"loomRemember"+sizeKey+"Window"}
    var savedKey:String{"loomSaved"+sizeKey+"Size"}
    func initialSize(_ d:UserDefaults = .standard,screen:CGRect?=NSScreen.main?.visibleFrame)->CGSize{
        let maximum=screen?.size ?? .init(width:1920,height:1080)
        let saved=d.bool(forKey:remember) ? d.string(forKey:savedKey).map{NSSizeFromString($0)}:nil
        let raw=saved ?? .init(width:978,height:640)
        return .init(width:max(742,min(maximum.width,raw.width)),height:max(450,min(maximum.height,raw.height)))
    }
    func recordSize(_ size:CGSize,defaults:UserDefaults = .standard) {
        guard defaults.bool(forKey:remember),size.width>=742,size.height>=450 else{return}
        defaults.set(NSStringFromSize(size),forKey:savedKey)
    }
}

extension ReadingSession {
    func finishSource(_ mode:ReadingMode){
        guard let w=sourcePin, w.library.activeWindows[w.id]===w,
              !w.record.locked,w.content.kind != .live,
              UserDefaults.standard.bool(forKey:"loom"+mode.sizeKey+"ClosePin") else{return}
        sourcePin=nil
        w.library.remove(w.id)
    }
    func closeReading(_ size:CGSize?){
        if let size {mode.recordSize(size)}
        if mode == .text,!copiedFromPanel,!text.isEmpty,UserDefaults.standard.bool(forKey:"loomTextCopyOnClose"){
            Loom.paste(textToCopy)
        }
        cancel()
    }
}

struct ReadingWindowOptions:View{
    @ObservedObject var model:ReadingSession
    @AppStorage("loomReadingCloseFull") var closeFull=true
    @AppStorage("loomReadingClosePartial") var closePartial=false
    @AppStorage("loomTextCopyOnClose") var onClose=false
    @AppStorage("loomTableClosePin") var closeTable=false
    @AppStorage("loomFormulaClosePin") var closeFormula=false
    @AppStorage("loomTextClosePin") var closeText=false
    @AppStorage("loomDocumentClosePin") var closeDocument=false
    @AppStorage("loomTranslateClosePin") var closeTranslate=false
    @AppStorage("loomFormulaSingle") var oneFormula=false
    @AppStorage("loomFormulaClosePartial") var partialFormula=false
    @AppStorage("loomFormulaCloseFull") var fullFormula=false
    @AppStorage("loomFormulaCompact") var compactFormula=true
    @AppStorage("loomDocumentCompact") var compactDocument=false
    @AppStorage("loomDocAutoMath") var documentMath=true
    @AppStorage("loomDocAutoFigures") var documentFigures=true
    @State private var remember=false
    var body:some View{
        Menu {
            if model.mode != .translate && model.mode != .formula{Toggle("显示原图",isOn:$model.showImage)}
            Toggle("窗口置顶",isOn:Binding(get:{model.pinned},set:{ model.pinned=$0;model.pinWindow($0)}))
            Toggle("记忆窗口尺寸",isOn:Binding(get:{remember},set:{remember=$0;UserDefaults.standard.set($0,forKey:model.mode.remember)}))
            Divider()
            switch model.mode {
            case .text:
                Toggle("复制全部后关闭窗口",isOn:$closeFull)
                Toggle("复制选中后关闭窗口",isOn:$closePartial)
                Toggle("关闭窗口时复制文字",isOn:$onClose)
                Toggle("识别后关闭源贴图",isOn:$closeText)
            case .table:Toggle("识别后关闭源贴图",isOn:$closeTable)
            case .formula:
                Toggle("移除公式多余空格",isOn:$compactFormula)
                Toggle("自动识别多条公式",isOn:$model.splitFormulas)
                Toggle("仅使用一个公式窗口",isOn:$oneFormula)
                Toggle("复制公式后关闭",isOn:$fullFormula)
                Toggle("复制选中内容后关闭",isOn:$partialFormula)
                Toggle("识别后关闭源贴图",isOn:$closeFormula)
            case .document:
                Toggle("自动识别独立公式",isOn:$documentMath)
                Toggle("自动提取配图",isOn:$documentFigures)
                Toggle("移除公式多余空格",isOn:$compactDocument)
                Text("识别选项在下次识别时生效")
                Toggle("识别后关闭源贴图",isOn:$closeDocument)
            case .translate:Toggle("翻译后关闭源贴图",isOn:$closeTranslate)
            case .codes:EmptyView()
            }
            if model.mode != .codes && model.mode != .formula{
                Menu("本次识别引擎"){
                    ForEach(ReadingEngine.allCases,id:\.self){ engine in
                        Button{
                            model.engine=engine;model.load(force:true)
                        }label:{
                            if engine==model.engine{Label(engine.label,systemImage:"checkmark")}
                            else{Text(engine.label)}
                        }
                    }
                }
            }
            Button("识别与翻译设置…"){StudioPrefs.open(.recognition)}
        } label:{Image(systemName:"gearshape")}.menuIndicator(.hidden).fixedSize().help("窗口与识别设置")
        .onAppear{remember=UserDefaults.standard.bool(forKey:model.mode.remember)}
        .onChange(of:model.mode){_,mode in remember=UserDefaults.standard.bool(forKey:mode.remember)}
    }
}

struct DirectCopyOption:View{
    @ObservedObject var model:ReadingSession
    @AppStorage("ocrAction") var action=0
    @AppStorage("loomReviewSelected") var selected=true
    @AppStorage("loomReviewAll") var all=true
    var body:some View{
        Group{
            if model.sourcePin != nil{
                if model.pinExcerpt {Toggle("下次直接复制",isOn:Binding(get:{!selected},set:{selected = !$0}))}
                else{Toggle("下次直接复制",isOn:Binding(get:{!all},set:{all = !$0}))}
            }else{
                Toggle("下次直接复制",isOn:Binding(get:{action==2},set:{action=$0 ? 2:1}))
                    .help("下次用截图工具识别文字时跳过校对窗口，可在识别与翻译设置中恢复。")
            }
        }.toggleStyle(.checkbox).font(.callout).fixedSize()
    }
}
