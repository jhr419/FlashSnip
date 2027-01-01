import SwiftUI
import AppKit

extension ReadingSession{
    var allFormulas:Bool{formulaSelection==nil && formulaRows.count>1}
    var activeSources:[String]{allFormulas ? formulaRows.map(\.source):[formula]}
    var currentFormulaBox:CGRect?{
        guard let id=formulaSelection else{return nil}
        return formulaRows.first(where:{$0.id==id})?.box
    }
    var formulaOutput:FormulaOutput{
        let parts=formulaArt==nil ? []:formulaParts.isEmpty ? [formulaArt!]:formulaParts
        return FormulaOutput(rows:activeSources,delimiter:FormulaDelimiter(rawValue:delimiter) ?? .display,art:formulaArt,parts:parts)
    }
    func installPage(_ input:[FormulaLine]){
        formulaRows=input;formulaCache.removeAll()
        formulaArt=nil;lastArt=nil;formulaError=""
        chooseFormula(input.count==1 ? input.first?.id:nil)
    }
    func chooseFormula(_ id:UUID?){
        formulaSelection=formulaRows.count==1 ? formulaRows.first?.id:id
        if let n=formulaRows.firstIndex(where:{$0.id==formulaSelection}){formula=formulaRows[n].source}
        else{formula=formulaRows.map(\.source).joined(separator:"\n\n")}
        lastArt=nil
        renderFormula()
    }
    func updateFormula(_ value:String){
        guard !allFormulas else{return}
        formula=value
        if let n=formulaRows.firstIndex(where:{$0.id==formulaSelection}){formulaRows[n].source=value}
        else{
            let row=FormulaLine(source:value)
            formulaRows=[row];formulaSelection=row.id
        }
        renderFormula()
    }
    func addFormula(){
        if formulaRows.isEmpty && !formula.isEmpty{formulaRows=[.init(source:formula)]}
        let added=FormulaLine(source:"")
        formulaRows.append(added);chooseFormula(added.id)
    }
    func deleteFormula(_ id:UUID){
        guard formulaRows.count>1 else{return}
        formulaRows.removeAll{$0.id==id}
        chooseFormula(formulaSelection==id ? nil:formulaSelection)
    }
    func renderFormula(){
        let key=UUID();previewID=key
        let sources=activeSources
        formulaArt=nil;formulaParts=[];formulaError="";composing=false
        guard !sources.isEmpty,!sources.allSatisfy(\.isEmpty) else{return}
        composing=true
        Task{[weak self] in
            try? await Task.sleep(for:.milliseconds(160))
            guard let self,self.previewID==key else{return}
            var parts=[FormulaArt]()
            var position=1
            do{
                for (n,source) in sources.enumerated(){
                    position=n+1
                    if let saved=formulaCache[source]{parts.append(saved);continue}
                    guard !source.isEmpty else{throw StudioError("请先补全空白公式。")}
                    let art=try await FormulaTypesetter.shared.render(source)
                    guard previewID==key else{return}
                    if formulaCache.count>=40{formulaCache.removeAll()}
                    formulaCache[source]=art
                    parts.append(art)
                }
                let result=try FormulaArt.stacked(parts)
                guard previewID==key else{return}
                formulaArt=result;lastArt=result;formulaParts=parts;composing=false
            }catch{
                guard previewID==key else{return}
                composing=false
                let hint=lastArt==nil ? "":" · 显示上一次有效预览"
                formulaError=(sources.count>1 ? "第 \(position) 条 · ":"")+error.localizedDescription+hint
            }
        }
    }
    @discardableResult func copyFormula(_ kind:FormulaCopy)->Bool{
        do{
            try formulaOutput.copy(kind)
            copyFormat=kind
            UserDefaults.standard.set(kind.rawValue,forKey:"loomFormulaCopy")
            notice="";status="已复制 \(kind.rawValue)"
            if UserDefaults.standard.bool(forKey:"loomFormulaCloseFull"){closeFormula()}
            return true
        }catch{notice=error.localizedDescription;return false}
    }
    func closeFormula(){
        LoomWindow.active["reader-"+id.uuidString]?.window?.performClose(nil)
    }
    func exportFormula(_ ext:String,open:Bool=false){
        do{
            let data=try formulaOutput.file(ext)
            if open{
                let url=TmpScratchDirectory.makeURL(filename:"识别公式.docx")
                try data.write(to:url,options:.withoutOverwriting)
                guard NSWorkspace.shared.open(url) else{throw StudioError("请先安装支持 DOCX 的应用，或使用导出。")}
                status="已打开临时文档。保留修改前请另存。"
            }else{Loom.save(data:data,title:"识别公式",ext:ext=="ascii" ? "txt":ext)}
        }catch{notice=error.localizedDescription}
    }
}

