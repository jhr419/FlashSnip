import AppKit
import Carbon
import XCTest

@MainActor
final class NumberFlowTests:XCTestCase {
    private func withView(_ run:(OverlayView, UserDefaults)->Void){
        let suite="local.pinloom.test.numbers."+UUID().uuidString
        let defaults=UserDefaults(suiteName:suite)!
        defer{defaults.removePersistentDomain(forName:suite)}
        let v=OverlayView(frame:.init(x:0,y:0,width:850,height:480))
        v.sequence.defaults=defaults
        v.currentNumberFormat = .decimal
        v.currentTool = .number
        run(v,defaults)
    }
    private func badge(_ n:Int,_ f:NumberFormat = .decimal)->Annotation {
        let a=Annotation(tool:.number,startPoint:.init(x:32,y:30),endPoint:.init(x:35,y:30),color:.blue,strokeWidth:3)
        a.number=n;a.numberFormat=f;return a
    }
    @discardableResult
    private func put(_ v:OverlayView)->Int{
        let h=NumberToolHandler()
        v.activeAnnotation=h.start(at:.init(x:300,y:120),canvas:v)
        h.finish(canvas:v)
        return v.annotations.last!.number!
    }
    func testPerFormatWithManualOverrideAndUndo(){
        withView{v,_ in
            XCTAssertEqual(put(v),1)
            v.setNextNumber(5)
            XCTAssertEqual(put(v),5)
            v.currentNumberFormat = .roman;XCTAssertEqual(put(v),1)
            v.currentNumberFormat = .decimal
            XCTAssertEqual(put(v),6)
            v.undo();XCTAssertEqual(v.nextNumberValue,6)
            v.redo();XCTAssertEqual(v.nextNumberValue,7)
            v.setNextNumber(2)
            XCTAssertEqual(put(v),2);XCTAssertEqual(put(v),3)
        }
    }
    func testSharedCursorIsOptInAndResets(){
        withView{v,d in
            d.set(true,forKey:"loomNumberZero")
            XCTAssertEqual(put(v),0)
            let second=OverlayView()
            second.currentNumberFormat = .decimal;second.sequence.defaults=d
            XCTAssertEqual(second.nextNumberValue,0)
            d.set(true,forKey:"loomNumberGlobal")
            XCTAssertEqual(put(v),1);XCTAssertEqual(put(second),2)
            XCTAssertEqual(v.nextNumberValue,3)
            second.currentNumberFormat = .han
            XCTAssertEqual(put(second),1);XCTAssertEqual(v.nextNumberValue,3)
            NumberSequence.resetShared(d)
            var s=NumberSequence();s.defaults=d
            XCTAssertEqual(s.next(.decimal,on:[]),0)
            XCTAssertEqual(s.next(.han,on:[]),1)
        }
    }
    func testRemoveGapAndUndoPreserveIdentityAndFormat(){
        withView{v,_ in
            let orig=[badge(1),badge(2),badge(3),badge(4),badge(3,.roman),badge(6)]
            v.setAnnotations(orig)
            v.deleteLayers([orig[1]])
            XCTAssertEqual(v.annotations.compactMap(\.number),[1,2,3,3,6])
            XCTAssertTrue(v.annotations[3]===orig[4])
            XCTAssertEqual(orig[2].number,3)
            v.undo()
            XCTAssertTrue(zip(v.annotations,orig).allSatisfy{$0.0===$0.1})
            v.redo()
            XCTAssertEqual(v.annotations.compactMap(\.number),[1,2,3,3,6])
        }
    }
    func testGroupDeleteDoesNotBreakDuplicates(){
        withView{v,d in
            let orig=[badge(1),badge(2),badge(2),badge(3),badge(4),badge(5),badge(10)]
            v.setAnnotations(orig)
            v.deleteLayers([orig[1],orig[3],orig[4]])
            XCTAssertEqual(v.annotations.compactMap(\.number),[1,2,3,10])
            v.undo()
            XCTAssertEqual(v.annotations.count,7)
            d.set(false,forKey:"loomNumberCompact")
            v.deleteLayers([orig[1],orig[2]])
            XCTAssertEqual(v.annotations.compactMap(\.number),[1,3,4,5,10])
        }
    }
    func testDuplicateUsesLargestOnlyInSameSequence(){
        withView{v,_ in
            let orig=[badge(9),badge(51,.alpha),badge(3)]
            v.setAnnotations(orig);v.selectAnnotations([orig[2]])
            v.duplicateSelectedAnnotations()
            XCTAssertEqual(v.annotations.last?.number,10)
            XCTAssertEqual(v.nextNumberValue,11)
            v.undo()
            XCTAssertEqual(v.annotations.count,3)
        }
    }
    func testChineseAndExtremeArchiveValues(){
        let cases=[1:"一",10:"十",11:"十一",107:"一百零七",110:"一百一十",1001:"一千零一",1010:"一千零一十",9999:"九千九百九十九"]
        for (n,s) in cases { XCTAssertEqual(NumberFormat.han.format(n),s) }
        withView{v,_ in
            v.setAnnotations([badge(.max)])
            XCTAssertEqual(v.nextNumberValue,9999)
            v.setNextNumber(.min);XCTAssertEqual(v.nextNumberValue,0)
            v.currentNumberFormat = .roman;v.setNextNumber(.min);XCTAssertEqual(v.nextNumberValue,1)
            v.setNextNumber(.max);XCTAssertEqual(v.nextNumberValue,3999)
            let a=badge(407,.han)
            let restored=AnnotationSerializer.encode([a]).flatMap{AnnotationSerializer.decode($0,requireAll:true)}
            XCTAssertEqual(restored?.first?.numberFormat,.han)
            XCTAssertEqual(restored?.first?.number,407)
        }
    }
    func testNextStyleAppliesToNewMarksAndRoundTrips(){
        withView{v,d in
            _=put(v)
            var style=AnnotationDetails()
            style.badge = .square;style.badgeScale=1.2;style.pointerScale=2.4;style.badgeInk="#FFCCFF"
            v.sequence.save(style)
            _=put(v)
            XCTAssertNil(v.annotations.first?.details)
            XCTAssertEqual(v.annotations.last?.details,style)
            let restored=AnnotationSerializer.encode(v.annotations).flatMap{AnnotationSerializer.decode($0,requireAll:true)}
            XCTAssertEqual(restored?.last?.details,style)
            d.set(Int.max,forKey:"loomNumberPointer")
            XCTAssertNil(v.sequence.style.pointerScale)
        }
    }
    func testUndoGroupThenDeleteAndReAdd(){
        withView{v,d in
            d.set(true,forKey:"loomNumberGlobal")
            let orig=[badge(1),badge(2)]
            v.setAnnotations(orig);v.selectAnnotations(orig);v.duplicateSelectedAnnotations()
            XCTAssertEqual(v.nextNumberValue,5)
            v.undo();XCTAssertEqual(v.nextNumberValue,3)
            v.redo();XCTAssertEqual(v.nextNumberValue,5)
            v.deleteLayers([orig[1]])
            XCTAssertEqual(v.nextNumberValue,4)
            v.undo();XCTAssertEqual(v.nextNumberValue,5)
        }
    }
    func testActualKeyEventsAndToolbar(){
        withView{v,_ in
            v.applySelection(v.bounds)
            func event(_ code:Int,_ mods:NSEvent.ModifierFlags=[])->NSEvent {
                NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:mods,timestamp:1,windowNumber:0,context:nil,characters:"z",charactersIgnoringModifiers:"z",isARepeat:false,keyCode:UInt16(code))!
            }
            XCTAssertTrue(v.detailKeys(event(kVK_ANSI_Z)))
            XCTAssertEqual(v.nextNumberValue,2)
            XCTAssertTrue(v.detailKeys(event(kVK_ANSI_X)))
            XCTAssertFalse(v.detailKeys(event(kVK_ANSI_Z,.command)))
            XCTAssertEqual(put(v),1)
            let row=ToolOptionsRowView(frame:.zero);row.overlayView=v;row.rebuild(for:.number)
            let step=row.viewWithTag(1708) as? NSStepper
            let preview=row.viewWithTag(1709) as? NSButton
            XCTAssertEqual(step?.integerValue,2);XCTAssertEqual(preview?.title,"2")
            step?.integerValue=21
            if let step,let action=step.action{XCTAssertTrue(step.sendAction(action,to:step.target))}
            XCTAssertEqual(put(v),21)
            row.refreshNumberPreview();XCTAssertEqual(preview?.title,"22")
        }
    }
}
