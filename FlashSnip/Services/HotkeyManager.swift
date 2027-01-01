// FlashSnip • modified from macshot (GPL-3.0) on 2026-12-30. See NOTICE.md.
import Cocoa
import Carbon
import os.log

private let hotkeyLog = OSLog(subsystem: "local.pinloom.desktop", category: "hotkey-timing")

class HotkeyManager {

    static let shared = HotkeyManager()

    /// Named hotkey slots with UserDefaults keys and defaults.
    enum HotkeySlot: Int, CaseIterable {
        case captureArea = 1
        case captureFullScreen = 2
        case recordArea = 3
        case recordScreen = 4
        case historyOverlay = 5
        case captureOCR = 6
        case quickCapture = 7
        case scrollCapture = 8
        case openFromClipboard = 9
        case captureLastArea = 10
        case pinFromClipboard = 11
        case clearHistory = 12
        case recordGIF = 13
        case restorePin = 14
        case togglePins = 15
        case nextGroup = 16
        case closePins = 17
        case togglePass = 18
        case toggleOthers = 19
        case customArea = 20
        case pinSelection = 21
        case showBoard = 22
        case showLibrary = 23
        case showHome = 24
        case pauseKeys = 25
        case pinFinder = 26
        case pickColor = 27
        case lasso = 28
        case polygon = 29
        case windows = 30
        case captureFormula = 31
        case captureTable = 32
        case captureDoc = 33
        case captureTranslate = 34
        case captureLive = 35
        case showBall = 36


        var keyCodeKey: String {
            switch self {
            case .captureArea: return "hotkeyKeyCode"
            case .captureFullScreen: return "hotkeyFullScreenKeyCode"
            case .recordArea: return "hotkeyRecordKeyCode"
            case .recordScreen: return "hotkeyRecordFullScreenKeyCode"
            case .historyOverlay: return "hotkeyHistoryKeyCode"
            case .captureOCR: return "hotkeyOCRKeyCode"
            case .quickCapture: return "hotkeyQuickCaptureKeyCode"
            case .scrollCapture: return "hotkeyScrollCaptureKeyCode"
            case .openFromClipboard: return "hotkeyOpenClipboardKeyCode"
            case .captureLastArea: return "hotkeyCaptureLastAreaKeyCode"
            case .pinFromClipboard: return "hotkeyPinClipboardKeyCode"
            case .clearHistory: return "hotkeyClearHistoryKeyCode"
            case .recordGIF: return "hotkeyRecordGIFKeyCode"
            default: return "loomHotkey.\(rawValue).KeyCode"
            }
        }

        var modifiersKey: String {
            switch self {
            case .captureArea: return "hotkeyModifiers"
            case .captureFullScreen: return "hotkeyFullScreenModifiers"
            case .recordArea: return "hotkeyRecordModifiers"
            case .recordScreen: return "hotkeyRecordFullScreenModifiers"
            case .historyOverlay: return "hotkeyHistoryModifiers"
            case .captureOCR: return "hotkeyOCRModifiers"
            case .quickCapture: return "hotkeyQuickCaptureModifiers"
            case .scrollCapture: return "hotkeyScrollCaptureModifiers"
            case .openFromClipboard: return "hotkeyOpenClipboardModifiers"
            case .captureLastArea: return "hotkeyCaptureLastAreaModifiers"
            case .pinFromClipboard: return "hotkeyPinClipboardModifiers"
            case .clearHistory: return "hotkeyClearHistoryModifiers"
            case .recordGIF: return "hotkeyRecordGIFModifiers"
            default: return "loomHotkey.\(rawValue).Modifiers"
            }
        }

        var disabledKey: String {
            return "hotkeyDisabled_\(rawValue)"
        }

