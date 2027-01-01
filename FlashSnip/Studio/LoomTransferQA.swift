#if DEBUG
import AppKit
import SwiftUI
import Carbon

extension LoomQA {
    static func testTransfer() async throws {
        let domainA = "local.pinloom.transfer."+UUID().uuidString, domainB = "local.pinloom.transfer."+UUID().uuidString
        let a=UserDefaults(suiteName:domainA)!,b=UserDefaults(suiteName:domainB)!
        let dir=root.appendingPathComponent(UUID().uuidString,isDirectory:true)
        defer{
            a.removePersistentDomain(forName:domainA);b.removePersistentDomain(forName:domainB)
            try? FileManager.default.removeItem(at:dir)
        }
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        let one=PortableSettings(a,domain:domainA),two=PortableSettings(b,domain:domainB)
        let catalog=ScriptCatalog(at:dir.appendingPathComponent("local-actions.json"))
        try catalog.replaceAll([LocalAction(title:"测试动作",script:"42")])
        let action=LocalAction(title:"测试动作",script:"1 + 2",code:UInt32(kVK_ANSI_G),modifiers:UInt32(optionKey))
        let slot=StudioKey.captureArea, replaced=StudioKey.pinFromClipboard
        a.set(18,forKey:"pinZoomStep")
        a.set(0.83,forKey:"pinOpacity")
        a.set(["com.example.Editor"],forKey:"loomIgnoredApps")
        a.set(["arrow":"f"],forKey:"overlayToolShortcuts")
        a.set(true,forKey:"loomAutomaticCodes")
        a.set("light",forKey:"loomTheme")
        a.set(try JSONEncoder().encode(["menu":MouseBinding(1,cmdKey)]),forKey:MouseBook.storage)
        a.set(try JSONEncoder().encode(["lock":KeyChord(kVK_ANSI_A,optionKey)]),forKey:LocalKeys.dataKey)
        a.set(try JSONEncoder().encode([SizePreset(name:"自定",width:848,height:480)]),forKey:SizeShelf.key)
        a.set(try JSONEncoder().encode(OrbButton.defaults),forKey:"loomOrbTools")
        VideoLook.recordingDefault.remember(defaults:a)
        a.set(Int(replaced.defaultKeyCode),forKey:slot.keyCodeKey)
        a.set(Int(replaced.defaultModifiers),forKey:slot.modifiersKey)
        for blocked in ["pinRetention","loomArchiveRoot","filenameTemplate","recordMicAudio","recordKeystroke","keystrokeShowAll","recordSystemAudio","recordWebcam","loomRecentAreas","loomSecondCameraID","s3SecretAccessKey","launchAtLogin","urlSchemeEnabled","loomArchiveOverwrite"] {
            a.set("LEAVE-ON-DEVICE",forKey:blocked)
        }
        let clean=one.export()
        let bytes=try clean.encode()
        check(!String(decoding:bytes,as:UTF8.self).contains("LEAVE-ON-DEVICE") && clean.actions.isEmpty, "排除路径、内容、设备、权限、自动清理和动作")
        let file=one.export([action])
        let url=dir.appendingPathComponent("demo.pinloomconfig")
        try file.encode().write(to:url)
        let imported=try PreferenceFile.decode(PreferenceFile.read(at:url))
        check(imported==file && file.values.count==12 && file.actions.count==1,"配置序列化再读取 · \(file.values.count) 项")
        b.set(42,forKey:"pinZoomStep");b.set(12,forKey:"loomLensStep")
        b.set(try JSONEncoder().encode(["play":KeyChord.none]),forKey:LocalKeys.dataKey)
        b.set(true,forKey:"recordMicAudio")
        let original=two.snapshot()
        let desktop=PreferenceBridge(two)
        try desktop.importFile(imported,includeActions:false,catalog:catalog)
        check(catalog.actions.count==1 && b.bool(forKey:"recordMicAudio") && b.integer(forKey:"loomLensStep")==12 && b.integer(forKey:"pinZoomStep")==18,"局部导入保留缺省项目和原有动作")
        check(b.bool(forKey:replaced.disabledKey) && b.integer(forKey:slot.keyCodeKey)==Int(replaced.defaultKeyCode),"转交冲突的全局快捷键")
        let map=LocalKeys(b)
        check(map.get("play") == .none && map.get("lock")==KeyChord(kVK_ANSI_A,optionKey) && MouseBook(b).changes["menu"]?.mods==cmdKey,"逐项合并键鼠配置")
        try desktop.rollback(catalog)
        check(two.snapshot()==original && !b.bool(forKey:replaced.disabledKey),"撤销导入可完整恢复原快捷键与设置")
        try desktop.importFile(imported,includeActions:true,catalog:catalog)
        let injected=catalog.actions.last!
        check(catalog.actions.count==2 && injected.code==nil && injected.modifiers==nil && injected.title != action.title && injected.script==action.script,"同名动作重命名并去除执行快捷键")
        let reload=ScriptCatalog(at:catalog.file)
        check(reload.actions==catalog.actions && PreferenceBridge.newActions(imported.actions,excluding:reload.actions).isEmpty,"重载和重复导入动作去重")
        try desktop.rollback(catalog)
        check(catalog.actions.count==1 && two.snapshot()==original,"撤销新增动作")
        let invalid: [String:PortableValue]=[
            "loomArchiveRoot":.string("forbidden"),"pinFontSize":.integer(-1),"pinOpacity":.number(1.5),
            "loomIgnoredApps":.list(["/etc"]),"local.lock":.key(KeyChord(-1)),
            "mouse.menu":.mouse(MouseBinding(54)),"global.\(slot.rawValue)":.key(KeyChord(12)),
            "loomOrbTools":.data(try JSONEncoder().encode([OrbButton.defaults[0],OrbButton.defaults[0]])),
            "loomTheme":.string("invalid"),"pinZoomStep":.string("11")
        ]
        check(invalid.allSatisfy{ k,v in
            (try? PreferenceFile.decode(PreferenceFile(values:[k:v],actions:[]).encode()))==nil
        },"非法键、非法类型、超范围值与重复标识均拒绝")
        let pa=PreferenceBridge(one)
        pa.choose(dir);desktop.choose(dir)
        defer{pa.choose(nil);desktop.choose(nil)}
        await pa.sync();await desktop.sync()
        check(pa.issue.isEmpty && desktop.issue.isEmpty && b.integer(forKey:"pinZoomStep")==18 && a.integer(forKey:"loomLensStep")==0,"首次同步合并两端设置 · \(pa.issue) \(desktop.issue)")
        b.set(13,forKey:"loomLensStep");a.set(23,forKey:"pinZoomStep")
        await desktop.sync();await pa.sync();await desktop.sync()
        check(b.integer(forKey:"pinZoomStep")==23 && a.integer(forKey:"loomLensStep")==13,"不同电脑各自更改的条目双向同步")
        let syncURL=dir.appendingPathComponent(PreferenceSync.fileName)
        let remote=try PreferenceSync.read(PreferenceFile.read(at:syncURL))
        check(remote.entries["loomIgnoredApps"]==nil && remote.entries["local.lock"]==nil && remote.entries["global.\(slot.rawValue)"]==nil,"自动同步排除程序名单、脚本和按键")
        a.removeObject(forKey:"pinZoomStep");await pa.sync();await desktop.sync()
        check(b.object(forKey:"pinZoomStep")==nil,"同步可传递恢复默认操作")
        let bad=Data("corrupt".utf8)
        try bad.write(to:syncURL,options:.atomic)
        await desktop.sync()
        check(!desktop.issue.isEmpty && (try? Data(contentsOf:syncURL))==bad,"损坏的共享文件不被覆盖")
        try await render(StudioPrefs(page:.transfer),size:.init(width:826,height:610),name:"transfer")
        try await render(TransferPreview(file:file,source:"FlashSnip.pinloomconfig",bridge:desktop,catalog:catalog,close:{}).background(Color(nsColor:.windowBackgroundColor)),size:.init(width:496,height:500),name:"transfer-preview-dark")
    }
}
#endif

