#if DEBUG
import AppKit
import Carbon

extension LoomQA {
    /// Exercise real AppKit window controllers, their attached shadow windows,
    /// menu targets, and local event routing without registering global keys.
    static func testPinBehavior() async throws {
        let defaults=UserDefaults.standard
        let old=defaults.volatileDomain(forName:UserDefaults.argumentDomain)
        var prefs=old
        prefs["pinSelectable"]=false
        prefs["pinShadow"]=true
        prefs["pinLockClick"]=true
        prefs["pinMenuKeys"]=true
        prefs["pinAskDoubleClose"]=false
        prefs["pinAskClickClose"]=true
        prefs["pinAskClickDestroy"]=true
        prefs["pinAskKeyClose"]=true
        prefs["pinRetention"]=50
        prefs["pinDuplicate"]=3
        prefs["pinOpacity"]=1.0
        prefs[LocalKeys.dataKey]=try JSONEncoder().encode([String:KeyChord]())
        prefs[MouseBook.storage]=try JSONEncoder().encode([String:MouseBinding]())
        defaults.setVolatileDomain(prefs,forName:UserDefaults.argumentDomain)
        LocalKeys.shared.reload()
        MouseBook.shared.reload()
        defer {
            defaults.setVolatileDomain(old,forName:UserDefaults.argumentDomain)
            LocalKeys.shared.reload()
            MouseBook.shared.reload()
        }
        let dir=root.appendingPathComponent(UUID().uuidString,isDirectory:true)
        defer{try? FileManager.default.removeItem(at:dir)}
        let lib=PinLibrary(location:dir)
        defer{lib.shutdown();for w in lib.activeWindows.values{w.tearDown()}}
        let frame=CGRect(x:130,y:120,width:350,height:143)
        let image=fixture()
        guard let pin=lib.add(PinPayload(image:image),at:frame),
              let blue=pin.panel.blueShadow,let surface=blue.contentView as? PinShadowView else{
            throw StudioError("没有生成蓝色贴图阴影")
        }
        func linked(_ w:PinWindowController)->Bool {
            guard let shade=w.panel.blueShadow else{return false}
            return shade.parent===w.panel && shade.frame==PinShadowView.frame(around:w.panel.frame) &&
                shade.isVisible && !shade.canBecomeKey && !shade.canBecomeMain && shade.ignoresMouseEvents &&
                !shade.hasShadow && !w.panel.hasShadow && shade.level==w.panel.level &&
                shade.alphaValue==w.panel.alphaValue && w.panel.childWindows?.count==1
        }
        func event(_ type:NSEvent.EventType,_ count:Int,_ point:CGPoint,_ mods:NSEvent.ModifierFlags=[])->NSEvent {
            NSEvent.mouseEvent(with:type,location:point,modifierFlags:mods,timestamp:ProcessInfo.processInfo.systemUptime,
                windowNumber:pin.panel.windowNumber,context:nil,eventNumber:2,clickCount:count,pressure:1)!
        }
        func click(_ p:CGPoint,_ count:Int) {
            pin.panel.sendEvent(event(.leftMouseDown,count,p))
            pin.panel.sendEvent(event(.leftMouseUp,count,p))
        }
        func press(_ key:Int,_ text:String,_ mods:NSEvent.ModifierFlags=[]){
            pin.panel.sendEvent(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:mods,
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:pin.panel.windowNumber,context:nil,
                characters:text,charactersIgnoringModifiers:text,isARepeat:false,keyCode:UInt16(key))!)
        }
        func pixels(_ view:NSView)throws ->NSBitmapImageRep{
            view.layoutSubtreeIfNeeded();view.displayIfNeeded()
            guard let rep=view.bitmapImageRepForCachingDisplay(in:view.bounds) else{throw StudioError("无法绘制贴图")}
            view.cacheDisplay(in:view.bounds,to:rep)
            return rep
        }
        func noButtons(_ view:NSView) -> Bool {
            if view is NSButton || view is NSSlider{return false}
            return view.subviews.allSatisfy(noButtons)
        }
        check(linked(pin),"独立蓝色外阴影随窗口显示、不接管点击或焦点")
        let bmp=try pixels(surface)
        let scale=CGFloat(bmp.pixelsWide)/surface.bounds.width
        let border=Int(PinShadowView.margin*scale)
        // cacheDisplay returns a display-profile bitmap (e.g. Display P3).
        // Convert the tagged bitmap, then inspect bytes in a known color space.
        guard let context=CGContext(data:nil,width:bmp.pixelsWide,height:bmp.pixelsHigh,
                    bitsPerComponent:8,bytesPerRow:bmp.pixelsWide*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,
                    bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue|CGBitmapInfo.byteOrder32Big.rawValue),
              let tagged=bmp.cgImage else{throw StudioError("无法读取阴影像素")}
        context.draw(tagged,in:CGRect(x:0,y:0,width:bmp.pixelsWide,height:bmp.pixelsHigh))
        func sample(_ x:Int,_ y:Int)->NSColor {
            let data=context.data!.assumingMemoryBound(to:UInt8.self)+y*context.bytesPerRow+x*4
            let a=CGFloat(data[3])
            guard a>0 else{return NSColor(srgbRed:0,green:0,blue:0,alpha:0)}
            return NSColor(srgbRed:CGFloat(data[0])/a,green:CGFloat(data[1])/a,blue:CGFloat(data[2])/a,alpha:a/255)
        }
        let cx=bmp.pixelsWide/2,cy=bmp.pixelsHigh/2
        let edges=[sample(border-1,cy),sample(bmp.pixelsWide-border,cy),
                   sample(cx,border-1),sample(cx,bmp.pixelsHigh-border)]
        check(edges.allSatisfy{$0.alphaComponent>0.98 && abs($0.blueComponent*255-247)<7 &&
              abs($0.greenComponent*255-133)<7 && abs($0.redComponent*255-4)<10},"四边均有清晰蓝色轮廓")
        let fade=[2,4,8,12].map{sample(border-Int(CGFloat($0)*scale),cy).alphaComponent}
        check(fade[0]>fade[1] && fade[1]>fade[2] && fade[2]>=fade[3] && fade[3]<0.07,
              "蓝色向外柔和衰减 "+fade.map{String(format:"%.3f",$0)}.joined(separator:" / "))
        check(sample(cx,cy).alphaComponent==0 && sample(border+1,cy).alphaComponent==0,"阴影中央完全透明，不污染内容")
        let before=try pixels(pin.canvas)
        let a=CGPoint(x:frame.width-16,y:frame.height-16)
        let b=CGPoint(x:frame.width-42,y:frame.height-16)
        let mid=CGPoint(x:frame.width/2,y:frame.height/2)
        var prompts=0
        pin.confirmClose={_,_,_ in prompts+=1;return false}
        for p in [a,b,mid] {
            pin.canvas.mouseMoved(with:event(.mouseMoved,1,p))
            click(p,1)
        }
        let after=try pixels(pin.canvas)
        check(before.representation(using:.png,properties:[:])==after.representation(using:.png,properties:[:]) &&
              noButtons(pin.canvas) && pin.ink==nil && prompts==0 && lib.activeWindows[pin.id]===pin,
              "悬停和单击无按钮，原右上角无隐藏热区")
        let snap=NSImage(size:pin.canvas.bounds.size);snap.addRepresentation(after)
        let shade=NSImage(size:surface.bounds.size);shade.addRepresentation(bmp)
        let proof=Loom.bitmap(CGSize(width:800,height:203),scale:2){r in
            for i in 0..<2 {
                NSColor(white:i==0 ? 0.985:0.11,alpha:1).setFill()
                CGRect(x:CGFloat(i*400),y:0,width:400,height:r.height).fill()
                let box=CGRect(origin:CGPoint(x:CGFloat(i*400+25),y:30),size:frame.size)
                shade.draw(in:PinShadowView.frame(around:box))
                snap.draw(in:box)
            }
        }
        try save("pin-edges.png",proof?.loomPNG)
        let original=pin.pinOutput.loomPNG
        var activeMenu:NSMenu?
        pin.panel.showContextMenu={menu,_,_ in activeMenu=menu}
        pin.panel.sendEvent(event(.rightMouseDown,1,a))
        pin.panel.sendEvent(event(.rightMouseUp,1,a))
        let menu=activeMenu
        activeMenu=nil
        pin.panel.sendEvent(event(.leftMouseDown,1,b,.control))
        pin.panel.sendEvent(event(.leftMouseUp,1,b,.control))
        check(activeMenu?.item(withTitle:"原位标注") != nil,"Control 点按也打开贴图右键菜单")
        activeMenu=nil
        check(["关闭贴图","原位标注","复制","保存图片…","锁定","鼠标穿透","取色与坐标","图像处理与缩放"].allSatisfy{menu?.item(withTitle:$0) != nil},"右键菜单覆盖原有操作并使用点击位置取色")
        func choose(_ menu:NSMenu?,_ title:String) -> Bool {
            guard let menu,let n=menu.items.firstIndex(where:{$0.title==title && $0.isEnabled}) else{return false}
            menu.performActionForItem(at:n);return true
        }
        check(choose(menu,"关闭贴图") && prompts==1,"菜单关闭有独立确认偏好")
        press(kVK_Escape,"\u{1b}")
        check(prompts==2,"按键关闭有独立确认偏好")
        check(choose(menu,"销毁贴图…") && prompts==3 && lib.activeWindows[pin.id]===pin,"销毁保持独立确认保护")
        prompts=0
        check(choose(menu,"原位标注") && pin.ink != nil && linked(pin),"进入标注无附加浮动工具栏")
        pin.panel.sendEvent(event(.rightMouseDown,1,mid))
        check(activeMenu?.item(withTitle:"完成标注") != nil && pin.ink != nil,"原位标注右键进入工具菜单")
        let inkMenu=activeMenu ?? NSMenu()
        activeMenu=nil
        let tools=inkMenu.item(withTitle:"标注工具")?.submenu
        check(choose(tools,"矩形") && pin.ink?.tool=="mark1" && choose(inkMenu,"放弃本次标注") && pin.ink==nil,
              "右键选择工具及退出标注")
        press(kVK_Space," ")
        check(pin.ink != nil && linked(pin),"普通贴图按空格进入无工具栏标注模式")
        press(kVK_ANSI_5,"5",.shift)
        check(pin.ink?.tool=="mark5","原位标注通过 Shift 5 切换铅笔")
        press(kVK_Escape,"\u{1b}")
        check(pin.ink==nil && prompts==0,"Esc 先退出标注模式")
        press(kVK_ANSI_Y,"y")
        check(!pin.record.shadow && pin.panel.blueShadow==nil && blue.parent==nil && !blue.isVisible &&
              pin.pinOutput.loomPNG==original,"Y 隐藏蓝色阴影，导出图像字节不变")
        press(kVK_ANSI_Y,"y")
        pin.zoom(1.35)
        let position=pin.panel.frame
        pin.setFrame(position.offsetBy(dx:32,dy:22))
        pin.toggleTop()
        check(linked(pin),"缩放、移动、置顶跟随且无阴影重复")
        let oldShade=pin.panel.blueShadow
        pin.setHidden(true)
        check(!pin.panel.isVisible && pin.panel.blueShadow==nil && oldShade?.isVisible==false,"隐藏时无残留阴影")
        pin.setHidden(false)
        pin.passThrough=true
        check(linked(pin) && noButtons(pin.canvas) && pin.panel.ignoresMouseEvents,"鼠标穿透无恢复按钮或工具条")
        lib.undoPass()
        check(!pin.panel.ignoresMouseEvents && linked(pin),"菜单栏可解除穿透")
        pin.toggleLock()
        click(mid,2)
        check(lib.activeWindows[pin.id]===pin && prompts==0,"锁定状态可阻止双击关闭")
        pin.toggleLock()
        pin.panel.sendEvent(event(.leftMouseDown,2,mid))
        pin.panel.sendEvent(event(.leftMouseDragged,2,.init(x:mid.x+25,y:mid.y)))
        pin.panel.sendEvent(event(.leftMouseUp,2,mid))
        check(lib.activeWindows[pin.id]===pin && prompts==0 && linked(pin),"双击后拖动不误关闭")
        let beforeClosing=pin.pinOutput.loomPNG
        let finalFrame=pin.panel.frame
        let finalShade=pin.panel.blueShadow
        click(mid,1);click(mid,2)
        let closed=lib.activeWindows.isEmpty && lib.current.first?.closed != nil && !pin.panel.isVisible
        check(prompts==0 && closed && pin.panel.blueShadow==nil && finalShade?.isVisible==false,"双击无确认直接关闭，窗口和阴影同步消失")
        if closed {
            lib.restoreLast()
            if let restored=lib.activeWindows[pin.id] {
                check(restored.panel.frame==finalFrame && restored.pinOutput.loomPNG==beforeClosing && linked(restored),"恢复操作完整还原贴图与蓝色边缘")
                lib.remove(pin.id,destroy:true,force:true)
            } else{check(false,"无法恢复上次关闭贴图")}
        }
        for kind:PinKind in [.color,.text,.formula,.files,.animation,.live] {
            let fixture=PinPayload(kind:kind,image:image,text:kind == .color ? "#0485F7":"example")
            guard let w=lib.add(fixture,at:frame) else{throw StudioError("没有建立类型贴图")}
            check(linked(w) && noButtons(w.canvas) && w.menu().item(withTitle:"关闭贴图") != nil,kind.rawValue+"贴图统一使用无按钮画布、蓝色边缘和右键菜单")
            lib.remove(w.id,destroy:true,force:true)
        }
        try await render(StudioPrefs(page:.global),size:CGSize(width:826,height:610),name:"global-keys")
    }
}
#endif
