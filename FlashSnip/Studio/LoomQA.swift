#if DEBUG
import Foundation
import AppKit
import SwiftUI
import Carbon
import Vision
import UniformTypeIdentifiers

enum LoomQA {
    static var root: URL!
    static var checks: [String] = []
    static func save(_ name:String,_ data:Data?) throws {
        guard let data else { throw StudioError("no data "+name) }
        try data.write(to:root.appendingPathComponent(name),options:.atomic)
    }
    static func check(_ test:Bool,_ name:String) {
        checks.append((test ? "PASS " : "FAIL ")+name)
        print(checks.last!)
        fflush(stdout)
    }
    static func render<V:View>(_ view:V, size:CGSize, name:String) async throws {
        let host = NSHostingView(rootView:view.ignoresSafeArea())
        host.sizingOptions = []
        let window = NSWindow(contentRect:NSRect(origin:.zero,size:size),styleMask:[.titled,.fullSizeContentView,.closable,.resizable],backing:.buffered,defer:false)
        window.titlebarAppearsTransparent = true;window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.contentView = host; window.setContentSize(size)
        window.appearance = NSAppearance(named:name.contains("dark") ? .darkAqua:.aqua)
        window.setFrameOrigin(NSPoint(x:-12000,y:-12000));window.alphaValue = 0;window.animationBehavior = .none;window.orderBack(nil)
        defer { window.orderOut(nil); window.close() }
        try await Task.sleep(for:.milliseconds(350))
        host.layoutSubtreeIfNeeded();host.displayIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in:host.bounds) else { throw StudioError("missing layout") }
        host.cacheDisplay(in:host.bounds,to:rep)
        try save(name+".png",rep.representation(using:.png,properties:[:]))
    }
    static func fixture() -> NSImage {
        Loom.bitmap(.init(width:700,height:286), scale:2) { r in
            NSColor.white.setFill();r.fill()
            ("样张 FlashSnip    数据记录" as NSString).draw(at:.init(x:33,y:222), withAttributes:[.font:NSFont.systemFont(ofSize:26,weight:.semibold),.foregroundColor:NSColor.black])
            let rows = [["项目","Item","数量"],["蓝莓","Blueberry","56"],["苹果","Apple","19"],["合计","Total","75"]]
            for (i,row) in rows.enumerated() { for (j,word) in row.enumerated() {
                let rect = CGRect(x:32+212*j,y:165-45*i,width:212,height:45)
                NSColor.gray.setStroke(); NSBezierPath(rect:rect).stroke()
                (word as NSString).draw(at:.init(x:rect.minX+12,y:rect.minY+9),withAttributes:[.font:NSFont.systemFont(ofSize:19,weight:.medium),.foregroundColor:NSColor.black])
            }}
        }!
    }
    static func renderOverlay(_ view:OverlayView,name:String) throws{
        view.layoutSubtreeIfNeeded();view.displayIfNeeded()
        guard let rep=view.bitmapImageRepForCachingDisplay(in:view.bounds) else {throw StudioError("无法生成预览")}
        view.cacheDisplay(in:view.bounds,to:rep)
        try save(name+".png",rep.representation(using:.png,properties:[:]))
    }
    static func overlayFixture()->NSImage{
        Loom.bitmap(.init(width:1260,height:812),scale:2){r in
            NSGradient(starting:.init(srgbRed:0.72,green:0.87,blue:0.99,alpha:1),ending:.init(srgbRed:0.53,green:0.75,blue:0.89,alpha:1))!.draw(in:r,angle:32)
            NSColor.white.setFill()
            NSBezierPath(roundedRect:.init(x:180,y:166,width:900,height:536),xRadius:18,yRadius:18).fill()
            for (i,c) in [NSColor.systemRed,.systemYellow,.systemGreen].enumerated(){
                c.setFill();NSBezierPath(ovalIn:.init(x:204+22*i,y:667,width:13,height:13)).fill()
            }
            NSColor.lightGray.withAlphaComponent(0.4).setFill()
            CGRect(x:180,y:648,width:900,height:1).fill()
            fixture().draw(in:.init(x:256,y:281,width:747,height:305))
        }!
    }
    static func regionTests() async throws{
        let source=overlayFixture()
        let r=CGRect(origin:.zero,size:source.size)
        let window=NSWindow(contentRect:r,styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false
        let view=OverlayView(frame:r)
        window.contentView=view;window.setFrameOrigin(CGPoint(x:-10000,y:-8000));window.alphaValue=0
        window.animationBehavior = .none;window.orderBack(nil);defer{window.orderOut(nil);window.close()}
        view.screenshotImage=source;view.captureSourceImage=source
        try await Task.sleep(for:.milliseconds(180))
        try renderOverlay(view,name:"idle")
        let bounds=CGRect(x:221,y:246,width:783,height:370)
        view.applySelection(bounds)
        try await Task.sleep(for:.milliseconds(150))
        try renderOverlay(view,name:"selected")
        let raw=view.captureSelectedRegion()!
        check(raw.loomPixelSize == CGSize(width:1566,height:740),"native 2x pixel ratio")
        view.changeRegion(.polygon)
        let points=[CGPoint(x:100,y:100),CGPoint(x:400,y:100),CGPoint(x:400,y:300),CGPoint(x:100,y:300)]
        let p=RegionCapture.outline(points,radius:0)
        let area=RegionCapture()
        area.combine(p,operation:.replace)
        area.combine(CGPath(rect:CGRect(x:500,y:170,width:100,height:80),transform:nil),operation:.add)
        area.combine(CGPath(ellipseIn:.init(x:150,y:150,width:100,height:100),transform:nil),operation:.subtract)
        view.region=area;view.acceptRegion()
        check(view.selectionRect==CGRect(x:100,y:100,width:500,height:200),"union expands bounding region")
        let cut=view.captureSelectedRegion()!
        let rep=NSBitmapImageRep(cgImage:cut.loomCG!)
        func alpha(_ x:Int,_ y:Int)->CGFloat{rep.colorAt(x:x,y:y)?.alphaComponent ?? -1}
        check(alpha(200,200)==0 && alpha(700,200)==0 && alpha(910,200)>0.95 && alpha(40,40)>0.95,"real alpha channel, region union and hole")
        try save("cutout.png",cut.loomPNG)
        view.changeRegion(.windows)
        let blue=Loom.bitmap(.init(width:320,height:220)){f in NSColor.blue.setFill();f.fill()}!
        let red=Loom.bitmap(.init(width:320,height:220)){f in NSColor.red.setFill();f.fill()}!
        view.region.layers=[.init(id:100,frame:CGRect(x:400,y:250,width:320,height:220),image:blue,rank:0),
                            .init(id:101,frame:CGRect(x:200,y:300,width:320,height:220),image:red,rank:1)]
        view.acceptRegion()
        let combo=view.captureSelectedRegion()!
        try save("windows.png",combo.loomPNG)
        let joined=NSBitmapImageRep(cgImage:combo.loomCG!)
        check(joined.colorAt(x:100,y:20)!.redComponent>0.9 && joined.colorAt(x:560,y:150)!.blueComponent>0.9 && joined.colorAt(x:950,y:20)!.alphaComponent==0,"overlapping windows, z-order, transparent backdrop")
        view.changeRegion(.polygon)
        view.region.vertices=[CGPoint(x:243,y:253),.init(x:1017,y:253),.init(x:1017,y:526),.init(x:660,y:526),.init(x:660,y:602),.init(x:243,y:602)]
        view.finishShape()
        try await Task.sleep(for:.milliseconds(150))
        try renderOverlay(view,name:"polygon")
        view.changeAreaOperation(.subtract);_ = view.cancelPartialRegion()
        check(!view.region.empty && view.showToolbars,"cancel subtraction preserves previous area")
        view.changeRegion(.box)
        check(view.region.empty && view.state == .idle,"mode reset")
        let chip=Loom.bitmap(CGSize(width:32,height:32),scale:2){rect in
            PinColor("#FF0000")!.color.setFill();rect.fill()
            PinColor("#0485F7")!.color.setFill();CGRect(x:0,y:16,width:16,height:16).fill()
        }!
        let sample=PixelReadout.read(chip,at:CGPoint(x:5.5,y:31.5),in:CGRect(origin:.zero,size:chip.size))
        check(sample?.pixel==CGPoint(x:11,y:1) && sample?.sample.hex=="#0485F7","sRGB pixel at known Retina position "+(sample?.sample.hex ?? "?"))
        check(PixelReadout.read(chip,at:CGPoint(x:14,y:2),in:CGRect(origin:.zero,size:chip.size))?.sample.hex=="#FF0000","pixel origin top left")
        view.applySelection(bounds)
        view.adjustStudioSelection(126,shrink:false,expand:true)
        check(view.selectionRect.height==370.5 && view.selectionRect.minY==bounds.minY,"grow top by a single pixel")
        view.adjustStudioSelection(126,shrink:true,expand:false)
        check(view.selectionRect==bounds,"shrink top by a single pixel")
        view.assist.point=CGPoint(x:483,y:447);view.assist.option=true
        try renderOverlay(view,name:"eyedropper")
        view.assist.option=false
        let ann=Annotation(tool:.arrow,startPoint:CGPoint(x:500,y:290),endPoint:CGPoint(x:690,y:340),color:.red,strokeWidth:4)
        view.annotations=[ann]
        view.clearAllMarks();view.undo()
        check(view.annotations.count==1 && view.annotations.first===ann,"one-step undo after clear")
        view.redo();check(view.annotations.isEmpty,"redo clear")
        view.assist.help=true
        try renderOverlay(view,name:"help")
        view.assist.help=false
        let base=Loom.bitmap(.init(width:1260,height:812),scale:1){f in NSColor.white.setFill();f.fill()}!
        view.screenshotImage=base
        view.applySelection(.init(x:0,y:0,width:640,height:420))
        let block=Annotation(tool:.filledRectangle,startPoint:.init(x:30,y:30),endPoint:.init(x:610,y:390),color:PinColor("#FF0000")!.color,strokeWidth:2)
        view.annotations=[block]
        let brush=EraseArea(path:[.init(x:110,y:90),.init(x:110,y:322)],width:26,rect:false)
        view.erase(brush)
        let box=EraseArea(path:[.init(x:280,y:130),.init(x:380,y:245)],width:1,rect:true)
        view.erase(box)
        let erase=view.captureSelectedRegion()!
        try save("erase.png",erase.loomPNG)
        func rgb(_ x:CGFloat,_ y:CGFloat)->String {PixelReadout.read(erase,at:CGPoint(x:x,y:y),in:CGRect(origin:.zero,size:erase.size))?.sample.hex ?? "-"}
        check(rgb(110,210)=="#FFFFFF" && rgb(325,200)=="#FFFFFF" && rgb(177,200)=="#FF0000","partial brush and rectangle erasure "+rgb(110,210)+" "+rgb(325,200)+" "+rgb(177,200))
        view.undo();check(view.annotations.first?.erasures.count==1,"undo one erasure")
        view.redo();check(view.annotations.first?.erasures.count==2,"redo one erasure")
        view.screenshotImage=source;view.applySelection(bounds);view.annotations=[]
        view.markInput.path=[CGPoint(x:287,y:360),.init(x:565,y:351),.init(x:658,y:434),.init(x:923,y:457)]
        view.commitLinks()
        var style=LinkStyle();style.mode = .wave;style.endArrow=true
        view.annotations[0].linkStyle=style
        view.annotations[0].erasures=[box]
        var wm=Watermark();wm.text="FlashSnip · 草稿 $yyyy-MM-dd$";wm.opacity=0.3
        let overlay=wm.layer(bounds)
        view.annotations.append(overlay)
        guard let archive=AnnotationSerializer.encode(view.annotations),let decoded=AnnotationSerializer.decode(archive,requireAll:true) else {throw StudioError("标注无法重新载入")}
        check(decoded.count==2 && decoded[0].linkStyle==style && decoded[0].erasures.first?.id==box.id && decoded[1].watermark?.renderedText==wm.renderedText && !wm.renderedText.contains("$"),"saved watermark and line style")
        view.annotations=decoded
        try save("watermark.png",view.captureSelectedRegion()?.loomPNG)
        try await render(WatermarkPanel(config:wm,image:fixture(),size:bounds.size,canRemove:true,commit:{_ in}),size:.init(width:372,height:580),name:"watermark-controls")
        let privateText=Loom.bitmap(CGSize(width:681,height:188),scale:2){r in
            NSColor.white.setFill();r.fill()
            for (i,line) in ["test@example.com","test@example.com","Booklet 300"].enumerated(){
                (line as NSString).draw(at:CGPoint(x:18,y:125-i*49),withAttributes:[.font:NSFont.systemFont(ofSize:28),.foregroundColor:NSColor.black])
            }
        }!
        let privacy=PrivacyTargets()
        let testArea=CGRect(origin:.zero,size:privateText.size)
        let data=await privacy.detect(privateText.loomCG!,area:testArea)
        check(data.filter{$0.sensitive}.count==2 && data.contains{!$0.sensitive},"automatic private text detection \(data.map{$0.token})")
        view.screenshotImage=privateText
        view.applySelection(testArea);view.annotations=[]
        privacy.items=data
        if let first=data.first(where:{$0.sensitive}) {
            let p=CGPoint(x:first.frame.midX,y:first.frame.midY)
            privacy.mouseUp(view,start:p,end:p,modifiers:[])
            check(view.annotations.count==2 && view.annotations.allSatisfy{$0.bakedBlurNSImage != nil},"synchronized redaction")
            privacy.mouseUp(view,start:p,end:p,modifiers:[])
            check(view.annotations.isEmpty,"synchronized reveal")
        }
        // Additional interaction tests.

    }
    static func run(_ folder: URL) async {
        root = folder
        do {
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            let image = fixture()
            try save("fixture.png",image.loomPNG)
            let mode = ProcessInfo.processInfo.environment["QA_MODE"] ?? "all"
            if let path=ProcessInfo.processInfo.environment["FLASHSNIP_TEST_MODELS"] {
                try await Task.detached { try FormulaModels.install(URL(fileURLWithPath:path)) }.value
                check(FormulaModels.installed,"verified formula model import in isolated test storage")
            }
            if mode=="all" || mode=="modelimport" {try await testModelImport()}
            if mode=="all" || mode=="details" {try await testDetails()}
            if mode=="all" || mode=="localocr" {try await testLocalReader()}
            if mode=="service" || mode=="all" {
                let pid:Int32?=await withCheckedContinuation{c in OCRServiceClient.shared.serviceProcessIdentifier{c.resume(returning:$0)}}
                check(pid != nil,"XPC pid \(pid ?? 0)")
                if #available(macOS 26.0, *) {
                    let begin=Date()
                    guard let data=await OCRServiceClient.shared.documentData(image.loomCG!,languages:["zh-Hans","en-US"]),
                          let page=try? PropertyListDecoder().decode(DocumentObservation.Container.self,from:data) else{
                        throw StudioError("文档服务未能返回识别数据")
                    }
                    let lines=VisionOCR.pageLines(page),text=lines.map(\.text).joined(separator:" ")
                    check(text.contains("Apple") && text.contains("苹果"),"XPC bilingual document \(Date().timeIntervalSince(begin))s \(text)")
                    check(page.tables.first?.columns.count==3 && page.tables.first?.rows.count==4,"XPC table geometry")
                    if let line=lines.first(where:{$0.text=="苹果"}),let range=line.text.range(of:"苹"),let box=line.boundingBox(for:range) {
                        check(box.width>0 && box.width<line.boundingBox.width && box.intersects(line.boundingBox),"XPC character selection")
                    }else{ check(false,"XPC Chinese character bounding box") }
                }
            }
            if mode=="all" || mode=="reader" {
                let res = try await PageReader.recognize(image.loomCG!,structured:true)
                check(res.lines.contains(where:{$0.text.contains("Apple")}) && res.lines.contains(where:{$0.text.contains("苹果")}),"Vision OCR "+res.lines.map(\.text).joined(separator:" · "))
                check(!res.tables.isEmpty && res.tables[0].count>=3,"grid \(res.tables) fallback=\(res.fallbackTable)")
                let simple = try await PageReader.recognize(image.loomCG!)
                check(simple.lines.contains(where:{$0.text.contains("苹果")}) && simple.lines.contains(where:{$0.text.contains("Apple")}),"Plain bilingual OCR")
                let model = ReadingSession(image:image,mode:.table)
                model.tables = res.tables
                try await render(ReadingPanel(model:model),size:.init(width:978,height:640),name:"reader")
                try save("workbook.xlsx",OfficeArchive.workbook(model.table))
                try save("text.pdf",OfficeArchive.pdf(res.document))
                try save("recognized.md",Data(res.document.utf8))
                model.mode = .document;model.document=res.document
                try await render(ReadingPanel(model:model),size:.init(width:978,height:640),name:"document")
                check(res.document.components(separatedBy:"Blueberry").count==2 && res.document.contains("| ---"),"Document contains a single table")
                let math = try await FormulaTypesetter.shared.render(#"x=\frac{-b\pm\sqrt{b^2-4ac}}{2a}"#)
                check(math.svg.contains("svg") && math.mathML.contains("mfrac"),"MathJax SVG + MathML")
                try save("math.png",math.image.loomPNG)
                try save("equation.docx",OfficeArchive.document(math.latex,formula:math.mathML))
                let rich=res.document+"\n\n$$"+math.latex+"$$\n\n![配图](pinloom-sample.png)"
                let attached=["pinloom-sample.png":image],equations=[math.latex:math]
                try save("rich.docx",OfficeArchive.document(rich,figures:attached,equations:equations))
                try save("rich.pdf",OfficeArchive.pdf(rich,figures:attached,equations:equations))
                try save("rich.tex",Data(Manuscript.tex(rich).utf8))
                let data = math.image.loomPNG!
                var code=math.latex
                if FormulaModels.installed {
                    code = try await Task.detached { try FormulaReader.read(data) }.value
                    check(code.contains("frac") && code.contains("sqrt"),"Local formula OCR "+code)
                } else { check(!code.isEmpty,"manual typesetting without the optional OCR models") }
                model.image = math.image; model.mode = .formula; model.formula = code; model.formulaArt = math
                try await render(ReadingPanel(model:model),size:.init(width:978,height:620),name:"reader-dark")
            }
            if mode=="all" || mode=="pins" {
                let dir = folder.appendingPathComponent(UUID().uuidString,isDirectory:true)
                defer { try? FileManager.default.removeItem(at:dir) }
                let store = PinLibrary(location:dir)
                let group = PinGroup(name:"测试二组")
                store.index.groups.append(group)
                let startGroup = store.index.active
                let label = try await FormulaTypesetter.shared.render(#"E=mc^2"#)
                guard let first = store.add(PinPayload(kind:.formula,image:label.image,text:label.latex,art:label)),
                      let second = store.add(PinPayload(image:image)) else { throw StudioError("创建失败") }
                let start = second.image.size
                second.transform(1)
                check(abs(start.height-second.image.size.width)<1,"pin rotation")
                second.transform(0)
                second.alpha(0.45);second.passThrough=true
                check(second.panel.ignoresMouseEvents && second.panel.alphaValue<=0.5,"passthrough")
                store.undoPass()
                check(!second.panel.ignoresMouseEvents,"release passthrough")
                store.selectVisible(); store.align(.left,reference:first)
                check(abs(first.panel.frame.minX-second.panel.frame.minX)<1,"pin alignment")
                check(second.menu().items.count>12,"pin menu")
                second.toggleLock();store.remove(second.id);check(store.activeWindows.count==2,"pin lock")
                second.toggleLock();store.remove(second.id);check(store.activeWindows.count==1,"close")
                store.restoreLast();check(store.activeWindows.count==2,"restore")
                store.move([first.id],to:group.id)
                store.switchGroup(group.id);check(store.visible.count==1 && store.visible.first?.id==first.id,"group switch")
                store.switchGroup(startGroup);store.shutdown()
                for w in store.activeWindows.values { w.tearDown() }
                let reboot=PinLibrary(location:dir);reboot.start()
                check(reboot.index.groups.count==2 && reboot.visible.count==1,"pin restart")
                reboot.remove(second.id,destroy:true);reboot.shutdown()
                let again=PinLibrary(location:dir)
                check(again.index.records.count==1 && again.index.records.first?.id==first.id,"destroy without restore")
                check(PinColor("hsl(208, 97%, 49%)") != nil && PinColor("#08f")?.hex=="#0088FF" && PinColor("rgba(4,133,247,0.5)")?.hex=="#0485F780","color parsing")
                let card = PinColor("#0c82f5")!.render()
                try save("card.png",card?.loomPNG)
            }
            if mode=="all" || mode=="board" {
                let dir=folder.appendingPathComponent(UUID().uuidString,isDirectory:true)
                defer { try? FileManager.default.removeItem(at:dir) }
                let board=BoardSession(dir)
                let red=Loom.bitmap(.init(width:200,height:100)){r in NSColor.red.setFill();r.fill()}!
                let blue=Loom.bitmap(.init(width:80,height:60)){r in NSColor.blue.setFill();r.fill()}!
                board.add([red,blue])
                check(board.layout.size == CGSize(width:232,height:204),"vertical layout")
                let rep = NSBitmapImageRep(cgImage: board.render()!.loomCG!)
                check((rep.colorAt(x:116,y:18)?.redComponent ?? 0)>0.9 && (rep.colorAt(x:116,y:146)?.blueComponent ?? 0)>0.9,"export row order")
                board.changeMode(.horizontal)
                check(board.layout.size==CGSize(width:324,height:132),"horizontal layout")
                board.modify{$0.individual=true;$0.tiles[0].gap=30}
                check(board.layout.size.width==342,"per-image spacing")
                board.changeMode(.free)
                let a=board.state.tiles[0].id
                let origin=board.layout.tiles[a]!
                board.select(a,modifiers:[])
                board.drag(a,move:.init(width:22,height:32),resize:false,scale:2);board.endDrag()
                check(board.layout.tiles[a] != origin,"move layer")
                board.undo();check(board.layout.tiles[a] == origin,"undo layer")
                board.redo();board.backup()
                let recovered=BoardSession(dir)
                recovered.recover();check(recovered.layout.tiles[a]==board.layout.tiles[a] && recovered.pictures.count==2,"restore local draft")
                recovered.selection=Set(recovered.pictures.keys);recovered.discard()
                check(!FileManager.default.fileExists(atPath:dir.appendingPathComponent("layout.json").path),"remove empty draft")
                board.changeMode(.vertical);board.selection=Set(board.pictures.keys);board.discard()
                let art=try await FormulaTypesetter.shared.render(#"\int_0^1 x^2\,dx=\frac{1}{3}"#)
                board.add([image,art.image,PinColor("#1476F7")!.render()!],names:["中英对照表","定积分","标记颜色"])
                board.selection=[board.state.tiles[0].id]
                board.changeMode(.free);board.modify{$0.fixedWidth=1680;$0.fixedHeight=1200;$0.gap=24;$0.fill = .tint};board.grid()
                try save("exported-board.png",board.render()?.loomPNG)
                try await render(BoardPanel(model:board),size:.init(width:1040,height:700),name:"board")
                board.changeMode(.vertical)
                try await render(BoardPanel(model:board),size:.init(width:800,height:525),name:"board-dark")
            }
            if mode=="all" || mode=="home" {
                let dir=folder.appendingPathComponent(UUID().uuidString,isDirectory:true)
                defer{try? FileManager.default.removeItem(at:dir)}
                let testLib=PinLibrary(location:dir)
                testLib.index.groups.append(PinGroup(name:"灵感",colorIndex:2))
                let label=try await FormulaTypesetter.shared.render(#"E=mc^2"#)
                _=testLib.add(PinPayload(kind:.formula,image:label.image,text:label.latex,art:label))
                _=testLib.add(PinPayload(image:image,title:"中英对照表"))
                if let color=await PinPayload.fromText("#1476F7") { _=testLib.add(color) }
                if let note=await PinPayload.fromText("明天 9:30 讨论设计稿") { if let w=testLib.add(note){testLib.remove(w.id)} }
                let keys=StudioKey.allCases.map(\.keyHint).filter{!$0.isEmpty}
                check(keys.count==Set(keys).count && keys.count==8 && Set(StudioKey.allCases.filter{!$0.keyHint.isEmpty})==Set(ShortcutProfiles.pixpin.keys),"non-overlapping defaults "+keys.joined(separator:" "))
                let menu=NSMenu()
                Loom.delegate?.buildStudioMenu(menu)
                check(menu.items.count>12 && menu.items.contains{$0.title=="截图"},"menu actions")
                check(OrbButton.current.filter{$0.placement==0}.count==3 && CaptureOrb.shared.menu(more:true).items.count>8,"orb items")
                try await render(HomePanel(pins:testLib,previewPermission:false),size:.init(width:858,height:574),name:"home")
                try await render(HomePanel(pins:testLib,previewPermission:true),size:.init(width:775,height:528),name:"home-dark")
                try await render(LibraryPanel(library:testLib),size:.init(width:855,height:558),name:"library")
                try await render(AccessPanel(retry:false,proceed:{},later:{}),size:.init(width:470,height:400),name:"access")
                try await render(StudioPrefs(page:.global),size:.init(width:826,height:610),name:"prefs")
                try await render(StudioPrefs(page:.save),size:.init(width:826,height:610),name:"save-prefs")
                try await render(StudioPrefs(page:.capture),size:.init(width:826,height:610),name:"capture-prefs")
                try await render(SizeManager(draft:.init(name:"竖版海报",width:1080,height:1440)),size:.init(width:620,height:428),name:"sizes")
                try await render(StudioPrefs(page:.orb),size:.init(width:660,height:488),name:"orb-dark")
                try await render(CustomCapturePanel(),size:.init(width:538,height:482),name:"custom")
                testLib.shutdown()
                for w in testLib.activeWindows.values{w.tearDown()}
            }
            if mode=="all" || mode=="overlay" { try await regionTests() }
            if mode=="all" || mode=="export" {
                let patch=Loom.bitmap(.init(width:320,height:192),scale:2){r in
                    NSColor.clear.setFill();r.fill()
                    NSColor.systemBlue.setFill();r.insetBy(dx:44,dy:24).fill()
                }!
                let panel=NSSavePanel()
                panel.nameFieldStringValue="图像.样本.png"
                let opts=SaveOptions(try ImageEncoder.PreparedImage(patch),panel:panel)
                opts.attach()
                opts.setPercent(50);opts.setFormat("webp")
                try await render(SaveAccessory(model:opts).background(Color(nsColor:.windowBackgroundColor)),size:.init(width:484,height:245),name:"export")
                check(opts.valid && opts.width==320 && opts.height==192 && panel.nameFieldStringValue=="图像.样本.webp","保存面板 · 缩放与多点号文件名")
                opts.setWidth(800);check(opts.height==480,"比例锁")
                opts.setHeight(360);check(opts.width==600,"比例锁 · 高度")
                for f in ImageEncoder.availableFormats.map(\.rawValue)+["pdf","gif"] {
                    opts.setFormat(f)
                    for p in [50,125] {
                        opts.setPercent(p)
                        guard let bytes=opts.result.encode() else {check(false,"encode "+f);continue}
                        let path="frame-\(p)."+opts.suffix
                        try save(path,bytes)
                        if f=="pdf" {
                            let pdf=CGPDFDocument(CGDataProvider(data:bytes as CFData)!)!
                            let box=pdf.page(at:1)?.getBoxRect(.mediaBox)
                            check(pdf.numberOfPages==1 && box?.width==CGFloat(opts.width) && box?.height==CGFloat(opts.height),path)
                            continue
                        }
                        guard let src=CGImageSourceCreateWithData(bytes as CFData,nil),let cg=CGImageSourceCreateImageAtIndex(src,0,nil) else {check(false,"decode "+path);continue}
                        let properties=CGImageSourceCopyPropertiesAtIndex(src,0,nil) as? [String:Any]
                        let dpi=properties?[kCGImagePropertyDPIWidth as String] as? Double
                        let sample=NSBitmapImageRep(cgImage:cg).colorAt(x:1,y:1)?.usingColorSpace(.sRGB)
                        let isWhite=sample.map{$0.alphaComponent>0.95 && min($0.redComponent,$0.greenComponent,$0.blueComponent)>0.95} ?? false
                        let ok=opts.format == .jpeg || opts.format == .bmp ? isWhite : (sample?.alphaComponent ?? 1) < 0.04
                        check(cg.width==opts.width && cg.height==opts.height && (f != "tiff" || dpi==300) && ok,path+" \(cg.width)×\(cg.height) alpha=\(sample?.alphaComponent ?? -1) dpi=\(dpi ?? 0)")
                    }
                }
            }
            if mode=="all" || mode=="archive" {
                let q=root.appendingPathComponent("archive-\(UUID().uuidString)")
                let d=UserDefaults.standard
                let original=d.volatileDomain(forName:UserDefaults.argumentDomain)
                var spec=original
                spec["loomArchiveRoot"]=q.path;spec["loomArchiveEnabled"]=true
                spec["loomArchive.翻译"]=false;spec["loomArchive.复制"]=true;spec["loomArchive.保存"]=true
                spec["loomArchiveFormat"]="png";spec["loomPruneArchive"]=false
                spec["loomArchiveOverwrite"]=false
                spec["loomArchiveTemplate"]="$yyyy$/$MM$/%title#4%_%process!%_%width%x%height%_%%_$$"
                spec["customScope"]=2;spec["customLock"]=true
                d.setVolatileDomain(spec,forName:UserDefaults.argumentDomain)
                defer{d.setVolatileDomain(original,forName:UserDefaults.argumentDomain)}
                try await render(CustomCapturePanel(),size:.init(width:538,height:482),name:"custom-fixed")
                let originalCount=NSPasteboard.general.changeCount
                var paths=[URL]()
                check(!CaptureArchive.store(.translate,image),"未勾选类型不会保存")
                for i in 0..<3 {
                    check(CaptureArchive.store(i==2 ? .save:.copy,image,window:"汇总/新文档",app:"Editor.app",after:{paths.append($0)}),"异步提交 \(i)")
                }
                await MediaExportCoordinator.shared.waitUntilIdle()
                check(NSPasteboard.general.changeCount==originalCount,"自动保存不改变剪贴板")
                check(paths.count==3 && Set(paths).count==3,"并发重名时没有覆盖")
                if paths.count==3{
                    check(paths.allSatisfy{$0.lastPathComponent.hasPrefix("汇总-新_Editor_1400x572_%_$") && NSImage(contentsOf:$0) != nil},"多层目录、标题清理和文件名变量")
                    let record=ArchiveIndex.Record(paths[0])!
                    check(record.eligible(for:paths[1],within:q,limit:Date().timeIntervalSince1970+3),"只匹配同目录且过期的留档")
                    try Data("edited".utf8).write(to:paths[0],options:.atomic)
                    check(!record.eligible(for:paths[1],within:q,limit:Date().timeIntervalSince1970+3),"用户更改后的文件受到保护")
                    check(!record.eligible(for:paths[1],within:q,limit:Date().timeIntervalSince1970-100),"没有过期不会整理")
                }
                let e=FilenameFormatter.format(template:"%uuidv7%")
                check(UUID(uuidString:e) != nil && e.dropFirst(14).first=="7","UUID v7 文件名")
                let t=FilenameFormatter.format(template:"%title%_{app}-%width%",windowTitle:"{yyyy}",appName:"%timestampMS%",size:.init(width:33,height:11))
                check(t=="{yyyy}_%timestampMS%-33","来源数据不会被再次展开")
            }
            if mode=="all" || mode=="tower" {
                let spool=try ScrollSpool(width:8)
                let frame=Loom.bitmap(CGSize(width:8,height:10000),scale:1){r in
                    NSColor(srgbRed:0.15,green:0.30,blue:0.90,alpha:1).setFill();r.fill()
                    NSColor(srgbRed:0.94,green:0.23,blue:0.12,alpha:1).setFill()
                    CGRect(x:0,y:5000,width:8,height:5000).fill()
                }!.loomCG!
                for _ in 0..<200{try spool.append(frame)}
                check(spool.rows==2_000_000,"分批写入两百万行临时数据")
                let png=LongPage(file:spool,range:0..<2_000_000,horizontal:false,reversed:false)
                try png.write(to:root.appendingPathComponent("long-2000000.png"),jpeg:false)
                check(!png.jpegAvailable,"超长图隐藏 JPEG 选项")
                let across=LongPage(file:spool,range:0..<2_000_000,horizontal:true,reversed:true)
                try across.write(to:root.appendingPathComponent("wide-2000000.png"),jpeg:false)
                let jpeg=LongPage(file:spool,range:0..<65000,horizontal:false,reversed:true)
                check(jpeg.jpegAvailable,"JPEG 上限 65000")
                try jpeg.write(to:root.appendingPathComponent("long-65000.jpg"),jpeg:true)
                let target=root.appendingPathComponent("atomically-preserved.bin")
                let bytes=Data("original".utf8)
                try bytes.write(to:target,options:.atomic)
                do{try png.write(to:target,jpeg:true);check(false,"超出 JPEG 上限应拒绝")}
                catch{check((try? Data(contentsOf:target))==bytes,"无效尺寸不会覆盖原文件")}
                let cancel=MediaExportCancellation()
                do{try png.write(to:target,jpeg:false,cancel:cancel,progress:{v in if v>0.08{cancel.cancel()}});check(false,"导出应可取消")}
                catch is CancellationError{check((try? Data(contentsOf:target))==bytes,"超长图取消后原文件完好")}
                let page=LongPage(file:spool,range:12345..<31527,horizontal:true,reversed:false)
                try page.write(to:root.appendingPathComponent("wide-crop.png"),jpeg:false)
                check(true,"超长图横向裁剪完成")
            }
            if mode=="all" || mode=="scripts"{
                let runner=ScriptRunner.shared
                let valid=await runner.execute("""
                const area = pixpin.genRectUnderCursor(250,120);
                if (area.width!==250 || area.height!==120 || !Object.isFrozen(area)) throw Error("invalid region");
                if (typeof pixpin.isDisableShortcuts()!=="boolean") throw Error("bad setting");
                const desktop = pixpin.getSpRect(PixConst.SpRectAllScreen);
                if (!desktop || desktop.width<320 || flashsnip !== pinloom || pinloom !== pixpin || typeof __bridgeToHost !== "undefined") throw Error("desktop");
                if(pixpin.setScreenShotRect(10,20,10,20)) throw Error("unexpected overlay");
                console.log("算术",6*7,ShotAction.OnlyReturnResult);
                """,visible:false)
                check(valid && runner.output.contains("算术 42 OnlyReturnResult"),"隔离 JavaScript 运行、区域和双向通信 "+runner.output.prefix(124))
                try await render(StudioPrefs(page:.scripts),size:.init(width:826,height:610),name:"script-prefs")
                try await render(ScriptHelp(),size:.init(width:625,height:535),name:"script-guide")
                let bad=await runner.execute("if () 42;",visible:false)
                check(!bad && runner.error && runner.output.contains("SyntaxError"),"错误行号 "+runner.output.prefix(100))
                let range=await runner.execute("pixpin.genRect(0,0,0,100)",visible:false)
                check(!range && runner.output.contains("RangeError"),"拒绝无效选区")
                let now=Date()
                Task{try? await Task.sleep(for:.milliseconds(150));runner.stop()}
                let loop=await runner.execute("while(true){}",visible:false)
                check(!loop && Date().timeIntervalSince(now)<2 && runner.output.contains("已停止"),"手动终止无限循环")
                let next=await runner.execute("console.log('再次运行')",visible:false)
                check(next && runner.output.contains("再次运行"),"重新运行脚本")
                let router=ScriptRouter(),pic=fixture()
                let dir=root.appendingPathComponent("script-"+UUID().uuidString,isDirectory:true)
                let target=dir.appendingPathComponent("样品_$yyyy$.png")
                let first=try await router.saveFile(pic,path:target.path)
                let second=try await router.saveFile(pic,path:target.path)
                let a=NSImage(contentsOf:first),b=NSImage(contentsOf:second)
                check(first != second && !first.lastPathComponent.contains("$") && a?.loomPixelSize==b?.loomPixelSize && b?.loomPixelSize==pic.loomPixelSize,"脚本图片储存重名和实际文件路径 \(first.lastPathComponent), \(second.lastPathComponent)")
                let id=router.result(pic,action:"OnlyReturnResult")["id"] as! String
                let test=try await router.invoke("saveResult",[id,dir.appendingPathComponent("returned.webp").path])
                check(test as? Bool==true && FileManager.default.fileExists(atPath:dir.appendingPathComponent("returned.webp").path),"从返回结果对象保存 WebP")
                let file=dir.appendingPathComponent("example.js")
                try Data("\u{FEFF}console.log(3)".utf8).write(to:file)
                check(ScriptCLI.parse(["-f",file.path])=="console.log(3)" && ScriptCLI.parse(["-r","42"])=="42" && ScriptCLI.parse(["-x","1"])==nil,"命令行读取 UTF-8 BOM 和内联代码")
                let argv=try ScriptRouter.arguments("example 'hello there' \"\" x\\ y | more")
                check(argv==["example","hello there","","x y","|","more"],"外部命令参数按引号拆分，不交由 shell 解释")
                let rect=CGRect(x:-12,y:120,width:460,height:323)
                let area=try ScriptRouter.region(ScriptRouter.dictionary(rect))
                check(rect==area,"多屏脚本负坐标双向转换")
                let all=CaptureOutput.choices.filter{![$0].contains(.board) && $0 != .read(.text) && $0 != .read(.codes)}
                check(all.allSatisfy{(try? ScriptRouter.output($0.scriptName))==$0},"截图动作枚举双向映射")
            }
            if mode=="all" || mode=="keys"{
                let domain="local.pinloom.test."+UUID().uuidString,defaults=UserDefaults(suiteName:domain)!
                defer{defaults.removePersistentDomain(forName:domain)}
                let keys=LocalKeys(defaults)
                let specs=KeySpec.all
                check(specs.count>100 && KeySpec.index.count==specs.count,"8 组内置按键共 \(specs.count) 项，标识唯一")
                let sheet=specs.map{["zone":$0.zone.rawValue,"id":$0.id,"action":$0.title,"key":$0.standard.label]}
                try save("shortcut-defaults.json",JSONSerialization.data(withJSONObject:sheet,options:[.prettyPrinted,.sortedKeys]))
                let standard=specs.filter{!keys.conflicts($0,chord:$0.standard).isEmpty}
                check(standard.isEmpty,"同一场景内置按键无冲突 "+standard.map(\.id).joined(separator:","))
                check(keys.lookup(KeyChord(kVK_Space),in:[.motion,.pin,.common])?.id=="play" && keys.lookup(KeyChord(kVK_Space),in:[.image,.pin,.common])?.id=="annotate","动态贴图优先于通用按键")
                keys.assign(KeySpec.index["play"]!,.none)
                check(keys.lookup(KeyChord(kVK_Space),in:[.motion,.pin,.common])?.id=="annotate","移除专用键后回退")
                let undo=KeySpec.index["undo"]!
                keys.assign(undo,KeyChord(kVK_ANSI_Y,cmdKey))
                check(keys.get("redo") == .none && keys.suppressed(undo.standard,in:KeyZone.screen) && keys.lookup(KeyChord(kVK_ANSI_Y,cmdKey),in:KeyZone.long)?.id=="undo","冲突转交与长截图共享按键")
                check(keys.lookup(KeyChord(kVK_ANSI_Keypad1),in:[.image])?.id=="image1","数字键盘合并")
                keys.setCombined(false)
                check(keys.lookup(KeyChord(kVK_ANSI_Keypad1),in:[.image])==nil && keys.lookup(KeyChord(kVK_ANSI_1),in:[.image])?.id=="image1","数字键盘分离")
                let other=LocalKeys(defaults)
                check(other.map==keys.map && !other.combined,"独立域持久化")
                other.reset()
                check(other.map.isEmpty && other.combined && other.get("undo")==undo.standard,"一键恢复")
                var held=HeldModifier()
                _=held.change(.option)
                check(held.change([])==KeyChord(KeyChord.standalone,optionKey),"单独修饰键松开触发")
                _=held.change(.control);held.cancel()
                check(held.change([])==nil,"键鼠组合不会重复触发修饰键")
                let r=CGRect(x:0,y:0,width:1200,height:740)
                let view=OverlayView(frame:r)
                view.screenshotImage=overlayFixture()
                let settings=UserDefaults.standard
                var args=settings.volatileDomain(forName:UserDefaults.argumentDomain)
                let saved=args
                let revised=["help":KeyChord(kVK_ANSI_K,optionKey),"table":KeyChord(kVK_ANSI_K),"move.up":KeyChord(kVK_ANSI_U),"trimA":KeyChord(kVK_ANSI_V,cmdKey)]
                args[LocalKeys.dataKey]=try JSONEncoder().encode(revised)
                settings.setVolatileDomain(args,forName:UserDefaults.argumentDomain);LocalKeys.shared.reload()
                defer{settings.setVolatileDomain(saved,forName:UserDefaults.argumentDomain);LocalKeys.shared.reload()}
                func event(_ key:Int,_ flags:NSEvent.ModifierFlags=[],_ str:String="")->NSEvent{
                    NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:0,context:nil,characters:str,charactersIgnoringModifiers:str,isARepeat:false,keyCode:UInt16(key))!
                }
                view.keyDown(with:event(kVK_F1))
                check(!view.assist.help,"改键后禁用原按键")
                view.keyDown(with:event(kVK_ANSI_K,.option,"k"))
                check(view.assist.help,"新按键切换实际提示层")
                try renderOverlay(view,name:"key-hints")
                view.applySelection(CGRect(x:150,y:110,width:450,height:280))
                view.keyDown(with:event(kVK_ANSI_U,[],"u"))
                check(view.selectionRect.minY>110,"自定义移动选区实际触发")
                check(OverlayView.scrollCaptureKeyAction(for:event(kVK_ANSI_V,.command,"v")) == .cropStart && OverlayView.scrollCaptureKeyAction(for:event(kVK_ANSI_J,[],"j"))==nil,"重绑定长截图命令")
                try await render(StudioPrefs(page:.local),size:.init(width:826,height:610),name:"keys")
            }
            if mode=="all" || mode=="ink"{
                let dir=folder.appendingPathComponent(UUID().uuidString,isDirectory:true)
                let lib=PinLibrary(location:dir)
                let origin=CGRect(x:220,y:210,width:350,height:143)
                guard let pin=lib.add(PinPayload(image:image),at:origin) else{throw StudioError("测试贴图未打开")}
                defer{lib.shutdown();for w in lib.activeWindows.values{w.tearDown()}}
                let frame=pin.panel.frame
                pin.annotate("mark1")
                guard let ink=pin.ink else{throw StudioError("原位标注未打开")}
                try await Task.sleep(for:.milliseconds(130))
                check(ink.view.bounds.size==image.size && ink.view.frame.size==frame.size && ink.view.selectionRect.size==image.size,"缩放后原位画布仍以图片原尺寸标注")
                let red=Annotation(tool:.filledRectangle,startPoint:CGPoint(x:135,y:52),endPoint:CGPoint(x:180,y:100),color:.red,strokeWidth:4)
                ink.view.setAnnotations([red])
                let tools=pin.menu()
                check(tools.item(withTitle:"标注工具")?.submenu?.items.count==PinInkSession.items.count &&
                    tools.item(withTitle:"完成标注") != nil && tools.item(withTitle:"放弃本次标注") != nil &&
                    (pin.panel.childWindows ?? []).allSatisfy{$0 is PinShadowPanel},"原位标注只通过右键菜单和按键操作")
                let test=ink.snapshot()!
                try save("ink-full.png",test.loomPNG)
                check(test.loomPixelSize==image.loomPixelSize && PixelReadout.read(test,at:CGPoint(x:154,y:66),in:CGRect(origin:.zero,size:image.size))?.sample.hex=="#FF0000","2x 原始分辨率输出和标注坐标")
                ink.select("undo")
                check(ink.view.annotations.isEmpty,"原位撤销")
                ink.select("redo")
                check(ink.view.annotations.count==1,"原位重做")
                ink.finish()
                check(pin.ink==nil && pin.panel.frame==frame && pin.content.editable?.annotations.count==1,"标注完成后保留贴图位置和图层")
                pin.annotate("mark2")
                check(pin.ink?.view.annotations.count==1 && pin.ink?.view.markInput.mode == .links,"再次编辑恢复标注与折线工具")
                pin.ink?.select("clear");pin.ink?.discard()
                check(pin.content.editable?.annotations.count==1,"丢弃本次编辑保留原始图层")
                pin.selectPortion(CGRect(x:50,y:20,width:100,height:60))
                let portion=pin.sourcePortion
                check(portion==CGRect(x:100,y:40,width:200,height:120) && pin.panel.frame.size==CGSize(width:100,height:60),"非破坏性框选范围")
                pin.alpha(0.5)
                let out=pin.pinOutput
                try save("ink-crop.png",out.loomPNG)
                let channel=NSBitmapImageRep(cgImage:out.loomCG!).colorAt(x:50,y:94)?.alphaComponent ?? -1
                check(out.loomPixelSize==CGSize(width:200,height:120) && abs(channel-0.5)<0.01,"按当前大小和不透明度复制局部贴图")
                pin.panPortion(-10,-5)
                check(pin.sourcePortion.minX==120 && pin.sourcePortion.minY==50,"局部平移")
                pin.toggleThumbnail()
                check(pin.panel.frame.size==frame.size && pin.image.loomPixelSize==image.loomPixelSize,"恢复完整画面")
                pin.switchScale()
                check(pin.panel.frame.size==image.size && pin.record.alpha==1,"恢复原始缩放和不透明度")
                pin.switchScale()
                check(pin.panel.frame.size==frame.size && pin.record.alpha==0.5,"再次点击恢复之前的缩放")
                pin.alpha(1)
                pin.performKey("image1");check(pin.image.size.width==image.size.height,"图像按键实际旋转")
                pin.performKey("image0")
                let text=await PinPayload.fromText("项目记录\n这是可以选择的文字。",forceText:true)!
                guard let note=lib.add(text) else{throw StudioError("文本贴图未打开")}
                note.performKey("selectText")
                check(note.selectionMode && note.resolvedText==text.text,"文本贴图全选后取得纯文字")
                note.cancelSelection()
            }
            if mode=="all" || mode=="mouse"{
                let domain="local.pinloom.gestures."+UUID().uuidString,prefs=UserDefaults(suiteName:domain)!
                defer{prefs.removePersistentDomain(forName:domain)}
                let mouse=MouseBook(prefs)
                check(MouseCommand.pin.count==18 && MouseCommand.global.count==10 && !mouse.configured && MouseCommand.all.allSatisfy{mouse.issue($0)==nil},"18 种贴图手势和 10 种默认关闭的全局拖动")
                check(mouse.action(button:0,mods:cmdKey,verb:.click)?.id=="multi" && mouse.action(button:0,mods:cmdKey,verb:.drag)?.id=="drag","区分点按多选和向外拖出")
                let spec=MouseCommand.global[0]
                mouse.set(spec,.init(1,0,.drag))
                check(!mouse.configured && mouse.issue(spec) != nil && mouse.action(button:1,mods:0,verb:.drag,global:true)==nil,"禁止无修饰键的全局动作")
                mouse.set(spec,.init(1,cmdKey|optionKey,.drag))
                let run=mouse.action(button:1,mods:cmdKey|optionKey,verb:.drag,global:true)
                check(mouse.configured && run?.output == .pin && mouse.action(button:1,mods:cmdKey,verb:.drag,global:true)==nil,"多修饰键完全匹配")
                mouse.set(MouseCommand.global[1],.init(1,cmdKey|optionKey,.drag))
                check(!mouse.configured && mouse.issue(spec) != nil,"冲突时全局动作暂停")
                mouse.set(MouseCommand.index["copy"]!,.init(0,0,.click))
                check(mouse.issue(MouseCommand.index["copy"]!) != nil,"无修饰键左键单击不可占用")
                mouse.set(MouseCommand.index["copy"]!,.init(2,0,.twice))
                check(mouse.issue(MouseCommand.index["copy"]!) != nil,"单击与双击冲突")
                mouse.exception("example.*")
                mouse.clear(true,restore:false)
                let restored=MouseBook(prefs)
                check(!restored.configured && restored.ignore==["example.*"] && restored.get(MouseCommand.index["copy"]!).verb == .twice,"独立保存和清除全局配置")
                let names=["/Applications/Example.app/Contents/MacOS/example","com.sample.graphics"]
                check(ProcessFilter.matches(["*Example.app/*"],values:names) && ProcessFilter.matches(["COM.SAMPLE.*"],values:names) && !ProcessFilter.matches(["test"],values:names),"程序路径与包名忽略规则")
                let rect=GlobalSnip.selection(.init(x:-10,y:250),.init(x:-300,y:40),in:.init(x:-200,y:80,width:200,height:200))
                check(rect==CGRect(x:0,y:0,width:190,height:170),"副屏反向拖动和边界裁剪")
                try await render(StudioPrefs(page:.mouse),size:.init(width:826,height:610),name:"mouse")
                try await render(StudioPrefs(page:.gestures),size:.init(width:826,height:610),name:"global-mouse")
                let dir=folder.appendingPathComponent(UUID().uuidString,isDirectory:true)
                let lib=PinLibrary(location:dir)
                defer{lib.shutdown();for w in lib.activeWindows.values{w.tearDown()}}
                guard let pin=lib.add(PinPayload(image:image),at:.init(x:100,y:100,width:700,height:286)) else{throw StudioError("未创建测试贴图")}
                func send(_ type:NSEvent.EventType,_ x:Int,_ y:Int,_ mods:NSEvent.ModifierFlags=[],_ count:Int=1){
                    let e=NSEvent.mouseEvent(with:type,location:CGPoint(x:x,y:y),modifierFlags:mods,timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:pin.panel.windowNumber,context:nil,eventNumber:1,clickCount:count,pressure:0.9)!
                    _=pin.canvas.handlePointer(e)
                }
                send(.rightMouseDown,125,45);send(.rightMouseDragged,350,182);send(.rightMouseUp,350,182)
                check(pin.thumbnailFrame != nil && pin.sourcePortion==CGRect(x:125,y:45,width:225,height:137),"实际鼠标右键拖动建立局部视图")
                send(.leftMouseDown,35,41,.shift);send(.leftMouseDragged,21,30,.shift);send(.leftMouseUp,21,30,.shift)
                check(abs(pin.sourcePortion.minX-139)<0.001 && abs(pin.sourcePortion.minY-56)<0.001,"Shift 拖动平移可视范围 \(pin.sourcePortion)")
                send(.leftMouseDown,35,41,.shift,2);send(.leftMouseUp,35,41,.shift,2)
                check(pin.thumbnailFrame==nil,"Shift 双击恢复")
                let before=pin.panel.frame
                send(.leftMouseDown,60,50);send(.leftMouseDragged,84,60);send(.leftMouseUp,84,60)
                check(pin.panel.frame.origin.x==before.origin.x+24 && pin.panel.frame.origin.y==before.origin.y+10,"贴图鼠标拖动保持相对位置")
            }
            if mode=="video" || mode=="all" { try await testVideo() }
            if mode=="pinbehavior" || mode=="all" {try await testPinBehavior()}
            if mode=="morepins" || mode=="all" {try await testMorePins()}
            if mode=="transfer" || mode=="all" {try await testTransfer()}
            if mode=="theme" || mode=="all" {try await testTheme()}
            if mode=="reading" || mode=="all" {try await testReading()}
            if mode=="clipfile" || mode=="all" {try await testClipboardFile()}
            if mode=="guide" || mode=="all" {
                for entry in [GuideTopic.start,.ink,.files,.about] {
                    try await render(LocalGuide(topic:entry).modifier(StudioSkin()),size:.init(width:784,height:602),name:"guide-"+entry.glyph)
                }
                let helpKeys=GuideTopic.allCases.flatMap(\.keys)
                check(helpKeys.allSatisfy{KeySpec.index[$0] != nil},"指南中的按键均来自实际键位表")
                try await SettingsWindowController().snapshotTabs()
            }
            if mode=="grid" || mode=="all" {try await testTable()}
            if mode=="translate" || mode=="all" {try await testTranslation()}
            if mode=="equations" || mode=="all" {try await testEquations()}
            if mode=="colors" || mode=="all" {try await testColors()}
            if mode=="masks" || mode=="all" {try await testMasks()}
            if mode=="retouch" || mode=="all" {try await testRetouch()}
            if mode=="document" || mode=="all" {try await testDocument()}
            // More integration probes go here.
        } catch {
            check(false, String(describing:error))
        }
        try? save("report.txt",Data(checks.joined(separator:"\n").utf8))
        fflush(stdout)
        exit(checks.contains(where:{$0.hasPrefix("FAIL")}) ? 2:0)
    }
}
#endif
