#if DEBUG
import AppKit
import Carbon
import VisionKit

extension LoomQA {
    static func testMorePins() async throws {
        let d = UserDefaults.standard
        let previous = d.volatileDomain(forName: UserDefaults.argumentDomain)
        var prefs = previous
        prefs["pinSelectable"] = true
        prefs["pinMenuKeys"] = true
        prefs["pinDuplicate"] = 0
        prefs["pinReplaceMode"] = 0
        prefs["pinRetention"] = 50
        prefs["reopenPins"] = true
        prefs["pinAskClickClose"] = true
        prefs["pinAskDoubleClose"] = false
        prefs[LocalKeys.dataKey] = try JSONEncoder().encode(["lock": KeyChord(kVK_ANSI_K,optionKey)])
        d.setVolatileDomain(prefs, forName: UserDefaults.argumentDomain)
        LocalKeys.shared.reload()
        defer { d.setVolatileDomain(previous, forName: UserDefaults.argumentDomain); LocalKeys.shared.reload() }
        let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let lib = PinLibrary(location: directory)
        let image = fixture()
        let raw = PinPayload(image: image)
        guard let original = lib.add(raw), let duplicate = lib.add(raw) else { throw StudioError("创建相同贴图") }
        check(original === duplicate && lib.activeWindows.count == 1, "相同图像去重并激活原窗口")
        let keyItem = original.menu().items.first { $0.identifier?.rawValue == "pin.action.lock" }
        check(keyItem?.keyEquivalent == "k" && keyItem?.keyEquivalentModifierMask == .option, "右键菜单反映自定义锁定键")
        prefs["pinMenuKeys"] = false
        d.setVolatileDomain(prefs, forName: UserDefaults.argumentDomain)
        check(original.menu().items.allSatisfy { $0.keyEquivalent.isEmpty }, "可隐藏贴图菜单按键")
        original.toggleTextSelection(automatic: true)
        original.selectAllPinText()
        if ImageAnalyzer.isSupported {
            for _ in 0..<50 {
                if original.resolvedText?.contains("Apple") == true || !original.selectionMode { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            check(original.resolvedText?.contains("Apple") == true, "图像贴图原位识别并选择文字")
        }
        original.cancelSelection()
        let rawText = "FlashSnip 文字贴图\n可选择、缩放和复制\n保留格式 12:45"
        guard let note = await PinPayload.fromText(rawText, forceText: true) else { throw StudioError("文字贴图") }
        let id = original.id
        original.replaceFromInput(note)
        check(original.content.kind == .text && lib.current.filter { $0.closed != nil && $0.kind == .image }.count == 1, "替换前保留可恢复的原图")
        original.resetZoom()
        original.toggleTextSelection(automatic: true)
        original.selectAllPinText()
        check(original.resolvedText == rawText, "文字贴图全选")
        check(original.overText(.init(x: 14, y: 14)), "文字贴图命中")
        check(!original.textNeedsScrolling, "三行文字完整显示，无需滚动")
        try snapshot(original.canvas, named: "pin-notesmall")
        original.zoom(1.5)
        check(original.resolvedText == rawText && original.automaticSelection, "缩放不丢失选中文字")
        let size = original.canvas.bounds.size
        let target = CGPoint(x: size.width - 42, y: size.height - 16)
        func event(_ type: NSEvent.EventType, _ p: CGPoint, _ count:Int=1) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: original.panel.windowNumber, context: nil, eventNumber: 1, clickCount: count, pressure: 1)!
        }
        original.canvas.mouseMoved(with: event(.mouseMoved, target))
        try await Task.sleep(for: .milliseconds(120))
        original.canvas.mouseMoved(with: event(.mouseMoved, target))
        check(!original.textNeedsScrolling, "放大后保持短文本行高和边距")
        try snapshot(original.canvas, named: "pin-note")
        let layers=original.canvas.subviews.compactMap{$0 as? PinHUD}
        check(layers.count==1 && layers[0].hitTest(target)==nil,"文字层上方仅保留不可点击的状态绘制")
        var prompts=0
        original.confirmClose={_,_,_ in prompts+=1;return false}
        let close=CGPoint(x:original.canvas.bounds.maxX-15,y:original.canvas.bounds.maxY-16)
        for point in [target,close] {
            if original.canvas.handlePointer(event(.leftMouseDown, point)){
                _=original.canvas.handlePointer(event(.leftMouseUp, point))
            }
        }
        check(prompts==0 && original.ink==nil && original.selectionMode && lib.activeWindows[id] != nil,"文字贴图原关闭与铅笔位置没有按钮或点击热区")
        if let menu=original.canvas.menu(for:event(.rightMouseDown,target)),let index=menu.items.firstIndex(where:{$0.title=="原位标注"}){
            menu.performActionForItem(at:index)
        }
        check(original.ink != nil && !original.selectionMode,"文字贴图通过右键进入原位标注")
        original.ink?.discard()
        if !original.selectionMode {original.toggleTextSelection(automatic:true)}
        let body=CGPoint(x:28,y:28)
        check(original.overText(body),"双击位置位于自动选择文字层内")
        original.panel.sendEvent(event(.leftMouseDown,body,2))
        original.panel.sendEvent(event(.leftMouseUp,body,2))
        check(prompts==0 && lib.activeWindows.isEmpty,"自动文字选择区域双击可直接关闭")
        lib.restore(id)
        check(lib.activeWindows[id]?.content.text == rawText, "恢复替换后的文字贴图")
        lib.shutdown()
        for window in lib.activeWindows.values { window.tearDown() }
        let reopened = PinLibrary(location: directory)
        reopened.start()
        defer { reopened.shutdown(); for w in reopened.activeWindows.values { w.tearDown() } }
        check(reopened.activeWindows[id]?.content.text == rawText, "持久化后保留替换结果")
        if let old = reopened.current.first(where: { $0.kind == .image }) {
            reopened.restore(old.id)
            check(reopened.activeWindows[old.id]?.image.loomPixelSize == image.loomPixelSize, "持久化后原图可独立恢复")
        } else { check(false,"原图丢失") }
        let html = "<p><strong>FlashSnip</strong> · <em>选择文字</em></p>"
        let styled = PinText.attributed("FlashSnip · 选择文字", html: html)
        check(styled.string.contains("FlashSnip") && styled.string.contains("选择文字"), "富文本解析")
        let temporary = NSPasteboard.withUniqueName()
        defer { temporary.releaseGlobally() }
        temporary.setString(html + "<img src='https://example.invalid/unused'>", forType:.html)
        let web = await PinPayload.read(temporary)
        check(web?.text?.contains("选择文字")==true && web?.html?.contains("unused")==false, "仅 HTML 的剪贴板可贴出并过滤外部资源")
        temporary.clearContents()
        let formatted = NSAttributedString(string:"富文本 Rich text",attributes:[.font:NSFont.boldSystemFont(ofSize:18)])
        let rtf = try formatted.data(from:NSRange(location:0,length:formatted.length),documentAttributes:[.documentType:NSAttributedString.DocumentType.rtf])
        temporary.setData(rtf,forType:.rtf)
        let rich = await PinPayload.read(temporary)
        check(rich?.text==formatted.string && rich?.html?.contains("富文本")==true, "仅 RTF 的剪贴板支持保留文字和格式")
        let long = (0..<100).map { "第 \($0) 行，这是长文字贴图的测试内容，支持中英文及标点。" }.joined(separator:"\n")
        if let text = await PinPayload.fromText(long, forceText: true), let pin = reopened.add(text) {
            pin.toggleTextSelection(automatic: true)
            pin.selectAllPinText()
            check(pin.textNeedsScrolling && pin.panel.frame.width >= min(330, pin.image.size.width - 1), "长文保持可阅读字号和滚动视口")
            try snapshot(pin.canvas, named:"pin-note-long")
            check(pin.resolvedText == long && pin.panel.frame.height <= NSScreen.preferredVisibleFrame.height + 1, "超长文字贴图保持完整并适应屏幕")
        } else { check(false,"无法生成长文字贴图") }
        for tab in 0...4 {
            try await render(PinPreferences(tab: tab), size: CGSize(width: 660, height: 552), name: "pin-preferences-\(tab)")
        }
        try await render(StudioPrefs(page:.movies), size: CGSize(width: 826, height: 610), name: "record-settings")
    }
}
#endif
