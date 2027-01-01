#if DEBUG
import SwiftUI
import AppKit

extension LoomQA{
    static func testEquations()async throws{
        let raws=[#"x=\frac{-b\pm\sqrt{b^2-4ac}}{2a}"#,"a^2+b^2=c^2"]
        let art1=try await FormulaTypesetter.shared.render(raws[0])
        let art2=try await FormulaTypesetter.shared.render(raws[1])
        let combined=try FormulaArt.stacked([art1,art2])
        try save("multi-raw.png",combined.image.loomPNG)
        guard let image=combined.image.loomCG else{throw StudioError("空白公式")}
        let regions=FormulaReader.bands(image)
        print("FORMULA",regions,combined.image.loomPixelSize)
        check(regions.count==2,"segment two formula rows")
        check(FormulaReader.bands(art1.image.loomCG!).count==1,"retain numerator and denominator")
        check(FormulaReader.cleaned(#" \alpha x + \text{two words} + \frac {a} { b } \, z "#)==#"\alpha x+\text{two words}+\frac{a}{b}\,z"#,"preserve TeX word boundary and text content")
        check(FormulaReader.cleanMathBlocks("字 间\n$$ a + b $$\n结 尾")=="字 间\n$$a+b$$\n结 尾","document math compaction does not modify paragraphs")
        let model=ReadingSession(image:combined.image,mode:.formula)
        defer{model.cancel()}
        model.load()
        for _ in 0..<850{if !model.busy && !model.composing{break};try await Task.sleep(for:.milliseconds(100))}
        let observed=model.formulaRows.map(\.source)
        print("FORMULA OCR",observed,model.notice,model.formulaError)
        if FormulaModels.installed {
        check(observed.count==2 && observed.first?.contains("frac")==true && observed[1].contains("c") && observed[1].contains("^"),"actual offline OCR of both formula images")
        check(model.allFormulas && model.formulaArt != nil && model.formulaParts.count==2,"all formulas typeset and ready by default")
        } else {
            check(observed.isEmpty && !model.busy, "image OCR waits for optional models")
            try await render(ReadingPanel(model:model),size:.init(width:978,height:640),name:"formula-import")
        }
        model.installPage(zip(raws,regions).map{s,r in FormulaLine(source:s,box:.init(x:0,y:1-r.maxY/CGFloat(image.height),width:1,height:r.height/CGFloat(image.height)))})
        guard model.formulaRows.count==2 else{throw StudioError("未取得两条公式")}
        func settled() async throws{
            for _ in 0..<160{if !model.composing{return};try await Task.sleep(for:.milliseconds(50))}
            throw StudioError("排版超时")
        }
        try await settled()
        let output=model.formulaOutput
        check(output.parts.count==2 && output.art?.mathML.contains("mtable")==true,"MathML grouping")
        for ext in ["svg","docx","pdf","xml","typ","ascii","png"]{try save("multi."+ext,output.file(ext))}
        let pb=NSPasteboard.withUniqueName();defer{pb.releaseGlobally()}
        try output.copy(.word,to:pb)
        check(pb.string(forType:.html)?.contains("<math")==true && pb.string(forType:.string)?.contains("<mfrac>")==true && pb.data(forType:.init("org.openxmlformats.wordprocessingml.document")) != nil,"editable Word clipboard data, HTML and MathML")
        try output.copy(.picture,to:pb)
        check(pb.data(forType:.png) != nil && pb.data(forType:.tiff) != nil,"formula image clipboard representations")
        try output.copy(.typst,to:pb)
        check(pb.string(forType:.string)?.contains("frac(")==true,"Typst copy")
        try output.copy(.ascii,to:pb)
        check(pb.string(forType:.string)?.contains("sqrt(")==true,"AsciiMath copy")
        for delimiter in FormulaDelimiter.allCases{
            model.delimiter=delimiter.rawValue
            let expected=raws.map{delimiter.surround($0)}.joined(separator:"\n\n")
            check(model.current==expected,"per-formula delimiter "+delimiter.title)
        }
        model.delimiter=2
        try await render(ReadingPanel(model:model),size:.init(width:978,height:640),name:"equations-all")
        let first=model.formulaRows[0].id,second=model.formulaRows[1].id
        model.chooseFormula(first);try await settled()
        check(!model.allFormulas && model.formulaArt?.latex==raws[0],"select single equation")
        model.updateFormula(#"x=\frac{a"#);try await settled()
        check(model.formulaArt==nil && model.lastArt?.latex==raws[0] && !model.formulaError.isEmpty,"invalid edit only displays previous valid preview")
        try model.formulaOutput.copy(.latex,to:pb)
        check(pb.string(forType:.string)?.contains(#"\frac{a"#)==true,"invalid source can still be copied")
        do{_=try model.formulaOutput.file("docx");check(false,"stale formula must not be exported")}
        catch{check(true,"block stale Word export")}
        try await render(ReadingPanel(model:model),size:.init(width:742,height:450),name:"equations-invalid-dark")
        model.updateFormula(#"E=mc^2"#);try await settled()
        model.chooseFormula(second);try await settled()
        check(model.formula==raws[1] && model.formulaParts.count==1,"switching formula updates preview")
        model.chooseFormula(nil);try await settled()
        check(model.formulaOutput.plain.hasPrefix("E=mc^2") && model.formulaRows.count==2,"keep edits when returning to all formulas")
        model.deleteFormula(second);try await settled()
        check(model.formulaRows.count==1 && model.formula=="E=mc^2" && !model.allFormulas,"delete to single editable formula")
        model.addFormula();model.updateFormula(#"\sum_{i=1}^{n} x_i"#);try await settled()
        check(model.formulaRows.count==2 && model.formulaArt?.mathML.contains("munderover")==true,"append and edit formula")
        let samples=[#"\sum_{i=1}^{n} x_i"#,#"\alpha+\beta=\gamma"#,#"\sqrt[3]{a^2}"#,#"\begin{pmatrix}a&b\\c&d\end{pmatrix}"#,#"\sin(x) + \ln(y)"#]
        var typst=""
        for s in samples{
            let item=try await FormulaTypesetter.shared.render(s)
            typst+=try MathNotation(typst:true).convert(item.mathML)+"\n\n"
        }
        try save("extra.typ",Data(typst.utf8))
    }
}
#endif
