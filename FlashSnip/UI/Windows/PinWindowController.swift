// FlashSnip • modified from macshot (GPL-3.0) on 2026-12-30. See NOTICE.md.
import Cocoa
import UniformTypeIdentifiers

/// Where a pin opens when it comes straight from a capture selection. Pins
/// from history, the clipboard, thumbnails and the editor have no on-screen
/// origin and always open centered.
enum PinPlacement: Int, CaseIterable {
    case screenCenter = 0
    case captureLocation = 1

    static let userDefaultsKey = "pinPlacement"

    static var current: PinPlacement {
        get {
            PinPlacement(rawValue: UserDefaults.standard.integer(forKey: userDefaultsKey)) ?? .screenCenter
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: userDefaultsKey)
        }
    }

    var title: String {
        switch self {
        case .screenCenter:
            return L("Center of screen")
        case .captureLocation:
            return L("Original capture position")
        }
    }
}

/// Where a pin's pixels came from on screen.
struct PinSource: Equatable {
    /// The captured region, in global AppKit screen coordinates.
    var rect: NSRect
    /// Where that region sits inside the pinned image when it is larger than
    /// the region (beautify). Nil centers the image on the region.
    var contentOrigin: NSPoint? = nil
}


import VisionKit
import ScreenCaptureKit
import ImageIO
import Carbon

@MainActor final class PinWindowController {
    private nonisolated static let maxScreenFraction: CGFloat = 0.8
    /// The pin's first window frame: centered on the preferred screen, or with
    /// `.captureLocation`, the captured content back over its region on the
    /// screen it came from.
    nonisolated static func initialFrame(
        imageSize size: NSSize,
        source: PinSource?,
        placement: PinPlacement,
        screenFrames: [NSRect],
        preferredVisibleFrame: NSRect
    ) -> NSRect {
        if placement == .captureLocation, let source, size.width > 0, size.height > 0,
           let frame = captureLocationFrame(imageSize: size, source: source, screenFrames: screenFrames) {
            return frame
        }

        // Center on screen, cap at 80% of screen size
        let screenFrame = preferredVisibleFrame
        let maxW = screenFrame.width * maxScreenFraction
        let maxH = screenFrame.height * maxScreenFraction
        let scale = min(1.0, min(maxW / size.width, maxH / size.height))
        let windowSize = NSSize(width: size.width * scale, height: size.height * scale)
        let origin = NSPoint(
            x: screenFrame.midX - windowSize.width / 2,
            y: screenFrame.midY - windowSize.height / 2
        )
        return NSRect(origin: origin, size: windowSize)
    }

    private nonisolated static func captureLocationFrame(imageSize size: NSSize, source: PinSource, screenFrames: [NSRect]) -> NSRect? {
        let rect = source.rect
        func area(_ screen: NSRect) -> CGFloat {
            let overlap = rect.intersection(screen)
            return overlap.width * overlap.height
        }
        // Like cross-screen stitching, a sliver under a point (pixel snapping
        // rounding past an edge) doesn't make a selection span that display.
        let overlapping = screenFrames.filter {
            let overlap = rect.intersection($0)
            return overlap.width >= 1 && overlap.height >= 1
        }
        // No overlap means the display it was captured from is gone.
        guard let screen = overlapping.max(by: { area($0) < area($1) }) else { return nil }

        // Align the content's center, not the image's, with the region's.
        let contentCenter = source.contentOrigin.map {
            NSPoint(x: $0.x + rect.width / 2, y: $0.y + rect.height / 2)
        } ?? NSPoint(x: size.width / 2, y: size.height / 2)

        func placed(scale: CGFloat) -> NSRect {
            NSRect(
                x: rect.midX - contentCenter.x * scale,
                y: rect.midY - contentCenter.y * scale,
                width: size.width * scale,
                height: size.height * scale
            )
        }

        // A selection spanning displays already lies exactly where it was
        // captured; fitting it onto one screen would move it.
        if overlapping.count > 1 {
            return placed(scale: 1)
        }

        // Same 80% cap as a centered pin; a larger capture shrinks around its
        // center. The clamp also absorbs pixel snapping past the screen edge.
        let maxW = screen.width * maxScreenFraction
        let maxH = screen.height * maxScreenFraction
        let scale = min(1.0, min(maxW / size.width, maxH / size.height))
        var frame = placed(scale: scale)
        frame.origin.x = min(max(frame.minX, screen.minX), screen.maxX - frame.width)
        frame.origin.y = min(max(frame.minY, screen.minY), screen.maxY - frame.height)
        return frame
    }

