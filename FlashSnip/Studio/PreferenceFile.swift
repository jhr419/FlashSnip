import AppKit
import Carbon
import Foundation

/// The portable data model only knows about explicitly supported settings.
/// No raw UserDefaults domain, preferences archive, bookmark or file path enters a transfer.
enum PortableValue: Codable, Equatable {
    case flag(Bool), integer(Int), number(Double), string(String), list([String]), data(Data)
    case key(KeyChord), mouse(MouseBinding)
    var property: Any? {
        switch self {
        case .flag(let b): return b
        case .integer(let i): return i
        case .number(let n): return n
        case .string(let s): return s
        case .list(let list): return list
        case .data(let d): return d
        case .key,.mouse: return nil
        }
    }
}

struct PortableAction: Codable, Equatable {
    var title: String
    var script: String
    var valid: Bool {
        !title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && title.count <= 256 &&
        !title.contains(where:{$0.isNewline}) && !script.isEmpty && script.utf8.count <= 262144
    }
}

struct PreferenceFile: Codable, Equatable {
    var kind = "local.pinloom.preferences"
    var version = 1
    var values: [String:PortableValue]
    var actions: [PortableAction]
    nonisolated static let maximumBytes = 4 * 1024 * 1024

    func encode() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted,.sortedKeys,.withoutEscapingSlashes]
        let result = try encoder.encode(self)
        guard result.count <= Self.maximumBytes else { throw StudioError("配置超过 4 MB。请单独导出动作。") }
        return result
    }
    nonisolated static func read(at url: URL) throws -> Data {
        let props = try url.resourceValues(forKeys:[.isSymbolicLinkKey,.isRegularFileKey,.fileSizeKey])
        guard url.isFileURL, props.isSymbolicLink != true, props.isRegularFile == true,
              let size = props.fileSize, size >= 2 && size <= maximumBytes else { throw StudioError("请选择小于 4 MB 的本地配置文件。") }
        let handle = try FileHandle(forReadingFrom:url)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount:maximumBytes+1),data.count == size else { throw StudioError("读取配置时文件发生变化。") }
        return data
    }
    static func decode(_ data: Data) throws -> Self {
        guard data.count <= maximumBytes, let item = try? JSONDecoder().decode(Self.self,from:data),
              item.kind == "local.pinloom.preferences",item.version == 1, item.values.count <= 1500,
              item.actions.count <= 500, item.actions.allSatisfy(\.valid) else { throw StudioError("无法读取配置。请使用 FlashSnip 导出的 .pinloomconfig 文件。") }
        var occupied = Set<KeyChord>()
        for (name,value) in item.values {
            guard PortableSettings.valid(value,for:name) else { throw StudioError("配置含不支持的项目或数值，尚未更改任何设置。") }
            if name.hasPrefix("global."), case .key(let key) = value,key != .none,!occupied.insert(key).inserted {
                throw StudioError("配置中有重复的全局快捷键。")
            }
        }
        return item
    }
}

