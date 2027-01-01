import AppKit
import SwiftUI
import NaturalLanguage
@preconcurrency import Translation

enum TranslationDisplay:Int,CaseIterable,Identifiable{
    case combined,words,image,comparison
    var id:Int{rawValue}
    var name:String{["文本与图像","仅文本","仅图像","原图译图"][rawValue]}
    var icon:String{["rectangle.split.2x1","text.alignleft","photo","rectangle.on.rectangle"][rawValue]}
    static func preferred(_ defaults:UserDefaults = .standard)->Self{
        if let n=defaults.object(forKey:"loomTranslationDisplay") as? Int,let choice=Self(rawValue:n){return choice}
        return defaults.bool(forKey:"loomTranslatedImage") ? .comparison:.combined
    }
}

struct ReaderTranslation:Identifiable{
    let id=UUID()
    let source:String
    let target:String
    let parts:[String]
    var configuration:TranslationSession.Configuration{
        .init(source:TranslationService.appleLocale(from:source),target:TranslationService.appleLocale(from:target))
    }
    static func detected(_ text:String)->String?{
        guard let code=NLLanguageRecognizer.dominantLanguage(for:String(text.prefix(12000)))?.rawValue else{return nil}
        if code=="zh-Hans"{return "zh-CN"}
        if code=="zh-Hant"{return "zh-TW"}
        return code
    }
    static func label(_ code:String)->String{
        if code=="zh-CN" {return "简体中文"}
        if code=="zh-TW" {return "繁体中文"}
        return ReadingOptions.label(code)
    }
    static func batches(_ input:[String])->[[TranslationSession.Request]]{
        var pending=[TranslationSession.Request](),result=[[TranslationSession.Request]](),characters=0
        for (n,s) in input.enumerated(){
            let part=s.trimmingCharacters(in:.whitespacesAndNewlines)
            if part.isEmpty{continue}
            if !pending.isEmpty && (pending.count>=64 || characters+part.utf8.count>12000){
                result.append(pending);pending=[];characters=0
            }
            pending.append(TranslationSession.Request(sourceText:part,clientIdentifier:String(n)))
            characters+=part.utf8.count
        }
        if !pending.isEmpty{result.append(pending)}
        return result
    }
    func translated(_ pairs:[(String?,String)]) throws -> [String]{
        var assembled=parts,seen=Set<Int>()
        for (key,result) in pairs{
            guard let key,let index=Int(key),parts.indices.contains(index),seen.insert(index).inserted else{throw StudioError("系统返回的译文行号无效。")}
            assembled[index]=result.components(separatedBy:.newlines).joined(separator:" ")
        }
        guard parts.indices.allSatisfy({parts[$0].trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || seen.contains($0)}) else{
            throw StudioError("系统只返回了部分译文，请重新翻译。")
        }
        return assembled
    }
}

/// This view lives inside its own reader. Changing the image or closing the
/// reader cancels its task without affecting a translation in another window.
struct ReaderTranslationJob:View{
    @ObservedObject var model:ReadingSession
    let request:ReaderTranslation
    var body:some View{
        Color.clear.frame(width:1,height:1).allowsHitTesting(false)
            .translationTask(request.configuration){session in
                do{
                    var output=[(String?,String)]()
                    for batch in ReaderTranslation.batches(request.parts){
                        try Task.checkCancellation()
                        let responses=try await session.translations(from:batch)
                        try Task.checkCancellation()
                        output+=responses.map{($0.clientIdentifier,$0.targetText)}
                    }
                    let translated=try request.translated(output)
                    await MainActor.run{model.received(translated,request:request)}
                }catch{
                    let message=error.localizedDescription
                    await MainActor.run{
                        if model.translationJob?.id==request.id{
                            model.translationJob=nil;model.busy=false
                            model.notice="系统翻译未完成，请检查语言包。"+message
                        }
                    }
                }
            }
    }
}