final class FormulaTextView:NSTextView{
    weak var model:ReadingSession?
    override func copy(_ sender:Any?){
        guard let model,model.mode == .formula else{super.copy(sender);return}
        if selectedRange().length>0{
            super.copy(sender)
            if UserDefaults.standard.bool(forKey:"loomFormulaClosePartial"){model.closeFormula()}
        }else{model.copyFormula(model.copyFormat)}
    }
    override func validateUserInterfaceItem(_ item:any NSValidatedUserInterfaceItem)->Bool{
        if item.action == #selector(copy(_:)){return !string.isEmpty}
        return super.validateUserInterfaceItem(item)
    }
}

struct FormulaField:NSViewRepresentable{
    @ObservedObject var model:ReadingSession
    final class Coordinator:NSObject,NSTextViewDelegate{
        let model:ReadingSession
        var changing=false
        init(_ model:ReadingSession){self.model=model}
        func textDidChange(_ notification:Notification){
            guard !changing,let text=notification.object as? FormulaTextView else{return}
            model.updateFormula(text.string)
        }
    }
    func makeCoordinator()->Coordinator{Coordinator(model)}
    func makeNSView(context:Context)->NSScrollView{
        let scroll=NSScrollView();scroll.hasVerticalScroller=true;scroll.autohidesScrollers=true
        let v=FormulaTextView()
        v.delegate=context.coordinator;v.model=model
        v.isRichText=false;v.allowsUndo=true;v.isSelectable=true
        v.isAutomaticQuoteSubstitutionEnabled=false;v.isAutomaticDashSubstitutionEnabled=false;v.isAutomaticTextReplacementEnabled=false
        v.isAutomaticSpellingCorrectionEnabled=false;v.isContinuousSpellCheckingEnabled=false
        v.isVerticallyResizable=true;v.isHorizontallyResizable=false;v.autoresizingMask = .width
        v.minSize = .zero;v.maxSize=CGSize(width:CGFloat.greatestFiniteMagnitude,height:CGFloat.greatestFiniteMagnitude)
        v.textContainer?.containerSize=CGSize(width:0,height:CGFloat.greatestFiniteMagnitude)
        v.textContainer?.widthTracksTextView=true;v.textContainerInset=CGSize(width:10,height:13)
        v.font = .monospacedSystemFont(ofSize:model.fontSize,weight:.regular);v.textColor = .textColor
        scroll.documentView=v
        return scroll
    }
    func updateNSView(_ scroll:NSScrollView,context:Context){
        guard let field=scroll.documentView as? FormulaTextView else{return}
        context.coordinator.changing=true;defer{context.coordinator.changing=false}
        let next=model.allFormulas ? model.formulaOutput.latex:model.formula
        if !field.hasMarkedText(),field.string != next{
            field.string=next
            field.undoManager?.removeAllActions(withTarget:field)
        }
        if field.font?.pointSize != model.fontSize{field.font = .monospacedSystemFont(ofSize:model.fontSize,weight:.regular)}
        field.isEditable = !model.allFormulas && !model.busy
    }
}
