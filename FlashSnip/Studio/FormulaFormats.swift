import AppKit
import Foundation

/// Convert presentation MathML structurally. Unknown symbols are emitted as
/// literal glyphs. Retain the original TeX in the reader for corrections.
struct MathNotation {
    let typst:Bool
    func convert(_ xml:String) throws -> String{
        guard !xml.contains("<!"),let tree=try? XMLDocument(xmlString:xml,options:[.nodeLoadExternalEntitiesNever]),let root=tree.rootElement() else{throw StudioError("无法读取公式结构。")}
        let body=render(root)
        guard !body.isEmpty else{throw StudioError("公式为空。")}
        return typst ? "$ "+body+" $":body
    }
    private func quoted(_ s:String)->String{
        "\""+s.replacingOccurrences(of:"\\",with:"\\\\").replacingOccurrences(of:"\"",with:"\\\"")+"\""
    }
    private func literal(_ content:String,token:String)->String{
        if token=="mtext" || token=="ms" {return quoted(content)}
        if content=="⁡" || content=="⁢" {return ""}
        if content=="−"{return "-"}
        if typst{
            if ["#", "$", "@","&","\\","\"","_","^","/","%", "\u{60}","{","}","*","~"].contains(content){return quoted(content)}
            if content.count>1 && token=="mi" && !["sin","cos","tan","sec","csc","cot","arcsin","arccos","arctan","sinh","cosh","tanh","ln","log","lim","exp","max","min","arg","det","gcd","mod","dim","sup","inf"].contains(content){return "op("+quoted(content)+")"}
            return content
        }
        let mapping=["×":"xx","⋅":"cdot","·":"cdot","÷":"-:","±":"+-","∓":"-+","≤":"<=","≥":">=","≠":"!=","≈":"~~","≡":"-=","∑":"sum","∏":"prod","∫":"int","∮":"oint","∞":"oo","∂":"del","∇":"grad","→":"->","↔":"<->","⇒":"=>","∈":"in","∉":"!in","∩":"nn","∪":"uu","∀":"AA","∃":"EE","∅":"O/","ℕ":"NN","ℝ":"RR","ℂ":"CC","ℤ":"ZZ","ℚ":"QQ"]
        let greek=["alpha","beta","gamma","delta","epsilon","zeta","eta","theta","iota","kappa","lambda","mu","nu","xi","omicron","pi","rho","sigma","tau","upsilon","phi","chi","psi","omega"]
        if let c=content.first,content.count==1,let i=Array("αβγδεζηθικλμνξοπρστυφχψω").firstIndex(of:c){return greek[i]}
        if let c=content.first,content.count==1,let i=Array("ΑΒΓΔΕΖΗΘΙΚΛΜΝΞΟΠΡΣΤΥΦΧΨΩ").firstIndex(of:c){return greek[i].capitalized}
        return mapping[content] ?? content
    }
    private func render(_ element:XMLElement)->String{
        let key=element.localName ?? element.name ?? ""
        let nodes=(element.children ?? []).compactMap{$0 as? XMLElement}
        let children=nodes.map(render)
        let body=children.filter{!$0.isEmpty}.joined(separator:" ")
        func part(_ i:Int)->String{children.indices.contains(i) ? children[i]:""}
        func grouped(_ i:Int)->String{
            let s=part(i)
            return s.count<=1 || s.allSatisfy({$0.isNumber}) ? s:"("+s+")"
        }
        switch key {
        case "math","mrow","mstyle","mpadded","mtd","mphantom":return body
        case "mi","mn","mo","mtext","ms":return literal(element.stringValue ?? "",token:key)
        case "msup":return grouped(0)+"^"+grouped(1)
        case "msub","munder":return grouped(0)+"_"+grouped(1)
        case "msubsup","munderover":return grouped(0)+"_"+grouped(1)+"^"+grouped(2)
        case "mfrac":return typst ? "frac("+part(0)+", "+part(1)+")":"frac("+part(0)+")("+part(1)+")"
        case "msqrt":return "sqrt("+body+")"
        case "mroot":return typst ? "root("+part(1)+", "+part(0)+")":"root("+part(1)+")("+part(0)+")"
        case "mover":
            let accent=["→":"vec","^":"hat","ˆ":"hat","¯":"overline","―":"overline","~":"tilde","˙":"dot","¨":"ddot"]
            if var name=accent[part(1)]{
                if name=="overline" && !typst{name="bar"}
                if name=="vec" && typst{name="arrow"}
                return name+"("+part(0)+")"
            }
            return grouped(0)+"^"+grouped(1)
        case "mtable":return typst ? "mat(delim: #none, "+children.joined(separator:"; ")+")":children.map{"("+$0+")"}.joined(separator:",")
        case "mtr":return children.joined(separator:", ")
        case "mspace","annotation","annotation-xml":return ""
        case "mfenced":return "("+children.joined(separator:",")+")"
        default:return body
        }
    }
}

