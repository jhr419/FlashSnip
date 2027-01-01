// FlashSnip • modified from macshot (GPL-3.0) on 2026-12-30. See NOTICE.md.
import Cocoa

/// Manages single-key overlay/editor tool shortcuts.
/// Stored in UserDefaults as a dictionary of action ID → key character.
/// An empty string means the shortcut is disabled (None).
enum ToolShortcutManager {

    /// All configurable overlay and editor shortcut actions with their default keys.
    enum Action: String, CaseIterable {
        // First so a user-assigned key on any later action wins a clash.
        case select
        case pencil
        case arrow
        case line
        case rectangle
        case ellipse
        case marker
        case text
        case number
        case censor       // pixelate/blur tool
        case highlight    // spotlight tool
        case colorSampler
        case stamp
        case measure
        case loupe
        case moveSelection
        case adjustSelection
        case openInEditor
        case pin
        #if !OFFLINE
        case upload
        #endif
        case copy
        case save
        case ocr
        case scrollCapture
        case beautify
        case invertColors
        case removeBackground
        case translate
        case crop

        var label: String {
            switch self {
            case .select: return L("Select & Move")
            case .pencil: return L("Pencil")
            case .arrow: return L("Arrow")
            case .line: return L("Line")
            case .rectangle: return L("Rectangle")
            case .ellipse: return L("Ellipse")
            case .marker: return L("Marker")
            case .text: return L("Text")
            case .number: return L("Number")
            case .censor: return L("Censor")
            case .highlight: return L("Highlight")
            case .colorSampler: return L("Color Picker")
            case .stamp: return L("Stamp")
            case .measure: return L("Measure")
            case .loupe: return L("Loupe")
            case .moveSelection: return L("Move Selection")
            case .adjustSelection: return L("Auto-Adjust Selection")
            case .openInEditor: return L("Open in Editor")
            case .pin: return L("Pin")
            #if !OFFLINE
            case .upload: return L("Upload")
            #endif
            case .copy: return L("Copy")
            case .save: return L("Save")
            case .ocr: return L("OCR & QR")
            case .scrollCapture: return L("Scroll Capture")
            case .beautify: return L("Beautify")
            case .invertColors: return L("Invert Colors")
            case .removeBackground: return L("Remove Background")
            case .translate: return L("Translate")
            case .crop: return L("Crop")
            }
        }

        // Optional single-character overrides only. Defaults live in KeySpec,
        // so R restores an area and L starts a long capture, for instance.
        var defaultKey: String { "" }
    }

    private static let defaultsKey = "overlayToolShortcuts"

