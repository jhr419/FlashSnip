import Foundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers

nonisolated enum Manuscript:Equatable {
    case heading(String,Int),normal(String),bullet(String),grid([[String]]),math(String),figure(String)
    static func normalized(_ s:String)->String{
        s.precomposedStringWithCompatibilityMapping.filter{!$0.isWhitespace}.lowercased()
    }
    // Vision may also put the text of each table cell in its paragraph array.
    static func assemble(_ body:String,tables:[[[String]]])->String {
        var lines=body.components(separatedBy:"\n").map{$0.trimmingCharacters(in:.whitespaces)}.filter{!$0.isEmpty}
        for table in tables where !table.isEmpty {
            let cells=table.flatMap{$0}.map(normalized).filter{!$0.isEmpty}
            let key=cells.joined()
            let markdown=OfficeArchive.markdown(table)
            var found=false
            if !key.isEmpty {
                for start in lines.indices {
                    var buffer=""
                    var end=start
                    while end<lines.count{
                        buffer+=normalized(lines[end].trimmingCharacters(in:CharacterSet(charactersIn:"# ")))
                        if !key.hasPrefix(buffer){break}
                        end+=1
                        if buffer==key{
                            lines.replaceSubrange(start..<end,with:[markdown])
                            found=true
                            break
                        }
                    }
                    if found{break}
                }
            }
            if !found {lines.append(markdown)}
        }
        return lines.joined(separator:"\n\n")
    }
    static func split(_ source:String)->[Manuscript] {
        var result=[Manuscript]()
        let lines=source.components(separatedBy:.newlines).map{$0.trimmingCharacters(in:.whitespaces)}
        var i=0
        while i<lines.count{
            let s=lines[i];i+=1
            if s.isEmpty{continue}
            let depth=s.prefix(while:{$0=="#"}).count
            if (1...6).contains(depth),s.dropFirst(depth).first==" " {result.append(.heading(String(s.dropFirst(depth+1)),depth));continue}
            if s.hasPrefix("- ") || s.hasPrefix("* ") || s.hasPrefix("• "){result.append(.bullet(String(s.dropFirst(2))));continue}
            if s.hasPrefix("|"),s.hasSuffix("|"),i<lines.count,lines[i].hasPrefix("|"),lines[i].contains("---") {
                func cells(_ row:String)->[String]{
                    String(row.dropFirst().dropLast()).replacingOccurrences(of:"\\|",with:"\u{1F}").components(separatedBy:"|").map{
                        $0.trimmingCharacters(in:.whitespaces).replacingOccurrences(of:"\u{1F}",with:"|").replacingOccurrences(of:"<br>",with:"\n")
                    }
                }
                var rows=[cells(s)]
                i+=1
                while i<lines.count,lines[i].hasPrefix("|"),lines[i].hasSuffix("|"){rows.append(cells(lines[i]));i+=1}
                result.append(.grid(rows));continue
            }
            if s.hasPrefix("$$") && s.hasSuffix("$$") && s.count>=4{result.append(.math(String(s.dropFirst(2).dropLast(2))));continue}
            if s=="$$",let j=lines[i...].firstIndex(of:"$$"){
                result.append(.math(lines[i..<j].joined(separator:" ")));i=j+1;continue
            }
            if s.hasPrefix("!["),s.hasSuffix(")"),let delimiter=s.range(of:"]("){
                result.append(.figure(String(s[delimiter.upperBound...].dropLast())));continue
            }
            result.append(.normal(s))
        }
        return result
    }
    static func tex(_ source:String)->String{
        func escape(_ text:String)->String{
            text.map{c->String in
                if "#$%&_{}".contains(c){return "\\"+String(c)}
                return ["\\":#"\textbackslash{}"#,"~":#"\textasciitilde{}"#,"^":#"\textasciicircum{}"#][String(c)] ?? String(c)
            }.joined()
        }
        let blocks=split(source).map{item->String in
            switch item{
            case .normal(let s):return escape(s)
            case .heading(let s,let depth):return "\\"+(depth==1 ? "section":depth==2 ? "subsection":"subsubsection")+"*{"+escape(s)+"}"
            case .bullet(let s):return "\\begin{itemize}\n\\item "+escape(s)+"\n\\end{itemize}"
            case .math(let s):return "\\["+s+"\\]"
            case .grid(let rows):
                let n=rows.map(\.count).max() ?? 1
                let cols=String(repeating:"X|",count:n)
                let body=rows.map{row in row.map(escape).joined(separator:" & ")+#" \\ \hline"#}.joined(separator:"\n")
                return "\\begin{tabularx}{\\linewidth}{|"+cols+"}\\hline\n"+body+"\n\\end{tabularx}"
            case .figure(let path):
                guard path.hasPrefix("pinloom-"),path.hasSuffix(".png"),path.allSatisfy({$0.isLetter || $0.isNumber || ".-_".contains($0)}) else{return ""}
                return "\\includegraphics[width=0.9\\linewidth]{"+path+"}"
            }
        }
        return "\\documentclass{ctexart}\n\\usepackage{amsmath,amssymb,graphicx,tabularx}\n\\begin{document}\n"+blocks.joined(separator:"\n\n")+"\n\\end{document}\n"
    }
}

struct DocumentPreview:View {
    @ObservedObject var model:ReadingSession
    @State private var sourceMode=false
    @State private var running=false
    var body:some View{
        HStack{
            Picker("",selection:$sourceMode){Text("预览").tag(false);Text("Markdown").tag(true)}.labelsHidden().pickerStyle(.segmented).fixedSize()
            Spacer()
            Menu{
                Button("从图片文件添加…"){
                    if let url=Loom.pick().first,let pic=NSImage(contentsOf:url){model.appendFigure(pic)}
                }
                Button("添加剪贴板图片"){if let img=NSImage(pasteboard:.general){model.appendFigure(img)}}
                Button("添加原始图像"){model.appendFigure(model.image)}
                Button("识别原图中的配图"){model.scanFigures()}.disabled(model.busy)
                Divider()
                Button("加入公式…"){
                    if let input=Loom.prompt("输入 LaTeX 公式",hint:"x^2+y^2=z^2") {model.document+="\n\n$$"+input+"$$"}
                }
            }label:{Image(systemName:"plus.circle")}.fixedSize().help("添加配图或公式")
            Button("打开 Word") {model.exportRich("docx",open:true)}.disabled(model.document.isEmpty || model.busy)
        }.padding(.horizontal,14).frame(height:42)
        Divider()
        if sourceMode{
            TextEditor(text:$model.document).font(.system(size:14,design:.monospaced)).padding(8)
        }else{
            ScrollView{
                LazyVStack(alignment:.leading,spacing:12){
                    ForEach(Array(Manuscript.split(model.document).enumerated()),id:\.offset){idx,block in
                        switch block{
                        case .heading(let text,let depth):
                            Text(verbatim:text).font(.system(size:depth==1 ? 22:18,weight:.semibold)).padding(.top,6)
                        case .normal(let text):Text(verbatim:text).lineSpacing(4)
                        case .bullet(let text):Text(verbatim:"•  "+text).padding(.leading,6)
                        case .math(let latex):InlineEquation(latex:latex).id(latex)
                        case .figure(let key):
                            if let picture=model.figures[key]{Image(nsImage:picture).resizable().scaledToFit().frame(maxHeight:254)}
                            else{Text("未找到配图 "+key).font(.caption).foregroundStyle(.secondary)}
                        case .grid(let rows):
                            ScrollView(.horizontal,showsIndicators:true){
                                Grid(alignment:.leading,horizontalSpacing:1,verticalSpacing:1){
                                    ForEach(Array(rows.enumerated()),id:\.offset){ri,row in
                                        GridRow{
                                            ForEach(Array(row.enumerated()),id:\.offset){_,cell in
                                                Text(verbatim:cell).font(.system(size:13,weight:ri==0 ? .semibold:.regular)).padding(9)
                                                    .frame(minWidth:80,maxWidth:.infinity,alignment:.leading)
                                                    .background(ri==0 ? Color.accentColor.opacity(0.12):Color(nsColor:.textBackgroundColor))
                                            }
                                        }
                                    }
                                }.padding(1).background(.primary.opacity(0.12)).clipShape(RoundedRectangle(cornerRadius:5))
                            }
                        }
                    }
                }.textSelection(.enabled).font(.system(size:15)).padding(22).frame(maxWidth:.infinity,alignment:.leading)
            }.background(Color(nsColor:.textBackgroundColor))
        }
    }
}
private struct InlineEquation:View{
    let latex:String
    @State private var art:FormulaArt?
    var body:some View{
        Group{
            if let art{Image(nsImage:art.image).resizable().scaledToFit().frame(maxWidth:art.image.size.width,maxHeight:120).padding(8).background(.white,in:RoundedRectangle(cornerRadius:6))}
            else{Text(verbatim:latex).font(.system(.body,design:.monospaced))}
        }.task(id:latex){art=try? await FormulaTypesetter.shared.render(latex)}
        .contextMenu{Button("复制 LaTeX"){Loom.paste(latex)}}
    }
}