    var confirmClose=Loom.confirm
    let panel: PinPanel
    let canvas: PinCanvas
    var record: PinRecord
    var content: PinPayload
    unowned let library: PinLibrary
    var id: UUID { record.id }
    private(set) var image: NSImage
    var multiSelected = false { didSet { canvas.updateHUD() } }
    var passThrough = false {
        didSet {
            if passThrough{ink?.finish()}
            refreshPass()
            canvas.updateHUD()
            if passThrough{hint("鼠标穿透 · 可从菜单栏恢复")}
        }
    }
    var hideMarks = false { didSet { applyFilters() } }
    var usePlain = false
    var selectionMode = false
    private(set) var automaticSelection = false
    var ink:PinInkSession?
    var animated: MotionFrames?
    var live: WindowRelay?
    var thumbnailFrame: CGRect?
    var thumbnailSpan:CGSize?
    var previousScale:(CGFloat,CGFloat)?
    private var pendingSelectAll=false
    var thumbnailPoint = CGPoint(x:0.5,y:0.5)
    var hoveredFile = 0
    private var statusLabel: NSTextField?
    private var statusTimer: Timer?
    private var selectionTask: Task<Void,Never>?
    private var liveText: ImageAnalysisOverlayView?
    private var textView: NSTextView?
    private var plainView: NSScrollView?
    private var mediaActive = true
    var visibleSource: NSImage {
        if hideMarks, let original = content.editable?.rawImage { return original }
        if usePlain,let text=content.text,let image=PinText.render(text){return image}
        return content.image
    }
    init(record:PinRecord,content:PinPayload,library:PinLibrary) {
        self.record=record;self.content=content;self.library=library
        image = record.transform.render(content.image)
        panel = PinPanel(contentRect:record.frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        canvas = PinCanvas(frame:CGRect(origin:.zero,size:record.frame.size))
        panel.isOpaque = false;panel.backgroundColor = .clear;panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false; panel.isMovableByWindowBackground = false
        panel.collectionBehavior = PinOption.flag("pinEverySpace") ? [.canJoinAllSpaces,.fullScreenAuxiliary,.stationary,.ignoresCycle]:[.fullScreenAuxiliary,.stationary,.ignoresCycle]
        panel.acceptsMouseMovedEvents = true
        panel.contentView = canvas;canvas.owner = self;panel.owner = self
        panel.becomesKeyOnlyIfNeeded = true
        panel.makeFirstResponder(canvas)
        usePlain=content.kind == .text && !PinOption.flag("pinRichText")
        if usePlain{image=record.transform.render(visibleSource)}
        applyAppearance()
        if let data = content.animation {
            animated = MotionFrames(data:data)
            animated?.onChange = { [weak self] next in self?.displayFrame(next) }
        }
    }
    private func applyAppearance() {
        panel.title = record.title;panel.level = record.pinned ? .floating:.normal
        panel.hasShadow = false
        panel.alphaValue=passOpacity
        #if DEBUG
        if ProcessInfo.processInfo.environment["PINLOOM_QA_PATH"] != nil{panel.alphaValue=0}
        #endif
        panel.syncShadow()
        canvas.needsDisplay = true
    }
    func show() {
        if PinOption.flag("pinOnScreen"),!NSScreen.screens.contains(where:{ $0.visibleFrame.intersects(panel.frame) }) { panel.center();record.frame = panel.frame }
        panel.animationBehavior = .none
        #if DEBUG
        if ProcessInfo.processInfo.environment["PINLOOM_QA_PATH"] != nil { panel.alphaValue=0 }
        #endif
        panel.orderFrontRegardless()
        panel.syncShadow()
        if animated?.paused == false { animated?.schedule() }
        if passThrough{refreshPass()}
        startAutomaticSelection()
    }
    private func startAutomaticSelection() {
        if PinOption.flag("pinSelectable"){
            #if DEBUG
            if ProcessInfo.processInfo.environment["PINLOOM_QA_PATH"] != nil{return}
            #endif
            if (content.kind == .text || content.kind == .image && !PinOption.flag("pinAlphaPass", false)) && record.transform == PinTransform() && !selectionMode && ink==nil && !passThrough && thumbnailFrame==nil {
                if content.kind == .text || image.loomPixelSize.width*image.loomPixelSize.height<=16_000_000{toggleTextSelection(automatic:true)}
            }
        }
    }
    func setHidden(_ value:Bool) {
        if value{ink?.finish()}
        record.hidden = value
        if value {panel.removeShadow();panel.orderOut(nil);animated?.suspend()} else { show() }
        library.update(self)
    }
    func stopMedia() { animated?.suspend();live?.stop();mediaActive=false }
    func tearDown() {
        ink?.discard();stopMedia();statusTimer?.invalidate();cancelSelection()
        panel.removeShadow()
        panel.orderOut(nil);panel.close()
    }
    func displayFrame(_ frame:NSImage) {
        guard mediaActive else { return }
        content.image = frame
        image = record.transform.render(frame)
        canvas.needsDisplay = true
    }
    func freeze() {
        stopMedia();live=nil;animated=nil
        replace(PinPayload(image:image,title:record.title))
        hint("已转为图片贴图")
    }
    func setFrame(_ new: CGRect, save:Bool = true) {
        var f = new
        guard f.width>0,f.height>0, f.width.isFinite,f.height.isFinite else {return}
        let desktop = NSScreen.screens.reduce(CGRect.null){$0.union($1.frame)}
        if PinOption.flag("pinOnScreen") && !desktop.isNull && !NSScreen.screens.contains(where:{ $0.visibleFrame.insetBy(dx:6,dy:6).intersects(f) }) {
            let area = panel.screen?.visibleFrame ?? NSScreen.preferredVisibleFrame
            f.origin.x = min(max(f.minX,area.minX-f.width+22),area.maxX-22)
            f.origin.y = min(max(f.minY,area.minY-f.height+22),area.maxY-22)
        }
        let resizing = panel.frame.size != f.size
        panel.setFrame(f,display:true)
        panel.blueShadow?.match(panel)
        if resizing, selectionMode {
            layoutSelectedText()
            canvas.updateHUD()
        }
        if thumbnailFrame == nil { record.frame = panel.frame }
        else if let sf = thumbnailFrame { thumbnailFrame?.origin = CGPoint(x:f.minX,y:f.maxY-sf.height) }
        if save { library.update(self) }
    }
    func zoom(_ factor:CGFloat, anchor:CGPoint? = nil) {
        guard unlockedMove else {lockedHint();return}
        if thumbnailFrame != nil { toggleThumbnail() }
        let old = panel.frame, source = image.size
        guard source.width > 0, source.height > 0 else { return }
        let ratio = max(min(0.1,22/max(source.width,source.height)),min(min(20,16384/max(source.width,source.height)),old.width*factor/source.width))
        let point = anchor ?? CGPoint(x:0,y:old.height)
        var s = CGSize(width:source.width*ratio,height:source.height*ratio)
        if content.kind == .text && selectionMode {
            s.height = min(s.height,(panel.screen?.visibleFrame ?? NSScreen.preferredVisibleFrame).height * 0.8)
        }
        let x = old.minX + point.x * (1-s.width/old.width), y = old.minY + point.y * (1-s.height/old.height)
        setFrame(CGRect(origin:.init(x:x,y:y),size:s))
        hint("\(Int((ratio*100).rounded()))%")
    }
    func resetZoom() {
        if thumbnailFrame != nil { toggleThumbnail() }
        zoom(image.size.width/max(1,panel.frame.width))
    }
    func toggleThumbnail() {
        if let original = thumbnailFrame {
            thumbnailFrame=nil;thumbnailSpan=nil;setFrame(original)
        } else {
            if selectionMode { cancelSelection() }
            let current = panel.frame
            let p = canvas.convert(panel.mouseLocationOutsideOfEventStream, from:nil)
            thumbnailPoint = canvas.bounds.contains(p) ? CGPoint(x:p.x/current.width,y:p.y/current.height) : CGPoint(x:0.5,y:0.5)
            thumbnailFrame = current
            let w = min(116,current.width),h = min(116,current.height)
            thumbnailSpan=CGSize(width:w*image.size.width/max(1,current.width),height:h*image.size.height/max(1,current.height))
            setFrame(.init(x:current.minX,y:current.maxY-h,width:w,height:h))
        }
        canvas.needsDisplay=true
    }
    func updateMousePass() {
        if passThrough || NSApp.isHidden { return }
        guard UserDefaults.standard.bool(forKey:"pinAlphaPass"),ink==nil,!selectionMode,thumbnailFrame == nil else {
            if panel.ignoresMouseEvents { panel.ignoresMouseEvents = false }
            return
        }
        let p = panel.mouseLocationOutsideOfEventStream
        guard canvas.bounds.insetBy(dx:6,dy:6).contains(p), let cg=image.loomCG else {panel.ignoresMouseEvents=false;return}
        let x = floor(p.x/canvas.bounds.width * CGFloat(cg.width))
        let y = floor((1-p.y/canvas.bounds.height) * CGFloat(cg.height))
        if let tiny = cg.cropping(to:CGRect(x:x,y:y,width:1,height:1)) {
            let sample = NSBitmapImageRep(cgImage:tiny).colorAt(x:0,y:0)
            panel.ignoresMouseEvents = (sample?.alphaComponent ?? 1) < 0.06
        }
    }
    func hint(_ title:String) {
        statusTimer?.invalidate();statusLabel?.removeFromSuperview()
        let label = NSTextField(labelWithString:title)
        label.font = .systemFont(ofSize:12,weight:.semibold)
        label.textColor = .white;label.wantsLayer = true
        label.layer?.backgroundColor = NSColor(white:0.08,alpha:0.82).cgColor
        label.layer?.cornerRadius = 6
        label.alignment = .center;label.lineBreakMode = .byTruncatingTail
        let w = min(max(2,canvas.bounds.width-8),label.intrinsicContentSize.width+20)
        label.frame = NSRect(x:canvas.bounds.midX-w/2,y:max(2,canvas.bounds.midY-10),width:w,height:20)
        canvas.addSubview(label);statusLabel = label
        statusTimer = Timer.scheduledTimer(withTimeInterval:1.2,repeats:false){ [weak label] _ in MainActor.assumeIsolated {label?.removeFromSuperview()} }
    }
    func alpha(_ value:CGFloat) {
        record.alpha = min(1,max(0.1,value));applyAppearance();library.update(self);hint("不透明度 \(Int((100*record.alpha).rounded()))%")
    }
    func toggleLock() {
        record.locked.toggle()
        hint(record.locked ? "已锁定 · " + LocalKeys.shared.label("lock") + " 解锁" : "已解锁")
        canvas.updateHUD();library.update(self)
    }
    func toggleTop() { record.pinned.toggle();applyAppearance();library.update(self);hint(record.pinned ? "窗口置顶" : "已取消置顶") }
    func toggleShadow() { record.shadow.toggle();applyAppearance();library.update(self) }
    func rename() {
        if let title=Loom.prompt("设置贴图标题",initial:record.title){record.title=title;record.customTitle=true;panel.title=title;canvas.updateHUD();library.update(self)}
    }
    func transform(_ key:Int) {
        if thumbnailFrame != nil { toggleThumbnail() }
        switch key {
        case 1,2: record.transform.turns = (record.transform.turns + (key==1 ? 1 : 3))%4
        case 3: record.transform.horizontal.toggle()
        case 4: record.transform.vertical.toggle()
        case 5: record.transform.gray.toggle()
        case 6: record.transform.invert.toggle()
        case 7: record.transform.brightness = min(1,record.transform.brightness+0.1)
        case 8: record.transform.brightness = max(-1,record.transform.brightness-0.1)
        case 0: record.transform=PinTransform();hideMarks=false;alpha(UserDefaults.standard.object(forKey:"pinOpacity") as? Double ?? 1)
        default: return
        }
        applyFilters();library.update(self)
    }
    func applyFilters() {
        let reselect = automaticSelection
        if selectionMode { cancelSelection() }
        if thumbnailFrame != nil{toggleThumbnail()}
        let ratio = panel.frame.width/max(1,image.size.width)
        image = record.transform.render(visibleSource)
        let f = panel.frame
        let size = CGSize(width:image.size.width*ratio,height:image.size.height*ratio)
        setFrame(CGRect(x:f.midX-size.width/2,y:f.midY-size.height/2,width:size.width,height:size.height))
        canvas.needsDisplay = true
        if reselect { startAutomaticSelection() }
    }
    func replaceFromInput(_ payload:PinPayload,fromDrop:Bool=false) {
        guard !record.locked || fromDrop && canAcceptDrag else{lockedHint();return}
        let policy=UserDefaults.standard.integer(forKey:"pinReplaceMode")
        if policy==1{library.add(payload);return}
        if policy==0{library.archiveReplacement(self)}
        replace(payload,ignoreLock:fromDrop && canAcceptDrag)
    }
    func replace(_ payload:PinPayload,ignoreLock:Bool=false) {
        guard ignoreLock || !record.locked else {hint("已锁定");return}
        if thumbnailFrame != nil { toggleThumbnail() }
        cancelSelection();stopMedia();animated=nil;live=nil;mediaActive=true
        content=payload;record.kind=payload.kind;record.text=payload.text;record.html=payload.html;record.paths=payload.paths
        record.pointSize=payload.image.size;record.hasLayers=payload.editable != nil;record.transform=PinTransform()
        if !payload.title.isEmpty && record.customTitle != true{record.title=payload.title}
        let old = panel.frame
        usePlain = payload.kind == .text && !PinOption.flag("pinRichText")
        image = usePlain ? visibleSource : payload.image
        if hideMarks { hideMarks = false }
        let area = panel.screen?.visibleFrame ?? NSScreen.preferredVisibleFrame
        let ratio = min(old.width/image.size.width,0.9*area.height/image.size.height)
        let replacement = payload.kind == .text && PinOption.flag("pinSelectable")
            ? PinText.viewport(for:image.size,on:area)
            : CGSize(width:image.size.width*ratio,height:image.size.height*ratio)
        setFrame(CGRect(origin:.init(x:old.minX,y:old.maxY-replacement.height),size:replacement))
        if let data=payload.animation { animated = MotionFrames(data:data);animated?.onChange = { [weak self] in self?.displayFrame($0) };animated?.schedule() }
        library.update(self,rewrite:true);canvas.needsDisplay=true
        startAutomaticSelection()
    }
    func replaceClipboard() {
        guard !record.locked else {hint("已锁定");return}
        Task { [weak self] in
            guard let p = await PinPayload.read() else { self?.hint("无法读取剪贴板"); return }
            self?.replaceFromInput(p)
        }
    }
    func edit(_ tool: AnnotationTool? = nil) {
        guard !record.locked else {hint("已锁定");return}
        let data = record.transform == PinTransform() ? content.editable:nil
        DetachedEditorWindowController.open(image:data?.rawImage ?? image,tool:tool,annotations:data?.annotations ?? [],
            disableBeautify:true,editState:data?.editState,hooks:.init(onSaved:{ [weak self] updated,info,_ in
                self?.replace(PinPayload(image:updated,editable:info))
            }))
    }
    func readPinText(){
        let part=liveText?.selectedText
        let hasSelection=part?.isEmpty==false
        let showPanel=PinOption.flag(hasSelection ? "loomReviewSelected":"loomReviewAll")
        if hasSelection,let part{
            if showPanel{ReadingSession.open(pinOutput,.text,cached:.init(text:part,qrCodes:[]),source:self,excerpt:true)}
            else{Loom.paste(ReadingOptions().apply(part));hint("已复制选中文字")}
        }else if showPanel{ReadingSession.open(pinOutput,.text,source:self)}
        else{CaptureOutput.copyText.deliver(image:pinOutput)}
    }
    var resolvedText:String?{
        if let v=liveText,!v.selectedText.isEmpty{return v.selectedText}
        if let field=textView,field.selectedRange().length>0{return (field.string as NSString).substring(with:field.selectedRange())}
        return content.text ?? liveText?.text
    }
    func selectAllPinText(){
        if !selectionMode{toggleTextSelection()}
        if let field=textView{field.selectAll(nil);return}
        guard let v=liveText else{return}
        let text=v.text
        if text.isEmpty{pendingSelectAll=true;return}
        v.selectedRanges=[text.startIndex..<text.endIndex]
        pendingSelectAll=false
    }
    func overText(_ point:CGPoint)->Bool {
        if let liveText{return liveText.hasText(at:liveText.convert(point,from:canvas))}
        if let field=textView,let layout=field.layoutManager,let container=field.textContainer{
            layout.ensureLayout(for: container)
            let r=layout.usedRect(for:container).offsetBy(dx:field.textContainerOrigin.x,dy:field.textContainerOrigin.y)
            return r.contains(field.convert(point,from:canvas))
        }
        return false
    }
    var textNeedsScrolling: Bool {
        guard let field = textView, let clip = plainView?.contentView else { return false }
        return field.bounds.height > clip.bounds.height + 1
    }
    private func layoutSelectedText() {
        guard let field = textView, let scroll = plainView, image.size.width > 0 else { return }
        let ratio = max(0.10, min(20, canvas.bounds.width / image.size.width))
        let priorScroll = scroll.contentView.bounds.origin.y
        scroll.minMagnification = 0.10
        scroll.maxMagnification = 20
        if abs(scroll.magnification - ratio) > 0.001 { scroll.setMagnification(ratio, centeredAt: .zero) }
        let width = max(10, image.size.width)
        field.minSize = CGSize(width: 0, height: max(1, canvas.bounds.height / ratio))
        field.setFrameSize(CGSize(width: width, height: field.frame.height))
        field.textContainer?.containerSize = CGSize(width: max(10, width - PinText.inset * 2), height: .greatestFiniteMagnitude)
        if let container = field.textContainer, let layout = field.layoutManager {
            layout.ensureLayout(for: container)
            let height = max(field.minSize.height, ceil(layout.usedRect(for: container).maxY) + PinText.inset * 2)
            field.setFrameSize(CGSize(width: width, height: height))
            scroll.contentView.scroll(to: CGPoint(x: 0, y: min(max(0, priorScroll), max(0, height - field.minSize.height))))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }
    func toggleTextSelection(automatic:Bool=false) {
        if selectionMode { cancelSelection();return }
        if thumbnailFrame != nil && !PinOption.flag("pinThumbText",false) {toggleThumbnail()}
        selectionMode = true
        automaticSelection = automatic
        canvas.needsDisplay = true
        if thumbnailFrame==nil,let text = content.text, content.kind == .text || content.kind == .formula {
            let scroll = NSScrollView(frame:canvas.bounds)
            scroll.scrollerStyle = .overlay;scroll.autohidesScrollers=true
            scroll.hasVerticalScroller=true;scroll.autoresizingMask=[.width,.height]
            let textField = NSTextView(frame:canvas.bounds)
            let rich=usePlain ? nil:content.html
            let value=PinText.attributed(text,html:rich)
            textField.textStorage?.setAttributedString(value)
            textField.backgroundColor=rich==nil ? PinText.background:.white
            textField.textContainerInset = CGSize(width:PinText.inset,height:PinText.inset)
            textField.textContainer?.lineFragmentPadding=0
            textField.minSize = .init(width:0,height:canvas.bounds.height)
            textField.maxSize = .init(width:CGFloat.greatestFiniteMagnitude,height:CGFloat.greatestFiniteMagnitude)
            textField.isEditable=false;textField.isSelectable=true
            textField.isVerticallyResizable=true
            textField.autoresizingMask=[.width]
            textField.textContainer?.widthTracksTextView = true
            scroll.documentView=textField;canvas.addSubview(scroll)
            plainView=scroll;textView=textField
            layoutSelectedText()
            textField.scrollRangeToVisible(NSRange(location: 0, length: 0))
            canvas.updateHUD()
            if !automatic{panel.makeFirstResponder(textField)}
            return
        }
        let active=thumbnailFrame == nil ? image:pinOutput
        guard ImageAnalyzer.isSupported, let cg = active.loomCG else {
            selectionMode=false;automaticSelection=false;if !automatic{ReadingSession.open(active)};return
        }
        let display = NSImageView(frame:canvas.bounds);display.image = active;display.imageScaling = .scaleAxesIndependently
        display.autoresizingMask=[.width,.height];display.identifier = .init("pin.analysis")
        let overlay = ImageAnalysisOverlayView(frame:canvas.bounds)
        overlay.autoresizingMask=[.width,.height];overlay.trackingImageView=display; overlay.preferredInteractionTypes = [.textSelection]
        overlay.setSupplementaryInterfaceHidden(true,animated:false)
        canvas.addSubview(display);canvas.addSubview(overlay)
        liveText=overlay;canvas.updateHUD();if !automatic{hint("正在识别…")}
        selectionTask = Task { [weak self,weak overlay] in
            do {
                let analysis = try await ImageAnalyzer().analyze(cg,orientation:.up,configuration:.init([.text]))
                guard !Task.isCancelled, let self, self.selectionMode else { return }
                if analysis.hasResults(for:.text) {
                    overlay?.analysis=analysis;if !automatic{self.hint("拖选文字 · "+LocalKeys.shared.label("selection")+" 退出")}
                    if self.pendingSelectAll{self.selectAllPinText()}
                } else { self.cancelSelection();if !automatic{self.hint("没有可选文字")} }
            } catch { if !Task.isCancelled { self?.cancelSelection();if !automatic{self?.hint("文字识别失败")} } }
        }
    }
    func cancelSelection() {
        selectionTask?.cancel();selectionTask=nil
        liveText?.removeFromSuperview();liveText=nil
        plainView?.removeFromSuperview();plainView=nil;textView=nil
        canvas.subviews.filter{$0.identifier?.rawValue=="pin.analysis"}.forEach{$0.removeFromSuperview()}
        pendingSelectAll=false;selectionMode=false;automaticSelection=false;canvas.updateHUD();panel.makeFirstResponder(canvas)
    }
    func copy() {
        if let selected = liveText?.selectedText, !selected.isEmpty { Loom.paste(selected);return }
        if let tv=textView,tv.selectedRange().length>0 { tv.copy(nil);return }
        switch content.kind {
        case .text,.formula: Loom.paste(content.text ?? "")
        case .files: copyFiles(content.paths)
        case .animation:
            if let data=content.animation, let src=CGImageSourceCreateWithData(data as CFData,nil),let type=CGImageSourceGetType(src) as String? {
                let pb = NSPasteboard.general; pb.clearContents();pb.setData(data,forType:.init(type))
            } else { ImageEncoder.copyToClipboard(image) }
        default: ImageEncoder.copyToClipboard(pinOutput)
        }
        hint("已复制")
    }
    func copyFiles(_ paths:[String]) {
        let pb=NSPasteboard.general;pb.clearContents()
        pb.writeObjects(paths.map { NSURL(fileURLWithPath:$0) })
    }
    func save() { ImageSaveService.save(pinOutput,using:.askWhereToSave) }
    func saveMotion() {
        guard let d = content.animation, let src=CGImageSourceCreateWithData(d as CFData,nil),let type=CGImageSourceGetType(src) as String? else {return}
        Loom.save(data:d,title:"FlashSnip-动图",ext:UTType(type)?.preferredFilenameExtension ?? "gif")
    }
}
