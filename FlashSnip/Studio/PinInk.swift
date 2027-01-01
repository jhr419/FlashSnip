import AppKit
import SwiftUI
import Vision
import Carbon

/// Use the editor's native image coordinates even when the pin is zoomed.
/// Tool changes use a context menu even on very small pins.
final class PinInkView:EditorView {
    override func rebuildToolbarLayout(){}
    override func updateResolutionBox(){}
    override func magnify(with event:NSEvent){}
    override func scrollWheel(with event:NSEvent){
        if markInput.roundBrush{super.scrollWheel(with:event)}
    }
}
final class PinInkSession:NSObject,OverlayViewDelegate {
    weak var owner:PinWindowController?
    let view=PinInkView(frame:.zero)
    let image:NSImage
    var tool="mark3"
    var color=Color.red
    var width:Double=3
    private var job:Task<Void,Never>?
    private var removed=false
    // A detached color well connects the context menu to the native picker.
    // It is never added to a pin's view hierarchy.
    private var paletteWell:NSColorWell?
    private var openedPicker=false
    private var background:NSImage?
    private var initialState:CaptureEditState?
    init(_ p:PinWindowController){
        owner=p
        let data=p.record.transform==PinTransform() ? p.content.editable:nil
        image=data?.rawImage ?? p.image
        initialState=data?.editState
        super.init()
        let rect=CGRect(origin:.zero,size:image.size)
        view.frame=p.canvas.bounds
        view.bounds=rect
        view.overlayDelegate=self
        view.beautifyEnabled=false
        view.screenshotImage=image
        view.preparePinImage(rect)
        view.setAnnotations(data?.annotations.map{$0.clone()} ?? [])
        view.autoresizingMask=[.width,.height]
        color=Color(nsColor:view.currentColor)
        p.canvas.addSubview(view)
        p.panel.makeKey()
        p.panel.makeFirstResponder(view)
    }
    func select(_ action:String){
        guard !removed else{return}
        let modes:[String:AnnotationTool]=["select":.select,"mark0":.highlight,"mark1":.rectangle,"mark3":.arrow,"mark4":.number,"mark5":.pencil,"mark6":.marker,"mark7":.pixelate,"mark8":.text,"loupe":.loupe,"ellipse":.ellipse,"line":.line,"fill":.filledRectangle,"ruler":.measure,"stamp":.stamp,"blur":.blur]
        defer{
            if !removed{view.window?.makeFirstResponder(view);view.needsDisplay=true}
        }
        if let selected=modes[action]{
            view.handleToolbarAction(.tool(selected))
        }else{
            switch action{
            case "mark2":view.arm(.links)
            case "mark9":view.arm(.penEraser)
            case "rectErase":view.arm(.boxEraser)
            case "smudge":view.beginPaint(.pixelate)
            case "soften":view.beginPaint(.blur)
            case "paintSolid":view.beginPaint(.solid)
            case "repair":view.beginPaint(.erase)
            case "privacy":view.arm(.privacy)
            case "water":view.openWatermark();return
            case "background":overlayViewDidRequestRemoveBackground();return
            case "undo":view.undo();return
            case "redo":view.redo();return
            case "clear":view.clearAllMarks();return
            case "reedit":UserDefaults.standard.set(!UserDefaults.standard.bool(forKey:"loomNoReedit"),forKey:"loomNoReedit");return
            case "expand":let target=owner;finish();target?.edit();return
            case "copy":if let img=snapshot(){ImageEncoder.copyToClipboard(img);owner?.hint("已复制")};return
            case "save":overlayViewDidRequestSaveAs();return
            case "quick":overlayViewDidRequestFileSave();return
            case "done","annotate":finish();return
            case "discard","exit","close":discard();return
            default:return
            }
        }
        tool=action
        width=view.markInput.roundBrush ? view.markInput.width:view.activeStrokeWidthForTool(view.currentTool)
    }
    func changeWidth(_ value:Double){
        width=value
        if view.markInput.roundBrush{view.markInput.width=value}
        else{view.setActiveStrokeWidth(value,for:view.currentTool)}
    }
    private func showColors(){
        guard !removed else{return}
        let well=paletteWell ?? NSColorWell(frame:.zero)
        let picker=NSColorPanel.shared
        if !well.isActive{openedPicker = !picker.isVisible}
        well.color=NSColor(color)
        well.target=self
        well.action=#selector(choseColor(_:))
        paletteWell=well
        well.activate(true)
        picker.orderFront(nil)
    }
    @objc private func choseColor(_ well:NSColorWell){
        if !removed{changeColor(Color(nsColor:well.color))}
    }
    func changeColor(_ value:Color){
        color=value;view.currentColor=NSColor(value)
        if let well=paletteWell,well.isActive,well.color != view.currentColor{well.color=view.currentColor}
        view.needsDisplay=true
    }
    func snapshot()->NSImage?{view.commitTextFieldIfNeeded();return view.captureSelectedRegion()}
    func finish(){
        guard !removed,let pin=owner else{return}
        if view.markInput.mode == .links && view.markInput.path.count>1{view.commitLinks()}
        guard let rendered=snapshot() else{pin.hint("无法保存此标注");return}
        let copied=view.annotations.map{$0.clone()}
        let state=CaptureAnnotationData(rawImage:background ?? image,annotations:copied,editState:initialState)
        let payload=PinPayload(image:rendered,editable:state,title:pin.record.title)
        let old=pin.panel.frame
        discard()
        pin.replace(payload)
        pin.setFrame(old)
    }
    func discard(){
        guard !removed else{return}
        removed=true;job?.cancel();job=nil
        if let well=paletteWell,well.isActive {
            well.deactivate()
            if openedPicker{NSColorPanel.shared.orderOut(nil)}
        }
        paletteWell=nil
        view.overlayDelegate=nil
        PopoverHelper.dismiss()
        view.removeFromSuperview()
        if let pin=owner{
            pin.ink=nil;pin.panel.makeFirstResponder(pin.canvas);pin.canvas.needsDisplay=true
        }
    }
    func overlayViewDidRequestRemoveBackground(){
        guard let source=image.loomCG else{return}
        job?.cancel();owner?.hint("正在提取主体…")
        job=Task{[weak self] in
            let result=await Task.detached(priority:.userInitiated){Self.cut(source)}.value
            guard let self,!Task.isCancelled,!removed else{return}
            guard let result else{owner?.hint("未找到可分离的主体");return}
            let output=NSImage(cgImage:result,size:image.size)
            background=output
            view.screenshotImage=output
            view.cachedCompositedImage=nil;view.needsDisplay=true
        }
    }
    nonisolated static func cut(_ image:CGImage)->CGImage?{
        let request=VNGenerateForegroundInstanceMaskRequest()
        let handler=VNImageRequestHandler(cgImage:image,options:[:])
        guard (try? handler.perform([request])) != nil,
              let item=request.results?.first,!item.allInstances.isEmpty,
              let mask=try? item.generateScaledMaskForImage(forInstances:item.allInstances,from:handler) else{return nil}
        let source=CIImage(cgImage:image)
        let out=source.applyingFilter("CIBlendWithMask",parameters:[kCIInputMaskImageKey:CIImage(cvPixelBuffer:mask),kCIInputBackgroundImageKey:CIImage(color:.clear).cropped(to:source.extent)])
        return CIContext().createCGImage(out,from:source.extent)
    }
    func overlayViewDidConfirm(){finish()}
    func overlayViewDidCancel(){discard()}
    func overlayViewDidRequestSave(){overlayViewDidRequestSaveAs()}
    func overlayViewDidRequestSaveAs(){if let output=snapshot(){ImageSaveService.showSavePanel(for:output)}}
    func overlayViewDidRequestFileSave(){if let output=snapshot(){ImageSaveService.saveToConfiguredFolder(output)}}
    func overlayViewDidRequestQuickSave(){overlayViewDidRequestFileSave()}
    func overlayViewDidRequestPin(){finish()}
    func overlayViewDidRequestOCR(){if let output=snapshot(){ReadingSession.open(output)}}
    func overlayViewDidRequestShare(anchorView:NSView?){
        if let output=snapshot(){NSSharingServicePicker(items:[output]).show(relativeTo:view.visibleRect,of:view,preferredEdge:.maxY)}
    }
    func overlayViewDidRequestDetach(){select("expand")}
    func overlayViewDidRequestAddCapture(){select("expand")}
    func overlayViewDidFinishSelection(_ rect:NSRect){}
    func overlayViewSelectionDidChange(_ rect:NSRect){}
    func overlayViewDidRequestUpload(){}
    func overlayViewDidRequestEnterRecordingMode(){}
    func overlayViewDidRequestStartRecording(rect:NSRect){}
    func overlayViewDidRequestStopRecording(){}
    func overlayViewDidRequestScrollCapture(rect:NSRect){}
    func overlayViewDidRequestStopScrollCapture(){}
    func overlayViewDidRequestCancelScrollCapture(){}
    func overlayViewDidRequestToggleAutoScroll(){}
    func overlayViewDidRequestAccessibilityPermission(){}
    func overlayViewDidRequestInputMonitoringPermission(){}
    func overlayViewDidBeginSelection(){}
    func overlayViewRemoteSelectionDidChange(_ rect:NSRect){}
    func overlayViewDidChangeSnapMode(){}
    func overlayViewRemoteSelectionDidFinish(_ rect:NSRect){}
}
extension PinInkSession {
    static let items=[("select","cursorarrow","选择"),("mark1","rectangle","矩形"),("ellipse","circle","椭圆"),("mark2","point.topleft.down.to.point.bottomright.curvepath","折线"),("mark3","arrow.up.right","箭头"),("mark4","1.circle","序号"),("mark5","pencil","铅笔"),("mark6","highlighter","荧光笔"),("mark7","rectangle.grid.3x2.fill","马赛克"),("mark8","character.textbox","文字"),("mark9","eraser","橡皮擦"),("mark0","lightbulb","聚光灯"),("loupe","plus.magnifyingglass","放大镜"),("privacy","eye.slash","自动马赛克"),("water","drop","水印")]
    static let extras=[("repair","wand.and.stars","智能擦除"),("smudge","rectangle.grid.3x2.fill","马赛克画笔"),("soften","aqi.medium","模糊画笔"),("paintSolid","paintbrush.fill","实色画笔"),("line","line.diagonal","直线"),("fill","rectangle.fill","实心矩形"),("rectErase","eraser.fill","矩形橡皮擦"),("blur","aqi.medium","模糊"),("ruler","ruler","测量"),("stamp","face.smiling","表情"),("background","person.crop.rectangle","移除背景"),("clear","trash","清空标注"),("save","square.and.arrow.down","另存为…"),("expand","arrow.up.left.and.arrow.down.right","打开完整编辑器…")]
    func menu() -> NSMenu {
        let result=NSMenu()
        result.autoenablesItems=false
        guard let pin=owner else{return result}
        func add(_ command:(String,String,String),to parent:NSMenu,shortcut:String?=nil){
            let (id,icon,title)=command
            let item=parent.loom(title,icon,checked:tool==id){ [weak self] in self?.select(id) }
            item.pinKey(shortcut ?? id,pin)
        }
        add(("done","checkmark","完成标注"),to:result,shortcut:"annotate")
        add(("discard","xmark","放弃本次标注"),to:result,shortcut:"exit")
        result.divider()
        let tools=result.branch("标注工具","pencil.tip")
        for item in Self.items { add(item,to:tools) }
        let extras=result.branch("更多工具","wand.and.stars")
        for item in Self.extras where !["save","clear","expand"].contains(item.0){add(item,to:extras)}
        if view.markInput.mode == .links && view.markInput.path.count > 1 {
            result.loom("完成折线","point.topleft.down.to.point.bottomright.curvepath"){[weak self] in self?.view.commitLinks()}
        }
        let active=PresetColorPalette.hex(NSColor(color)) ?? "FF0000"
        let palette=result.branch("颜色  #"+active,"paintpalette")
        for value in PresetColorPalette.colors {
            guard let code=PresetColorPalette.hex(value) else{continue}
            let item=palette.loom("#"+code,checked:code==active){[weak self] in self?.changeColor(Color(nsColor:value))}
            item.image=NSImage(size:CGSize(width:16,height:16),flipped:false){box in
                value.setFill();NSBezierPath(ovalIn:box.insetBy(dx:1,dy:1)).fill()
                NSColor.separatorColor.setStroke();NSBezierPath(ovalIn:box.insetBy(dx:1,dy:1)).stroke()
                return true
            }
        }
        palette.divider()
        if let pixel=pin.pinPixel(){
            palette.loom("取此处颜色  "+pixel.sample.hex,"eyedropper"){[weak self] in self?.changeColor(Color(nsColor:pixel.sample.color))}.pinKey("color",pin)
        }
        palette.loom("打开系统调色板…","paintpalette"){[weak self] in self?.showColors()}
        palette.loom("输入颜色值…","number"){[weak self] in
            guard let text=Loom.prompt("输入十六进制颜色或 RGB 值",initial:"#"+active) else{return}
            guard let value=PinColor(text) else{Loom.warn("请输入有效的颜色值。");return}
            self?.changeColor(Color(nsColor:value.color))
        }
        let maxWidth=view.markInput.roundBrush || tool=="loupe" ? 220:50
        let sizes=result.branch("线宽或笔刷大小  "+String(Int(width)),"lineweight")
        for n in [1,2,3,4,6,8,10,12,16,20,24,32,40,50,80,120,160,200,220] where n<=maxWidth{
            sizes.loom(String(n),checked:Double(n)==width){[weak self] in self?.changeWidth(Double(n))}
        }
        sizes.divider()
        sizes.loom("自定义…","slider.horizontal.3"){ [weak self] in
            guard let self,let raw=Loom.prompt("输入大小（1 至 "+String(maxWidth)+"）",initial:String(Int(width))) else{return}
            guard let value=Int(raw),(1...maxWidth).contains(value) else{Loom.warn("超出可用范围。");return}
            changeWidth(Double(value))
        }
        result.divider()
        add(("undo","arrow.uturn.backward","撤销"),to:result)
        add(("redo","arrow.uturn.forward","重做"),to:result)
        add(("clear","trash","清空标注"),to:result)
        result.loom("保留可再次编辑的标注",checked:!UserDefaults.standard.bool(forKey:"loomNoReedit")){[weak self] in self?.select("reedit")}.pinKey("reedit",pin)
        result.divider()
        add(("copy","doc.on.doc","复制图片"),to:result)
        add(("save","square.and.arrow.down","另存为…"),to:result)
        add(("quick","tray.and.arrow.down","快速保存"),to:result)
        add(("expand","arrow.up.left.and.arrow.down.right","打开完整编辑器…"),to:result)
        return result
    }
}

extension PinWindowController {
    func annotate(_ action:String="mark3"){
        if let ink{ink.select(action);return}
        guard !record.locked else{hint("已锁定");return}
        if thumbnailFrame != nil{toggleThumbnail()}
        if selectionMode{cancelSelection()}
        if animated != nil || live != nil{edit();return}
        let session=PinInkSession(self)
        ink=session;session.select(action)
    }
}
