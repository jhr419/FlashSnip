#if DEBUG
import Foundation
import AppKit
import SwiftUI
import Translation

extension LoomQA{
    static func testTranslation() async throws{
        let suite="local.pinloom.viewer."+UUID().uuidString
        let defaults=UserDefaults(suiteName:suite)!
        defer{defaults.removePersistentDomain(forName:suite)}
        let bounds=CGRect(x:0,y:0,width:1280,height:768)
        let expected=CGSize(width:1030,height:610)
        ReadingMode.table.recordSize(expected,defaults:defaults)
        check(ReadingMode.table.initialSize(defaults,screen:bounds)==CGSize(width:978,height:640),"reader sizes are opt-in")
        defaults.set(true,forKey:ReadingMode.table.remember)
        ReadingMode.table.recordSize(expected,defaults:defaults)
        check(ReadingMode.table.initialSize(defaults,screen:bounds)==expected && ReadingMode.translate.initialSize(defaults,screen:bounds) != expected,"distinct saved window sizes")
        check(ReadingMode.table.initialSize(defaults,screen:bounds.insetBy(dx:200,dy:120))==CGSize(width:880,height:528),"reader clamps to smaller screen")
        let names=["Design review","Review the release notes","Send the feedback by Friday"]
        let translations=["设计评审","核对版本说明","请在周五前发送反馈"]
        let image=Loom.bitmap(.init(width:720,height:360)){r in
            NSColor(srgbRed:0.068,green:0.116,blue:0.21,alpha:1).setFill();r.fill()
            for (i,s) in names.enumerated(){
                (s as NSString).draw(at:.init(x:52,y:262-84*i),withAttributes:[.font:NSFont.systemFont(ofSize:31),.foregroundColor:NSColor.white])
            }
        }!
        let model=ReadingSession(image:image,mode:.translate)
        defer{model.cancel()}
        model.text=names.joined(separator:"\n")
        model.lines=names.enumerated().map{i,name in
            let width=(name as NSString).size(withAttributes:[.font:NSFont.systemFont(ofSize:31)]).width
            return .init(text:name,boundingBox:.init(x:52.0/720,y:Double(262-84*i)/360.0,width:width/720,height:38.0/360))
        }
        model.target="zh-CN"
        check(ReaderTranslation.detected(model.text)=="en" && model.sourceTranscript==model.text,"automatic source language detection")
        defaults.set("en",forKey:"loomAlternativeTarget")
        check(ReadingOptions.target("zh-CN",for:model.text,source:"zh-Hans",defaults:defaults)=="en","manual source drives fallback")
        let requests=ReaderTranslation.batches(Array(repeating:"Line",count:142)+["","  "])
        check(requests.map(\.count)==[64,64,14] && requests.last?.last?.clientIdentifier=="141","batched translation preserves ordinals")
        let test=ReaderTranslation(source:"en",target:"zh-CN",parts:["a","","z"])
        let ordered=try test.translated([("2","后\n行"),("0","前行")])
        check(ordered==["前行","","后 行"],"unordered translation responses and empty lines")
        do{_=try test.translated([("2","后")]);check(false,"missing translation must be rejected")}
        catch{check(true,"reject incomplete batch")}
        let request=ReaderTranslation(source:"en",target:"zh-CN",parts:names)
        model.translationJob=request
        model.received(["bad"],request:test)
        check(model.translation.isEmpty && model.translationJob != nil,"stale callback ignored")
        model.received(translations,request:request)
        check(model.translationJob==nil && model.translation==translations.joined(separator:"\n") && model.translatedImage?.loomPixelSize==image.loomPixelSize,"source-aligned translation composition")
        guard let output=model.translatedImage,let cg=output.loomCG else{throw StudioError("没有生成译图")}
        try save("translated-note.png",output.loomPNG)
        let pixel=NSBitmapImageRep(cgImage:cg)
        var bright=0
        for y in 60..<98{for x in 53..<250{if let c=pixel.colorAt(x:x,y:y)?.usingColorSpace(.sRGB),c.greenComponent>0.8{bright+=1}}}
        check(bright>90 && (pixel.colorAt(x:259,y:90)?.usingColorSpace(.sRGB)?.greenComponent ?? 1)<0.2,"dark source produces legible text on matched background")
        check(model.translatedBoxes.count==3 && model.translatedBoxes[1].width<model.lines[1].boundingBox.width*0.8,"translation selection follows actual typeset width")
        let sample=pixel.colorAt(x:223,y:75)?.usingColorSpace(.sRGB)
        let base=pixel.colorAt(x:5,y:5)?.usingColorSpace(.sRGB)
        check(abs((sample?.blueComponent ?? 0)-(base?.blueComponent ?? 1))<0.01,"flat source background preserved")
        model.translationView = .combined
        model.selectInTranslation((model.sourceTranscript as NSString).range(of:"release"),target:false,text:model.sourceTranscript)
        check(model.translatedFocus.chosen=="release" && !model.showTranslated && model.translatedFocus.boxes.count==1,"source selection switches original highlight")
        model.selectInTranslation((model.translation as NSString).range(of:"版本说明"),target:true,text:model.translation)
        check(model.translatedFocus.chosen=="版本说明" && model.showTranslated && model.translatedFocus.boxes.count==1,"translation selection switches image highlight")
        try await render(ReadingPanel(model:model),size:.init(width:978,height:640),name:"translate-combined")
        model.translationView = .comparison;model.imageLayout=0
        check(!model.verticalComparison,"landscape comparison side by side")
        try await render(ReadingPanel(model:model),size:.init(width:742,height:450),name:"translate-compare-dark")
        model.imageLayout=2
        check(model.verticalComparison,"vertical comparison override")
        model.imageLayout=0
        model.image=Loom.bitmap(.init(width:740,height:148)){r in image.draw(in:r)}!
        check(model.verticalComparison,"automatic vertical when wider than 3 to 1")
        model.image=image;model.translationView = .words
        try await render(ReadingPanel(model:model),size:.init(width:742,height:450),name:"translate-words")
        model.translation="调整行数";model.rebuildComparison()
        check(model.translatedImage==nil,"avoid incorrect placement when edited line count differs")
        let probe=await LanguageAvailability().status(from:.init(identifier:"en"),to:.init(identifier:"zh-Hans"))
        if #available(macOS 26.0,*),probe == .installed{
            let local=TranslationSession(installedSource:.init(identifier:"en"),target:.init(identifier:"zh-Hans"))
            let output=try await local.translations(from:ReaderTranslation.batches(names)[0])
            let translated=try request.translated(output.map{($0.clientIdentifier,$0.targetText)})
            check(translated.count==3 && translated[0] != names[0],"available system translation language packs")
        }else{
            print("EN-ZH language status",probe,"(system translation not invoked)")
            model.translation="";model.awaitingPacks=true;model.status="英语 → 简体中文 需要系统语言包，下载后可离线使用。"
            try await render(ReadingPanel(model:model),size:.init(width:742,height:450),name:"translate-packs")
        }
    }
}
#endif