        var label: String {
            switch self {
            case .captureArea: return "截图"
            case .captureFullScreen: return "截取全屏"
            case .recordArea: return "录制区域"
            case .recordScreen: return "录制全屏"
            case .historyOverlay: return "截图历史"
            case .captureOCR: return "文字与条码识别"
            case .quickCapture: return "截图并复制"
            case .scrollCapture: return "长截图"
            case .openFromClipboard: return "编辑剪贴板图片"
            case .captureLastArea: return "截取上次区域"
            case .pinFromClipboard: return "剪贴板贴图"
            case .clearHistory: return "清空截图历史"
            case .recordGIF: return "录制动图"
            case .restorePin: return "恢复上次贴图"
            case .togglePins: return "隐藏或显示全部贴图"
            case .nextGroup: return "切换贴图组"
            case .closePins: return "关闭当前组的贴图"
            case .togglePass: return "鼠标穿透或恢复"
            case .toggleOthers: return "隐藏或显示其他贴图"
            case .customArea: return "自定义或延时截图"
            case .pinSelection: return "截图并贴图"
            case .showBoard: return "打开拼图"
            case .showLibrary: return "管理贴图组"
            case .showHome: return "打开 FlashSnip"
            case .pauseKeys: return "暂停或恢复其他快捷键"
            case .pinFinder: return "贴出 Finder 所选文件"
            case .pickColor: return "屏幕取色"
            case .lasso: return "自由选区截图"
            case .polygon: return "多边形截图"
            case .windows: return "多窗口截图"
            case .captureFormula: return "公式识别"
            case .captureTable: return "表格识别"
            case .captureDoc: return "文档识别"
            case .captureTranslate: return "截图翻译"
            case .captureLive: return "实时窗口贴图"
            case .showBall: return "显示或隐藏悬浮球"
            }
        }
        var defaultKeyCode: UInt32 {UInt32(ShortcutProfiles.pixpin[self]?.code ?? 0)}
        var defaultModifiers: UInt32 {UInt32(ShortcutProfiles.pixpin[self]?.mods ?? 0)}
    }

    private(set) var failedSlots=Set<HotkeySlot>()
    private(set) var userPaused=false
    private(set) var excluded=false
    func updateScope() {
        let skip=ProcessFilter.excludes(UserDefaults.standard.stringArray(forKey:"loomIgnoredApps") ?? [],app:NSWorkspace.shared.frontmostApplication)
        let paused=UserDefaults.standard.bool(forKey:"loomPauseKeys")
        guard paused != userPaused || skip != excluded else {return}
        userPaused=paused;excluded=skip
        GlobalSnip.shared.configure()
        if !isSuspended { resume() }
    }

    private var hotKeyRefs: [HotkeySlot: EventHotKeyRef] = [:]
    private var callbacks: [HotkeySlot: () -> Void] = [:]
    /// While Settings records a shortcut, re-registration (menu reorder,
    /// settings import) only stores callbacks; `resume()` arms them.
    private(set) var isSuspended = false
    private var eventHandlerRef: EventHandlerRef?

    private init() {}

    /// Register a callback for a hotkey slot. Reads keyCode/modifiers from UserDefaults.
    func register(slot: HotkeySlot, callback: @escaping () -> Void) {
        callbacks[slot] = callback

        // Unregister existing hotkey for this slot
        if let ref = hotKeyRefs[slot] {
            UnregisterEventHotKey(ref)
            hotKeyRefs[slot] = nil
        }

        failedSlots.remove(slot)
        guard !isSuspended, !excluded, (!userPaused || slot == .pauseKeys) else {return}
        let (keyCode, modifiers) = Self.readHotkey(for: slot)
        guard modifiers != 0 || Self.isFunctionKey(keyCode) else { return }  // no modifiers = disabled (unless function key)

        installEventHandler()
        var ref: EventHotKeyRef?
        let hotkeyID = EventHotKeyID(signature: OSType(0x504C_4D53), id: UInt32(slot.rawValue))

        let status = RegisterEventHotKey(
            keyCode, modifiers, hotkeyID,
            GetApplicationEventTarget(), 0, &ref
        )
        if status == noErr, let ref = ref {
            hotKeyRefs[slot] = ref
        } else { failedSlots.insert(slot) }
    }

    /// Retry only failed registrations after an app exits. Successful chords
    /// remain registered throughout, including during an active capture.
    func retryUnavailable() {
        guard !isSuspended,!userPaused,!excluded,!failedSlots.isEmpty else{return}
        let before=failedSlots
        for slot in before {
            if let callback=callbacks[slot] {register(slot:slot,callback:callback)}
        }
        if before != failedSlots {NotificationCenter.default.post(name:.loomChanged,object:nil)}
    }

