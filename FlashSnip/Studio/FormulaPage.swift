import AppKit
import Foundation

nonisolated struct FormulaLine:Identifiable,Sendable{
    let id=UUID()
    var source:String
    var box:CGRect?
}

extension FormulaReader {
    /// Split only on horizontal gaps. Keep short marks and fraction bars
    /// attached to neighbouring glyphs. Return pixel rectangles from the top.
    nonisolated static func bands(_ source:CGImage)->[CGRect]{
        let full=CGRect(x:0,y:0,width:source.width,height:source.height)
        let ratio=min(1,3000/CGFloat(max(source.width,source.height)))
        let w=max(1,Int((full.width*ratio).rounded())),h=max(1,Int((full.height*ratio).rounded()))
        guard w>=12,h>=28,let gray=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue),let memory=gray.data else{return [full]}
        let canvas=CGRect(x:0,y:0,width:w,height:h)
        gray.setFillColor(gray:1,alpha:1);gray.fill(canvas);gray.draw(source,in:canvas)
        let px=memory.assumingMemoryBound(to:UInt8.self)
        var hist=[Int](repeating:0,count:256)
        for k in 0..<(w*h){hist[Int(px[k])]+=1}
        let bg=hist.indices.max(by:{hist[$0]<hist[$1]}) ?? 255
        let dark=bg<125
        let threshold=dark ? min(249,bg+58):max(5,bg-58)
        var runs=[ClosedRange<Int>](),start:Int?
        for y in 0...h{
            var count=0
            if y<h {
                for x in 0..<w{
                    let c=Int(px[y*w+x])
                    if dark ? c>threshold:c<threshold{count+=1}
                }
            }
            if count>=max(1,w/1400){
                if start==nil{start=y}
            }else if let s=start{
                if y-s>=2{runs.append(s...y-1)}
                start=nil
            }
        }
        guard runs.count>1 else{return [full]}
        let heights=runs.map(\.count).sorted()
        let typical=heights[(heights.count-1)*2/3]
        let gap=max(5,min(Int(CGFloat(typical)*0.47),max(8,w/7)))
        var parts=[runs[0]]
        for line in runs.dropFirst(){
            let prev=parts.last!
            let distance=line.lowerBound-prev.upperBound-1
            let thin=min(line.count,prev.count)<max(4,typical/4)
            if distance<=gap || (thin && distance<=max(8,typical)) || (distance<typical && prev.count+line.count<h/15){
                parts[parts.count-1]=prev.lowerBound...line.upperBound
            }else{parts.append(line)}
        }
        guard (2...32).contains(parts.count) else{return [full]}
        let dy=CGFloat(source.height)/CGFloat(h)
        return parts.enumerated().map{i,part in
            let top=i==0 ? 0:CGFloat((parts[i-1].upperBound+part.lowerBound)/2)*dy
            let bottom=i+1==parts.count ? full.height:CGFloat((parts[i+1].lowerBound+part.upperBound)/2)*dy
            return CGRect(x:0,y:top,width:full.width,height:bottom-top).integral.intersection(full)
        }
    }
    nonisolated static func readPage(_ source:CGImage,split:Bool,compact:Bool,progress:@Sendable (Int,Int)->Void) throws ->[FormulaLine]{
        let rects=split ? bands(source):[CGRect(x:0,y:0,width:source.width,height:source.height)]
        var result=[FormulaLine]()
        for (i,rect) in rects.enumerated(){
            try Task.checkCancellation()
            progress(i,rects.count)
            guard let slice=source.cropping(to:rect),let data=ImageEncoder.encodeWithCGImageDestination(cgImage:slice,type:"public.png",lossyQuality:nil) else{throw StudioError("无法读取第 \(i+1) 个公式图像。")}
            let value:String
            do{value=try read(data)}
            catch{if rects.count==1{throw error};value=""}
            let box=CGRect(x:0,y:1-rect.maxY/CGFloat(source.height),width:1,height:rect.height/CGFloat(source.height))
            result.append(.init(source:compact ? cleaned(value):value,box:box))
        }
        guard !result.allSatisfy({$0.source.isEmpty}) else{throw StudioError("没有识别到公式，请选择清晰的公式区域。")}
        return result
    }
    /// TeX discards ordinary spaces in math mode. Keep escaped spaces, the
    /// delimiter after control words, and the contents of text-mode braces.
    nonisolated static func cleaned(_ input:String)->String{
        let characters=Array(input.trimmingCharacters(in:.whitespacesAndNewlines))
        let textual:Set<String>=["text","textrm","textsf","textnormal","textit","textbf","texttt","mathrm","mbox","operatorname","hbox","tag"]
        var result="",command="",i=0,depth=0
        func alphabetic(_ c:Character)->Bool{c.isASCII && c.isLetter}
        while i<characters.count{
            let c=characters[i]
            if c=="\\"{
                result.append(c);i+=1;command=""
                if i<characters.count && !alphabetic(characters[i]){
                    result.append(characters[i]);i+=1;continue
                }
                while i<characters.count && alphabetic(characters[i]){
                    command.append(characters[i]);result.append(characters[i]);i+=1
                }
            }else if c.isWhitespace && depth==0{
                while i<characters.count && characters[i].isWhitespace{i+=1}
                if i<characters.count && !command.isEmpty && alphabetic(characters[i]){result.append(" ")}
            }else{
                if c=="{" && (depth>0 || textual.contains(command)){depth+=1}
                if c=="}" && depth>0 {depth-=1}
                result.append(c);command="";i+=1
            }
        }
        return result
    }
    nonisolated static func cleanMathBlocks(_ markdown:String)->String{
        guard let pattern=try? NSRegularExpression(pattern:#"\$\$([\s\S]+?)\$\$"#) else{return markdown}
        let output=NSMutableString(string:markdown)
        for hit in pattern.matches(in:markdown,range:.init(location:0,length:output.length)).reversed(){
            let range=hit.range(at:1)
            output.replaceCharacters(in:range,with:cleaned(output.substring(with:range)))
        }
        return output as String
    }
}

