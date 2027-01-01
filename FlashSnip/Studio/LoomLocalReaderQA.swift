#if DEBUG
import AppKit

extension LoomQA {
    static func testLocalReader() async throws {
        let image=fixture().loomCG!
        let start=Date()
        let result=try await PageReader.recognize(image,structured:true,engine:.compact)
        let words=result.lines.map(\.text)
        check(words.contains("苹果") && words.contains("Apple") && words.contains("Blueberry") && words.contains("数量"),
              "PP-OCR reads both languages in \(Date().timeIntervalSince(start)) seconds")
        check(result.fallbackTable && result.tables.first==[["项目","Item","数量"],["蓝莓","Blueberry","56"],["苹果","Apple","19"],["合计","Total","75"]],"PP-OCR uses aligned columns and separates the page title")
        if let number=result.lines.first(where:{$0.text=="19"}){
            let r=number.boundingBox
            let point=CGPoint(x:r.minX+0.22*r.width,y:r.midY)
            let choice=ReadingFocus.drag(point,to:point,in:result.lines)
            check(!number.isVertical && choice.chosen=="1","short horizontal number on a wide screenshot")
        }else{check(false,"number label")}
        if let mixed=result.lines.first(where:{$0.text.contains("FlashSnip") && $0.text.hasPrefix("样张")}),
           let range=mixed.text.range(of:"样张"),let selected=mixed.boundingBox(for:range) {
            check(selected.width>mixed.boundingBox.width*0.20 && selected.width<mixed.boundingBox.width*0.5 && mixed.boundingBox.intersects(selected),"CTC character anchors on mixed text")
            let hit=ReadingFocus.letter(.init(x:selected.maxX-0.001,y:selected.midY),in:mixed)
            check(hit==1,"mixed-width drag endpoint")
        }else{check(false,"mixed label")}
        let white=Loom.bitmap(.init(width:400,height:120)){r in NSColor.white.setFill();r.fill()}!.loomCG!
        let empty=await LocalReader.recognize(white)
        check(empty?.isEmpty==true,"blank image returns no invented text")
        let cancelled=Task{await LocalReader.recognize(image)}
        try await Task.sleep(for:.milliseconds(50))
        cancelled.cancel()
        let value=await cancelled.value
        check(value==nil,"cancel local recognition after launch")
        let resumed=await LocalReader.recognize(image)
        check(resumed?.contains(where:{$0.text=="苹果"})==true,"local recognition resumes on next request")
        if #available(macOS 26.0,*) {
            let task=Task{await OCRServiceClient.shared.documentData(image,languages:["zh-Hans","en"])}
            try await Task.sleep(for:.milliseconds(12))
            task.cancel()
            let reply=await task.value
            check(reply==nil,"XPC cancellation releases caller")
            let lines=try await VisionOCR.readLines(image,preferred:["zh-Hans","en-US"],characterBoxes:true)
            check(lines.contains(where:{$0.text=="苹果"}),"automatic route recovers after cancellation")
        }
    }
}
#endif