    /// Register all hotkeys with their callbacks.
    func registerAll(captureArea: @escaping () -> Void, captureFullScreen: @escaping () -> Void, recordArea: @escaping () -> Void, recordScreen: @escaping () -> Void, historyOverlay: @escaping () -> Void, captureOCR: @escaping () -> Void, quickCapture: @escaping () -> Void, scrollCapture: @escaping () -> Void, openFromClipboard: @escaping () -> Void, captureLastArea: @escaping () -> Void, pinFromClipboard: @escaping () -> Void, clearHistory: @escaping () -> Void, recordGIF: @escaping () -> Void) {
        unregisterAll()
        Self.resolveDuplicateHotkeys()
        register(slot: .captureArea, callback: captureArea)
        register(slot: .captureFullScreen, callback: captureFullScreen)
        register(slot: .recordArea, callback: recordArea)
        register(slot: .recordScreen, callback: recordScreen)
        register(slot: .historyOverlay, callback: historyOverlay)
        register(slot: .captureOCR, callback: captureOCR)
        register(slot: .quickCapture, callback: quickCapture)
        register(slot: .scrollCapture, callback: scrollCapture)
        register(slot: .openFromClipboard, callback: openFromClipboard)
        register(slot: .captureLastArea, callback: captureLastArea)
        register(slot: .pinFromClipboard, callback: pinFromClipboard)
        register(slot: .clearHistory, callback: clearHistory)
        register(slot: .recordGIF, callback: recordGIF)
    }

