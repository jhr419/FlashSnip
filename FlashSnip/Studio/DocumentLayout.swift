import AppKit
import Foundation

/// OCR boxes are in Vision's bottom-left normalized coordinate system.
/// Convert to pixel coordinates only when cropping for an image model.
nonisolated struct DocumentAssembly:Sendable{
    var markdown:String
    var figures:[String:CGImage]=[:]
    var formulas=0
    var unresolved=0
    private struct Entry{
        var box:CGRect
        var text:String
        var paragraph:Int?
        var math=false
        var grouped=false
    }
    static func looksLikeEquation(_ line:String)->Bool{
        let text=line.trimmingCharacters(in:.whitespacesAndNewlines)
        guard (3...240).contains(text.count),!text.contains("@"),!text.contains("://"),!text.contains(" -> "),
              !text.contains("。"),!text.contains("：") else{return false}
        if FormulaReader.candidate(text) != nil{return true}
        let operators=Set("=＝<>≤≥≈≠+±−×÷∫∬∑∏√∂∆∞→∈∇∝∴≡∼∧⊕^_²³⁴⁻∠∥⟶")
        let anchors=Set("=＝≤≥≈≠∫∬∏√∑∂∆∞∝≡²³⁴⁻∇")
        let variables=text.filter{$0.isLetter || $0.isNumber}
        guard variables.count>=2,variables.allSatisfy({$0.isASCII || $0.isNumber || "αβγδεζηθικλμνξοπρστυφχψωΓΔΘΛΞΠΣΦΨΩ".contains($0)}) else{return false}
        let symbols=text.filter{operators.contains($0)}
        guard !symbols.isEmpty && (symbols.count>=2 || symbols.contains(where:anchors.contains)) else{return false}
        // Avoid interpreting headings, assignments, prices, emails and dates
        // as display equations when a document contains a lone equal sign.
        let names=text.split(whereSeparator:{!$0.isLetter}).map{$0.lowercased()}
        let mathNames=Set(["sin","cos","tan","cot","csc","sec","exp","lim","max","min","log","ln","sum","det","mod","sup","inf","sqrt","sinh","cosh","limsup","liminf"])
        return !names.contains{$0.count>3 && !mathNames.contains($0)}
    }
    static func acceptable(_ latex:String,for text:String)->Bool{
        guard !latex.isEmpty,latex.count<1200,!latex.contains("$"),!latex.contains("�") else{return false}
        var depth=0
        for char in latex{
            if char=="{"{depth+=1}
            if char=="}"{depth-=1}
            if depth<0{return false}
        }
        guard depth==0 else{return false}
        if text.contains("=") && !latex.contains("=") && !latex.contains(#"\approx"#){return false}
        return latex.contains(where:{"=+^_{}<>".contains($0)}) || FormulaReader.candidate(latex) != nil
    }
    static func compose(_ image:CGImage,data:ReadingData,math:Bool,illustrations:Bool,compact:Bool,
                        progress:@Sendable (Int,Int)->Void = {_,_ in})throws->Self{
        let unit=CGRect(x:0,y:0,width:1,height:1)
        let w=CGFloat(image.width),h=CGFloat(image.height)
        let full=CGRect(x:0,y:0,width:w,height:h)
        func normalized(_ pixel:CGRect)->CGRect{
            CGRect(x:pixel.minX/w,y:1-pixel.maxY/h,width:pixel.width/w,height:pixel.height/h)
        }
        func crop(_ box:CGRect)->CGRect{
            CGRect(x:box.minX*w,y:(1-box.maxY)*h,width:box.width*w,height:box.height*h).integral.intersection(full)
        }
        func center(_ r:CGRect)->CGPoint{.init(x:r.midX,y:r.midY)}
        var output=Self(markdown:data.document)
        var entries=[Entry]()
        for (index,b) in data.tableAreas.enumerated() where data.tables.indices.contains(index){
            let rows=data.tables[index]
            if !rows.isEmpty{entries.append(.init(box:b,text:OfficeArchive.markdown(rows)))}
        }
        let outside=data.lines.filter{line in
            !line.boundingBox.isEmpty && !data.tableAreas.contains{$0.contains(center(line.boundingBox))}
        }
        let rows=PageReader.order(outside)
        let median=rows.isEmpty ? 0:rows.map{$0.map(\.boundingBox.height).max() ?? 0}.sorted()[rows.count/2]
        for row in rows {
            var runs=[[OCRTextObservation]]()
            for line in row {
                if let prior=runs.last?.last,(line.boundingBox.minX-prior.boundingBox.maxX)*w<max(0.06*w,2.8*line.boundingBox.height*h){
                    runs[runs.count-1].append(line)
                }else{runs.append([line])}
            }
            for run in runs{
                let r=run.reduce(into:CGRect.null){$0=$0.union($1.boundingBox)}
                var s=run.map(\.text).joined(separator:" ").trimmingCharacters(in:.whitespacesAndNewlines)
                guard !s.isEmpty else{continue}
                let p=center(r)
                let displayMath=math && looksLikeEquation(s)
                var paragraph:Int?
                if !displayMath {
                    if data.headings.contains(where:{$0.contains(p)}) || (data.headings.isEmpty && p.y>0.69 && r.height>1.42*median && s.count<60) {
                        s="# "+s
                    }else if data.listAreas.contains(where:{$0.contains(p)}) || ["•","●","▪","·"].contains(String(s.prefix(1))) {
                        s="- "+s.replacingOccurrences(of:#"^\s*([•●▪·*-]|\d{1,3}[.)、])\s*"#,with:"",options:.regularExpression)
                    }else{paragraph=data.paragraphs.firstIndex(where:{$0.contains(p)})}
                }
                entries.append(.init(box:r,text:s,paragraph:paragraph,math:displayMath))
            }
        }
        try Task.checkCancellation()
        let candidates=entries.indices.filter{entries[$0].math}
        let bands=(!candidates.isEmpty && entries.count<=64) ? FormulaReader.bands(image).map(normalized):[]
        for (number,idx) in candidates.enumerated(){
            try Task.checkCancellation()
            if entries[idx].grouped{continue}
            guard number<24 else{output.unresolved+=1;continue}
            let r=entries[idx].box
            let line=entries[idx].text
            var merged=[idx]
            var roi=r.insetBy(dx:-max(8/w,r.height*h/w*0.4),dy:-0.29*r.height).intersection(unit)
            if let band=bands.first(where:{$0.contains(center(r))}),band.height*h<max(0.32*h,6*r.height*h) {
                let all=entries.indices.filter{band.contains(center(entries[$0].box))}
                let usable=all.allSatisfy{n in
                    let candidate=entries[n].text
                    return n==idx || (candidate.count<=55 && !candidate.hasPrefix("|") && !candidate.hasPrefix("#") && !candidate.hasPrefix("- ") &&
                        candidate.range(of:#"[\p{Han}]|[A-Za-z]{5,}"#,options:.regularExpression)==nil)
                }
                if usable && !all.isEmpty && all.count<=6 {
                    merged=Array(all);roi=band
                }
            }
            progress(number+1,candidates.count)
            guard let block=image.cropping(to:crop(roi)) else{output.unresolved+=1;continue}
            let recovered=try? FormulaReader.readPage(block,split:false,compact:compact,progress:{_,_ in}).first?.source
            try Task.checkCancellation()
            guard let latex=recovered,acceptable(latex,for:line) else{output.unresolved+=1;continue}
            entries[idx].text="$$"+latex+"$$"
            entries[idx].box=merged.reduce(r){$0.union(entries[$1].box)}
            output.formulas+=1
            for other in merged where other != idx{entries[other].grouped=true}
        }
        entries.removeAll{$0.grouped}
        if illustrations{
            var mask=data.lines
            mask+=data.tableAreas.map{OCRTextObservation(text:"",boundingBox:$0)}
            let detected=PageFigures.regions(image,mask:mask)
            for figure in detected {
                let b=figure.box
                guard b.width>=0.09,b.width*b.height>=0.006,
                    !entries.contains(where:{node in
                        let overlap=b.intersection(node.box)
                        return !overlap.isEmpty && overlap.width*overlap.height>node.box.width*node.box.height*0.42
                    }) else{continue}
                let key="pinloom-"+String(UUID().uuidString.lowercased().prefix(12))+".png"
                output.figures[key]=figure.image
                entries.append(.init(box:b,text:"![配图 \(output.figures.count)]("+key+")"))
            }
        }
        try Task.checkCancellation()
        if !entries.isEmpty && (output.formulas>0 || !output.figures.isEmpty || !data.tableAreas.isEmpty || !data.headings.isEmpty || !data.listAreas.isEmpty || entries.contains{$0.text.hasPrefix("# ") || $0.text.hasPrefix("- ")}){
            entries.sort{left,right in
                if left.box.midY==right.box.midY{return left.box.minX<right.box.minX}
                return left.box.midY>right.box.midY
            }
            var body="",last:Entry?
            for row in entries{
                if let prev=last {
                    if let idx=prev.paragraph,idx==row.paragraph,prev.box.minY-row.box.maxY<1.3*max(prev.box.height,row.box.height){
                        if prev.text.last?.isASCII==true && row.text.first?.isASCII==true{body+=" "}
                    }else{body+="\n\n"}
                }
                body+=row.text
                last=row
            }
            output.markdown=body
        }
        if compact{output.markdown=FormulaReader.cleanMathBlocks(output.markdown)}
        return output
    }
}
