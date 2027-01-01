#if DEBUG
import AppKit

extension LoomQA {
    static func testMasks()async throws{
        let img=fixture(),frame=CGRect(origin:.zero,size:img.size)
        let v=OverlayView(frame:frame);v.screenshotImage=img;v.captureSourceImage=img;v.applySelection(frame);v.annotations=[]
        let m=v.markInput.privacy,suite="local.pinloom.check."+UUID().uuidString
        m.settings=UserDefaults(suiteName:suite)!
        defer{m.settings.removePersistentDomain(forName:suite)}
        let a=PrivacyTargets.Item(frame:.init(x:40,y:126,width:76,height:30),token:"text:never-in-project@qa.example",sensitive:true)
        let b=PrivacyTargets.Item(frame:.init(x:40,y:84,width:76,height:30),token:a.token,sensitive:true)
        let c=PrivacyTargets.Item(frame:.init(x:250,y:126,width:142,height:30),token:"unrelated",sensitive:false)
        m.items=[a,b,c]
        func drag(_ x:CGFloat,_ y:CGFloat,_ u:CGFloat,_ w:CGFloat,_ keys:NSEvent.ModifierFlags=[]){m.mouseUp(v,start:.init(x:x,y:y),end:.init(x:u,y:w),modifiers:keys)}
        func click(){drag(75,140,75,140)}
        let own=Annotation(tool:.pixelate,startPoint:.init(x:30,y:75),endPoint:.init(x:130,y:169),color:.darkGray,strokeWidth:3)
        own.censorMode = .solid;own.bakePixelate();v.annotations=[own]
        check(!m.covered(v,a),"manual censor is not an automatic hit")
        click()
        check(v.annotations.count==3 && m.covered(v,a) && m.covered(v,b) && !m.covered(v,c),"click masks duplicate tokens only")
        click()
        check(v.annotations.count==1 && v.annotations.first===own,"reveal leaves overlapping freehand mask intact")
        drag(15,180,142,120)
        check(m.covered(v,a) && !m.covered(v,b),"sweep does not synchronize outside its box")
        click()
        check(v.annotations.count==1,"mixed duplicate group click removes only existing masks")
        drag(15,180,142,120);drag(15,180,400,119)
        check(m.covered(v,a) && m.covered(v,c) && !m.covered(v,b) && v.annotations.count==3,"mixed sweep adds missing targets only")
        drag(15,180,400,119)
        check(v.annotations.count==1,"covered sweep removes targets")
        drag(440,248,590,178)
        check(v.annotations.count==1,"empty sweep leaves the selection untouched")
        drag(440,248,590,178,.command)
        guard let id=v.annotations.last?.autoCover?.id else{throw StudioError("未创建手动遮挡")}
        check(v.annotations.count==2 && v.annotations.last?.autoCover?.source==nil && v.annotations.last?.boundingRect==CGRect(x:440,y:178,width:150,height:70),"command drag protects whole rectangle")
        drag(590,248,678,270)
        let larger=CGRect(x:440,y:178,width:238,height:92)
        check(v.annotations.last?.boundingRect==larger && v.annotations.last?.autoCover?.id==id,"corner resize maintains mask identity")
        v.undo();check(v.annotations.last?.boundingRect.width==150,"single undo restores mask range")
        v.redo();check(v.annotations.last?.boundingRect==larger,"single redo restores mask range")
        drag(500,203,500,203)
        check(v.annotations.count==1,"click removes supplemental box")
        v.undo();click()
        drag(37,140,2,139)
        check(v.annotations.first{$0.autoCover?.id==a.id}?.boundingRect.minX==2 && v.annotations.first{$0.autoCover?.id==b.id}?.boundingRect.minX==37,"resize affects one synchronized target")
        m.settings.set(8,forKey:"loomMaskExpansion");m.settings.set(32,forKey:"loomMaskBlock")
        m.updateStyle(v,resize:true)
        check(v.annotations.first{$0.autoCover?.id==a.id}?.boundingRect.minX==2 && v.annotations.first{$0.autoCover?.id==b.id}?.boundingRect.minX==32 && v.annotations.last?.autoCover?.strength==32,"padding skips hand-adjusted masks")
        m.settings.set(CensorMode.blur.rawValue,forKey:"loomMaskEffect");m.settings.set(7,forKey:"loomMaskBlur")
        m.updateStyle(v)
        check(v.annotations.dropFirst().allSatisfy{$0.censorMode == .blur && $0.autoCover?.strength==7} && v.annotations.first===own,"change all automatic masks to blur")
        v.undo();check(v.annotations.last?.autoCover?.strength==32 && v.annotations.last?.censorMode == .pixelate,"style undo preserves original intensity")
        v.redo()
        drag(688,130,690,210,.command)
        check(v.annotations.last?.censorMode == .solid && v.annotations.last?.color.alphaComponent==1,"thin private region is always opaque")
        m.settings.set(CensorMode.solid.rawValue,forKey:"loomMaskEffect");m.settings.set("#215BCC22",forKey:"loomMaskFill")
        m.updateStyle(v)
        check(v.annotations.dropFirst().allSatisfy{$0.censorMode == .solid && $0.color.alphaComponent==1} && v.annotations.first===own,"solid masks ignore alpha")
        guard let archive=AnnotationSerializer.encode(v.annotations),let restored=AnnotationSerializer.decode(archive,requireAll:true) else{throw StudioError("遮挡记录未能恢复")}
        check(restored.compactMap(\.autoCover)==v.annotations.compactMap(\.autoCover) && archive.range(of:Data(a.token.utf8))==nil,"archive retains region metadata without recognition token")
        v.annotations=restored;m.items=[]
        try save("mask.png",v.captureSelectedRegion()?.loomPNG)
        drag(512,201,512,201)
        check(v.annotations.count==restored.count-1 && !v.annotations.contains{$0.autoCover?.id==id},"restored supplemental masks can be toggled")
        m.items=[a,b,c];v.markInput.clear()
        check(v.markInput.privacy===m && m.items.count==3,"switching tools retains detection targets")
        m.settings.set(false,forKey:"loomSyncMasks");click()
        check(!m.covered(v,a) && m.covered(v,b),"disabled sync affects only current target")
        m.settings.set(true,forKey:"loomSyncMasks");m.settings.set(false,forKey:"loomAutoMask")
        v.markInput.mode = .privacy;v.annotations=[];m.start(v,force:true)
        for _ in 0..<180 where m.items.isEmpty {try await Task.sleep(for:.milliseconds(30))}
        check(!m.items.isEmpty && v.annotations.isEmpty,"Vision proposes regions with automatic masking disabled")
        if let candidate=m.items.first{
            m.apply(v,records:[candidate],obscure:true)
            m.start(v,force:true)
            for _ in 0..<180 where m.items.isEmpty {try await Task.sleep(for:.milliseconds(30))}
            check(m.items.contains{$0.id==candidate.id} && v.annotations.count==1,"re-detection matches previous regions")
        }
    }
}
#endif