    /// Get the key character for an action. Empty string = disabled.
    static func key(for action: Action) -> String {
        if let dict = UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: String],
           let key = dict[action.rawValue] {
            return key
        }
        return action.defaultKey
    }

    /// Set the key character for an action. Pass empty string to disable.
    static func setKey(_ key: String, for action: Action) {
        var dict = (UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: String]) ?? [:]
        dict[action.rawValue] = key
        UserDefaults.standard.set(dict, forKey: defaultsKey)
        // Rebuild the lookup cache
        _cachedLookup = nil
    }

    /// Build a reverse lookup: character → ToolbarButtonAction.
    /// Cached and invalidated when shortcuts change.
    static func lookupAction(for character: String, inEditor: Bool = false) -> ToolbarButtonAction? {
        if _cachedLookup == nil { rebuildCache() }
        if inEditor, !character.isEmpty, character == _cachedLookup?.cropKey {
            return .tool(.crop)
        }
        return _cachedLookup?.shared[character]
    }

    static func reset(){
        UserDefaults.standard.removeObject(forKey:defaultsKey)
        invalidate()
    }
    static func invalidate(){ _cachedLookup = nil }
    private static var _cachedLookup: (shared: [String: ToolbarButtonAction], cropKey: String)?

    private static func rebuildCache() {
        var lookup: [String: ToolbarButtonAction] = [:]
        for action in Action.allCases {
            let k = key(for: action)
            guard !k.isEmpty else { continue }
            switch action {
            case .select: lookup[k] = .tool(.select)
            case .pencil: lookup[k] = .tool(.pencil)
            case .arrow: lookup[k] = .tool(.arrow)
            case .line: lookup[k] = .tool(.line)
            case .rectangle: lookup[k] = .tool(.rectangle)
            case .ellipse: lookup[k] = .tool(.ellipse)
            case .marker: lookup[k] = .tool(.marker)
            case .text: lookup[k] = .tool(.text)
            case .number: lookup[k] = .tool(.number)
            case .censor: lookup[k] = .tool(.pixelate)
            case .highlight: lookup[k] = .tool(.highlight)
            case .colorSampler: lookup[k] = .tool(.colorSampler)
            case .stamp: lookup[k] = .tool(.stamp)
            case .measure: lookup[k] = .tool(.measure)
            case .loupe: lookup[k] = .tool(.loupe)
            case .moveSelection: lookup[k] = .moveSelection
            case .adjustSelection: lookup[k] = .adjustSelection
            case .openInEditor: lookup[k] = .detach
            case .pin: lookup[k] = .pin
            #if !OFFLINE
            case .upload: lookup[k] = .upload
            #endif
            case .copy: lookup[k] = .copy
            case .save: lookup[k] = .save
            case .ocr: lookup[k] = .ocr
            case .scrollCapture: lookup[k] = .scrollCapture
            case .beautify: lookup[k] = .beautify
            case .invertColors: lookup[k] = .invertColors
            case .removeBackground: lookup[k] = .removeBackground
            case .translate: lookup[k] = .translate
            case .crop: break // Editor-only; a shared binding still works in the capture overlay.
            }
        }
        _cachedLookup = (lookup, key(for: .crop))
    }

    /// Display string for a key (for UI).
    static func displayString(for action: Action) -> String {
        let k = key(for: action)
        if k == " " { return L("Space") }
        return k.isEmpty ? L("None") : k.uppercased()
    }

    /// Raw configured shortcut text for toolbar tooltip suffixes.
    /// Empty string means no shortcut should be shown.
    static func tooltipShortcut(for toolbarAction: ToolbarButtonAction) -> String? {
        if let id=builtInID(for:toolbarAction) {
            let chord=LocalKeys.shared.get(id)
            if chord != .none{return chord.label}
        }
        let action: Action?
        switch toolbarAction {
        case .tool(let tool):
            switch tool {
            case .select: action = .select
            case .pencil: action = .pencil
            case .arrow: action = .arrow
            case .line: action = .line
            case .rectangle: action = .rectangle
            case .ellipse: action = .ellipse
            case .marker: action = .marker
            case .text: action = .text
            case .number: action = .number
            case .pixelate: action = .censor
            case .highlight: action = .highlight
            case .colorSampler: action = .colorSampler
            case .stamp: action = .stamp
            case .measure: action = .measure
            case .loupe: action = .loupe
            default: action = nil
            }
        case .detach: action = .openInEditor
        case .pin: action = .pin
        #if !OFFLINE
        case .upload: action = .upload
        #endif
        case .copy: action = .copy
        case .save: action = .save
        case .ocr: action = .ocr
        case .scrollCapture: action = .scrollCapture
        case .beautify: action = .beautify
        case .invertColors: action = .invertColors
        case .removeBackground: action = .removeBackground
        case .translate: action = .translate
        case .undo: return EditorCommandShortcutManager.displayString(for: .undo)
        case .redo: return EditorCommandShortcutManager.displayString(for: .redo)
        case .loupe: action = .loupe
        case .moveSelection: action = .moveSelection
        case .adjustSelection: action = .adjustSelection
        default: action = nil
        }

        guard let action else { return nil }
        let shortcut = key(for: action)
        if shortcut == " " { return displayString(for: action) }
        let trimmed = shortcut.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
    static func builtInID(for action:ToolbarButtonAction)->String?{
        switch action {
        case .tool(.rectangle):return "mark1"
        case .tool(.arrow):return "mark3"
        case .tool(.number):return "mark4"
        case .tool(.pencil):return "mark5"
        case .tool(.marker):return "mark6"
        case .tool(.pixelate):return "mark7"
        case .tool(.text):return "mark8"
        case .tool(.highlight):return "mark0"
        case .tool(.loupe),.loupe:return "loupe"
        case .removeBackground:return "background"
        case .autoRedact:return "privacy"
        case .record:return "movie"
        case .scrollCapture:return "long"
        case .copy:return "copy"
        case .ocr:return "text"
        case .save:return "save"
        case .pin:return "pin"
        case .cancel:return "exit"
        case .translate:return "translate"
        case .undo:return "undo"
        case .redo:return "redo"
        default:return nil
        }
    }

}