struct FormulaOutput {
    let rows:[String]
    let delimiter:FormulaDelimiter
    let art:FormulaArt?
    let parts:[FormulaArt]
    var latex:String{rows.allSatisfy(\.isEmpty) ? "":rows.map{delimiter.surround($0)}.joined(separator:"\n\n")}
    var plain:String{rows.joined(separator:"\n\n")}
    var documentText:String{parts.map{"$$"+$0.latex.replacingOccurrences(of:"\n",with:" ")+"$$"}.joined(separator:"\n\n")}
    var equations:[String:FormulaArt]{Dictionary(parts.map{($0.latex.replacingOccurrences(of:"\n",with:" "),$0)},uniquingKeysWith:{a,_ in a})}
    func file(_ ext:String)throws->Data{
        guard let art,!parts.isEmpty,rows.count==parts.count else{throw StudioError("请先修正当前公式。")}
        switch ext{
        case "docx":return OfficeArchive.document(documentText,equations:equations)
        case "pdf":if let bytes=OfficeArchive.pdf(documentText,equations:equations){return bytes}
        case "xml":return Data(art.mathML.utf8)
        case "svg":return Data(art.svg.utf8)
        case "png":if let bytes=art.image.loomPNG{return bytes}
        case "typ":return Data(try notation(true).utf8)
        case "ascii":return Data(try notation(false).utf8)
        default:throw StudioError("不支持这种公式格式。")
        }
        throw StudioError("生成公式文件失败。")
    }
    func notation(_ typst:Bool)throws->String{
        try parts.map{try MathNotation(typst:typst).convert($0.mathML)}.joined(separator:"\n\n")
    }
    func copy(_ kind:FormulaCopy,to pb:NSPasteboard = .general)throws{
        if kind.requiresValid && (art==nil || parts.count != rows.count){throw StudioError("公式正在排版或有语法错误，请稍后重试或复制源码。")}
        let content:String
        switch kind{
        case .latex:content=latex
        case .plain:content=plain
        case .picture:
            guard let image=art?.image,let data=image.loomPNG else{throw StudioError("没有可复制的公式图像。")}
            pb.clearContents();pb.setData(data,forType:.png)
            if let tiff=image.tiffRepresentation{pb.setData(tiff,forType:.tiff)}
            return
        case .mathml,.word:content=art?.mathML ?? ""
        case .ascii:content=try notation(false)
        case .typst:content=try notation(true)
        }
        guard !content.isEmpty else{throw StudioError("没有可以复制的内容。")}
        let docx=kind == .word ? try file("docx"):nil
        pb.clearContents()
        if let docx{
            let html="<html><head><meta charset=\"utf-8\"></head><body>"+parts.map{"<p>"+$0.mathML+"</p>"}.joined()+"</body></html>"
            pb.setString(html,forType:.html)
            pb.setString(content,forType:.init("public.mathml"))
            pb.setData(docx,forType:.init("org.openxmlformats.wordprocessingml.document"))
        }
        pb.setString(content,forType:.string)
    }
}