extension ReadingSession{
    var verticalComparison:Bool{imageLayout==2 || imageLayout==0 && image.size.width>3*image.size.height}
    var compareImages:Bool{translationView == .image || translationView == .comparison}
    var sourceTranscript:String{
        guard text==lastFormatted && !lines.isEmpty else{return text}
        return lines.map(\.text).joined(separator:"\n")
    }
    var translatedLines:[OCRTextObservation]{
        let parts=translation.components(separatedBy:"\n")
        guard parts.count==lines.count else{return []}
        return parts.enumerated().map{index,value in
            OCRTextObservation(text:value,boundingBox:translatedBoxes.count==parts.count ? translatedBoxes[index]:lines[index].boundingBox)
        }
    }
    func languageLabel()->String{
        let code=ReaderTranslation.detected(sourceTranscript)
        return code.map{"自动 · "+ReaderTranslation.label($0)} ?? "自动检测"
    }
    func selectInTranslation(_ range:NSRange,target:Bool,text:String){
        let current=ReadingFocus.typed(range,text:text,lines:target ? translatedLines:lines)
        translatedFocus=current;targetFocused=target
        if !current.boxes.isEmpty && translationView == .combined{showTranslated=target}
    }
    func translate(allowDownload:Bool=false) {
        guard !text.isEmpty else{return}
        let parts=sourceTranscript.components(separatedBy:"\n")
        let source=sourceCode.isEmpty ? ReaderTranslation.detected(text):sourceCode
        let effective=ReadingOptions.target(target,for:text,source:source)
        currentTask?.cancel()
        translationJob=nil;awaitingPacks=false;busy=false
        notice="";status="";translatedImage=nil;translatedFocus=ReadingFocus()
        guard let source else{notice="无法判断原文语言，请手动选择。";return}
        if !translation.isEmpty && effective != lastTarget {translation=""}
        TranslationService.targetLanguage=target
        targetNote=effective==target ? "":"备用 · "+ReaderTranslation.label(effective)
        if source==effective{translation=sourceTranscript;rebuildComparison();status="原文和目标语言相同。";return}
        lastTarget=effective
        let job=ReaderTranslation(source:source,target:effective,parts:parts)
        busy=true
        currentTask=Task{[weak self] in
            let availability=LanguageAvailability()
            let state=await availability.status(from:TranslationService.appleLocale(from:source),to:TranslationService.appleLocale(from:effective))
            guard let self,!Task.isCancelled else{return}
            let pair=ReaderTranslation.label(source)+" → "+ReaderTranslation.label(effective)
            switch state{
            case .installed:
                status=pair+" · 本机语言包已就绪"
                translationJob=job
            case .supported:
                if allowDownload{translationJob=job}
                else{busy=false;awaitingPacks=true;status=pair+" 需要系统语言包，下载后可离线使用。"}
            default:
                busy=false;notice="系统暂不支持 "+pair+"，请更换语言。"
            }
        }
    }
    func received(_ parts:[String],request:ReaderTranslation){
        guard translationJob?.id==request.id else{return}
        translationJob=nil;busy=false;awaitingPacks=false
        translation=parts.joined(separator:"\n")
        lastSuccessfulSource=sourceTranscript
        status=ReaderTranslation.label(request.source)+" → "+ReaderTranslation.label(request.target)+" · 本机翻译完成"
        translatedFocus=ReadingFocus();showTranslated=true
        rebuildComparison()
        if !translation.isEmpty{finishSource(.translate)}
    }
    func editSource(_ string:String){
        guard string != sourceTranscript else{return}
        text=string;translatedFocus=ReadingFocus()
        if busy{cancel()}
        if !translation.isEmpty && lastSuccessfulSource != string {status="原文已修改，点击“翻译”更新译文。"}
    }
    func rebuildComparison(){
        translatedBoxes=[]
        let output=translatedLines
        guard !output.isEmpty,let cg=image.loomCG else{translatedImage=nil;return}
        let result=TranslationDrawing.render(cg,lines:output)
        translatedBoxes=result.boxes;translatedImage=result.image
    }
}