/// Typed rules are shared by imports and exports. Device and capture-privacy
/// toggles, paths, names, recents, cleanup/overwrite switches, history limits,
/// launch state, microphone, keyboard logging and actions stay local.
struct PortableSettings {
    let defaults: UserDefaults
    let domain: String
    init(_ defaults:UserDefaults = .standard,domain:String?=nil) {
        self.defaults=defaults
        self.domain=domain ?? Bundle.main.bundleIdentifier ?? "local.pinloom.desktop"
    }
    enum Rule {
        case bool, integer(ClosedRange<Int>), choice([Int]), number(ClosedRange<Double>)
        case oneOf([String]), color, font, apps, preset, orb, look, templates
        func read(_ raw:Any) -> PortableValue? {
            switch self {
            case .bool: return (raw as? Bool).map(PortableValue.flag)
            case .integer,.choice: return (raw as? Int).map(PortableValue.integer)
            case .number: return (raw as? Double).map(PortableValue.number)
            case .oneOf,.font,.color: return (raw as? String).map(PortableValue.string)
            case .apps: return (raw as? [String]).map(PortableValue.list)
            case .orb,.look,.preset,.templates: return (raw as? Data).map(PortableValue.data)
            }
        }
        func valid(_ v: PortableValue) -> Bool {
            switch (self,v) {
            case (.bool,.flag): return true
            case (.integer(let r),.integer(let n)): return r.contains(n)
            case (.choice(let r),.integer(let n)): return r.contains(n)
            case (.number(let r),.number(let n)): return n.isFinite && r.contains(n)
            case (.oneOf(let r),.string(let s)): return r.contains(s)
            case (.color,.string(let s)): return s.isEmpty || PinColor(s) != nil
            case (.font,.string(let s)): return s.count <= 120 && !s.contains(where:{$0.isNewline}) && !s.contains("/")
            case (.apps,.list(let a)):
                return a.count <= 256 && Set(a).count == a.count && a.allSatisfy{ !$0.isEmpty && $0.count <= 255 && !$0.contains("/") && !$0.contains(where:{$0.isNewline}) }
            case (.templates,.data(let d)):return ColorTemplate.decode(d) != nil
            case (.orb,.data(let d)):
                guard let entries=try? JSONDecoder().decode([OrbButton].self,from:d),Set(entries.map(\.id)).count==entries.count else{return false}
                let known=Set(OrbButton.defaults.map(\.id))
                return entries.allSatisfy{known.contains($0.id) && (0...2).contains($0.placement)}
            case (.preset,.data(let d)):
                guard d.count < 524288, let entries=try? JSONDecoder().decode([SizePreset].self,from:d) else{return false}
                return entries.count <= 500 && Set(entries.map(\.id)).count==entries.count &&
                    entries.allSatisfy{$0.valid && $0.name.count<=120 && $0.display.count<=160}
            case (.look,.data(let d)):
                return d.count < 65536 && (try? JSONDecoder().decode(VideoLook.self,from:d)) != nil
            default:return false
            }
        }
    }
    static let rules: [String:Rule] = {
        var r: [String:Rule] = [:]
        func put(_ rule:Rule,_ list:String){for k in list.split(whereSeparator:{$0.isWhitespace}){r[String(k)]=rule}}
        put(.bool,"""
            pinKeepHidden restoreByCreation pinSelectable pinMenuKeys pinShake pinResizeEdge pinLockMove
            pinLockClick pinLockKey pinLockDrop pinLockHint pinAskKeyClose pinAskKeyDestroy pinAskClickClose pinAskDoubleClose
            pinAskClickDestroy pinPassTools pinThumbWheel pinOnlyScaleContent pinThumbText pinFit pinOnScreen
            pinAlphaPass pinSmooth pinMouseAnchor pinTop pinShadow pinTitleTop pinLongTextConfirm pinScaleText
            pinOriginalOutput pinEverySpace pinRichText loomCombineKeypad loomMouseMask loomOrbFixed
            loomOrbFullScreen loomOrbHideOnCapture loomAutomaticCodes loomScrollTyping loomScrollAutoTrim
            loomNumberZero loomNumberGlobal loomNumberCompact
            loomThirds loomEditEraser loomNoReedit hideCaptureInstructions showFloatingThumbnail
            overlayOnPointerDisplayOnly doubleClickToCopy loomCopyFile copyPathAfterSave loomSaveMetadata
            loomRememberSaveFormat downscaleRetina clipboardIncludesImageFormat customLock closeBoardAftercopy
            closeBoardAftersave windowSnapEnabled boundarySnapEnabled snapGuidesEnabled
            rememberLastTool startCapturesInMoveMode autoCopyOCRText autoCopyToClipboard closeEditorAfterCopy
            copyPathAfterSave hideRecordingHUD loomRecordHUD loomCloseAfterExport recordEditablePointer
            scrollFrozenDetection showToolShortcutsInTooltips smartMarkerEnabled pencilPressureEnabled
            pencilSmoothEnabled textBgEnabled textGlyphStrokeEnabled textOutlineEnabled annotationOutlineEnabled
            loupeOutlineEnabled arrowReversed censorTextOnly measureClampToSelection measureInPoints
            disableSelectionOutsideShadow thumbnailStacking thumbnailLetterbox playCopySound loomReaderOriginal
            loomAnimateFrame loomClassicSave loomCustomStroke loomReadingCompact loomReadingLeftFirst
            loomReadingHighlight loomReadingCloseFull loomReadingClosePartial loomReviewSelected loomReviewAll
            loomAlternativeEnabled loomTranslatedImage
            """)
        for k in [PinKind.image,.text,.files,.color,.formula]{r["pinKind"+k.rawValue] = .bool}
        put(.integer(0...3),"pinPlacement pinDuplicate customScope")
        put(.integer(0...6),"pinCenterZoom pinCenterReset")
        put(.integer(1...100),"pinZoomStep pinFineStep pinAlphaStep")
        put(.integer(0...2),"pinTransparentMode loomLensMode loomGuidesMode")
        put(.integer(0...59),"loomColorFormat")
        put(.integer(0...4),"numberFormat loomNumberLook")
        put(.integer(50...145),"loomNumberFont")
        put(.integer(50...250),"loomNumberPointer")
        put(.color,"loomNumberInk")
        put(.templates,ColorTemplate.key)
        put(.integer(0...3),"loomCoordMode")
        put(.integer(0...2),"loomTableBorders")
        put(.integer(0...3),"loomTableAlignment")
        put(.integer(0...2),"loomMaskEffect")
        put(.integer(2...48),"loomMaskBlur loomMaskBlock loomPaintBlur loomPaintBlock loomRectBlur loomRectBlock")
        put(.number(2...260),"loomEraser loomPaintWidth")
        put(.integer(0...30),"loomMaskExpansion")
        put(.color,"loomMaskFill")
        put(.bool,"loomTableHeader loomTextCopyOnClose loomFormulaCompact loomDocumentCompact loomDocAutoMath loomDocAutoFigures")
        for mode in ReadingMode.allCases{
            r[mode.remember] = .bool
            if mode != .codes{r["loom"+mode.sizeKey+"ClosePin"] = .bool}
        }
        put(.integer(-1...1),"loomTableSort")
        put(.bool,"loomTranslateHighlight loomFormulaSingle loomFormulaClosePartial loomFormulaCloseFull")
        put(.integer(0...6),"loomFormulaDelimiter")
        put(.oneOf(FormulaCopy.allCases.map(\.rawValue)),"loomFormulaCopy")
        put(.integer(0...2),"loomTranslateLayout")
        put(.integer(0...3),"loomTranslationDisplay")
        put(.integer(0...2),"loomReadingLayout loomReadingPunctuation loomReadingEngine ocrAction")
        put(.oneOf([""]+ReadingOptions.ocrLanguages),"loomReadingLanguage")
        put(.oneOf(TranslationService.availableLanguages.map(\.code)),"translateTargetLang loomAlternativeTarget")
        put(.integer(6...15),"loomLensStep")
        put(.integer(7...144),"pinFontSize")
        put(.integer(0...9999),"pinMaxTextWidth pinMaxHTMLWidth")
        put(.integer(0...100),"pinTextInset")
        put(.integer(0...100000),"customX customY")
        put(.integer(1...100000),"customWidth customHeight")
        put(.integer(0...20),"loomBorderWidth")
        put(.integer(0...2),"loomAnchorStyle loomToolbarSize")
        put(.number(0...3600),"customDelay")
        put(.number(0.1...1),"pinOpacity pinPassOpacity loomOrbOpacity")
        put(.number(0...1),"imageQuality captureSoundVolume")
        put(.number(0...100),"polygonCorner")
        put(.choice([3,5,10]),"loomOrbDelay")
        put(.choice([5,15,16,24,30,60,120]),"recordingFPS")
        put(.choice([0,1,2,3,5,10,30]),"loomRecordDelay")
        put(.oneOf(ImageEncoder.availableFormats.map(\.rawValue)),"imageFormat loomArchiveFormat")
        put(.oneOf(ClipboardFile.choices),ClipboardFile.key)
        put(.oneOf(["light","dark","system"]),"hudAppearance loomTheme")
        put(.font,"pinFontName textFontFamily loomUIFont")
        put(.color,"pinTextFG pinTextBG loomAccent loomLockColor loomMaskColor loomPassColor loomStrokeColor")
        put(.apps,"loomIgnoredApps loomMouseIgnore loomOrbBlocked")
        r[SizeShelf.key] = .preset
        r["loomOrbTools"] = .orb
        r[VideoLook.defaultsKey] = .look
        return r
    }()
    private static let mask = cmdKey | shiftKey | controlKey | optionKey
    private static func id(_ name:String)->String {String(name.drop(while:{$0 != "."}).dropFirst())}
    static func slot(_ name:String)->StudioKey?{Int(id(name)).flatMap{StudioKey(rawValue:$0)}}
    static func valid(_ v: PortableValue,for name:String)->Bool{
        if let rule=rules[name] {return rule.valid(v)}
        let id=id(name)
        guard !id.isEmpty else{return false}
        if name.hasPrefix("tool."),case .string(let c)=v {
            return ToolShortcutManager.Action(rawValue:id) != nil && c.count<=1 && c.utf8.count<=8
        }
        if name.hasPrefix("mouse."),case .mouse(let m)=v,let item=MouseCommand.index[id]{
            return (-1...4).contains(m.button) && m.mods & ~mask == 0 &&
                (m.verb==item.standard.verb || [.click,.twice].contains(m.verb) && [.click,.twice].contains(item.standard.verb))
        }
        guard case .key(let k)=v,k.mods & ~mask==0 else{return false}
        if name.hasPrefix("global."),let slot=slot(name),String(slot.rawValue)==id {
            return k == .none || (0...127).contains(k.code) && (k.mods != 0 || HotkeyManager.isFunctionKey(UInt32(k.code)))
        }
        return name.hasPrefix("local.") && KeySpec.index[id] != nil &&
            (k == .none || (0...127).contains(k.code) || (k.code==KeyChord.standalone && k.mods != 0))
    }
    func snapshot() -> [String:PortableValue] {
        let domain=defaults.persistentDomain(forName:domain) ?? [:]
        var values=[String:PortableValue]()
        for (key,rule) in Self.rules {
            guard let p=domain[key],let v=rule.read(p),rule.valid(v) else{continue}
            values[key]=v
        }
        for slot in StudioKey.allCases {
            let name="global."+String(slot.rawValue)
            if domain[slot.disabledKey] as? Bool == true{values[name] = .key(.none)}
            else if let code=domain[slot.keyCodeKey] as? Int,let flags=domain[slot.modifiersKey] as? Int{
                let v=PortableValue.key(KeyChord(code,flags))
                if Self.valid(v,for:name){values[name]=v}
            }
        }
        for (id,chord) in LocalKeys(defaults).map {values["local."+id] = .key(chord)}
        for (id,binding) in MouseBook(defaults).changes {values["mouse."+id] = .mouse(binding)}
        if let tools=domain["overlayToolShortcuts"] as? [String:String] {
            for (k,c) in tools where Self.valid(.string(c),for:"tool."+k){values["tool."+k] = .string(c)}
        }
        return values
    }
    func export(_ actions: [LocalAction] = []) -> PreferenceFile {
        PreferenceFile(values:snapshot(),actions:actions.map{PortableAction(title:$0.title,script:$0.script)}.filter(\.valid))
    }
    struct Change {
        var update:[String:PortableValue] = [:]
        var clear=Set<String>()
        var count:Int{update.count+clear.count}
        func reversed(in current:[String:PortableValue]) -> Change {
            var other=Change()
            for name in Set(update.keys).union(clear) {
                if let prior=current[name]{other.update[name]=prior}else{other.clear.insert(name)}
            }
            return other
        }
    }
    func differences(from values:[String:PortableValue])->Change {
        let existing=snapshot()
        var diff=Change(update:values.filter{existing[$0.key] != $0.value})
        // A newly assigned combination displaces the previous default or
        // custom slot. Include it in the change set so undo is lossless.
        for (name,v) in values where name.hasPrefix("global.") {
            guard case .key(let key)=v,key != .none else{continue}
            for other in StudioKey.allCases {
                let label="global."+String(other.rawValue)
                guard values[label]==nil else{continue}
                let prior=existing[label] ?? .key(KeyChord(Int(other.defaultKeyCode),Int(other.defaultModifiers)))
                if prior == v {diff.update[label] = .key(.none)}
            }
        }
        return diff
    }
    @discardableResult func apply(_ diff:Change) throws -> Change {
        guard diff.update.allSatisfy({ Self.valid($0.value,for:$0.key) }),
              diff.clear.allSatisfy({Self.rules[$0] != nil || $0.hasPrefix("local.") || $0.hasPrefix("global.") || $0.hasPrefix("mouse.") || $0.hasPrefix("tool.")})
        else {throw StudioError("配置校验未通过。")}
        let reverse=diff.reversed(in:snapshot())
        var local=LocalKeys(defaults).map
        var mouse=MouseBook(defaults).changes
        var tools=defaults.dictionary(forKey:"overlayToolShortcuts") as? [String:String] ?? [:]
        var changed=Set<String>()
        for name in Set(diff.update.keys).union(diff.clear) {
            let v=diff.update[name]
            let id=Self.id(name)
            if name.hasPrefix("global."),let slot=Self.slot(name) {
                [slot.keyCodeKey,slot.modifiersKey,slot.disabledKey].forEach{defaults.removeObject(forKey:$0)}
                if case .key(let key)=v {
                    if key == .none{defaults.set(true,forKey:slot.disabledKey)}
                    else{defaults.set(key.code,forKey:slot.keyCodeKey);defaults.set(key.mods,forKey:slot.modifiersKey)}
                }
            } else if name.hasPrefix("local.") {
                if case .key(let key)=v {local[id]=key}else{local.removeValue(forKey:id)}
                changed.insert("local")
            } else if name.hasPrefix("mouse.") {
                if case .mouse(let value)=v{mouse[id]=value}else{mouse.removeValue(forKey:id)}
                changed.insert("mouse")
            } else if name.hasPrefix("tool.") {
                if case .string(let c)=v {tools[id]=c}else{tools.removeValue(forKey:id)}
                changed.insert("tool")
            } else if Self.rules[name] != nil {
                if let property=v?.property {defaults.set(property,forKey:name)}
                else {defaults.removeObject(forKey:name)}
            }
        }
        if changed.contains("local"){defaults.set(try JSONEncoder().encode(local),forKey:LocalKeys.dataKey)}
        if changed.contains("mouse"){defaults.set(try JSONEncoder().encode(mouse),forKey:MouseBook.storage)}
        if changed.contains("tool"){defaults.set(tools,forKey:"overlayToolShortcuts")}
        return reverse
    }
}
