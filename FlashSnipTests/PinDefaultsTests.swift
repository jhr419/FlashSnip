import AppKit
import Carbon
import XCTest

/// An independent reference, in macOS notation, for the physical chords at
/// https://pixpin.com/zh-hans/docs/settings/built-in-shortcuts and
/// https://pixpin.com/zh-hans/docs/settings/shortcuts-actions .
/// The tests deliberately do not derive expected shortcuts from app defaults.
@MainActor
final class PinDefaultsTests:XCTestCase {
    private func isolated(_ body:(UserDefaults)->Void) {
        let name="local.pinloom.test.keys."+UUID().uuidString
        let store=UserDefaults(suiteName:name)!
        defer{store.removePersistentDomain(forName:name)}
        body(store)
    }
    private static let global:[StudioKey:KeyChord]=[
        .captureArea:KeyChord(kVK_ANSI_1,controlKey),
        .customArea:KeyChord(kVK_ANSI_1,optionKey),
        .quickCapture:KeyChord(kVK_ANSI_1,controlKey|optionKey),
        .pinFromClipboard:KeyChord(kVK_ANSI_2,controlKey),
        .restorePin:KeyChord(kVK_ANSI_3,controlKey),
        .nextGroup:KeyChord(kVK_ANSI_Grave,controlKey),
        .closePins:KeyChord(kVK_ANSI_2,optionKey),
        .togglePins:KeyChord(kVK_ANSI_2,shiftKey|controlKey)
    ]
    private func verifyGlobal(_ d:UserDefaults){
        let expected=Self.global
        XCTAssertEqual(ShortcutProfiles.pixpin,expected)
        XCTAssertEqual(Set(ShortcutProfiles.order),Set(StudioKey.allCases))
        XCTAssertEqual(ShortcutProfiles.order.count,StudioKey.allCases.count)
        XCTAssertEqual(Set(expected.values).count,expected.count)
        for slot in StudioKey.allCases{
            let (key,mods)=HotkeyManager.readHotkey(for:slot,defaults:d)
            XCTAssertEqual(KeyChord(Int(key),Int(mods)),expected[slot] ?? KeyChord(0),slot.label)
        }
    }
    func testGlobalBindingsAndUnassignedSlots(){
        isolated{d in
            XCTAssertFalse(ShortcutProfiles.upgrade(d))
            verifyGlobal(d)
            XCTAssertEqual(HotkeyManager.keyString(from:UInt32(kVK_ANSI_Grave)),"\u{60}")
        }
    }
    func testUpgradeKeepsAnExplicitBindingWhenItMatchesANewDefault(){
        isolated{d in
            let custom=StudioKey.captureFormula
            d.set(kVK_ANSI_1,forKey:custom.keyCodeKey)
            d.set(controlKey,forKey:custom.modifiersKey)
            HotkeyManager.resolveDuplicateHotkeys(defaults:d)
            XCTAssertFalse(d.bool(forKey:custom.disabledKey))
            XCTAssertEqual(HotkeyManager.readHotkey(for:custom,defaults:d).modifiers,UInt32(controlKey))
            XCTAssertTrue(d.bool(forKey:StudioKey.captureArea.disabledKey))
            ShortcutProfiles.apply(true,defaults:d)
            verifyGlobal(d)
        }
    }
    func testParallelIsOptInAndReversible(){
        isolated{d in
            ShortcutProfiles.apply(false,defaults:d)
            XCTAssertEqual(HotkeyManager.readHotkey(for:.captureArea,defaults:d).modifiers,UInt32(controlKey|shiftKey))
            XCTAssertEqual(HotkeyManager.readHotkey(for:.closePins,defaults:d).modifiers,0)
            XCTAssertFalse(ShortcutProfiles.upgrade(d))
            ShortcutProfiles.apply(true,defaults:d)
            verifyGlobal(d)
        }
    }
    func testOldSixKeyProfileMigratesWithoutOverwritingCustomizations(){
        isolated{d in
            for slot in StudioKey.allCases {
                if let chord=Self.global[slot],slot != .closePins,slot != .togglePins{
                    d.set(chord.code,forKey:slot.keyCodeKey);d.set(chord.mods,forKey:slot.modifiersKey)
                }else{d.set(true,forKey:slot.disabledKey)}
            }
            d.set(kVK_ANSI_8,forKey:StudioKey.restorePin.keyCodeKey)
            XCTAssertFalse(ShortcutProfiles.upgrade(d))
            XCTAssertTrue(d.bool(forKey:StudioKey.closePins.disabledKey))
            XCTAssertEqual(d.integer(forKey:StudioKey.restorePin.keyCodeKey),kVK_ANSI_8)
            d.set(kVK_ANSI_3,forKey:StudioKey.restorePin.keyCodeKey)
            XCTAssertTrue(ShortcutProfiles.upgrade(d))
            XCTAssertFalse(ShortcutProfiles.upgrade(d))
            verifyGlobal(d)
        }
    }
    func testDoubleClickHasItsOwnPolicyAndNeverSkipsDestroyProtection(){
        isolated{d in
            XCTAssertFalse(PinCloseSource.doubleClick.shouldAsk(destroy:false,defaults:d))
            XCTAssertTrue(PinCloseSource.pointer.shouldAsk(destroy:false,defaults:d))
            XCTAssertTrue(PinCloseSource.keyboard.shouldAsk(destroy:false,defaults:d))
            XCTAssertTrue(PinCloseSource.doubleClick.shouldAsk(destroy:true,defaults:d))
            d.set(false,forKey:"pinAskClickClose")
            d.set(true,forKey:"pinAskDoubleClose")
            XCTAssertTrue(PinCloseSource.doubleClick.shouldAsk(destroy:false,defaults:d))
            XCTAssertFalse(PinCloseSource.pointer.shouldAsk(destroy:false,defaults:d))
            XCTAssertTrue(PinCloseSource.keyboard.shouldAsk(destroy:false,defaults:d))
            XCTAssertTrue(PinCloseSource.doubleClick.shouldAsk(destroy:true,defaults:d))
            let mouse=MouseBook(d)
            XCTAssertEqual(mouse.action(button:0,mods:0,verb:.twice)?.id,"close")
            XCTAssertEqual(mouse.action(button:1,mods:0,verb:.click)?.id,"menu")
        }
    }

