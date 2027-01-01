#if DEBUG
import AppKit
import SwiftUI

extension LoomQA{
    static func testReading() async throws{
        var opts=ReadingOptions()
        opts.layout=0;opts.compact=false;opts.punctuation=2
        check(opts.apply("价格: 3.15, 时间: 10:30. \"test\"")=="价格： 3.15， 时间： 10:30。 “test”","全角标点保留小数和时间")
        opts.compact=true;opts.punctuation=1
        check(opts.apply("今天， 12：30。\n\t明天？")=="今天,12:30.\n明天?","半角转换去空格保留换行")
        opts.layout=2;opts.compact=false
        check(opts.apply("Blue\nberry\n蓝\n莓")=="Blue berry蓝莓","合并换行兼顾中英文单词")
        let lang="local.pinloom.ocr."+UUID().uuidString
        let d=UserDefaults(suiteName:lang)!
        defer{d.removePersistentDomain(forName:lang)}
        let sample="This is an example of English text on the screen."
        d.set("fr",forKey:"loomAlternativeTarget")
        check(ReadingOptions.target("en",for:sample,defaults:d)=="fr" && ReadingOptions.target("zh-CN",for:sample,defaults:d)=="zh-CN","原文同语种使用备用语言")
        d.set(false,forKey:"loomAlternativeEnabled")
        check(ReadingOptions.target("en",for:sample,defaults:d)=="en","可关闭备用语言")
        let v1=OCRTextObservation(text:"从左",boundingBox:.init(x:0.1,y:0,width:0.1,height:0.6))
        let v2=OCRTextObservation(text:"从右",boundingBox:.init(x:0.4,y:0,width:0.1,height:0.6))
        opts.leftFirst=false
        check(opts.sorted([v1,v2]).first?.text=="从右","竖排从右至左")
        opts.leftFirst=true
        check(opts.sorted([v2,v1]).first?.text=="从左","竖排从左至右")
        let list=[OCRTextObservation(text:"Apple 甲",boundingBox:.init(x:0.1,y:0.65,width:0.7,height:0.1)),OCRTextObservation(text:"乙 Apple",boundingBox:.init(x:0.1,y:0.35,width:0.7,height:0.1))]
        let raw="Apple 甲\n乙 Apple"
        let focus=ReadingFocus.typed((raw as NSString).range(of:"Apple",options:.backwards),text:raw,lines:list)
        check(focus.chosen=="Apple" && focus.boxes.count==1 && abs((focus.boxes.first?.minY ?? 0)-0.35)<0.0001,"同词二次出现定位正确")
        let partial=ReadingFocus.drag(.init(x:0.75,y:0.4),to:.init(x:0.32,y:0.4),in:list)
        check(partial.chosen=="Apple" && partial.boxes.count==1,"向左拖选原图中的部分文字")
        let across=ReadingFocus.drag(.init(x:0.73,y:0.7),to:.init(x:0.11,y:0.38),in:list)
        check(across.chosen=="甲\n乙" && across.boxes.count==2,"在原图拖选跨行文字")
        let scale=ReadingFocus.frame(image:.init(width:1200,height:900),in:.init(width:430,height:510),zoom:1.25,offset:.init(width:-41,height:175))
        let displayed=ReadingFocus.display(list[0].boundingBox,in:scale)
        let mapped=ReadingFocus.point(.init(x:displayed.midX,y:displayed.midY),in:scale)
        check(abs(mapped.x-0.45)<0.0001 && abs(mapped.y-0.70)<0.0001,"缩放与平移后命中原位置")
        let image=fixture()
        let model=ReadingSession(image:image,mode:.text)
        model.options.layout=0
        let started=Date()
        model.load()
        for _ in 0..<1500{
            if !model.busy{break}
            try await Task.sleep(for:.milliseconds(100))
        }
        print("TEXT READ",Date().timeIntervalSince(started),model.busy,model.notice,model.lines.map(\.text))
        if model.busy{model.cancel();throw StudioError("识别测试超时")}
        guard let label=model.lines.first(where:{$0.text.contains("Apple")}) else{throw StudioError("未识别出 Apple，"+model.notice+"："+model.text)}
        let win=NSWindow(contentRect:.init(x:0,y:0,width:978,height:640),styleMask:[.titled,.fullSizeContentView,.closable,.resizable],backing:.buffered,defer:false)
        win.isReleasedWhenClosed=false;win.titlebarAppearsTransparent=true
        let host=NSHostingView(rootView:ReadingPanel(model:model).ignoresSafeArea())
        host.sizingOptions=[];win.contentView=host
        win.appearance=NSAppearance(named:.aqua)
        win.setFrameOrigin(CGPoint(x:-12000,y:-8000));win.alphaValue=0;win.animationBehavior = .none;win.orderBack(nil)
        defer{win.orderOut(nil);win.close();model.cancel()}
        try await Task.sleep(for:.milliseconds(240))
        guard let field=model.editor else{throw StudioError("未初始化校对区")}
        let range=(model.text as NSString).range(of:"Apple")
        field.setSelectedRange(range)
        try await Task.sleep(for:.milliseconds(150))
        check(model.textToCopy=="Apple" && model.focus.boxes.count==1 && !model.focus.fromImage,"校对区选词联动原图与复制内容")
        try snapshot(host,named:"ocr-selected")
        let center=CGPoint(x:label.boundingBox.midX,y:label.boundingBox.midY)
        model.chooseImage(center,to:center,whole:true)
        check(model.focus.fromImage && model.textToCopy.contains("Apple") && field.selectedRange().length==0,"原图双击选行取消右侧选择")
        model.options.layout=2;model.reflow()
        try await Task.sleep(for:.milliseconds(80))
        check(!model.text.contains("\n") && model.focus.chosen.isEmpty,"排版更新校对区并清空选择")
        if field.undoManager?.canUndo==true{
            field.undoManager?.undo()
            try await Task.sleep(for:.milliseconds(80))
            check(field.string.contains("\n") && model.text==field.string && model.lineMode==0,"撤销排版后恢复识别文本")
            field.undoManager?.redo()
            try await Task.sleep(for:.milliseconds(80))
            check(!model.text.contains("\n") && field.string==model.text && model.lineMode==2,"重做排版并恢复段落选项")
        }else{check(false,"未保存排版撤销记录")}
        try await render(StudioPrefs(page:.recognition),size:.init(width:826,height:610),name:"recognition-prefs")
        try await render(ReadingPanel(model:model),size:.init(width:742,height:450),name:"ocr-small-dark")
    }
}
#endif

