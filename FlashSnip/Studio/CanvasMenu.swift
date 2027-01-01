import AppKit

extension OverlayView {
    func studioMenu(at anchor:NSView?=nil,drawOnly:Bool=false)->NSMenu{
        let m=NSMenu(title:"FlashSnip");m.autoenablesItems=false
        func send(_ key:CaptureOutput,_ icon:String,_ label:String?=nil){
            m.loom(label ?? key.name,icon){[weak self] in self?.performOutput(key)}
        }
        if !drawOnly{
            send(.read(.text),"text.viewfinder","文字识别与校对")
            send(.copyText,"text.badge.checkmark")
            send(.read(.translate),"translate")
            send(.read(.table),"tablecells","表格识别 · Excel")
            send(.read(.document),"doc.richtext","文档识别 · Word")
            send(.read(.formula),"function","公式识别 · LaTeX")
            send(.read(.codes),"qrcode.viewfinder","二维码与条码")
            m.divider()
            send(.board,"rectangle.split.3x1")
            if !isEditorMode {send(.live,"macwindow")}
            send(.print,"printer")
            send(.quickSave,"square.and.arrow.down")
            m.divider()
        }
        if let a=detailLayer,a.linkStyle==nil,let title=a.tool.detailTitle{
            m.loom(title+"…  ⌥↩","slider.horizontal.3"){[weak self,weak a] in
                if let a{self?.openLayerOptions(a)}
            }
            m.divider()
        }
        m.loom("画笔橡皮擦  ⇧9","eraser",checked:markInput.mode == .penEraser){[weak self] in self?.arm(.penEraser)}
        m.loom("矩形橡皮擦","eraser.fill",checked:markInput.mode == .boxEraser){[weak self] in self?.arm(.boxEraser)}
        let links=m.branch("折线与曲线  ⇧2","point.topleft.down.to.point.bottomright.curvepath")
        for mode in LinkStyle.Mode.allCases {
            links.loom(mode.rawValue,checked:LinkStyle.current.mode==mode){[weak self] in
                var value=LinkStyle.current;value.mode=mode;LinkStyle.current=value;self?.arm(.links)
            }
        }
        links.divider()
        links.loom("起点箭头",checked:LinkStyle.current.startArrow){[weak self] in LinkStyle.current.startArrow.toggle();self?.arm(.links)}
        links.loom("终点箭头",checked:LinkStyle.current.endArrow){[weak self] in LinkStyle.current.endArrow.toggle();self?.arm(.links)}
        m.loom("文字水印…  ⇧−","textformat"){[weak self,weak anchor] in self?.openWatermark(anchor:anchor)}
        m.loom("自动马赛克  ⇧[","square.grid.3x3",checked:markInput.mode == .privacy){[weak self] in self?.arm(.privacy)}
        m.loom("智能擦除","wand.and.stars",checked:markInput.mode == .paint && markInput.paintMode == .erase){[weak self] in self?.beginPaint(.erase)}
        configureBrush(m.branch("马赛克与修补","paintbrush"))
        let privacy=m.branch("遮挡选项","eye.slash")
        configurePrivacy(privacy)
        privacy.divider()
        privacy.loom("遮挡所有文字"){[weak self] in self?.handleToolbarAction(.tool(.pixelate));self?.performRedactAllText()}
        privacy.loom("遮挡人脸"){[weak self] in self?.handleToolbarAction(.tool(.pixelate));self?.performRedactFaces()}
        privacy.loom("遮挡人物"){[weak self] in self?.handleToolbarAction(.tool(.pixelate));self?.performRedactPeople()}
        m.divider()
        let d=UserDefaults.standard
        m.loom("允许二次编辑",checked:!d.bool(forKey:"loomNoReedit")){d.set(!d.bool(forKey:"loomNoReedit"),forKey:"loomNoReedit")}
        m.loom("允许调整矩形擦除范围",checked:d.bool(forKey:"loomEditEraser")){d.set(!d.bool(forKey:"loomEditEraser"),forKey:"loomEditEraser")}
        m.loom("清除全部标注","trash",enabled:!annotations.isEmpty){[weak self] in self?.clearAllMarks()}
        if !isEditorMode && !drawOnly {
            m.divider()
            m.loom("保留鼠标指针",checked:assist.showingCursor){[weak self] in self?.assist.showingCursor.toggle();self?.needsDisplay=true}
            m.loom("操作提示  F1","keyboard"){[weak self] in self?.assist.help.toggle();self?.needsDisplay=true}
        }
        return m
    }
    func openStudioMenu(_ anchor:NSView?,drawOnly:Bool=false){
        let menu=studioMenu(at:anchor,drawOnly:drawOnly)
        if let anchor,anchor.window != nil{
            menu.popUp(positioning:nil,at:CGPoint(x:0,y:0),in:anchor)
        }else{
            let p=window.map{convert($0.mouseLocationOutsideOfEventStream,from:nil)} ?? CGPoint(x:visibleRect.midX,y:visibleRect.midY)
            menu.popUp(positioning:nil,at:p,in:self)
        }
    }
}
