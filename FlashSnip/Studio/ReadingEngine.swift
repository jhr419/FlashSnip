import Combine
import Foundation
import AppKit
import Vision

enum ReadingMode: String, CaseIterable, Identifiable {
    case text = "文字", table = "表格", formula = "公式", document = "文档", translate = "翻译", codes = "条码"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .text: return "text.viewfinder"
        case .table: return "tablecells"
        case .formula: return "function"
        case .document: return "doc.richtext"
        case .translate: return "translate"
        case .codes: return "qrcode.viewfinder"
        }
    }
}
nonisolated struct ReadingData: Sendable {
    var lines: [OCRTextObservation] = []
    var tables: [[[String]]] = []
    var spans:[[CellArea]]=[]
    var codes: [String] = []
    var document: String = ""
    var fallbackTable = false
    var tableAreas=[CGRect]()
    var paragraphs=[CGRect]()
    var headings=[CGRect]()
    var listAreas=[CGRect]()
}

enum PageReader {
    nonisolated static func order(_ lines: [OCRTextObservation]) -> [[OCRTextObservation]] {
        let sorted = lines.sorted { $0.boundingBox.midY > $1.boundingBox.midY }
        var rows = [[OCRTextObservation]]()
        for item in sorted {
            if let prior = rows.last?.first,
               abs(prior.boundingBox.midY - item.boundingBox.midY) < 0.52 * max(prior.boundingBox.height,item.boundingBox.height) {
                rows[rows.count-1].append(item)
            } else { rows.append([item]) }
        }
        return rows.map { $0.sorted { $0.boundingBox.minX < $1.boundingBox.minX } }
    }
    nonisolated static func grid(_ lines: [OCRTextObservation]) -> [[String]] {
        let rows = order(lines)
        let parsed = rows.map { row -> [String] in
            if row.count > 1 { return row.map(\.text) }
            let text = row.first?.text ?? ""
            let delim = text.contains("\t") ? "\t" : (text.contains("|") ? "|" : (text.contains("  ") ? "  " : " "))
            return text.components(separatedBy:delim).filter{ !$0.isEmpty }
        }
        let width = min(100,parsed.map(\.count).max() ?? 0)
        return parsed.map { Array($0.prefix(width)) + Array(repeating:"", count:max(0,width-$0.count)) }
    }
    nonisolated static func paragraphs(_ raw: String, mode: Int) -> String {
        guard mode != 0 else { return raw }
        let lines = raw.split(separator:"\n",omittingEmptySubsequences:false).map { $0.trimmingCharacters(in:.whitespaces) }
        var out = ""
        for line in lines {
            if !out.isEmpty {
                if mode == 1 && (line.isEmpty || out.hasSuffix("\n") || out.last.map({"。！？；：.!?:".contains($0)}) == true ||
                                 line.first.map({"•●#-".contains($0)}) == true) { out += "\n" }
                else if out.last?.isASCII == true && line.first?.isASCII == true { out += " " }
            }
            out += line
        }
        return out
    }
    @concurrent nonisolated static func recognize(_ cg: CGImage, structured: Bool = false, codesOnly: Bool = false,preferred:[String]=VisionOCR.userLanguages(),engine:ReadingEngine = .preferred) async throws -> ReadingData {
        var result = ReadingData()
        // Read long captures in overlapping strips. Ownership of lines is
        // based on center positions so text crossing a tile edge survives once.
        let vertical = cg.height >= cg.width
        let length = vertical ? cg.height : cg.width
        let step = length <= 4096 ? length : 3072
        for top in stride(from:0,to:length,by:step) {
            try Task.checkCancellation()
            let low = max(0, top-144), high = min(length,top+step+144)
            let frame = vertical ? CGRect(x:0,y:low,width:cg.width,height:high-low) : CGRect(x:low,y:0,width:high-low,height:cg.height)
            guard let tile = cg.cropping(to:frame) else { continue }
            func global(_ r:CGRect)->CGRect{
                var b=r
                if vertical {
                    b.origin.y=(CGFloat(length-high)+r.minY*frame.height)/CGFloat(length)
                    b.size.height*=frame.height/CGFloat(length)
                }else{
                    b.origin.x=(CGFloat(low)+r.minX*frame.width)/CGFloat(length)
                    b.size.width*=frame.width/CGFloat(length)
                }
                return b
            }
            func owns(_ region:CGRect)->Bool{
                let p=(vertical ? 1-region.midY:region.midX)*CGFloat(length)
                return p>=CGFloat(top) && p<CGFloat(top+step)
            }
            var pageLines = [OCRTextObservation]()
            var attempted=false
            if structured, !codesOnly, engine != .compact, #available(macOS 26.0, *) {
                attempted=true
                if let doc = await VisionOCR.recognizedPage(tile,preferred:preferred) {
                    pageLines = VisionOCR.pageLines(doc)
                    var text = doc.paragraphs.map(\.transcript).joined(separator:"\n\n")
                    if text.isEmpty { text = doc.text.transcript }
                    if let title = doc.title?.transcript, !title.isEmpty, text.hasPrefix(title) { text = "# "+text }
                    if let title=doc.title{
                        let b=global(title.boundingRegion.boundingBox.cgRect)
                        if owns(b){result.headings.append(b)}
                    }
                    result.paragraphs+=doc.paragraphs.map{global($0.boundingRegion.boundingBox.cgRect)}.filter(owns)
                    for list in doc.lists{
                        for item in list.items{
                            let b=global(item.content.boundingRegion.boundingBox.cgRect)
                            if owns(b){result.listAreas.append(b)}
                        }
                    }
                    for table in doc.tables {
                        let geometry=global(table.boundingRegion.boundingBox.cgRect)
                        guard owns(geometry) else{continue}
                        var tableRows = [[String]](),merged=Set<CellArea>()
                        let count = table.columns.count
                        guard count>0, count<512 else { continue }
                        for (index, row) in table.rows.enumerated() {
                            var fields = [String](repeating:"",count:count)
                            for cell in row where cell.rowRange.lowerBound == index && fields.indices.contains(cell.columnRange.lowerBound) {
                                fields[cell.columnRange.lowerBound] = cell.content.text.transcript
                                if cell.rowRange.count>1 || cell.columnRange.count>1{
                                    merged.insert(.init(index,cell.columnRange.lowerBound,cell.rowRange.upperBound-1,cell.columnRange.upperBound-1))
                                }
                            }
                            tableRows.append(fields)
                        }
                        if !tableRows.isEmpty { result.tables.append(tableRows);result.spans.append(Array(merged));result.tableAreas.append(geometry) }
                    }
                    if length<=step { result.document = text }
                }
            }
            if !codesOnly {
                try Task.checkCancellation()
                let lines = !pageLines.isEmpty ? pageLines : try await VisionOCR.readLines(tile,preferred:preferred,engine:engine,documentAttempted:attempted)
                try Task.checkCancellation()
                for line in lines {
                    let b=global(line.boundingBox)
                    guard owns(b) else{continue}
                    let vertical=b.height*CGFloat(cg.height)>1.9*b.width*CGFloat(cg.width)
                    result.lines.append(.init(text:line.text,boundingBox:b,vertical:vertical,
                        edges:line.edgesForSelection(vertical:vertical),substringBounds:{ range in
                        line.boundingBox(for:range).map(global)
                    }))
                }
            }
            for code in VisionOCR.detectQRCodes(cgImage: tile) where !result.codes.contains(code.value) { result.codes.append(code.value) }
        }
        if result.document.isEmpty {
            result.document = paragraphs(result.lines.map(\.text).joined(separator:"\n"),mode:1)
        }
        if structured && result.tables.isEmpty {
            for table in GridInference.detect(result.lines) {
                result.fallbackTable=true
                result.tableAreas.append(table.area)
                result.tables.append(table.rows)
                result.spans.append([])
            }
        }
        if structured && !result.tables.isEmpty {result.document=Manuscript.assemble(result.document,tables:result.tables)}
        if structured && result.tables.isEmpty && !result.lines.isEmpty {
            result.tables = [grid(result.lines)]; result.fallbackTable = true
        }
        return result
    }
}

