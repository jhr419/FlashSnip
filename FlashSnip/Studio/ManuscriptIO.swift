import AppKit
import UniformTypeIdentifiers

extension ReadingSession {
    func appendFigure(_ picture:NSImage){
        let key="pinloom-"+String(UUID().uuidString.lowercased().prefix(12))+".png"
        figures[key]=picture
        document+="\n\n![配图 \(figures.count)]("+key+")"
    }
    func scanFigures(){
        guard let cg=image.loomCG else{return}
        let original=image,observations=lines
        status="正在按文字位置提取配图…"
        Task {
            let candidates=await Task.detached(priority:.userInitiated){PageFigures.detect(cg,mask:observations)}.value
            guard image===original else{return}
            for c in candidates {appendFigure(NSImage(cgImage:c,size:.zero))}
            status=candidates.isEmpty ? "未找到独立配图。可手动添加文件或剪贴板中的图片。":"已在文末加入 \(candidates.count) 幅候选配图，请在 Markdown 里调整位置或删除。"
        }
    }
    func exportRich(_ ext:String,open:Bool=false) {
        let source=mode == .table ? OfficeArchive.markdown(table):current
        let images=figures
        let blocks=Manuscript.split(source)
        let used=Set(blocks.compactMap{b -> String? in if case .figure(let key)=b{return key};return nil})
        if let missing=used.first(where:{images[$0]==nil}){
            notice="未找到配图 "+missing+"。请重新添加图片或从 Markdown 移除这条引用。"
            return
        }
        let title="FlashSnip-"+mode.rawValue
        let type=mode
        let art=formulaArt
        Task{
            var math=[String:FormulaArt]()
            for block in blocks {
                if case .math(let s)=block,math[s]==nil {math[s]=try? await FormulaTypesetter.shared.render(s)}
            }
            var result:Data?
            switch ext{
            case "pdf":
                if type == .formula,let art{result=OfficeArchive.pdf("$$"+art.latex+"$$",equations:[art.latex:art])}
                else{result=OfficeArchive.pdf(source,figures:images,equations:math)}
            case "docx":result=OfficeArchive.document(source,formula:type == .formula ? art?.mathML:nil,figures:images,equations:math)
            case "tex":result=Data(Manuscript.tex(source).utf8)
            default:result=Data(source.utf8)
            }
            guard let result else{notice="文档生成失败。";return}
            if open{
                let url=FileManager.default.temporaryDirectory.appendingPathComponent(title+"-"+UUID().uuidString.prefix(8)+"."+ext)
                do{
                    try result.write(to:url,options:.withoutOverwriting)
                    guard NSWorkspace.shared.open(url) else{notice="没有能打开这类文档的应用，请先导出。";return}
                    status="已打开临时文档。要保留修改，请在文档应用中另存。"
                }catch{notice=error.localizedDescription}
                return
            }
            guard (ext=="tex" || ext=="md") && !used.isEmpty else{Loom.save(data:result,title:title,ext:ext);return}
            let panel=NSSavePanel()
            panel.allowedContentTypes=[UTType(filenameExtension:ext) ?? .plainText]
            panel.nameFieldStringValue=title+"."+ext
            panel.message="将文档与配图一起存入所选目录。"
            panel.canCreateDirectories=true
            panel.begin{[weak self=self] response in
                guard response == .OK,let url=panel.url else{return}
                var created=[URL]()
                do{
                    for key in used {
                        guard let bytes=images[key]?.loomPNG, key == (key as NSString).lastPathComponent,
                              key.hasPrefix("pinloom-"),key.hasSuffix(".png") else{continue}
                        let sibling=url.deletingLastPathComponent().appendingPathComponent(key)
                        if (try? Data(contentsOf:sibling))==bytes {continue}
                        try bytes.write(to:sibling,options:.withoutOverwriting);created.append(sibling)
                    }
                    try result.write(to:url,options:.atomic)
                    self?.status="已保存文档与配图。"
                }catch{
                    for u in created {try? FileManager.default.removeItem(at:u)}
                    self?.notice=error.localizedDescription
                }
            }
        }
    }
}

/// Candidate artwork consists of dense texture or color outside the recognized lines.
/// Keep the original pixels for export and never fetch an image referenced by arbitrary Markdown.
nonisolated enum PageFigures {
    static func detect(_ cg:CGImage,mask:[OCRTextObservation])->[CGImage]{
        regions(cg,mask:mask).map(\.image)
    }
    struct Figure:Sendable{
        let image:CGImage
        let box:CGRect
    }
    static func regions(_ cg:CGImage,mask:[OCRTextObservation])->[Figure]{
        let scale=min(1,800/CGFloat(cg.width),3600/CGFloat(cg.height))
        let width=max(1,Int(CGFloat(cg.width)*scale)),height=max(1,Int(CGFloat(cg.height)*scale))
        guard width>48,height>48,
              let ctx=CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:width*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue|CGBitmapInfo.byteOrder32Big.rawValue),
              let bytes=ctx.data?.assumingMemoryBound(to:UInt8.self) else{return []}
        let bounds=CGRect(x:0,y:0,width:width,height:height)
        ctx.setFillColor(CGColor(gray:1,alpha:1));ctx.fill(bounds)
        ctx.draw(cg,in:bounds)
        ctx.setFillColor(CGColor(gray:1,alpha:1))
        for item in mask{
            let b=item.boundingBox
            ctx.fill(CGRect(x:b.minX*bounds.width,y:b.minY*bounds.height,width:b.width*bounds.width,height:b.height*bounds.height).insetBy(dx:-2,dy:-2))
        }
        let size=10,nx=width/size,ny=height/size
        var grid=[Bool](repeating:false,count:nx*ny)
        for v in 0..<ny{
            for u in 0..<nx {
                var score=0
                for y in 0..<size{
                    var last=0
                    for x in 0..<size{
                        let px=bytes+((v*size+y)*width+u*size+x)*4
                        let hi=Int(max(px[0],px[1],px[2])),lo=Int(min(px[0],px[1],px[2]))
                        if hi-lo>30 || (x>0 && abs(hi-last)>18){score+=1}
                        last=hi
                    }
                }
                if score>=19{grid[v*nx+u]=true}
            }
        }
        var output=[Figure]()
        for id in grid.indices where grid[id] {
            var q=[id],count=0,region=CGRect.null
            grid[id]=false
            while let next=q.popLast(){
                let x=next%nx,y=next/nx
                region=region.union(CGRect(x:x*size,y:y*size,width:size,height:size));count+=1
                for dy in -1...1 {for dx in -1...1{
                    let u=x+dx,v=y+dy
                    if u>=0 && v>=0 && u<nx && v<ny && grid[v*nx+u] {grid[v*nx+u]=false;q.append(v*nx+u)}
                }}
            }
            guard count>20,region.width>=50,region.height>=40,region.width*region.height<0.9*bounds.width*bounds.height,
                  CGFloat(count*100)>region.width*region.height*0.24 else{continue}
            let crop=region.insetBy(dx:-9,dy:-9).intersection(bounds).applying(.init(scaleX:1/scale,y:1/scale)).integral
            if let img=cg.cropping(to:crop){
                let w=CGFloat(cg.width),h=CGFloat(cg.height)
                output.append(Figure(image:img,box:CGRect(x:crop.minX/w,y:1-crop.maxY/h,width:crop.width/w,height:crop.height/h)))
            }
            if output.count==24{break}
        }
        return output
    }
}
