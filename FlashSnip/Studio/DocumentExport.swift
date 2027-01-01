import Foundation
import AppKit
import CoreText
import UniformTypeIdentifiers

/// Small, store-only ZIP writer for Open XML text files. The data never
/// leaves the app and there are no child tools or temporary unzipped files.
enum OfficeArchive {
    private static let crcTable: [UInt32] = (0..<256).map { i in
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1 == 1) ? (c >> 1) ^ 0xedb88320 : c >> 1 }
        return c
    }
    static func zip(_ files: [(String,String)],binary:[(String,Data)]=[]) -> Data {
        var out = Data(), central = Data()
        func le(_ n: Int, _ count: Int = 2) -> Data {
            Data((0..<count).map { UInt8(truncatingIfNeeded:n >> ($0*8)) })
        }
        for (path,data) in files.map({($0.0,Data($0.1.utf8))})+binary {
            let name = Data(path.utf8)
            let crc = data.reduce(UInt32.max) { ($0 >> 8) ^ crcTable[Int(($0 ^ UInt32($1)) & 0xff)] } ^ UInt32.max
            let offset = out.count
            var base = le(20)
            for n in [0x800, 0, 0, 0x21] { base += le(n) }
            base += le(Int(crc),4)
            base += le(data.count,4); base += le(data.count,4)
            base += le(name.count); base += le(0)
            out += le(0x04034b50,4); out += base; out += name; out += data
            central += le(0x02014b50,4); central += le(20); central += base
            central += Data(repeating:0,count:10); central += le(offset,4); central += name
        }
        let offset = out.count
        out += central; out += le(0x06054b50,4); out += le(0,4)
        out += le(files.count); out += le(files.count); out += le(central.count,4)
        out += le(offset,4); out += le(0)
        return out
    }
    static func xml(_ value: String) -> String {
        let clean = String(value.unicodeScalars.filter { $0.value >= 32 || [9,10,13].contains($0.value) })
        return clean.replacingOccurrences(of:"&", with:"&amp;").replacingOccurrences(of:"<", with:"&lt;")
            .replacingOccurrences(of:">",with:"&gt;").replacingOccurrences(of:"\"",with:"&quot;")
    }
    static let ns = "http://schemas.openxmlformats.org/"
    static let nsRel = ns + "officeDocument/2006/relationships"
    static let declaration = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"#
    static func package(_ file: String, content: String, extra: String = "") -> [(String,String)] {
        let types = """
        <Types xmlns="\(ns)package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/\(file)" ContentType="application/vnd.openxmlformats-officedocument.\(content).main+xml"/>\(extra)</Types>
        """
        let rel = """
        <Relationships xmlns="\(ns)package/2006/relationships"><Relationship Id="rId1" Type="\(nsRel)/officeDocument" Target="\(file)"/></Relationships>
        """
        return [("[Content_Types].xml",declaration+types),("_rels/.rels",declaration+rel)]
    }
    nonisolated static func colName(_ n: Int) -> String {
        var index = n+1, result = ""
        while index>0 {
            index -= 1
            result = String(UnicodeScalar(65+index%26)!) + result
            index /= 26
        }
        return result
    }
    static func document(_ text: String, formula: String? = nil,figures:[String:NSImage]=[:],equations:[String:FormulaArt]=[:])->Data {
        let file = "word/document.xml"
        var items = package(file,content:"wordprocessingml.document",extra:#"<Default Extension="png" ContentType="image/png"/>"#)
        var body="",rels="",pictures=[(String,Data)]()
        func para(_ s:String,_ bold:Bool=false,_ size:Int=23,_ color:String="172434")->String {
            let lines=s.components(separatedBy:"\n").map{#"<w:t xml:space="preserve">"# + xml($0) + "</w:t>"}.joined(separator:"<w:br/>")
            return """
            <w:p><w:pPr><w:spacing w:after="105" w:line="314" w:lineRule="auto"/></w:pPr><w:r><w:rPr><w:rFonts w:ascii="Arial" w:eastAsia="PingFang SC"/>\(bold ? "<w:b/>" : "")<w:color w:val="\(color)"/><w:sz w:val="\(size)"/></w:rPr>\(lines)</w:r></w:p>
            """
        }
        func mathPara(_ string:String)->String?{
            guard let math=EquationXML.convert(string) else{return nil}
            return "<w:p><m:oMathPara><m:oMath>\(math)</m:oMath></m:oMathPara></w:p>"
        }
        let drawing=ns+"drawingml/2006/"
        for block in Manuscript.split(text) {
            switch block{
            case .normal(let s):body+=para(s)
            case .bullet(let s):body+=para("•   "+s)
            case .heading(let s,let n):body+=para(s,true,n==1 ? 36:29)
            case .math(let s):body+=equations[s].flatMap{mathPara($0.mathML)} ?? para(s)
            case .grid(let rows):
                let cols=max(1,rows.map(\.count).max() ?? 1)
                let w=9530/cols
                let border=["top","left","bottom","right","insideH","insideV"].map{"<w:\($0) w:val=\"single\" w:sz=\"5\" w:color=\"B3C2D1\"/>"}.joined()
                body+="<w:tbl><w:tblPr><w:tblW w:w=\"9530\" w:type=\"dxa\"/><w:tblBorders>"+border+"</w:tblBorders></w:tblPr>"
                body+="<w:tblGrid>"+String(repeating:"<w:gridCol w:w=\"\(w)\"/>",count:cols)+"</w:tblGrid>"
                for (ri,row) in rows.enumerated(){
                    body+=ri==0 ? "<w:tr><w:trPr><w:tblHeader/></w:trPr>":"<w:tr>"
                    for col in 0..<cols{
                        let cell=col<row.count ? row[col]:""
                        body+="<w:tc><w:tcPr><w:tcW w:w=\"\(w)\" w:type=\"dxa\"/>"
                        if ri==0{body+="<w:shd w:fill=\"E2EFFD\"/>"}
                        body+="</w:tcPr>"+para(cell,ri==0,21)+"</w:tc>"
                    }
                    body+="</w:tr>"
                }
                body+="</w:tbl><w:p/>"
            case .figure(let name):
                guard let img=figures[name],let png=img.loomPNG else{continue}
                let id=pictures.count+1
                let path="media/image\(id).png"
                pictures.append(("word/"+path,png))
                let factor=min(6_000_000/max(1,img.size.width),8_000_000/max(1,img.size.height),12700)
                let cx=Int(img.size.width*factor),cy=Int(img.size.height*factor)
                rels+="<Relationship Id=\"rId\(id)\" Type=\"\(nsRel)/image\" Target=\"\(path)\"/>"
                body+="""
                <w:p><w:r><w:drawing><wp:inline><wp:extent cx="\(cx)" cy="\(cy)"/><wp:docPr id="\(id)" name="图 \(id)"/>
                <a:graphic><a:graphicData uri="\(drawing)picture"><pic:pic><pic:nvPicPr><pic:cNvPr id="\(id)" name="image\(id).png"/><pic:cNvPicPr/></pic:nvPicPr>
                <pic:blipFill><a:blip r:embed="rId\(id)"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>
                <pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="\(cx)" cy="\(cy)"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr>
                </pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>
                """
            }
        }
        if let formula,let math=mathPara(formula){body+=math}
        if !rels.isEmpty{items.append(("word/_rels/document.xml.rels",declaration+"<Relationships xmlns=\"\(ns)package/2006/relationships\">"+rels+"</Relationships>"))}
        items.append((file,declaration+"""
        <w:document xmlns:w="\(ns)wordprocessingml/2006/main" xmlns:m="\(ns)officeDocument/2006/math" xmlns:wp="\(drawing)wordprocessingDrawing" xmlns:a="\(drawing)main" xmlns:pic="\(drawing)picture" xmlns:r="\(nsRel)"><w:body>\(body)<w:sectPr><w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1134" w:right="1134" w:bottom="1134" w:left="1134"/></w:sectPr></w:body></w:document>
        """))
        return zip(items,binary:pictures)
    }
    static func pdf(_ text:String,figures:[String:NSImage]=[:],equations:[String:FormulaArt]=[:])->Data?{
        let data=NSMutableData()
        var page=CGRect(x:0,y:0,width:595,height:842)
        guard let consumer=CGDataConsumer(data:data),let ctx=CGContext(consumer:consumer,mediaBox:&page,nil) else{return nil}
        var y:CGFloat=54,pageNumber=0
        let x:CGFloat=46,w:CGFloat=503,bottom:CGFloat=784
        let dark=NSColor(srgbRed:0.09,green:0.16,blue:0.23,alpha:1)
        func begin(){
            ctx.beginPDFPage(nil);ctx.textMatrix = .identity
            ctx.saveGState();ctx.translateBy(x:0,y:842);ctx.scaleBy(x:1,y:-1)
            NSGraphicsContext.saveGraphicsState();NSGraphicsContext.current=NSGraphicsContext(cgContext:ctx,flipped:true)
            y=50;pageNumber+=1
        }
        func end(){
            ("\(pageNumber)" as NSString).draw(at:CGPoint(x:536,y:805),withAttributes:[.font:NSFont.systemFont(ofSize:10),.foregroundColor:NSColor.gray])
            NSGraphicsContext.restoreGraphicsState();ctx.restoreGState();ctx.endPDFPage()
        }
        func room(_ needed:CGFloat){
            if y>50 && y+needed>bottom {end();begin()}
        }
        func label(_ s:String,size:CGFloat=12,bold:Bool=false)->NSAttributedString{
            let style=NSMutableParagraphStyle()
            style.lineSpacing=3;style.lineBreakMode = .byWordWrapping
            return NSAttributedString(string:s,attributes:[.font:NSFont.systemFont(ofSize:size,weight:bold ? .semibold:.regular),.paragraphStyle:style,.foregroundColor:dark])
        }
        let opts:NSString.DrawingOptions=[.usesLineFragmentOrigin,.usesFontLeading]
        func printParagraph(_ s:String,size:CGFloat=12,bold:Bool=false) {
            let a=label(s,size:size,bold:bold)
            let maker=CTFramesetterCreateWithAttributedString(a)
            var offset=0
            while offset<a.length{
                room(size*2.4)
                let rect=CGRect(x:x,y:842-bottom,width:w,height:bottom-y)
                let frame=CTFramesetterCreateFrame(maker,CFRange(location:offset,length:0),CGPath(rect:rect,transform:nil),nil)
                let n=CTFrameGetVisibleStringRange(frame).length
                if n==0{break}
                ctx.saveGState();ctx.translateBy(x:0,y:842);ctx.scaleBy(x:1,y:-1);ctx.textMatrix = .identity
                CTFrameDraw(frame,ctx);ctx.restoreGState()
                let fit=CTFramesetterSuggestFrameSizeWithConstraints(maker,CFRange(location:offset,length:n),nil,CGSize(width:w,height:100000),nil)
                offset+=n;y+=ceil(fit.height)+(bold ? 13:8)
                if offset<a.length{end();begin()}
            }
        }
        func insert(_ img:NSImage){
            let scale=min(1,w/max(1,img.size.width),700/max(1,img.size.height))
            let width=img.size.width*scale,height=img.size.height*scale
            room(height+12)
            img.draw(in:CGRect(x:x+(w-width)/2,y:y,width:width,height:height),from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)
            y+=height+13
        }
        begin()
        for b in Manuscript.split(text) {
            switch b {
            case .heading(let s,let d):room(70);printParagraph(s,size:d==1 ? 21:16,bold:true)
            case .normal(let s):printParagraph(s)
            case .bullet(let s):printParagraph("•   "+s)
            case .math(let s):if let art=equations[s]{insert(art.image)}else{printParagraph(s)}
            case .figure(let name):if let pic=figures[name]{insert(pic)}
            case .grid(let rows):
                let count=rows.map(\.count).max() ?? 0
                for start in stride(from:0,to:count,by:7){
                    let n=min(count-start,7),cw=w/CGFloat(n)
                    for (ri,row) in rows.enumerated(){
                        let cells=(start..<(start+n)).map{i in label(i<row.count ? row[i]:"",size:10.5,bold:ri==0)}
                        let heights=cells.map{ceil($0.boundingRect(with:CGSize(width:cw-12,height:100000),options:opts).height)}
                        let rh=max(26,(heights.max() ?? 0)+12)
                        if rh>720{printParagraph(row.joined(separator:"   ·   "));continue}
                        room(rh)
                        for (i,cell) in cells.enumerated(){
                            let r=CGRect(x:x+CGFloat(i)*cw,y:y,width:cw,height:rh)
                            (ri==0 ? NSColor(srgbRed:0.88,green:0.93,blue:0.99,alpha:1):NSColor.white).setFill();r.fill()
                            NSColor(white:0.72,alpha:1).setStroke();NSBezierPath(rect:r).stroke()
                            cell.draw(with:r.insetBy(dx:6,dy:6),options:opts)
                        }
                        y+=rh
                    }
                    y+=16
                }
            }
        }
        end();ctx.closePDF()
        return data as Data
    }
    static func csv(_ table: [[String]]) -> String {
        table.map { $0.map { cell in
            let trimmed = cell.drop(while: { $0.isWhitespace })
            let guardPrefix = trimmed.first.map { "=+-@".contains($0) } == true && Double(cell)==nil ? "'" : ""
            return "\"" + guardPrefix + cell.replacingOccurrences(of:"\"",with:"\"\"") + "\""
        }.joined(separator:",") }.joined(separator:"\r\n")
    }
    nonisolated static func markdown(_ table: [[String]]) -> String {
        guard let first = table.first else { return "" }
        var lines = table.map { row in "| " + row.map { $0.replacingOccurrences(of:"|",with:"\\|").replacingOccurrences(of:"\n",with:"<br>") }.joined(separator:" | ") + " |" }
        lines.insert("| "+Array(repeating:"---",count:first.count).joined(separator:" | ")+" |",at:1)
        return lines.joined(separator:"\n")
    }
}

/// Convert the structural MathML from the local typesetter into editable
/// Office Math runs. Unsupported style wrappers preserve their children.
enum EquationXML {
    static func convert(_ xml: String) -> String? {
        guard !xml.contains("<!"), let tree = try? XMLDocument(xmlString:xml, options:[.nodeLoadExternalEntitiesNever]),
              let root = tree.rootElement() else { return nil }
        return node(root)
    }
    private static func node(_ element: XMLElement) -> String {
        let children = (element.children ?? []).compactMap { $0 as? XMLElement }.map{node($0)}
        func child(_ i:Int) -> String { children.indices.contains(i) ? children[i] : "" }
        func tag(_ name:String,_ content:String) -> String { "<m:\(name)>\(content)</m:\(name)>" }
        let base = tag("e",child(0))
        switch element.localName ?? element.name ?? "" {
        case "mfrac": return tag("f",tag("num",child(0))+tag("den",child(1)))
        case "msup": return tag("sSup",base+tag("sup",child(1)))
        case "msub": return tag("sSub",base+tag("sub",child(1)))
        case "msubsup": return tag("sSubSup",base+tag("sub",child(1))+tag("sup",child(2)))
        case "msqrt": return tag("rad","<m:radPr><m:degHide m:val=\"1\"/></m:radPr><m:deg/>"+tag("e",children.joined()))
        case "mroot": return tag("rad",tag("deg",child(1))+base)
        case "mover": return tag("limUpp",base+tag("lim",child(1)))
        case "munder": return tag("limLow",base+tag("lim",child(1)))
        case "munderover": return tag("sSubSup",base+tag("sub",child(1))+tag("sup",child(2)))
        case "mtable": return tag("m",children.joined())
        case "mtr": return tag("mr",children.joined())
        case "mtd": return tag("e",children.joined())
        case "mi","mn","mo","mtext","ms": return tag("r",tag("t",OfficeArchive.xml(element.stringValue ?? "")))
        default: return children.joined()
        }
    }
}