enum FormulaDelimiter:Int,CaseIterable,Identifiable{
    case raw,inline,display,brackets,parentheses,equation,unnumbered
    var id:Int{rawValue}
    var title:String{["无定界符","$ 行内公式","$$ 独立公式",#"\[ 独立公式"#,#"\( 行内公式"#,"equation","equation*"][rawValue]}
    func surround(_ content:String)->String{
        let tags=[("",""),("$","$"),("$$","$$"),(#"\["#,#"\]"#),(#"\("#,#"\)"#),(#"\begin{equation}"#,#"\end{equation}"#),(#"\begin{equation*}"#,#"\end{equation*}"#)][rawValue]
        return tags.0+content+tags.1
    }
}

enum FormulaCopy:String,CaseIterable,Identifiable{
    case latex="LaTeX",plain="纯文本",picture="公式图像",mathml="MathML",ascii="AsciiMath",typst="Typst",word="Word 文档"
    var id:String{rawValue}
    var requiresValid:Bool{self != .latex && self != .plain}
}

extension FormulaArt{
    static func stacked(_ artworks:[FormulaArt])throws->FormulaArt{
        guard let first=artworks.first else{throw StudioError("请选择公式。")}
        if artworks.count==1{return first}
        let width=artworks.map{$0.image.size.width}.max() ?? 1
        let height=artworks.reduce(CGFloat(0)){$0+$1.image.size.height}
        let scale=min(3,24000/max(height,width),sqrt(80_000_000/max(1,width*height)))
        var svg="<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(Int(width))\" height=\"\(Int(height))\" viewBox=\"0 0 \(Int(width)) \(Int(height))\"><rect width=\"100%\" height=\"100%\" fill=\"white\"/>"
        var math="<math xmlns=\"http://www.w3.org/1998/Math/MathML\" display=\"block\"><mtable>"
        guard let image=Loom.bitmap(.init(width:width,height:height),scale:scale,{rect in
            NSColor.white.setFill();rect.fill()
            var offset:CGFloat=0
            for part in artworks{
                let s=part.image.size
                let x=(width-s.width)*0.5
                part.image.draw(in:CGRect(x:x,y:height-offset-s.height,width:s.width,height:s.height))
                svg+="<g transform=\"translate(\(x+20) \(offset+16))\">"+part.svg+"</g>"
                if let a=part.mathML.firstIndex(of:">"),let b=part.mathML.range(of:"</math>")?.lowerBound,a<b{
                    math+="<mtr><mtd><mrow>"+part.mathML[part.mathML.index(after:a)..<b]+"</mrow></mtd></mtr>"
                }
                offset+=s.height
            }
        }) else{throw StudioError("公式图像尺寸过大，请分条导出。")}
        return .init(latex:#"\begin{gathered}"#+artworks.map(\.latex).joined(separator:#" \\ "#)+#"\end{gathered}"#,svg:svg+"</svg>",mathML:math+"</mtable></math>",image:image)
    }
}