#if DEBUG
extension LoomQA {
    static func testClipboardFile()async throws {
        let dir=root.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:dir)}
        let image=fixture()
        let opaque=try ImageEncoder.PreparedImage(image)
        let transparent=try ImageEncoder.PreparedImage(Loom.bitmap(.init(width:800,height:1504),scale:1){r in
            NSColor.white.setFill();r.fill()
            NSColor.clear.setFill();CGRect(x:0,y:0,width:4,height:9).fill(using:.copy)
        }!)
        check(!ClipboardFile.containsTransparency(opaque.image.pixels) && ClipboardFile.containsTransparency(transparent.image.pixels),"识别像素透明度，包含最后一个分块")
        let bytes=try opaque.pixelsForEncoding()
        let flavors=ImageEncoder.clipboardRepresentations(for:opaque,includeConfiguredFormat:false)
        let png=flavors.first{$0.type == .png}!.data
        check(ClipboardFile.make(opaque,mode:"auto",png:png,baseName:"a",root:dir)==nil && ClipboardFile.make(transparent,mode:"none",png:png,baseName:"b",root:dir)==nil,"自动模式不附加不透明图片，关闭后不写临时文件")
        let auto=ClipboardFile.make(transparent,mode:"auto",png:ImageEncoder.clipboardRepresentations(for:transparent,includeConfiguredFormat:false).first!.data,baseName:"自动",root:dir)
        check(auto?.pathExtension=="png","透明图片自动附带 PNG")
        let pb=NSPasteboard.withUniqueName();defer{pb.releaseGlobally()}
        for f in ImageEncoder.availableFormats where ClipboardFile.choices.contains(f.rawValue){
            guard let url=ClipboardFile.make(opaque,mode:f.rawValue,png:png,baseName:"小图.1",root:dir) else{check(false,"临时副本生成 \(f.rawValue)");continue}
            var withURL=flavors;withURL.append((.fileURL,url.dataRepresentation))
            ImageEncoder.writeImagePasteboard(pb,representations:withURL)
            let urls=pb.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL] ?? []
            let src=CGImageSourceCreateWithURL(url as CFURL,nil)
            let decoded=src.flatMap{CGImageSourceCreateImageAtIndex($0,0,nil)}
            check(pb.data(forType:.png)==png && urls.first?.path==url.path && decoded?.width==bytes.width && decoded?.height==bytes.height && url.pathExtension==f.fileExtension,"临时文件和 PNG、TIFF 同时可粘贴 · "+f.rawValue)
        }
        try await render(StudioPrefs(page:.save),size:.init(width:826,height:610),name:"clipfile-prefs")
    }
}
#endif
