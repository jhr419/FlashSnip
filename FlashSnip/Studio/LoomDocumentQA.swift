#if DEBUG
import AppKit

extension LoomQA {
    static func testDocument()async throws {
        let ordinary=["A short heading","service_name = ok","https://example.org/?a=b+c","user+test@example.net","2026-02-16","页数 = 23","The area = width * depth","Ph. +12 445 128 991","Apple 9.5 kg"]
        let equations=["a² + b² = c²","x = y + 1","∑ i² ≤ 90","a^2+b^2=c^2",#"\frac{a}{b}"#,"α + β = π"]
        check(ordinary.allSatisfy{!DocumentAssembly.looksLikeEquation($0)},"separate normal headings, links and contact details from equations")
        check(equations.allSatisfy(DocumentAssembly.looksLikeEquation),"identify common forms of display math")
        check(!DocumentAssembly.acceptable("bad {",for:"x=2") && !DocumentAssembly.acceptable("m^2",for:"y=2") && DocumentAssembly.acceptable("a=b^2",for:"a=b2"),"discard invalid or incomplete equation proposals")
        let equation=try await FormulaTypesetter.shared.render("a^2+b^2=c^2")
        let size=CGSize(width:740,height:704)
        let image=Loom.bitmap(size,scale:2){area in
            NSColor.white.setFill();area.fill()
            func label(_ s:String,_ x:CGFloat,_ y:CGFloat,_ font:CGFloat){
                (s as NSString).draw(at:.init(x:x,y:y),withAttributes:[.font:NSFont.systemFont(ofSize:font,weight:font>=35 ? .bold:.regular),.foregroundColor:NSColor.black])
            }
            label("Geometry notes",44,610,40)
            label("Start with a right triangle.",44,541,24)
            let width:CGFloat=342,height=width*equation.image.size.height/equation.image.size.width
            equation.image.draw(in:.init(x:(size.width-width)/2,y:452-height/2,width:width,height:height))
            let plot=CGRect(x:144,y:157,width:438,height:182)
            NSColor(srgbRed:0.87,green:0.92,blue:0.99,alpha:1).setFill()
            NSBezierPath(roundedRect:plot,xRadius:10,yRadius:10).fill()
            let shape=NSBezierPath()
            shape.move(to:.init(x:285,y:190));shape.line(to:.init(x:448,y:190));shape.line(to:.init(x:285,y:300));shape.close()
            NSColor(srgbRed:0.1,green:0.38,blue:0.8,alpha:1).setFill();shape.fill()
            label("Verify the result.",44,65,24)
        }!
        guard let source=image.loomCG else{throw StudioError("未渲染文档")}
        try save("sample-page.png",image.loomPNG)
        func box(_ f:CGRect)->CGRect{
            CGRect(x:f.minX/size.width,y:f.minY/size.height,width:f.width/size.width,height:f.height/size.height)
        }
        var seed=ReadingData()
        seed.lines=[
            .init(text:"Geometry notes",boundingBox:box(CGRect(x:45,y:610,width:320,height:45))),
            .init(text:"Start with a right triangle.",boundingBox:box(CGRect(x:45,y:541,width:340,height:24))),
            .init(text:"a² + b² = c²",boundingBox:box(CGRect(x:200,y:433,width:340,height:49))),
            .init(text:"Verify the result.",boundingBox:box(CGRect(x:45,y:65,width:200,height:24)))]
        seed.headings=[seed.lines[0].boundingBox]
        seed.document=seed.lines.map(\.text).joined(separator:"\n\n")
        let result=try await Task.detached{try DocumentAssembly.compose(source,data:seed,math:true,illustrations:true,compact:true)}.value
        print("COMPOSED",result.markdown)
        if FormulaModels.installed {
        check(result.formulas==1 && result.markdown.contains("^") && result.markdown.contains("$$"),"recognize a formula at its original document position")
        check(result.figures.count==1 && result.markdown.contains("![配图"),"extract illustration from image")
        let blocks=Manuscript.split(result.markdown)
        if blocks.count==5,case .heading=blocks[0],case .math=blocks[2],case .figure=blocks[3],case .normal=blocks[4]{check(true,"preserve heading, prose, math, figure, prose reading order")}
        else{check(false,"page order \(blocks)")}
        } else {
            check(result.formulas==0 && result.markdown.contains("a² + b²") && result.figures.count==1,"keep text and diagrams without formula models")
        }
        let off=try DocumentAssembly.compose(source,data:seed,math:false,illustrations:false,compact:false)
        check(off.figures.isEmpty && off.formulas==0 && off.markdown.contains("a² + b²"),"opt out of document math and illustrations without losing OCR")
        let model=ReadingSession(image:image,mode:.document)
        defer{model.cancel()}
        model.load()
        for _ in 0..<1600 {if !model.busy{break};try await Task.sleep(for:.milliseconds(90))}
        print("PAGE OCR",model.document,model.notice,model.status,model.lines.map(\.text))
        check(!model.busy && model.notice.isEmpty && model.document.contains("Geometry") && model.document.contains("Verify"),"read actual page through Vision and document window")
        if FormulaModels.installed {
            check(model.document.contains("$$") && model.document.contains("^"),"automatic math recognition on an actual mixed page")
        } else { check(!model.document.contains("$$"), "no spurious formula conversion without the optional models") }
        check(model.figures.count==1,"extract page illustration without duplicate text")
        try await render(ReadingPanel(model:model),size:CGSize(width:1040,height:724),name:"doc-assembled")
        let formulas=Manuscript.split(model.document).compactMap{item->String? in if case .math(let src)=item{return src};return nil}
        var math=[String:FormulaArt]()
        for latex in formulas{math[latex]=try await FormulaTypesetter.shared.render(latex)}
        try save("composed.docx",OfficeArchive.document(model.document,figures:model.figures,equations:math))
        try save("composed.pdf",OfficeArchive.pdf(model.document,figures:model.figures,equations:math))
        try save("composed.tex",Data(Manuscript.tex(model.document).utf8))
        try save("composed.md",Data(model.document.utf8))
        model.document+="\n\nManual update"
        model.mode = .text;model.load()
        model.mode = .document;model.load()
        check(!model.busy && model.document.contains("Manual update"),"edited Markdown survives tab changes")
        let table=ReadingSession(image:fixture(),mode:.table)
        defer{table.cancel()}
        table.load()
        for _ in 0..<3200 {if !table.busy{break};try await Task.sleep(for:.milliseconds(40))}
        let sheet=table.sheet
        table.mode = .document;table.load()
        for _ in 0..<3200 {if !table.busy{break};try await Task.sleep(for:.milliseconds(40))}
        print("TABLE PAGE",table.document,table.notice)
        check(table.sheet===sheet && sheet != nil,"document recognition preserves the in-progress table editor")
        check(table.document.components(separatedBy:"Blueberry").count==2 && table.document.contains("| ---") && table.figures.isEmpty,"embedded table is placed once without duplicate images")
        table.figures=[:];table.document="![missing](pinloom-notfound.png)"
        table.exportRich("docx")
        check(table.notice.contains("未找到配图"),"missing illustration is reported before export")
    }
}
#endif