    private var pauseKey:EventHotKeyRef?
    private var recordListener:Any?
    var isRecording=false{didSet{bindRecordingKey()}}
    private func unbindRecordingKey(){
        if let pauseKey{UnregisterEventHotKey(pauseKey);self.pauseKey=nil}
        if let recordListener{NSEvent.removeMonitor(recordListener);self.recordListener=nil}
    }
    func bindRecordingKey(){
        unbindRecordingKey()
        guard isRecording,!isSuspended,!userPaused,!excluded else{return}
        let key=LocalKeys.shared.get("pause")
        guard key != .none else{return}
        if key.code==KeyChord.standalone{
            var held=HeldModifier()
            recordListener=NSEvent.addGlobalMonitorForEvents(matching:[.flagsChanged,.keyDown,.leftMouseDown,.rightMouseDown]){event in
                if event.type == .flagsChanged{
                    if held.change(event.modifierFlags)==key{_=Loom.delegate?.scriptPause()}
                }else{held.cancel()}
            }
            return
        }
        installEventHandler()
        let tag=EventHotKeyID(signature:OSType(0x504C_4D53),id:9999)
        if RegisterEventHotKey(UInt32(key.code),UInt32(key.mods),tag,GetApplicationEventTarget(),0,&pauseKey) != noErr {
            Loom.warn("录屏暂停键被占用，可使用控制条暂停。")
        }
    }
    private var scriptKeys=[UInt32:(EventHotKeyRef,UUID)]()
    private func releaseScripts(){
        for entry in scriptKeys.values{UnregisterEventHotKey(entry.0)}
        scriptKeys.removeAll()
    }
    func bindScripts(){
        releaseScripts()
        bindRecordingKey()
        let catalog=ScriptCatalog.shared
        var failures=Set<UUID>()
        defer{if failures != catalog.conflicts {catalog.conflicts=failures}}
        guard !isSuspended,!excluded,!userPaused else{return}
        for (index,action) in catalog.actions.enumerated(){
            guard let code=action.code,let mods=action.modifiers,code<=127,mods != 0 || Self.isFunctionKey(code) else{continue}
            let tag=UInt32(index+10000)
            let key=EventHotKeyID(signature:OSType(0x504C_4D53),id:tag)
            installEventHandler()
            var ref:EventHotKeyRef?
            if RegisterEventHotKey(code,mods,key,GetApplicationEventTarget(),0,&ref)==noErr,let ref{
                scriptKeys[tag]=(ref,action.id)
            }else{failures.insert(action.id)}
        }
    }
    private func installEventHandler() {
        guard eventHandlerRef == nil else { return }
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()

        InstallEventHandler(
            GetEventDispatcherTarget(),
            { (_, event, userData) -> OSStatus in
                guard let userData = userData, let event = event else { return OSStatus(eventNotHandledErr) }
                let mgr = Unmanaged<HotkeyManager>.fromOpaque(userData).takeUnretainedValue()

                var hotkeyID = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                  nil, MemoryLayout<EventHotKeyID>.size, nil, &hotkeyID)

                guard hotkeyID.signature == OSType(0x504C_4D53) else{return OSStatus(eventNotHandledErr)}
                if hotkeyID.id==9999,mgr.pauseKey != nil{_=Loom.delegate?.scriptPause();return noErr}
                if let pair=mgr.scriptKeys[hotkeyID.id] {
                    if NSApp.modalWindow==nil,let item=ScriptCatalog.shared.item(pair.1){ScriptRunner.shared.launch(item.script)}
                    return noErr
                }
                if let slot = HotkeySlot(rawValue: Int(hotkeyID.id)), let callback = mgr.callbacks[slot] {
                    os_log("CARBON HANDLER ENTERED slot=%{public}d abs=%{public}.6f isMain=%{public}@",
                           log: hotkeyLog, type: .info,
                           slot.rawValue, CFAbsoluteTimeGetCurrent(),
                           Thread.isMainThread ? "YES" : "NO")
                    if NSApp.modalWindow != nil {
                        NSApp.stopModal()
                        NSApp.modalWindow?.close()
                    }
                    callback()
                    os_log("CARBON HANDLER RETURNED slot=%{public}d abs=%{public}.6f",
                           log: hotkeyLog, type: .info,
                           slot.rawValue, CFAbsoluteTimeGetCurrent())
                }
                return noErr
            },
            1, &eventType, selfPtr, &eventHandlerRef
        )
    }

    func unregisterAll() {
        for (_, ref) in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        releaseScripts()
        unbindRecordingKey()
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
    }

    /// Legacy — kept for backward compatibility.
    func unregister() { unregisterAll() }

    /// Stop every global hotkey without forgetting its callback. Carbon hotkeys
    /// are taken before any window sees the key, so while Settings records a
    /// shortcut they must be off, or pressing a bound chord fires its action
    /// instead of being recorded.
    func suspend() {
        isSuspended = true
        for (_, ref) in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        releaseScripts()
        unbindRecordingKey()
    }

    /// Re-register every slot that has a callback, from the stored bindings.
    func resume() {
        isSuspended = false
        releaseScripts()
        for (slot, callback) in callbacks {
            register(slot: slot, callback: callback)
        }
        bindScripts()
    }

    deinit { unregisterAll() }

    // MARK: - UserDefaults Helpers

    /// Read the stored (or default) keyCode and modifiers for a slot.
    static func readHotkey(for slot: HotkeySlot,defaults:UserDefaults = .standard) -> (keyCode: UInt32, modifiers: UInt32) {
        guard !defaults.bool(forKey:slot.disabledKey) else{return (0,0)}
        let code=UInt32(clamping:defaults.integer(forKey:slot.keyCodeKey))
        let mods=UInt32(clamping:defaults.integer(forKey:slot.modifiersKey))
        return (code,mods)==(0,0) ? (slot.defaultKeyCode,slot.defaultModifiers):(code,mods)
    }

    /// Bind `slot` to a chord, taking it away from any other slot that has it,
    /// including through its default. Two slots can't share a chord: the second
    /// registration fails and that slot silently does nothing. Returns the
    /// slots that lost the chord.
    @discardableResult
    static func assignHotkey(for slot: HotkeySlot, keyCode: UInt32, modifiers: UInt32) -> [HotkeySlot] {
        if keyCode==0 && modifiers==0 {
            disableHotkey(for:slot)
            return []
        }
        let displaced = HotkeySlot.allCases.filter { other in
            guard other != slot else { return false }
            let bound = readHotkey(for: other)
            return bound.keyCode == keyCode && bound.modifiers == modifiers
        }
        for other in displaced {
            disableHotkey(for: other)
        }
        saveHotkey(for: slot, keyCode: keyCode, modifiers: modifiers)
        return displaced
    }

    /// Preserve explicit user bindings when a newer release introduces a
    /// conflicting default. Resolve ties between two explicit settings in
    /// registration order, just as for a previously imported configuration.
    static func resolveDuplicateHotkeys(defaults:UserDefaults = .standard) {
        let explicit=HotkeySlot.allCases.filter{
            defaults.integer(forKey:$0.modifiersKey) != 0 || defaults.integer(forKey:$0.keyCodeKey) != 0
        }
        let manual=Set(explicit)
        var taken=Set<KeyChord>()
        for slot in explicit+HotkeySlot.allCases.filter({!manual.contains($0)}) {
            let bound=readHotkey(for:slot,defaults:defaults)
            guard bound.modifiers != 0 || isFunctionKey(bound.keyCode) else{continue}
            if !taken.insert(KeyChord(Int(bound.keyCode),Int(bound.modifiers))).inserted {
                defaults.set(true,forKey:slot.disabledKey)
            }
        }
    }

    /// Save a hotkey to UserDefaults.
    static func saveHotkey(for slot: HotkeySlot, keyCode: UInt32, modifiers: UInt32) {
        UserDefaults.standard.set(Int(keyCode), forKey: slot.keyCodeKey)
        UserDefaults.standard.set(Int(modifiers), forKey: slot.modifiersKey)
        UserDefaults.standard.removeObject(forKey: slot.disabledKey)
    }

    /// Explicitly disable a hotkey slot.
    static func disableHotkey(for slot: HotkeySlot) {
        UserDefaults.standard.set(true, forKey: slot.disabledKey)
    }

    /// Display string for a slot's current hotkey.
    static func displayString(for slot: HotkeySlot) -> String {
        let (keyCode, modifiers) = readHotkey(for: slot)
        if keyCode == 0 && modifiers == 0 { return L("None") }
        return modifierString(from: modifiers) + keyString(from: keyCode)
    }

    /// Returns true if the keyCode is a function key (F1–F20), safe to use without modifiers.
    static func isFunctionKey(_ keyCode: UInt32) -> Bool {
        let functionKeyCodes: Set<UInt32> = [
            UInt32(kVK_F1), UInt32(kVK_F2), UInt32(kVK_F3), UInt32(kVK_F4),
            UInt32(kVK_F5), UInt32(kVK_F6), UInt32(kVK_F7), UInt32(kVK_F8),
            UInt32(kVK_F9), UInt32(kVK_F10), UInt32(kVK_F11), UInt32(kVK_F12),
            UInt32(kVK_F13), UInt32(kVK_F14), UInt32(kVK_F15), UInt32(kVK_F16),
            UInt32(kVK_F17), UInt32(kVK_F18), UInt32(kVK_F19), UInt32(kVK_F20),
        ]
        return functionKeyCodes.contains(keyCode)
    }

    // MARK: - String Helpers

    static func modifierString(from carbonModifiers: UInt32) -> String {
        var parts: [String] = []
        if carbonModifiers & UInt32(controlKey) != 0 { parts.append("\u{2303}") }
        if carbonModifiers & UInt32(optionKey) != 0 { parts.append("\u{2325}") }
        if carbonModifiers & UInt32(shiftKey) != 0 { parts.append("\u{21E7}") }
        if carbonModifiers & UInt32(cmdKey) != 0 { parts.append("\u{2318}") }
        return parts.joined()
    }

    /// Chinese input methods report full-width punctuation even for physical
    /// shortcut keys. Show the printed keycap in menus and in the recorder.
    private static func keycap(_ raw:String,code:UInt32)->String{
        switch (Int(code),raw) {
        case (kVK_ANSI_Grave,_):return "\u{60}"
        case (kVK_ANSI_LeftBracket,"【"),(kVK_ANSI_LeftBracket,"［"):return "["
        case (kVK_ANSI_RightBracket,"】"),(kVK_ANSI_RightBracket,"］"):return "]"
        case (kVK_ANSI_Comma,"，"):return ","
        case (kVK_ANSI_Period,"。"),(kVK_ANSI_Period,"．"):return "."
        case (kVK_ANSI_Minus,"－"):return "-"
        case (kVK_ANSI_Equal,"＝"):return "="
        default:return raw
        }
    }

    static func keyString(from keyCode: UInt32) -> String {
        // Non-character keys have fixed, layout-independent names.
        let specialKeyMap: [UInt32: String] = [
            UInt32(kVK_F1): "F1", UInt32(kVK_F2): "F2", UInt32(kVK_F3): "F3",
            UInt32(kVK_F4): "F4", UInt32(kVK_F5): "F5", UInt32(kVK_F6): "F6",
            UInt32(kVK_F7): "F7", UInt32(kVK_F8): "F8", UInt32(kVK_F9): "F9",
            UInt32(kVK_F10): "F10", UInt32(kVK_F11): "F11", UInt32(kVK_F12): "F12",
            UInt32(kVK_F13): "F13", UInt32(kVK_F14): "F14", UInt32(kVK_F15): "F15",
            UInt32(kVK_F16): "F16", UInt32(kVK_F17): "F17", UInt32(kVK_F18): "F18",
            UInt32(kVK_F19): "F19", UInt32(kVK_F20): "F20",
            UInt32(kVK_ANSI_Grave): "\u{60}",
            UInt32(kVK_Space): "Space",
            UInt32(kVK_Return): "Return", UInt32(kVK_Tab): "Tab",
            UInt32(kVK_Delete): "Delete", UInt32(kVK_ForwardDelete): "Fwd Del",
            UInt32(kVK_Escape): "Esc",
            UInt32(kVK_LeftArrow): "←", UInt32(kVK_RightArrow): "→",
            UInt32(kVK_UpArrow): "↑", UInt32(kVK_DownArrow): "↓",
            UInt32(kVK_Home): "Home", UInt32(kVK_End): "End",
            UInt32(kVK_PageUp): "PgUp", UInt32(kVK_PageDown): "PgDn",
        ]
        if let name = specialKeyMap[keyCode] { return name }

        // Character keys: a virtual keycode identifies a physical key position,
        // and on Dvorak/Colemak/etc. that position types a different character
        // than on QWERTY — so the display must go through the active layout.
        if let translated = KeyboardShortcutMatcher.currentLayoutCharacter(for: keyCode) {
            // Uppercase for display, but only when it doesn't change length
            // ("ß".uppercased() == "SS" — keep the original there).
            let symbol=keycap(translated,code:keyCode)
            let upper = symbol.uppercased()
            return upper.count == symbol.count ? upper : symbol
        }

        // No usable layout data — fall back to QWERTY position names.
        let qwertyFallbackMap: [UInt32: String] = [
            UInt32(kVK_ANSI_A): "A", UInt32(kVK_ANSI_B): "B", UInt32(kVK_ANSI_C): "C",
            UInt32(kVK_ANSI_D): "D", UInt32(kVK_ANSI_E): "E", UInt32(kVK_ANSI_F): "F",
            UInt32(kVK_ANSI_G): "G", UInt32(kVK_ANSI_H): "H", UInt32(kVK_ANSI_I): "I",
            UInt32(kVK_ANSI_J): "J", UInt32(kVK_ANSI_K): "K", UInt32(kVK_ANSI_L): "L",
            UInt32(kVK_ANSI_M): "M", UInt32(kVK_ANSI_N): "N", UInt32(kVK_ANSI_O): "O",
            UInt32(kVK_ANSI_P): "P", UInt32(kVK_ANSI_Q): "Q", UInt32(kVK_ANSI_R): "R",
            UInt32(kVK_ANSI_S): "S", UInt32(kVK_ANSI_T): "T", UInt32(kVK_ANSI_U): "U",
            UInt32(kVK_ANSI_V): "V", UInt32(kVK_ANSI_W): "W", UInt32(kVK_ANSI_X): "X",
            UInt32(kVK_ANSI_Y): "Y", UInt32(kVK_ANSI_Z): "Z",
            UInt32(kVK_ANSI_0): "0", UInt32(kVK_ANSI_1): "1", UInt32(kVK_ANSI_2): "2",
            UInt32(kVK_ANSI_3): "3", UInt32(kVK_ANSI_4): "4", UInt32(kVK_ANSI_5): "5",
            UInt32(kVK_ANSI_6): "6", UInt32(kVK_ANSI_7): "7", UInt32(kVK_ANSI_8): "8",
            UInt32(kVK_ANSI_9): "9",
            UInt32(kVK_ANSI_LeftBracket): "[", UInt32(kVK_ANSI_RightBracket): "]",
            UInt32(kVK_ANSI_Comma): ",", UInt32(kVK_ANSI_Period): ".",
            UInt32(kVK_ANSI_Minus): "-", UInt32(kVK_ANSI_Equal): "=",
        ]
        if let name = qwertyFallbackMap[keyCode] { return name }
        return "Key \(keyCode)"
    }

    /// Character produced by `keyCode` under the current keyboard layout, or
    /// nil when the layout has no printable mapping for it.
    /// NSMenuItem-compatible Unicode character for special keys that can't
    /// simply be lowercased from keyString(). Letters and digits are handled
    /// by lowercasing keyString() directly.
    private static let menuKeyCharMap: [UInt32: String] = [
        UInt32(kVK_F1): "\u{F704}", UInt32(kVK_F2): "\u{F705}", UInt32(kVK_F3): "\u{F706}",
        UInt32(kVK_F4): "\u{F707}", UInt32(kVK_F5): "\u{F708}", UInt32(kVK_F6): "\u{F709}",
        UInt32(kVK_F7): "\u{F70A}", UInt32(kVK_F8): "\u{F70B}", UInt32(kVK_F9): "\u{F70C}",
        UInt32(kVK_F10): "\u{F70D}", UInt32(kVK_F11): "\u{F70E}", UInt32(kVK_F12): "\u{F70F}",
        UInt32(kVK_F13): "\u{F710}", UInt32(kVK_F14): "\u{F711}", UInt32(kVK_F15): "\u{F712}",
        UInt32(kVK_F16): "\u{F713}", UInt32(kVK_F17): "\u{F714}", UInt32(kVK_F18): "\u{F715}",
        UInt32(kVK_F19): "\u{F716}", UInt32(kVK_F20): "\u{F717}",
        UInt32(kVK_Space): " ", UInt32(kVK_Return): "\r", UInt32(kVK_Tab): "\t",
        UInt32(kVK_Delete): "\u{7F}", UInt32(kVK_ForwardDelete): "\u{F728}",
        UInt32(kVK_Escape): "\u{1B}",
        UInt32(kVK_LeftArrow): "\u{F702}", UInt32(kVK_RightArrow): "\u{F703}",
        UInt32(kVK_UpArrow): "\u{F700}", UInt32(kVK_DownArrow): "\u{F701}",
        UInt32(kVK_Home): "\u{F729}", UInt32(kVK_End): "\u{F72B}",
        UInt32(kVK_PageUp): "\u{F72C}", UInt32(kVK_PageDown): "\u{F72D}",
    ]

    /// Returns the NSMenuItem keyEquivalent string and modifier mask for a slot,
    /// or nil if the slot is disabled / has no hotkey.
    static func menuKeyEquivalent(for slot: HotkeySlot) -> (key: String, modifiers: NSEvent.ModifierFlags)? {
        let (keyCode, carbonMods) = readHotkey(for: slot)
        if keyCode == 0 && carbonMods == 0 { return nil }
        return menuEquivalent(keyCode, carbonMods)
    }

    static func menuEquivalent(_ keyCode: UInt32, _ carbonMods: UInt32) -> (key: String, modifiers: NSEvent.ModifierFlags)? {
        // Special keys need Unicode function characters. Character keys use the
        // RAW layout character (not the uppercased display string — "ß" would
        // become "SS", an invalid multi-char NSMenuItem keyEquivalent).
        let key: String
        if let special = menuKeyCharMap[keyCode] {
            key = special
        } else if let raw = KeyboardShortcutMatcher.currentLayoutCharacter(for: keyCode), raw.count == 1 {
            key = keycap(raw,code:keyCode).lowercased()
        } else {
            let display = keyString(from: keyCode)
            if display.hasPrefix("Key ") || display.count != 1 { return nil }
            key = display.lowercased()
        }

        // Convert Carbon modifiers to NSEvent.ModifierFlags
        var flags: NSEvent.ModifierFlags = []
        if carbonMods & UInt32(cmdKey) != 0 { flags.insert(.command) }
        if carbonMods & UInt32(shiftKey) != 0 { flags.insert(.shift) }
        if carbonMods & UInt32(optionKey) != 0 { flags.insert(.option) }
        if carbonMods & UInt32(controlKey) != 0 { flags.insert(.control) }

        return (key, flags)
    }

    /// Apply the configured hotkey for a slot to an NSMenuItem (if one is set).
    static func applyMenuShortcut(for slot: HotkeySlot, to item: NSMenuItem) {
        if let equiv = menuKeyEquivalent(for: slot) {
            // This shortcut is stored as a physical Carbon key code and has
            // already been translated for the active layout. Letting AppKit
            // localize it again would remap it twice on Dvorak/AZERTY/etc.
            item.allowsAutomaticKeyEquivalentLocalization = false
            item.keyEquivalent = equiv.key
            item.keyEquivalentModifierMask = equiv.modifiers
        }
    }
}
