import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ReadingPanel: View {
    @ObservedObject var model: ReadingSession
    @State private var copied = false
    @State private var showOptions = false
    @State private var offset = CGSize.zero
    @State private var lastOffset = CGSize.zero
    @State private var selecting=false
    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:12) {
                StudioTitle(title:"识别与翻译")
                Spacer()
                Picker("识别",selection:$model.mode) {
                    ForEach(ReadingMode.allCases) { m in Text(m.rawValue).tag(m) }
                }.pickerStyle(.segmented).labelsHidden().frame(width:358).onChange(of:model.mode) { _,_ in model.load() }
                Spacer()
                Button { if let u = Loom.pick().first, let i = NSImage(contentsOf:u) { model.switchInput(i) } } label: { Image(systemName:"folder") }.help("打开其他图片")
                Button { if let image = NSImage(pasteboard:.general) { model.switchInput(image) } else { model.notice = "剪贴板中没有图片。" } } label: { Image(systemName:"doc.on.clipboard") }.help("从剪贴板读取")
                Button { model.pinned.toggle();model.pinWindow(model.pinned) } label:{Image(systemName:model.pinned ? "pin.fill":"pin")}.help("置顶窗口")
                ReadingWindowOptions(model:model)
                if model.mode != .translate && model.mode != .formula {Button { model.showImage.toggle() } label:{ Image(systemName:"sidebar.left") }.help("显示或隐藏原图")}
            }.buttonStyle(.borderless).padding(.trailing,18)
            Divider()
            if model.mode == .translate {
                TranslationControls(model:model)
                Divider()
                translationPanes
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
                    .background{
                        if let request=model.translationJob{ReaderTranslationJob(model:model,request:request).id(request.id)}
                    }
                    .task(id:model.translation){
                        try? await Task.sleep(for:.milliseconds(200))
                        if !Task.isCancelled && model.mode == .translate && !model.busy && !model.translation.isEmpty{model.rebuildComparison()}
                    }
            }else if model.mode == .formula{
                FormulaModelImportView(hideWhenReady:true) {
                    if model.mode == .formula && model.formulaRows.isEmpty { model.load(force:true) }
                }.padding(.horizontal,16)
                FormulaControls(model:model)
                Divider()
                GeometryReader{proxy in
                    HSplitView{
                        if model.formulaView==1 || (model.formulaView==0 && proxy.size.width>=865){
                            picture(model.image,title:"原始图像").frame(minWidth:220,idealWidth:360,maxWidth:.infinity)
                        }
                        if model.formulaView != 1{
                            FormulaPanel(model:model).frame(minWidth:model.formulaRows.count>1 ? 400:282,maxWidth:.infinity,maxHeight:.infinity)
                        }
                    }.frame(maxWidth:.infinity,maxHeight:.infinity)
                }
            }else{
                HSplitView{
                    if model.showImage{
                        picture(model.image,title:"原始图像").frame(minWidth:228,idealWidth:405,maxWidth:.infinity)
                    }
                    VStack(spacing:0){content}.frame(minWidth:345,maxWidth:.infinity,maxHeight:.infinity)
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            }
            if model.awaitingSystemPage {
                Divider()
                HStack(spacing:10){
                    Image(systemName:"clock")
                    Text("系统首次识别可能需要一两分钟。快速读取会按文字位置推断版面。").font(.callout).lineLimit(2)
                    Spacer()
                    Button("快速读取"){model.load(force:true,using:.compact)}
                }.padding(.horizontal,18).padding(.vertical,8)
            }
            if !model.notice.isEmpty || !model.status.isEmpty {
                Divider()
                HStack {
                    Image(systemName:model.notice.isEmpty ? "info.circle" : "exclamationmark.triangle")
                    Text(model.notice.isEmpty ? model.status : model.notice).font(.callout).lineLimit(3).textSelection(.enabled)
                    Spacer()
                    if model.awaitingPacks{Button("通过系统下载并翻译…"){model.translate(allowDownload:true)}}
                    if !model.codeText.isEmpty && model.mode != .codes { Button("查看条码"){model.mode = .codes} }
                    Button {model.notice = "";model.status = ""} label:{Image(systemName:"xmark")}.buttonStyle(.plain)
                }.foregroundStyle(model.notice.isEmpty ? Color.secondary: Color.orange)
                    .padding(.horizontal,18).padding(.vertical,9)
            }
            Divider()
            HStack(spacing:12) {
                if model.busy { ProgressView().controlSize(.small); Text(model.mode == .translate && !model.text.isEmpty ? "正在翻译…" : "正在本机识别…"); Button("取消"){model.cancel()} }
                else {
                    Text(model.mode == .table ? "\(model.table.count) 行 × \(model.table.first?.count ?? 0) 列" : "\(model.current.count) 个字符")
                        .monospacedDigit().foregroundStyle(.secondary)
                    if model.mode != .codes && !model.codeText.isEmpty { Button("发现条码") { model.mode = .codes }.buttonStyle(.link) }
                }
                Spacer()
                if model.mode == .translate && model.translatedImage != nil{
                    Button("复制译图"){if let image=model.translatedImage{ImageEncoder.copyToClipboard(image)}}
                }
                Button { model.load(force:true) } label:{ Image(systemName:"arrow.clockwise") }.help("重新识别").disabled(model.busy)
                Menu("导出") { exports }.fixedSize().disabled(model.current.isEmpty)
                Button {
                    if model.mode == .table{model.sheet?.commit()}
                    if model.mode == .formula, let art=model.formulaArt { PinLibrary.shared.add(PinPayload(kind:.formula,image:art.image,text:art.latex,art:art,title:String(art.latex.prefix(34)))) }
                    else if model.mode == .translate && model.compareImages, let image = model.translatedImage { Loom.delegate?.showPin(image:image) }
                    else {PinLibrary.shared.makeText(model.current)}
                } label:{ Label("贴图",systemImage:"pin") }.disabled(model.current.isEmpty || model.mode == .formula && model.formulaArt==nil)
                if model.mode == .formula{
                    Menu{
                        ForEach(FormulaCopy.allCases){option in
                            Button{model.copyFormula(option)}label:{
                                if model.copyFormat==option{Label(option.rawValue,systemImage:"checkmark")}
                                else{Text(option.rawValue)}
                            }.disabled(option.requiresValid && model.formulaArt==nil)
                        }
                    }label:{Text(model.copyFormat.rawValue)}.fixedSize().help("切换格式并复制")
                }
                Button {
                    if model.mode == .formula{
                        guard model.copyFormula(model.copyFormat) else{return}
                    }else if model.mode == .table{model.sheet?.copy(false)}else{model.copyResult()}
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline:.now()+1.6) { copied = false }
                } label:{ Label(copied ? "已复制" : model.mode == .table ? "复制表格":model.mode == .text && !model.focus.chosen.isEmpty ? "复制选中":"复制结果",systemImage:copied ? "checkmark" : "doc.on.doc").frame(minWidth:77) }
                    .keyboardShortcut(.return,modifiers:.command).buttonStyle(.borderedProminent).disabled(model.current.isEmpty)
            }.padding(.horizontal,18).frame(height:54)
        }
        .background(Color(nsColor:.windowBackgroundColor))
        .onChange(of:model.image) { _,_ in offset = .zero; lastOffset = .zero }
        .onDrop(of:[UTType.fileURL,UTType.image],isTargeted:nil) { items in
            ImageIntake.load(items) { list in if let image = list.first { model.switchInput(image) } }
            return true
        }
    }
    @ViewBuilder var exports: some View {
        if model.mode == .table {
            Button("Excel 工作簿 (.xlsx)") { model.save("xlsx") }
            Button("CSV 表格") { model.sheet?.save("csv",selection:false) }
            if let sheet=model.sheet{
                Menu("选中区域"){
                    Button("复制选区"){sheet.copy(true)}
                    Button("Excel 工作簿 (.xlsx)"){sheet.save("xlsx",selection:true)}
                    Button("CSV 表格"){sheet.save("csv",selection:true)}
                    Button("打印选中区域…"){sheet.printTable(selection:true)}
                }
                Button("打印整张表格…"){sheet.printTable(selection:false)}
                Button("在表格应用中打开副本…"){sheet.open()}
            }
            Button("复制 Markdown 表格") { model.sheet?.commit();Loom.paste(OfficeArchive.markdown(model.table)) }
        }
        if model.mode == .formula {
            Button("其他图片格式…"){if let art=model.formulaArt{ImageSaveService.showSavePanel(for:art.image)}}.disabled(model.formulaArt==nil)
            Button("Typst (.typ)"){model.save("typ")}.disabled(model.formulaArt==nil)
            Button("AsciiMath (.txt)"){model.save("ascii")}.disabled(model.formulaArt==nil)
            Button("矢量图 (.svg)") { model.save("svg") }.disabled(model.formulaArt == nil)
            Button("MathML (.xml)") { model.save("xml") }.disabled(model.formulaArt == nil)
            Button("公式图片 (.png)") { model.save("png") }.disabled(model.formulaArt == nil)
            Button("复制 MathML") { if let math = model.formulaArt?.mathML { Loom.paste(math) } }.disabled(model.formulaArt == nil)
        }
        if model.mode == .translate { Button("译图 (.png)") { model.save("png") }.disabled(model.translatedImage == nil) }
        Button("Word 文档 (.docx)") { model.save("docx") }.disabled(model.mode == .formula && model.formulaArt==nil)
        Button("PDF 文档") { model.save("pdf") }.disabled(model.mode == .formula && model.formulaArt==nil)
        Button("Markdown") { model.save("md") }
        Button("LaTeX") { model.save("tex") }
        Button("纯文本") { model.save("txt") }
    }
    @ViewBuilder private func translationText(_ target:Bool)->some View{
        VStack(spacing:0){
            header(target ? "译文":"原文")
            Divider()
            RecognitionEditor(model:model,translationSide:target)
        }.frame(minWidth:250,minHeight:78)
    }
    @ViewBuilder private var translatedPicture:some View{
        if let image=model.translatedImage{
            picture(image,title:"译图")
        }else{
            VStack{
                if model.busy{ProgressView()}
                else{Image(systemName:"photo.on.rectangle").font(.title2).foregroundStyle(.secondary)}
                Text(model.busy ? "正在生成译图…" : model.translation.isEmpty ? "翻译完成后将显示译图":"译文行数与原图不匹配，请调整文字换行。")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                if !model.busy{Button("查看文字"){model.translationView = .words}}
            }.padding(12).frame(maxWidth:.infinity,maxHeight:.infinity)
        }
    }
    @ViewBuilder private var singlePicture:some View{
        if model.showTranslated && model.translatedImage != nil{translatedPicture}
        else{picture(model.image,title:"原图")}
    }
    @ViewBuilder private var translationPanes:some View{
        switch model.translationView{
        case .combined:
            HSplitView{
                singlePicture.frame(minWidth:226,maxWidth:.infinity)
                VSplitView{translationText(false);translationText(true)}.frame(minWidth:310,maxWidth:.infinity)
            }
        case .words:
            HSplitView{translationText(false);translationText(true)}
        case .image:singlePicture
        case .comparison:
            if model.verticalComparison{
                VSplitView{picture(model.image,title:"原图").frame(minHeight:88);translatedPicture.frame(minHeight:88)}
            }else{
                HSplitView{picture(model.image,title:"原图").frame(minWidth:231);translatedPicture.frame(minWidth:231)}
            }
        }
    }
    private func picture(_ image:NSImage,title:String) -> some View {
        VStack(spacing:0) {
            HStack(spacing:9) {
                Text(title).font(.system(size:12,weight:.medium))
                Spacer()
                Button { model.zoom = max(0.2,model.zoom/1.25) } label:{ Image(systemName:"minus.magnifyingglass") }
                Button("\(Int(model.zoom*100))%") { model.zoom = 1; offset = .zero; lastOffset = .zero }.monospacedDigit()
                Button { model.zoom = min(20,model.zoom*1.25) } label:{ Image(systemName:"plus.magnifyingglass") }
            }.buttonStyle(.borderless).padding(.horizontal,14).frame(height:42)
            Divider()
            GeometryReader { proxy in
                let frame=ReadingFocus.frame(image:image.size,in:proxy.size,zoom:model.zoom,offset:offset)
                ZStack {
                    Color(nsColor:.underPageBackgroundColor).opacity(0.65)
                    Image(nsImage:image).resizable().interpolation(.high)
                        .frame(width:frame.width,height:frame.height).position(x:frame.midX,y:frame.midY)
                    if model.mode == .formula,let box=model.currentFormulaBox,model.formulaRows.count>1{
                        let region=ReadingFocus.display(box,in:frame)
                        RoundedRectangle(cornerRadius:3).stroke(Loom.blue,lineWidth:1.2).frame(width:region.width,height:region.height).position(x:region.midX,y:region.midY).allowsHitTesting(false)
                    }
                    if (model.mode == .text && (model.options.highlight || model.focus.fromImage)) || (model.mode == .translate && model.translateHighlight && model.targetFocused==(image===model.translatedImage)){
                        Canvas { context,_ in
                            for box in (model.mode == .translate ? model.translatedFocus:model.focus).boxes{
                                let r=ReadingFocus.display(box,in:frame).insetBy(dx:-1,dy:-1.5)
                                context.fill(Path(roundedRect:r,cornerRadius:2),with:.color(Loom.blue.opacity(0.29)))
                            }
                        }.allowsHitTesting(false)
                    }
                }.frame(width:proxy.size.width,height:proxy.size.height).clipped().contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance:2).onChanged { value in
                        let first=ReadingFocus.point(value.startLocation,in:frame)
                        if model.mode == .text && (selecting || offset==lastOffset && ReadingFocus.index(first,in:model.lines) != nil && !NSEvent.modifierFlags.contains(.option)){
                            selecting=true
                            model.chooseImage(first,to:ReadingFocus.point(value.location,in:frame))
                        }else{
                            offset = CGSize(width:lastOffset.width+value.translation.width,height:lastOffset.height+value.translation.height)
                        }
                    }.onEnded { _ in lastOffset = offset;selecting=false })
                    .simultaneousGesture(MagnifyGesture().onEnded { v in model.zoom = max(0.2,min(20,model.zoom*v.magnification)) })
                    .onTapGesture(count:2){point in
                        let at=ReadingFocus.point(point,in:frame)
                        if model.mode == .text && ReadingFocus.index(at,in:model.lines) != nil{model.chooseImage(at,to:at,whole:true)}
                        else{model.zoom = 1;offset = .zero;lastOffset = .zero}
                    }
                    .onTapGesture{ if model.mode == .text {model.focus=ReadingFocus()} }
                    .help(model.mode == .text ? "拖选原文，双击选择整行。按住 ⌥ 拖动图片。":"拖动平移，双击还原。")
            }
        }
    }
    private func editor(_ text: Binding<String>, mono:Bool = false) -> some View {
        TextEditor(text:text).font(.system(size:model.fontSize,design:mono ? .monospaced:.default))
            .lineSpacing(5).scrollContentBackground(.hidden).padding(14).background(Color(nsColor:.textBackgroundColor))
    }
    private func header(_ text:String) -> some View {
        HStack {
            Text(text).font(.system(size:12,weight:.medium))
            Spacer()
            Button { model.fontSize = max(10,model.fontSize-1) } label:{Image(systemName:"textformat.size.smaller")}
            Button { model.fontSize = min(36,model.fontSize+1) } label:{Image(systemName:"textformat.size.larger")}
        }.padding(.horizontal,14).frame(height:42).buttonStyle(.borderless)
    }
    @ViewBuilder private var content: some View {
        switch model.mode {
        case .text:
            HStack {
                Text("识别结果").font(.system(size:12,weight:.medium)); Spacer()
                Menu("排版"){
                    Picker("段落",selection:Binding(get:{model.options.layout},set:{model.options.layout=$0;model.reflow()})){
                        ForEach(0..<3,id:\.self){i in Text(ReadingOptions.layouts[i]).tag(i)}
                    }
                    Picker("标点",selection:Binding(get:{model.options.punctuation},set:{model.options.punctuation=$0;model.reflow()})){
                        ForEach(0..<3,id:\.self){i in Text(ReadingOptions.punctuationNames[i]).tag(i)}
                    }
                    Toggle("移除空格",isOn:Binding(get:{model.options.compact},set:{model.options.compact=$0;model.reflow()}))
                    Toggle("竖排从左到右",isOn:Binding(get:{model.options.leftFirst},set:{model.options.leftFirst=$0;model.reflow(reorder:true)}))
                    Toggle("在原图高亮选中文字",isOn:$model.options.highlight)
                    Divider()
                    Button("默认识别设置…"){StudioPrefs.open(.recognition)}
                }.fixedSize()
                Button(["保留换行","智能分段","合并换行"][model.lineMode]) { model.cycle() }.keyboardShortcut("l",modifiers:.command)
                    .help("切换换行方式 ⌘L")
                Button { model.fontSize = max(10,model.fontSize-1) } label:{Image(systemName:"minus")}
                Button { model.fontSize = min(36,model.fontSize+1) } label:{Image(systemName:"plus")}
            }.padding(.horizontal,14).frame(height:42)
            Divider(); RecognitionEditor(model:model)
            Divider()
            HStack{
                if model.engine == .compact {Text("PP-OCR").foregroundStyle(.secondary)}
                else {RecognitionLanguagePicker(language:$model.language).labelsHidden().frame(maxWidth:157).onChange(of:model.language){_,_ in model.load(force:true)}}
                Spacer()
                DirectCopyOption(model:model)
                if !model.focus.chosen.isEmpty {Text("已选 \(model.focus.chosen.count) 字").foregroundStyle(.secondary).font(.callout)}
            }.padding(.horizontal,14).frame(height:39)
        case .document:
            DocumentPreview(model:model)
        case .codes:
            header("二维码与条码"); Divider(); editor($model.codeText,mono:true)
            if let url = QRCodePayload(value:model.codeText).url, !model.codeText.contains("\n"), url.host != nil {
                Button("在浏览器中打开链接") { NSWorkspace.shared.open(url) }.padding()
            }
        case .formula:FormulaPanel(model:model)
        case .translate:EmptyView()
        case .table:
            if let grid=model.sheet{ReadingGrid(model:model,grid:grid).id(grid.id)}
            else if !model.busy{
                ContentUnavailableView{
                    Label("没有识别到表格",systemImage:"tablecells")
                }description:{Text("可尝试更清晰的图像，或从空表格开始。")}actions:{
                    Button("创建空表格"){model.table=Array(repeating:Array(repeating:"",count:3),count:6)}
                }
            }
        }
    }
}

enum ImageIntake {
    static func load(_ providers:[NSItemProvider], completion: @escaping ([NSImage])->Void) {
        let group = DispatchGroup()
        var images = [Int:NSImage]()
        for (index,item) in providers.enumerated() {
            group.enter()
            if item.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                item.loadDataRepresentation(forTypeIdentifier:UTType.fileURL.identifier) { data,_ in
                    DispatchQueue.main.async {
                        defer { group.leave() }
                        if let data, let url = URL(dataRepresentation:data,relativeTo:nil), url.isFileURL { images[index] = NSImage(contentsOf:url) }
                    }
                }
            } else {
                item.loadObject(ofClass:NSImage.self) { value,_ in
                    DispatchQueue.main.async { images[index] = value as? NSImage;group.leave() }
                }
            }
        }
        group.notify(queue:.main) { completion(images.keys.sorted().compactMap{images[$0]}) }
    }
}
