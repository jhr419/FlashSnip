import AppKit
import SwiftUI
import CryptoKit

enum PinText {
    private static var prefs:UserDefaults{.standard}
    static var foreground:NSColor{PinColor(prefs.string(forKey:"pinTextFG") ?? "")?.color ?? .textColor}
    static var background:NSColor{PinColor(prefs.string(forKey:"pinTextBG") ?? "")?.color ?? .textBackgroundColor}
    static var font:NSFont{
        let size=CGFloat(max(7,min(144,prefs.object(forKey:"pinFontSize") as? Int ?? 16)))
        let name=prefs.string(forKey:"pinFontName") ?? "Helvetica Neue"
        return NSFontManager.shared.font(withFamily:name,traits:[],weight:5,size:size) ?? .systemFont(ofSize:size)
    }
    static var inset:CGFloat{CGFloat(max(0,min(100,prefs.object(forKey:"pinTextInset") as? Int ?? 6)))}
    static func attributed(_ plain:String,html:String?)->NSAttributedString{
        if let html,let rich=ClipboardTextPinRenderer.attributedString(html:Data(html.utf8)),
           rich.length>0,!ClipboardTextPinRenderer.containsAttachments(rich){
            let prepared = NSMutableAttributedString(attributedString: rich)
            ClipboardTextPinRenderer.normalizeParagraphs(in: prepared)
            return prepared
        }
        let settings=NSMutableParagraphStyle();settings.lineBreakMode = .byWordWrapping;settings.lineSpacing=2
        return NSAttributedString(string:plain,attributes:[.font:font,.foregroundColor:foreground,.paragraphStyle:settings])
    }
    static func viewport(for size: CGSize, on display: CGRect, scale: CGFloat = 1) -> CGSize {
        let ratio = min(scale, display.width * 0.8 / max(1, size.width))
        return CGSize(width: size.width * ratio, height: min(size.height * ratio, display.height * 0.8))
    }
    static func render(_ string:String,html:String?=nil,formatted:NSAttributedString?=nil)->NSImage?{
        let text=formatted ?? attributed(string,html:html)
        let rich=html != nil || formatted != nil
        let limit=max(0,min(9999,prefs.object(forKey:rich ? "pinMaxHTMLWidth":"pinMaxTextWidth") as? Int ?? (rich ? 0:800)))
        let rect=CGFloat(limit==0 ? 12000:limit)
        let image=ClipboardTextPinRenderer.render(text,fallbackBackground:rich ? .white:background,pinWidth:rect,pinInset:inset)
        guard let image else{return nil}
        let scale=PinOption.flag("pinScaleText") ? min(2,NSScreen.preferred?.backingScaleFactor ?? 2):1
        return Loom.bitmap(image.size,scale:scale){bounds in
            image.draw(in:bounds,from:.zero,operation:.copy,fraction:1)
        } ?? image
    }
}

/// Equality for clipboard deduplication. The asset itself is always compared
/// at its original resolution, never through a lossy thumbnail.
extension PinPayload {
    var identity:String?{
        let header=kind.rawValue+"-"
        func value(_ data:Data)->String{header+Data(SHA256.hash(data:data)).base64EncodedString()}
        switch kind {
        case .live:return nil
        case .text,.color,.formula:
            guard let text else{return nil}
            return value(Data((text+"\u{0}"+(html ?? "")).utf8))
        case .files:return value(Data(paths.joined(separator:"\u{0}").utf8))
        case .animation:return animation.map(value)
        case .image:
            guard let cg=image.loomCG,cg.height>0,cg.bytesPerRow<=128*1024*1024/cg.height,
                  let raw=cg.dataProvider?.data else{return nil}
            return "\(cg.width)x\(cg.height)-\(cg.bitmapInfo.rawValue)-"+value(raw as Data)
        }
    }
}

struct PinNoteEditor:View {
    @State var text:String
    let initial:PinKind
    let id:String
    let done:(PinPayload)->Void
    @State private var error=""
    @State private var busy=false
    @State private var format=0
    static func open(_ text:String="",kind:PinKind = .text,done:@escaping(PinPayload)->Void){
        let id="edit-note-"+UUID().uuidString
        LoomWindow.present(id:id,title:kind == .formula ? "编辑公式":"编辑文字或公式",size:.init(width:550,height:400),minimum:.init(width:420,height:300)){
            PinNoteEditor(text:text,initial:kind,id:id,done:done)
        }
    }
    var body:some View{
        VStack(spacing:14){
            HStack{
                Picker("识别方式",selection:$format){Text("自动").tag(0);Text("文字").tag(1);Text("LaTeX").tag(2)}
                    .pickerStyle(.segmented).labelsHidden().frame(width:220)
                Spacer()
                Text("\(text.count) 字").foregroundStyle(.secondary).monospacedDigit()
            }
            TextEditor(text:$text).font(format==2 ? .system(size:15,design:.monospaced):.system(size:16))
                .padding(8).background(Color(nsColor:.textBackgroundColor),in:RoundedRectangle(cornerRadius:9))
                .overlay{RoundedRectangle(cornerRadius:9).stroke(.quaternary)}
            HStack{
                if !error.isEmpty{Text(error).foregroundStyle(.red).font(.callout)}
                else{Text(format==2 ? "可直接输入 LaTeX 表达式。":"自动模式可识别颜色值、公式和文字。").font(.callout).foregroundStyle(.secondary)}
                Spacer()
                Button("取消"){LoomWindow.active[id]?.window?.close()}.keyboardShortcut(.cancelAction)
                Button("完成"){
                    busy=true
                    Task{
                        defer{busy=false}
                        do{
                            let payload:PinPayload
                            if format==2{
                                let expression=FormulaReader.candidate(text) ?? text
                                let art=try await FormulaTypesetter.shared.render(expression)
                                payload=PinPayload(kind:.formula,image:art.image,text:expression,art:art,title:String(expression.prefix(34)))
                            }else{
                                guard let result=await PinPayload.fromText(text,forceText:format==1) else{throw StudioError("这段文字无法显示。")}
                                payload=result
                            }
                            guard let win=LoomWindow.active[id]?.window else{return}
                            done(payload);win.close()
                        }catch{self.error=error.localizedDescription}
                    }
                }.buttonStyle(.borderedProminent).keyboardShortcut(.return,modifiers:.command).disabled(busy || text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }
        }.padding(18).onAppear{if initial == .formula{format=2}}
    }
}