    // Use fixed Mac virtual key codes to verify the physical position, even
    // on a non-Latin keyboard or in a Chinese input method.
    private let symbols:[Int:String]=[
        0:"A",1:"S",2:"D",3:"F",4:"H",5:"G",6:"Z",7:"X",8:"C",9:"V",11:"B",12:"Q",
        13:"W",14:"E",15:"R",16:"Y",17:"T",18:"1",19:"2",20:"3",21:"4",22:"6",23:"5",
        24:"=",25:"9",26:"7",27:"-",28:"8",29:"0",30:"]",31:"O",32:"U",33:"[",34:"I",
        35:"P",36:"Return",37:"L",38:"J",40:"K",43:",",47:".",48:"Tab",49:"Space",
        50:"Grave",53:"Esc",96:"F5",120:"F2",122:"F1",123:"←",124:"→",125:"↓",126:"↑",
        240:"",65535:"none"
    ]
    private func token(_ chord:KeyChord)->String {
        let mods=chord.mods
        var name=""
        if mods & controlKey != 0{name+="⌃"}
        if mods & optionKey != 0{name+="⌥"}
        if mods & shiftKey != 0{name+="⇧"}
        if mods & cmdKey != 0{name+="⌘"}
        return name+(symbols[chord.code] ?? "unknown")
    }
    func testAllEightLocalContextsAgainstReference(){
        let sheet:[KeyZone:String]=[
            .common:"""
            exit:Esc close:⌘W copy:⌘C save:⌘S quick:⇧⌘S print:⌘P text:⇧C translate:⌥Q document:⇧E table:⇧Q formula:⇧F board:⌥D
            undo:⌘Z redo:⌘Y clear:⇧⌘Z reedit:⌘E mark1:⇧1 mark2:⇧2 mark3:⇧3 mark4:⇧4 mark5:⇧5
            mark6:⇧6 mark7:⇧7 mark8:⇧8 mark9:⇧9 mark0:⇧0 background:⇧B water:⇧- loupe:⇧= privacy:⇧[
            lens:⌥ color:C point:⌥C format:⇧ cursor.up:W cursor.down:S cursor.left:A cursor.right:D wheelUp:= wheelDown:-
            """,
            .capture:"""
            move.up:↑ move.down:↓ move.left:← move.right:→ shrink.up:⇧↑ shrink.down:⇧↓ shrink.left:⇧← shrink.right:⇧→
            expand.up:⌘↑ expand.down:⌘↓ expand.left:⌘← expand.right:⌘→ all:⌘A snap:Tab nextMode:⌃Tab prevMode:⌃⇧Tab
            olderArea:R newerArea:⇧R older:, newer:. pin:⌘T accept:Return include:Grave detect:Q subtract:E
            showBar:Space help:F1 coord:P refresh:F5 long:L movie:G pause:none window:⌥W codes:none
            """,
            .scroll:"auto:A trimA:J trimB:K restart:L edit:E",
            .pin:"""
            destroy:⌘D destroyAlt:⇧Esc lock:L paste:⌘V top:T annotate:Space shadow:Y prefs:⇧⌘P
            nudge.up:↑ nudge.down:↓ nudge.left:← nudge.right:→ plain:⇧⌘C html:⌥⌘C thumb:R name:F2 hideMarks:H
            newGroup:G others:V hide:B selectPins:⇧A next:Tab
            """,
            .image:"selectReading:⌘A image0:0 image1:1 image2:2 image3:3 image4:4 image5:5 image6:6 image7:7 image8:8 brighter:] dimmer:[ selection:E scan:⇧D",
            .motion:"play:Space step:→ back:← faster:↑ slower:↓ normal:R",
            .text:"selectionText:E noFormat:F selectText:⌘A",
            .live:"freeze:P window0:0 window1:1 window2:2 window3:3 window4:4"
        ]
        isolated{d in
            let keys=LocalKeys(d)
            XCTAssertEqual(Set(sheet.keys),Set(KeyZone.allCases))
            for zone in KeyZone.allCases {
                let expected=sheet[zone]!.split(whereSeparator:\.isWhitespace).map(String.init).sorted()
                let actual=KeySpec.all.filter{$0.zone==zone}.map{$0.id+":"+token(keys.get($0.id))}.sorted()
                XCTAssertEqual(actual,expected,zone.rawValue)
            }
            for spec in KeySpec.all where spec.standard != .none {
                XCTAssertEqual(keys.lookup(spec.standard,in:[spec.zone])?.id,spec.id)
                XCTAssertTrue(keys.conflicts(spec,chord:spec.standard).isEmpty,spec.id)
            }
            XCTAssertTrue(keys.combined)
            XCTAssertEqual(keys.lookup(KeyChord(kVK_ANSI_Keypad1),in:[.image])?.id,"image1")
            XCTAssertEqual(keys.lookup(KeyChord(kVK_ANSI_KeypadPlus),in:[.common])?.id,"wheelUp")
        }
    }
    func testContextOverridesAndRelease(){
        isolated{d in
            let keys=LocalKeys(d)
            for (code,motion,pin) in [(kVK_Space,"play","annotate"),(kVK_ANSI_R,"normal","thumb"),
                                      (kVK_UpArrow,"faster","nudge.up"),(kVK_DownArrow,"slower","nudge.down"),
                                      (kVK_RightArrow,"step","nudge.right"),(kVK_LeftArrow,"back","nudge.left")] {
                let key=KeyChord(code)
                XCTAssertEqual(keys.lookup(key,in:[.motion,.pin,.common])?.id,motion)
                XCTAssertEqual(keys.lookup(key,in:[.image,.pin,.common])?.id,pin)
                keys.assign(KeySpec.index[motion]!,.none)
                XCTAssertEqual(keys.lookup(key,in:[.motion,.pin,.common])?.id,pin)
            }
            keys.reset()
            XCTAssertEqual(keys.lookup(KeyChord(kVK_Space),in:[.motion,.pin,.common])?.id,"play")
            XCTAssertEqual(keys.lookup(KeyChord(kVK_ANSI_D,shiftKey),in:[.image,.pin,.common])?.id,"scan")
            XCTAssertNil(keys.lookup(KeyChord(kVK_ANSI_D,shiftKey),in:KeyZone.screen))
        }
    }
}
