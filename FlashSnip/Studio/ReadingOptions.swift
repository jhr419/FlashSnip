import AppKit
import SwiftUI
import NaturalLanguage
import Vision

struct ReadingOptions: Equatable {
    var layout: Int
    var punctuation: Int
    var compact: Bool
    var leftFirst: Bool
    var highlight: Bool
    init(_ d:UserDefaults = .standard){
        layout=min(2,max(0,d.object(forKey:"loomReadingLayout") as? Int ?? 1))
        punctuation=min(2,max(0,d.integer(forKey:"loomReadingPunctuation")))
        compact=d.bool(forKey:"loomReadingCompact")
        leftFirst=d.bool(forKey:"loomReadingLeftFirst")
        highlight=d.object(forKey:"loomReadingHighlight") as? Bool ?? true
    }
    static let layouts=["保留换行","智能分段","合并换行"]
    static let punctuationNames=["保持原样","英文标点","中日文标点"]
    static let ocrLanguages:[String] = {
        let request=VNRecognizeTextRequest();request.recognitionLevel = .accurate
        let list=(try? request.supportedRecognitionLanguages()) ?? ["zh-Hans","zh-Hant","en-US","ja-JP","ko-KR"]
        return Array(Set(list)).sorted{label($0).localizedStandardCompare(label($1)) == .orderedAscending}
    }()
    static func label(_ lang:String)->String{Locale(identifier:"zh-Hans").localizedString(forIdentifier:lang) ?? lang}
    func apply(_ raw:String)->String{
        let lines=PageReader.paragraphs(raw.replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n"),mode:layout)
        guard punctuation != 0 || compact else{return lines}
        let en:Array<Character>=Array(",.!?;:()[]<>")
        let zh:Array<Character>=Array("，。！？；：（）【】《》")
        var swap=Dictionary(uniqueKeysWithValues:punctuation==2 ? Array(zip(en,zh)):Array(zip(zh,en)))
        if punctuation==1{
            swap["‘"]="'";swap["’"]="'";swap["“"]="\"";swap["”"]="\"";swap["、"]=",";swap["．"]="."
        }
        var output="",double=false,single=false
        let chars=Array(lines)
        for (i,c) in chars.enumerated(){
            if compact && c.isWhitespace && !c.isNewline{continue}
            guard punctuation != 0 else{output.append(c);continue}
            let surrounded = i>0 && i+1<chars.count
            if punctuation==2 && surrounded && ".,:".contains(c) && chars[i-1].isNumber && chars[i+1].isNumber{
                output.append(c);continue
            }
            if punctuation==2 && c=="\"" {output.append(double ? "”":"“");double.toggle()}
            else if punctuation==2 && c=="'" && !(surrounded && chars[i-1].isLetter && chars[i+1].isLetter){
                output.append(single ? "’":"‘");single.toggle()
            }else{output.append(swap[c] ?? c)}
        }
        return output
    }
    func sorted(_ lines:[OCRTextObservation])->[OCRTextObservation]{
        let vertical=lines.filter{$0.isVertical && $0.text.count>1}
        guard vertical.count>1 && vertical.count*2>=lines.count else{return lines}
        return lines.sorted{
            if $0.boundingBox.midX == $1.boundingBox.midX {return $0.boundingBox.midY>$1.boundingBox.midY}
            return leftFirst ? $0.boundingBox.midX<$1.boundingBox.midX:$0.boundingBox.midX>$1.boundingBox.midX
        }
    }
    static func formatted(_ scan:OCRScanResult)->String{
        scan.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ? scan.copyText : Self().apply(scan.text)
    }
    static func target(_ choice:String,for sample:String,source specified:String?=nil,defaults:UserDefaults = .standard)->String{
        guard defaults.object(forKey:"loomAlternativeEnabled") as? Bool ?? true,
              let source=specified ?? NLLanguageRecognizer.dominantLanguage(for:sample)?.rawValue else{return choice}
        func base(_ code:String)->String{Locale.Language(identifier:code).languageCode?.identifier ?? code}
        guard base(source)==base(choice) else{return choice}
        let alternate=defaults.string(forKey:"loomAlternativeTarget") ?? "en"
        return base(choice) != base(alternate) ? alternate:(base(choice)=="en" ? "zh-CN":"en")
    }
}

struct RecognitionPreferences:View {
    @AppStorage("loomReadingLayout") var layout=1
    @AppStorage("loomReadingPunctuation") var punctuation=0
    @AppStorage("loomReadingCompact") var compact=false
    @AppStorage("loomReadingLeftFirst") var left=false
    @AppStorage("loomReadingHighlight") var highlight=true
    @AppStorage("loomReadingCloseFull") var closeFull=true
    @AppStorage("loomReadingClosePartial") var closePartial=false
    @AppStorage("loomReadingLanguage") var ocr=""
    @AppStorage("loomReadingEngine") var engine=0
    @AppStorage("ocrAction") var action=0
    @AppStorage("loomReviewSelected") var selected=true
    @AppStorage("loomReviewAll") var all=true
    @AppStorage("translateTargetLang") var target="zh-CN"
    @AppStorage("loomAlternativeEnabled") var useAlt=true
    @AppStorage("loomAlternativeTarget") var alt="en"
    @AppStorage("loomTranslationDisplay") var display=TranslationDisplay.preferred().rawValue
    @AppStorage("loomTranslateLayout") var layoutMode=0
    @AppStorage("loomTranslateHighlight") var showHighlight=true
    var body:some View{
        Form{
            Section("文字识别"){
                Picker("识别引擎",selection:$engine){
                    ForEach(ReadingEngine.allCases,id:\.self){e in Text(e.label).tag(e.rawValue)}
                }
                if engine==ReadingEngine.compact.rawValue{
                    Text("快速识别自动判断文字语言，表格按文字位置分列。").font(.callout).foregroundStyle(.secondary)
                }else{
                    RecognitionLanguagePicker(language:$ocr)
                    if engine==ReadingEngine.automatic.rawValue{
                        Text("优先使用系统版面识别。模型准备较慢时，普通选字会自动使用本地 PP-OCR。").font(.callout).foregroundStyle(.secondary)
                    }
                }
                Picker("段落",selection:$layout){
                    ForEach(0..<3,id:\.self){i in Text(ReadingOptions.layouts[i]).tag(i)}
                }
                Picker("标点",selection:$punctuation){
                    ForEach(0..<3,id:\.self){i in Text(ReadingOptions.punctuationNames[i]).tag(i)}
                }
                Picker("竖排顺序",selection:$left){Text("从右到左").tag(false);Text("从左到右").tag(true)}
                Toggle("移除空格和制表符",isOn:$compact)
                Toggle("在原图中高亮对应文字",isOn:$highlight)
            }
            Section("公式识别") {
                FormulaModelImportView()
            }
            Section("识别与复制"){
                Picker("截图识别后",selection:$action){
                    Text("打开结果并复制").tag(0);Text("打开识别窗口").tag(1);Text("直接复制").tag(2)
                }
                HStack{Text("图片贴图中先显示识别结果");Spacer()
                    Toggle("选中文字",isOn:$selected);Toggle("全部文字",isOn:$all)
                }.toggleStyle(.checkbox)
                HStack{Text("复制后关闭识别窗口");Spacer()
                    Toggle("复制全部",isOn:$closeFull);Toggle("复制选中部分",isOn:$closePartial)
                }.toggleStyle(.checkbox)
            }
            Section("本机翻译"){
                language("目标语言",$target)
                Picker("初始视图",selection:$display){
                    ForEach(TranslationDisplay.allCases){m in Text(m.name).tag(m.rawValue)}
                }
                Picker("原图与译图布局",selection:$layoutMode){Text("自动").tag(0);Text("左右").tag(1);Text("上下").tag(2)}
                Toggle("选中文字时高亮对应图像",isOn:$showHighlight)
                Toggle("原文与目标语言相同时使用备用语言",isOn:$useAlt)
                if useAlt{language("备用语言",$alt)}
                Text("使用 macOS 的翻译服务。首次使用某种语言时，系统可能提示下载语言包。").font(.callout).foregroundStyle(.secondary)
            }
        }.formStyle(.grouped)
    }
    private func language(_ title:String,_ binding:Binding<String>)->some View{
        Picker(title,selection:binding){
            ForEach(TranslationService.availableLanguages,id:\.code){item in Text(ReadingOptions.label(item.code)).tag(item.code)}
        }
    }
}

struct RecognitionLanguagePicker:View{
    @Binding var language:String
    var body:some View{
        Picker("识别语言",selection:$language){
            Text("系统与界面语言").tag("")
            ForEach(ReadingOptions.ocrLanguages,id:\.self){tag in Text(ReadingOptions.label(tag)).tag(tag)}
        }
    }
}