@MainActor
final class ReadingSession: ObservableObject {
    @Published var image: NSImage
    @Published var mode: ReadingMode
    @Published var text = ""
    @Published var translation = ""
    @Published var formula = ""
    @Published var document = ""
    @Published var figures=[String:NSImage]()
    @Published var codeText = ""
    @Published var lines: [OCRTextObservation] = []
    private var sheetObservers=Set<AnyCancellable>()
    @Published var sheets=[TableEditor](){didSet{
        sheetObservers.removeAll()
        for editor in sheets {
            let changes=editor.$content.map{ table -> [Int] in
                [table.rowCount,table.cols,table.cell(.first).isEmpty ? 0:1]
            }.removeDuplicates().dropFirst()
            changes.sink{[weak self] _ in self?.objectWillChange.send()}.store(in:&sheetObservers)
        }
    }}
    @Published var tableIndex=0
    var sheet:TableEditor?{sheets.indices.contains(tableIndex) ? sheets[tableIndex]:nil}
    var tables:[[[String]]]{
        get{sheets.map{$0.content.rows}}
        set{sheets=newValue.map{TableEditor($0)};tableIndex=0}
    }
    @Published var status = ""
    @Published var busy = false
    @Published var notice = ""
    @Published var target = TranslationService.targetLanguage
    @Published var options=ReadingOptions()
    @Published var focus=ReadingFocus()
    weak var editor:RecognitionTextView?
    var lineMode:Int {options.layout}
    @Published var language=UserDefaults.standard.string(forKey:"loomReadingLanguage") ?? ""
    weak var sourcePin:PinWindowController?
    var pinExcerpt=false
    var copiedFromPanel=false
    var copyWhenScanned=false
    var lastTarget=""
    @Published var targetNote=""
    @Published var pinned=false
    @Published var formulaArt: FormulaArt?
    @Published var formulaError = ""
    @Published var delimiter=UserDefaults.standard.object(forKey:"loomFormulaDelimiter") as? Int ?? FormulaDelimiter.display.rawValue
    @Published var formulaRows=[FormulaLine]()
    @Published var formulaSelection:UUID?
    @Published var formulaParts=[FormulaArt]()
    @Published var lastArt:FormulaArt?
    @Published var composing=false
    @Published var splitFormulas=true
    @Published var formulaView=0
    @Published var copyFormat=FormulaCopy(rawValue:UserDefaults.standard.string(forKey:"loomFormulaCopy") ?? "") ?? .latex
    var formulaCache=[String:FormulaArt]()
    @Published var showImage = (UserDefaults.standard.object(forKey:"loomReaderOriginal") as? Bool) ?? true { didSet{UserDefaults.standard.set(showImage,forKey:"loomReaderOriginal")} }
    @Published var translationView=TranslationDisplay.preferred()
    @Published var imageLayout=UserDefaults.standard.integer(forKey:"loomTranslateLayout")
    @Published var translateHighlight=PinOption.flag("loomTranslateHighlight")
    @Published var translatedFocus=ReadingFocus()
    @Published var targetFocused=false
    var translatedBoxes=[CGRect]()
    @Published var sourceCode=""
    @Published var showTranslated=true
    @Published var translationJob:ReaderTranslation?
    @Published var awaitingPacks=false
    var lastSuccessfulSource=""
    @Published var zoom: CGFloat = 1
    @Published var translatedImage: NSImage?
    @Published var fontSize: CGFloat = 15
    private var lastOptions=ReadingOptions()
    private var originalLines = ""
    var lastFormatted = ""
    private var generation = UUID()
    var previewID = UUID()
    private var isStructured = false
    private var documentInput:ReadingData?
    private var parsedDocument=false
    private var scanned = false
    private var guessed = false
    var currentTask: Task<Void,Never>?
    let id = UUID()
    init(image: NSImage, mode: ReadingMode) { self.image = image; self.mode = mode }
    static func open(_ image: NSImage, _ mode: ReadingMode = .text, cached: OCRScanResult? = nil,copyWhenScanned:Bool=false,source:PinWindowController?=nil,excerpt:Bool=false) {
        if mode == .formula && UserDefaults.standard.bool(forKey:"loomFormulaSingle"){
            for reader in Array(LoomWindow.active.values) where reader.reading?.mode == .formula{reader.window?.performClose(nil)}
        }
        let session = ReadingSession(image:image,mode:mode)
        session.copyWhenScanned=copyWhenScanned;session.sourcePin=source;session.pinExcerpt=excerpt
        if let cached, !cached.text.isEmpty || !cached.qrCodes.isEmpty {
            session.lines=session.options.sorted(cached.lines)
            session.setText(cached.text); session.codeText = cached.qrCodes.map(\.value).joined(separator:"\n")
            if cached.text.isEmpty && !cached.qrCodes.isEmpty { session.mode = .codes }
            session.scanned = true
        }
        let window = LoomWindow.present(id:"reader-"+session.id.uuidString,title:"FlashSnip · 识别与翻译",size:mode.initialSize(),
                                        minimum:.init(width:742,height:450)) { ReadingPanel(model:session) }
        window.reading=session
        window.closed = { [weak window] in session.closeReading(window?.window?.contentView?.bounds.size) }
        if session.scanned && !session.text.isEmpty && !excerpt {session.finishSource(mode)}
        session.load()
    }
    func cancel() { awaitingSystemPage=false;busy=false;translationJob=nil;awaitingPacks=false;generation = UUID(); previewID = UUID(); currentTask?.cancel() }
    private func setText(_ value:String) {
        originalLines=value
        focus=ReadingFocus()
        text=options.apply(value);lastFormatted=text
        lastOptions=options
        editor?.undoManager?.removeAllActions()
    }
    func cycle() {
        options.layout=(options.layout+1)%3
        reflow()
    }
    private struct FormatState{
        var text:String
        var options:ReadingOptions
        var original:String
        var formatted:String
        var selection:NSRange
    }
    private func installFormat(_ state:FormatState){
        let prior=FormatState(text:text,options:lastOptions,original:originalLines,formatted:lastFormatted,
                              selection:editor?.selectedRange() ?? NSRange(location:0,length:0))
        if let editor{
            editor.breakUndoCoalescing()
            editor.undoManager?.registerUndo(withTarget:self){reader in MainActor.assumeIsolated{reader.installFormat(prior)}}
            editor.undoManager?.setActionName("更改文字排版")
        }
        options=state.options;lastOptions=state.options
        originalLines=state.original;lastFormatted=state.formatted;lines=options.sorted(lines)
        text=state.text;focus=ReadingFocus()
        if let editor {
            if editor.string != state.text {editor.string=state.text}
            if NSMaxRange(state.selection)<=state.text.utf16.count {
                editor.setSelectedRange(state.selection)
                editor.scrollRangeToVisible(state.selection)
            }
        }
    }
    func reflow(reorder:Bool=false) {
        let input = reorder && !lines.isEmpty ? options.sorted(lines).map(\.text).joined(separator:"\n"):originalLines
        let value=options.apply(input)
        installFormat(FormatState(text:value,options:options,original:input,formatted:value,selection:.init(location:0,length:0)))
    }
    var table: [[String]] {
        get { sheet?.content.rows ?? [] }
        set {
            if sheets.indices.contains(tableIndex){sheets[tableIndex]=TableEditor(newValue)}else{tables=[newValue]}
        }
    }
    var current: String {
        switch mode {
        case .text: return text
        case .document: return document
        case .codes: return codeText
        case .formula:return formulaOutput.latex
        case .translate: return translation
        case .table: return table.map { $0.joined(separator:"\t") }.joined(separator:"\n")
        }
    }
    func switchInput(_ new: NSImage) {
        sourcePin=nil;copiedFromPanel=false
        image = new; scanned = false; isStructured = false;parsedDocument=false;documentInput=nil
        setText(""); tables = []; tableIndex = 0; codeText = ""; lines = []; document = "";figures=[:]
        translation = ""; translatedImage = nil; installPage([]); zoom = 1
        load(force:true)
    }
    @Published var engine = ReadingEngine.preferred
    @Published var awaitingSystemPage = false
    func load(force: Bool = false,using override:ReadingEngine?=nil) {
        cancel(); notice = ""; busy = false; status = ""
        let uuid = generation
        let desired = mode,initialDocument=document
        let structured = desired == .document || desired == .table
        if !force {
            if desired == .formula && !formulaRows.isEmpty {if formulaArt==nil{renderFormula()};return}
            if desired != .formula && scanned && (!structured || isStructured) && !(desired == .document && !parsedDocument) && !(desired == .translate && lines.isEmpty) {
                if desired == .translate && (translation.isEmpty || !lastSuccessfulSource.isEmpty && sourceTranscript != lastSuccessfulSource){ translate() }
                if desired == .table && guessed { status = "未检测到表格边界，已按文字位置分列，请校对。" }
                return
            }
        }
        if desired == .formula && !FormulaModels.installed { return }
        guard let cg = image.loomCG else { notice = "无法读取原图。"; return }
        busy = true
        currentTask = Task { [weak self] in
            guard let self else { return }
            do {
                if desired == .formula {
                    let split=splitFormulas,compact=PinOption.flag("loomFormulaCompact")
                    let recognition=Task.detached(priority:.userInitiated){[weak self] in
                        try FormulaReader.readPage(cg,split:split,compact:compact){[weak self] index,total in
                            Task{@MainActor [weak self] in
                                guard let self,self.generation==uuid,self.busy else{return}
                                self.status="正在识别第 \(index+1) / \(total) 条公式…"
                            }
                        }
                    }
                    let result=try await withTaskCancellationHandler(operation:{try await recognition.value},onCancel:{recognition.cancel()})
                    guard uuid==self.generation else{return}
                    installPage(result)
                    status=result.count>1 ? "已识别 \(result.count) 条候选公式，点击右侧列表逐条校正。":""
                    if result.contains(where:{$0.source.isEmpty}){notice="有公式未识别成功，请选择空白条目校正，或切换为整图识别。"}
                    else{finishSource(.formula)}
                    busy = false
                    return
                }
                let preferred=language.isEmpty ? VisionOCR.systemLanguages():[language,"en-US"]
                let result:ReadingData
                let cached=desired == .document && !force ? documentInput:nil
                if let cached {result=cached}
                else {
                    let engine=override ?? self.engine
                    let help=Task { @MainActor [weak self] in
                        guard #available(macOS 26.0,*), structured, engine != .compact else{return}
                        try? await Task.sleep(for:.seconds(3))
                        guard !Task.isCancelled,let self,self.generation==uuid,self.busy else{return}
                        self.awaitingSystemPage = true
                    }
                    defer {
                        help.cancel()
                        if uuid == self.generation { self.awaitingSystemPage=false }
                    }
                    result=try await PageReader.recognize(cg,structured:structured,codesOnly:desired == .codes,preferred:preferred,engine:engine)
                }
                guard uuid == self.generation else { return }
                if desired == .document{
                    let math=PinOption.flag("loomDocAutoMath") && FormulaModels.installed,pictures=PinOption.flag("loomDocAutoFigures")
                    let compact=UserDefaults.standard.bool(forKey:"loomDocumentCompact")
                    status="正在整理段落和配图…"
                    let worker=Task.detached(priority:.userInitiated){[weak self] in
                        try DocumentAssembly.compose(cg,data:result,math:math,illustrations:pictures,compact:compact){[weak self] index,total in
                            Task{@MainActor [weak self] in
                                guard let self,self.generation==uuid,self.busy else{return}
                                self.status="正在识别文档公式 \(index) / \(total)…"
                            }
                        }
                    }
                    let parsed=try await withTaskCancellationHandler(operation:{try await worker.value},onCancel:{worker.cancel()})
                    guard uuid==self.generation else{return}
                    if initialDocument==document{
                        document=parsed.markdown
                        figures=parsed.figures.mapValues{NSImage(cgImage:$0,size:.zero)}
                        status=parsed.formulas>0 || !figures.isEmpty ? "已加入 \(parsed.formulas) 条公式和 \(figures.count) 张配图，请对照原图核对。":""
                        if parsed.unresolved>0{status+=" 有 \(parsed.unresolved) 处公式保留了原文字，请检查。"}
                    }else{status="识别过程中有手动修改，已保留你的内容。"}
                    parsedDocument=true
                }
                codeText = result.codes.joined(separator:"\n")
                if desired != .codes {
                    let previouslyEmpty=lines.isEmpty
                    lines=options.sorted(result.lines)
                    if !scanned || force || (previouslyEmpty && lastFormatted==text) {
                        setText(lines.map(\.text).joined(separator:"\n"))
                        translation = ""; translatedImage = nil
                    }
                    if copyWhenScanned {
                        copyWhenScanned=false
                        if !text.isEmpty{Loom.paste(text)}
                    }
                    if structured && cached==nil {
                        isStructured = true
                        documentInput=result
                        if desired == .table && !parsedDocument{document=result.document;figures=[:]}
                        sheets=result.tables.enumerated().map{i,rows in
                            TableEditor(rows,merges:result.spans.indices.contains(i) ? result.spans[i]:[])
                        }
                        guessed = result.fallbackTable; tableIndex = 0
                        if guessed && desired == .table { status = "已按文字位置分列，请检查单元格。" }
                    }
                    scanned = true
                }
                busy = false
                if desired == .text && !text.isEmpty || desired == .table && !tables.isEmpty || desired == .document && !document.isEmpty{finishSource(desired)}
                if desired == .codes && codeText.isEmpty { notice = "未找到二维码或条码，请保留码图周围的白边。" }
                if text.isEmpty && desired != .codes && current.isEmpty { notice = "没有检测到可识别的文字。" }
                if desired == .translate && !text.isEmpty { translate() }
            } catch {
                guard uuid == self.generation else { return }
                notice = error.localizedDescription; busy = false
            }
        }
    }
    func save(_ ext:String) {
        if mode == .formula && ["docx","pdf","xml","svg","png","ascii","typ"].contains(ext){exportFormula(ext);return}
        if mode == .table{sheet?.commit()}
        if ["docx","pdf"].contains(ext) || ((mode == .document || mode == .table) && ["md","tex"].contains(ext)) {
            exportRich(ext);return
        }
        let data:Data?
        switch ext{
        case "xlsx":data=sheet.map{OfficeArchive.workbook($0.content,style:$0.style)}
        case "csv":data=Data(("\u{FEFF}"+OfficeArchive.csv(table)).utf8)
        case "svg":data=formulaArt?.svg.data(using:.utf8)
        case "xml":data=formulaArt?.mathML.data(using:.utf8)
        case "png":data=mode == .formula ? formulaArt?.image.loomPNG:translatedImage?.loomPNG
        case "tex" where mode != .formula:data=Data(Manuscript.tex(current).utf8)
        default:data=Data(current.utf8)
        }
        Loom.save(data:data,title:"FlashSnip-"+mode.rawValue,ext:ext)
    }
}