#if DEBUG
extension LoomQA {
    static func testTheme() async throws {
        let d=UserDefaults.standard
        let previous=d.volatileDomain(forName:UserDefaults.argumentDomain)
        var options=previous
        defer {d.setVolatileDomain(previous,forName:UserDefaults.argumentDomain)}
        try await render(StudioPrefs(page:.appearance).modifier(StudioSkin()),size:.init(width:826,height:610),name:"appearance")
        options["loomBorderWidth"]=10;options["loomAnchorStyle"]=1;options["loomToolbarSize"]=2
        options["loomCustomStroke"]=true;options["loomStrokeColor"]="#E53757"
        options["loomPassColor"]="#06A43780";options["loomLockColor"]="#FF7800"
        options["loomMaskColor"]="#0B183570";options["loomAccent"]="#8257D7"
        options["loomAnimateFrame"]=false;options["loomUIFont"]="Helvetica Neue"
        d.setVolatileDomain(options,forName:UserDefaults.argumentDomain)
        check(LoomTheme.handles==4 && LoomTheme.code(LoomTheme.stroke)=="#E53757" && LoomTheme.code(LoomTheme.pass)=="#06A43780" && LoomTheme.code(ToolbarLayout.accentColor)=="#8257D7","自定义选框、锚点、透明度与主题色")
        check(ToolbarButtonView.size==38,"工具栏采用大号按钮")
        try await render(StudioPrefs(page:.appearance).modifier(StudioSkin()),size:.init(width:826,height:610),name:"appearance-dark")
        let source=overlayFixture(),r=CGRect(origin:.zero,size:source.size)
        let window=NSWindow(contentRect:r,styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false
        let view=OverlayView(frame:r)
        window.contentView=view;window.setFrameOrigin(CGPoint(x:-12000,y:-8000));window.alphaValue=0
        window.animationBehavior = .none;window.orderBack(nil);defer{window.orderOut(nil);window.close()}
        view.screenshotImage=source;view.captureSourceImage=source
        let large=CGRect(x:180,y:166,width:900,height:536)
        let small=CGRect(x:220,y:205,width:750,height:424)
        view.hoveredSnapRect=large;view.hoveredSnapRect=small
        check(!view.hoverTransition.isRunning && view.hoverTransition.display(small)==small,"禁用动画时直接切换预选框")
        view.applySelection(small)
        try await Task.sleep(for:.milliseconds(200))
        try renderOverlay(view,name:"theme-large")
        let before=view.captureSelectedRegion()!.loomPNG
        options["loomBorderWidth"]=0;options["loomAnchorStyle"]=2
        d.setVolatileDomain(options,forName:UserDefaults.argumentDomain)
        check(LoomTheme.handles==0 && LoomTheme.width(view)==0,"隐藏边框和锚点")
        try renderOverlay(view,name:"theme-clear")
        check(view.captureSelectedRegion()?.loomPNG==before && before != nil,"遮罩和选框不会写入截图")
        options["loomClassicSave"]=true
        d.setVolatileDomain(options,forName:UserDefaults.argumentDomain)
        let p=NSSavePanel()
        let classic=SaveOptions(try ImageEncoder.PreparedImage(source),panel:p);classic.attach()
        check(p.accessoryView==nil && classic.chosen==classic.source.format.rawValue,"经典保存面板使用默认编码格式")
        options["loomClassicSave"]=false
        d.setVolatileDomain(options,forName:UserDefaults.argumentDomain)
        let mod=SaveOptions(try ImageEncoder.PreparedImage(source),panel:p);mod.attach()
        check(p.accessoryView != nil,"标准保存窗口含预览")
        try await render(SaveAccessory(model:mod).background(Color(nsColor:.windowBackgroundColor)),size:.init(width:484,height:245),name:"modern-save")
    }
}
#endif
