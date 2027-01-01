import AppKit
import UniformTypeIdentifiers

extension PinWindowController {
    func menu(at location:CGPoint?=nil) -> NSMenu {
        if let ink {return ink.menu()}
        let menu=NSMenu()
        menu.autoenablesItems=false
        let selected = focusIDs
        let count=selected.count
        let label=count>1 ? "已选 \(count) 张贴图" : String(record.title.prefix(45))
        menu.loom(label,content.kind.icon,enabled:false) {}
        menu.divider()
        switch content.kind {
        case .color:
            if let c=PinColor(content.text ?? "") {
                let sub=menu.branch("复制颜色","eyedropper")
                for pair in c.formats { sub.loom(pair.0+"   "+pair.1) { Loom.paste(pair.1) } }
                menu.loom("修改颜色…","paintpalette") { [weak self] in
                    guard let self,let source=Loom.prompt("修改颜色",initial:c.hex),let value=PinColor(source), let image=value.render() else {return}
                    self.replace(PinPayload(kind:.color,image:image,text:source,title:value.hex))
                }
            }
        case .files:
            if content.paths.indices.contains(hoveredFile) {
                let path = content.paths[hoveredFile], u=URL(fileURLWithPath:path)
                menu.loom("打开 "+String(u.lastPathComponent.prefix(26)),"arrow.up.right.square") { NSWorkspace.shared.open(u) }
                menu.loom("在访达中显示","folder") { NSWorkspace.shared.activateFileViewerSelecting([u]) }
                menu.loom("复制此文件","doc") { [weak self] in self?.copyFiles([path]) }
                menu.loom("复制此文件路径","link"){ Loom.paste(path) }
                menu.loom("复制全部路径"){ [weak self] in if let self {Loom.paste(self.content.paths.joined(separator:"\n"))} }
                let sub=menu.branch("所有文件")
                for file in content.paths {
                    let url=URL(fileURLWithPath:file)
                    sub.loom(url.lastPathComponent){NSWorkspace.shared.activateFileViewerSelecting([url])}
                }
            }
        case .text,.formula:
            menu.loom(content.kind == .formula ? "复制 LaTeX 源码" : "复制纯文本","textformat") { [weak self] in Loom.paste(self?.content.text ?? "") }.pinKey("plain", self)
            if let html=content.html {
                menu.loom("复制 HTML","chevron.left.forwardslash.chevron.right") {Loom.paste(html,as:.html)}.pinKey("html", self)
                menu.loom("忽略文本格式",checked:usePlain){ [weak self] in self?.usePlain.toggle(); self?.applyFilters() }.pinKey("noFormat", self)
            }
            if content.kind == .formula {
                menu.loom("复制 MathML","function") { [weak self] in self?.withArt {Loom.paste($0.mathML)} }
                menu.loom("导出 SVG…","square.and.arrow.down") { [weak self] in self?.withArt{Loom.save(data:Data($0.svg.utf8),title:"公式",ext:"svg")} }
                menu.loom("打开 Word 副本…","doc.richtext"){ [weak self] in
                    self?.withArt{art in
                        let url=TmpScratchDirectory.makeURL(filename:"公式.docx")
                        do{
                            try OfficeArchive.document("",formula:art.mathML).write(to:url,options:.withoutOverwriting)
                            if !NSWorkspace.shared.open(url){throw StudioError("没有能打开 Word 文档的应用。")}
                        }catch{Loom.warn(error.localizedDescription)}
                    }
                }
                menu.loom("导出 Word 公式…","doc.richtext"){ [weak self] in self?.withArt{Loom.save(data:OfficeArchive.document("",formula:$0.mathML),title:"公式",ext:"docx")} }
            }
            menu.loom("编辑内容…","pencil") { [weak self] in
                guard let self else{return}
                PinNoteEditor.open(self.content.text ?? "",kind:self.content.kind){[weak self] payload in self?.replace(payload)}
            }
        case .animation:
            if let a=animated {
                menu.loom(a.paused ? "播放":"暂停",a.paused ? "play":"pause"){a.toggle()}.pinKey("play", self)
                let playback=menu.branch("播放控制","forward.frame")
                playback.loom("上一帧"){a.step(-1)}.pinKey("back", self)
                playback.loom("下一帧"){a.step(1)}.pinKey("step", self)
                playback.divider()
                for speed in [0.25,0.5,1.0,1.5,2,3,4] { playback.loom("\(speed)×",checked:a.speed==speed) {a.speed=speed} }
                menu.loom("另存动图…","square.and.arrow.down") { [weak self] in self?.saveMotion() }
                menu.loom("将当前帧转为图片","photo") { [weak self] in self?.freeze() }
            }
        case .live: menu.loom("转为静态贴图","photo"){ [weak self] in self?.freeze() }.pinKey("freeze", self)
        default: break
        }
        if content.kind != .image { menu.divider() }
        let closable = !record.locked || !PinOption.flag("pinLockClick")
        menu.loom("关闭贴图","xmark.circle",enabled:closable){ [weak self] in self?.requestClose() }.pinKey("close",self)
        menu.loom(content.kind == .files ? "复制所有文件":"复制","doc.on.doc"){ [weak self] in self?.copy() }.pinKey("copy", self)
        if content.kind != .image { menu.loom("复制为图片","photo.on.rectangle"){ [weak self] in if let self {ImageEncoder.copyToClipboard(self.pinOutput)} } }
        menu.loom("粘贴替换","doc.on.clipboard",enabled:!record.locked) { [weak self] in self?.replaceClipboard() }.pinKey("paste", self)
        menu.loom("保存图片…","square.and.arrow.down"){ [weak self] in self?.save() }.pinKey("save", self)
        menu.loom("快速保存", "tray.and.arrow.down") { [weak self] in self?.performKey("quick") }.pinKey("quick", self)
        menu.loom("原位标注","pencil.tip",enabled:!record.locked){[weak self] in self?.annotate()}.pinKey("annotate", self)
        menu.loom("完整编辑与裁剪…","pencil.tip.crop.circle",enabled:!record.locked) { [weak self] in self?.edit() }
        menu.loom("加入拼图","square.grid.2x2"){ [weak self] in self?.sendToBoard() }.pinKey("board", self)
        let recognition=menu.branch("识别与翻译","text.viewfinder")
        for mode in ReadingMode.allCases {
            let shortcut: [ReadingMode: String] = [.formula: "formula", .codes: "scan", .translate: "translate", .document: "document", .table: "table"]
            let entry = recognition.loom(mode.rawValue,mode.icon) { [weak self] in
                if let self { ReadingSession.open(self.pinOutput, mode,source:self) }
            }
            if let key = shortcut[mode] { entry.pinKey(key,self) }
        }
        recognition.divider()
        recognition.loom("提取并复制文字","doc.on.doc") { [weak self] in self?.performKey("text") }.pinKey("text",self)
        if content.kind == .image || content.kind == .text || content.kind == .formula {
            recognition.loom("全选文字","selection.pin.in.out"){ [weak self] in self?.selectAllPinText() }.pinKey(keyZones.contains(.text) ? "selectText":"selectReading",self)
        }
        if content.kind == .image {
            recognition.loom("复制已识别的文字","doc.plaintext",enabled:resolvedText?.isEmpty==false){[weak self] in self?.copyExistingText()}.pinKey("plain",self)
        }
        if let location,let info=pinPixel(at:location) {
            let point=PixelReadout.pair(info.pixel)
            let value=info.formatted.1
            let picker=menu.branch("取色与坐标","eyedropper")
            picker.loom("复制颜色  "+value,"paintpalette"){Loom.paste(value)}.pinKey("color",self)
            picker.loom("复制坐标  "+point,"scope"){Loom.paste(point)}.pinKey("point",self)
            picker.divider()
            for pair in info.sample.formats {picker.loom(pair.0+"   "+pair.1){Loom.paste(pair.1)}}
        }
        menu.loom("选择文字","selection.pin.in.out",checked:selectionMode) { [weak self] in self?.toggleTextSelection() }.pinKey(keyZones.contains(.text) ? "selectionText" : "selection", self)
        menu.divider()
        let view=menu.branch("图像处理与缩放","slider.horizontal.3")
        for (num,name) in ["重置处理","向右旋转","向左旋转","水平翻转","垂直翻转","灰度","反色","增加亮度","降低亮度"].enumerated() {
            view.loom(name){ [weak self] in self?.transform(num) }.pinKey((content.kind == .live ? "window" : "image") + String(num), self)
        }
        view.divider()
        view.loom("放大","plus.magnifyingglass",enabled:unlockedMove){ [weak self] in self?.wheel("scale",step:1) }.pinKey("wheelUp",self)
        view.loom("缩小","minus.magnifyingglass",enabled:unlockedMove){ [weak self] in self?.wheel("scale",step:-1) }.pinKey("wheelDown",self)
        view.loom("恢复大小与不透明度","arrow.counterclockwise",enabled:unlockedMove){ [weak self] in self?.switchScale() }
        view.loom("原始大小","arrow.up.left.and.arrow.down.right"){ [weak self] in self?.resetZoom() }
        view.loom("缩略图模式",checked:thumbnailFrame != nil){ [weak self] in self?.toggleThumbnail() }.pinKey("thumb", self)
        view.loom("蓝色边框与阴影",checked:record.shadow) { [weak self] in self?.toggleShadow() }.pinKey("shadow", self)
        view.loom("隐藏标注",checked:hideMarks,enabled:content.editable != nil){ [weak self] in self?.hideMarks.toggle() }.pinKey("hideMarks", self)
        view.loom("打印…","printer"){ [weak self] in if let self {Loom.printImage(self.pinOutput)} }.pinKey("print", self)
        let opacity=menu.branch("不透明度  \(Int((record.alpha*100).rounded()))%","circle.lefthalf.filled")
        for n in (1...10).reversed() {
            let value=Double(n)/10
            opacity.loom("\(n*10)%",checked:abs(record.alpha-value)<0.01){ [weak self] in self?.alpha(value) }
        }
        menu.loom("窗口置顶","pin",checked:record.pinned){ [weak self] in self?.toggleTop() }.pinKey("top", self)
        menu.loom("锁定","lock",checked:record.locked){ [weak self] in self?.toggleLock() }.pinKey("lock", self)
        menu.loom("鼠标穿透","cursorarrow.rays",checked:passThrough){[weak self] in self?.passThrough.toggle()}
        menu.divider()
        menu.loom("设置标题…","character.cursor.ibeam"){ [weak self] in self?.rename() }.pinKey("name", self)
        let groups=menu.branch("移到贴图组","folder")
        for g in library.index.groups {
            groups.loom(g.name,checked:g.id==record.group,enabled:g.id != record.group && content.kind != .live){[weak self] in self?.library.move(selected,to:g.id)}
        }
        groups.divider()
        groups.loom("新建贴图组…","folder.badge.plus",enabled:content.kind != .live){ [weak self] in self?.library.newGroup(moving:selected) }.pinKey("newGroup", self)
        if count>1 {
            let sub=menu.branch("对齐所选贴图","align.horizontal.left")
            for how in PinAlignment.allCases {sub.loom(how.rawValue){[weak self] in if let self {self.library.align(how,reference:self)}}}
        }
        menu.loom("全选可见贴图","square.on.square"){ [weak self] in self?.library.selectVisible() }.pinKey("selectPins", self)
        menu.loom("隐藏或显示其他贴图","eye"){ [weak self] in self?.library.toggleOthers() }.pinKey("others", self)
        menu.loom("隐藏所选贴图","eye.slash"){ [weak self] in if let self {for id in selected {self.library.activeWindows[id]?.setHidden(true)}} }.pinKey("hide", self)
        menu.divider()
        let manage=menu.branch("更多贴图操作","ellipsis.circle")
        manage.loom("切换到下一张贴图","rectangle.stack"){ [weak self] in self?.library.next() }.pinKey("next",self)
        manage.loom("复制并关闭","doc.on.doc",enabled:closable){[weak self] in
            self?.copy();self?.requestClose()
        }
        if library.visible.count>1 {
            let select=manage.branch("选择多张贴图","checkmark.circle")
            for (index,other) in library.visible.enumerated() {
                let title="\(index+1). "+String(other.record.title.prefix(42))
                select.loom(title,other.content.kind.icon,checked:library.selected.contains(other.id)){[weak self,weak other] in
                    guard let self,let other else{return}
                    library.select(other,extend:true)
                }
            }
            select.divider()
            select.loom("仅选择此贴图","rectangle"){ [weak self] in if let self{library.select(self)} }
        }
        let move=manage.branch("微移窗口","arrow.up.and.down.and.arrow.left.and.right")
        for (id,title) in [("up","向上"),("down","向下"),("left","向左"),("right","向右")] {
            move.loom(title,"arrow."+id,enabled:unlockedMove){[weak self] in self?.performKey("nudge."+id)}.pinKey("nudge."+id,self)
        }
        manage.loom("贴图偏好设置…","gearshape"){StudioPrefs.open(.pins)}.pinKey("prefs",self)
        menu.loom("销毁贴图…","trash",enabled:closable){ [weak self] in self?.requestClose(destroy:true) }.pinKey("destroy",self)
        return menu
    }
    private func withArt(_ handler: @escaping (FormulaArt)->Void) {
        if let art=content.art {handler(art);return}
        guard let text=content.text else {return}
        Task { do {let art=try await FormulaTypesetter.shared.render(text);content.art=art;handler(art)} catch {Loom.warn(error.localizedDescription)} }
    }
}
extension NSMenuItem {
    /// Resolve the live binding for this pin type. A custom animation binding,
    /// for example, takes precedence over a generic pin binding.
    func pinKey(_ id: String, _ pin: PinWindowController) {
        identifier = .init("pin.action." + id)
        keyEquivalent = ""
        keyEquivalentModifierMask = []
        guard KeySpec.index[id] != nil else {return}
        let keys = LocalKeys.shared
        let chord = keys.get(id)
        guard PinOption.flag("pinMenuKeys"), chord != .none,
              keys.lookup(chord, in: pin.keyZones)?.id == id else { return }
        if chord.code != KeyChord.standalone,
           let eq = HotkeyManager.menuEquivalent(UInt32(clamping: chord.code), UInt32(clamping: chord.mods)) {
            allowsAutomaticKeyEquivalentLocalization = false
            keyEquivalent = eq.key
            keyEquivalentModifierMask = eq.modifiers
        } else {
            title += "    " + chord.label
        }
    }
}