enum TranslationDrawing{
    static func render(_ original:CGImage,lines:[OCRTextObservation])->(image:NSImage?,boxes:[CGRect]){
        let size=CGSize(width:original.width,height:original.height)
        var rendered=lines.map(\.boundingBox)
        func surface(_ box:CGRect,_ context:CGContext)->NSColor{
            guard let base=context.data else{return .white}
            // Sample the background at the two long edges, avoiding most glyphs.
            var values=[NSColor]()
            for i in 1...7{
                let x=min(original.width-1,max(0,Int(box.minX+box.width*CGFloat(i)/8)))
                for height in [box.minY,box.maxY]{
                    let y=min(original.height-1,max(0,original.height-1-Int(height)))
                    let pixels=base.advanced(by:y*context.bytesPerRow+4*x).assumingMemoryBound(to:UInt8.self)
                    let a=CGFloat(pixels[3])
                    if a>155 {values.append(NSColor(srgbRed:CGFloat(pixels[0])/a,green:CGFloat(pixels[1])/a,blue:CGFloat(pixels[2])/a,alpha:1))}
                }
            }
            if values.isEmpty{return .white}
            return values.sorted{light($0)<light($1)}[values.count/2]
        }
        func light(_ c:NSColor)->CGFloat{c.redComponent*0.2126+c.greenComponent*0.7152+c.blueComponent*0.0722}
        let bitmap=Loom.bitmap(size){canvas in
            guard let ctx=NSGraphicsContext.current?.cgContext else{return}
            ctx.draw(original,in:canvas)
            var labels=[(Int,String,CGRect,NSColor)]()
            for (index,line) in lines.enumerated(){
                let r=line.boundingBox
                let box=CGRect(x:r.minX*size.width,y:r.minY*size.height,width:r.width*size.width,height:r.height*size.height).insetBy(dx:-1.5,dy:-1).intersection(canvas)
                guard !box.isEmpty,box.width>1,box.height>1 else{continue}
                let color=surface(box,ctx).usingColorSpace(.sRGB) ?? NSColor(srgbRed:1,green:1,blue:1,alpha:1)
                ctx.setFillColor(red:color.redComponent,green:color.greenComponent,blue:color.blueComponent,alpha:1)
                ctx.fill(box)
                labels.append((index,line.text,box,light(color)>0.54 ? .black:.white))
            }
            for (index,text,box,ink) in labels where !text.isEmpty{
                let vertical=box.height>box.width*1.8
                let s=(vertical ? text.map{String($0)}.joined(separator:"\n"):text) as NSString
                let p=NSMutableParagraphStyle();p.alignment=vertical ? .center:.natural;p.lineBreakMode = .byClipping
                var size=max(2,min(240,(vertical ? box.width:box.height)*0.8))
                func style(_ size:CGFloat)->[NSAttributedString.Key:Any]{[.font:NSFont.systemFont(ofSize:size),.foregroundColor:ink,.paragraphStyle:p]}
                let dim=s.size(withAttributes:style(size))
                size=max(1,size*min(1,box.width/max(1,dim.width),box.height/max(1,dim.height)))
                let attributes=style(size),height=ceil(s.size(withAttributes:style(size)).height)
                let rect=CGRect(x:box.minX,y:box.midY-height*0.5,width:box.width,height:height+1)
                let drawnWidth=min(box.width,ceil(s.size(withAttributes:attributes).width))
                let x=vertical ? box.midX-drawnWidth*0.5:box.minX
                rendered[index]=CGRect(x:x/canvas.width,y:rect.minY/canvas.height,width:drawnWidth/canvas.width,height:height/canvas.height)
                NSGraphicsContext.saveGraphicsState();box.clip()
                s.draw(in:rect,withAttributes:attributes)
                NSGraphicsContext.restoreGraphicsState()
            }
        }
        return (bitmap,rendered)
    }
}

struct TranslationControls:View{
    @ObservedObject var model:ReadingSession
    private func languages(_ source:Bool)->some View{
        Menu{
            if source{Button(model.languageLabel()){model.sourceCode="";model.translate()};Divider()}
            ForEach(TranslationService.availableLanguages,id:\.code){language in
                Button{
                    if source{model.sourceCode=language.code}else{model.target=language.code}
                    model.translate()
                }label:{
                    if (source ? model.sourceCode:model.target)==language.code{Label(ReaderTranslation.label(language.code),systemImage:"checkmark")}
                    else{Text(ReaderTranslation.label(language.code))}
                }
            }
        }label:{
            Text(source ? model.sourceCode.isEmpty ? model.languageLabel():ReaderTranslation.label(model.sourceCode):ReaderTranslation.label(model.target))
                .lineLimit(1)
        }.frame(minWidth:75,idealWidth:source ? 132:107,maxWidth:source ? 176:140)
    }
    var body:some View{
        HStack(spacing:9){
            languages(true)
            Image(systemName:"arrow.right").font(.system(size:11,weight:.medium)).foregroundStyle(.secondary)
            languages(false)
            Button("翻译"){model.translate()}.disabled(model.text.isEmpty || model.busy)
            if !model.targetNote.isEmpty{Text(model.targetNote).font(.caption).foregroundStyle(.secondary).lineLimit(1)}
            Spacer(minLength:2)
            if model.translationView == .image || model.translationView == .combined {
                Picker("图像",selection:$model.showTranslated){
                    Text("原图").tag(false);Text("译图").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width:106)
            }
            Menu{
                Picker("显示模式",selection:$model.translationView){
                    ForEach(TranslationDisplay.allCases){m in Label(m.name,systemImage:m.icon).tag(m)}
                }
                Divider()
                Picker("原图与译图布局",selection:Binding(get:{model.imageLayout},set:{model.imageLayout=$0;UserDefaults.standard.set($0,forKey:"loomTranslateLayout")})){
                    Text("自动").tag(0);Text("左右").tag(1);Text("上下").tag(2)
                }
                Toggle("选中文字时高亮图像",isOn:Binding(get:{model.translateHighlight},set:{model.translateHighlight=$0;UserDefaults.standard.set($0,forKey:"loomTranslateHighlight")}))
                Button("以当前视图作为默认"){UserDefaults.standard.set(model.translationView.rawValue,forKey:"loomTranslationDisplay")}
                Divider()
                Button("复制原文"){Loom.paste(model.sourceTranscript)}.disabled(model.text.isEmpty)
                Button("复制译文"){Loom.paste(model.translation)}.disabled(model.translation.isEmpty)
                Button("复制译图"){if let image=model.translatedImage{ImageEncoder.copyToClipboard(image)}}.disabled(model.translatedImage==nil)
            }label:{Label(model.translationView.name,systemImage:model.translationView.icon)}.fixedSize()
        }.padding(.horizontal,16).frame(height:43)
    }
}
