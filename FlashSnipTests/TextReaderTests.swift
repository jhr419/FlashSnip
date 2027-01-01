import AppKit
import XCTest

final class TextReaderTests: XCTestCase {
    private func field(_ value:String,_ x:CGFloat,_ y:CGFloat,_ w:CGFloat=0.08) -> OCRTextObservation {
        OCRTextObservation(text:value,boundingBox:CGRect(x:x,y:y,width:w,height:0.035))
    }
    func testSparseGridPreservesBlanksAndExcludesHeadingAndFooter() throws {
        let lines=[
            field("Receipt",0.14,0.96,0.3),
            field("Fruit",0.09,0.9),field("Price",0.39,0.9),field("Qty",0.72,0.9),
            field("Apple",0.09,0.84),field("12",0.73,0.84),
            field("Pear",0.09,0.78),field("10",0.40,0.78),field("46",0.72,0.78),
            field("End",0.14,0.72)
        ]
        let tables=GridInference.detect(lines)
        XCTAssertEqual(tables.count,1)
        let table=try XCTUnwrap(tables.first)
        XCTAssertEqual(table.rows,[["Fruit","Price","Qty"],["Apple","","12"],["Pear","10","46"]])
        XCTAssertGreaterThan(table.area.minY,0.77)
        XCTAssertLessThan(table.area.maxY,0.94)
    }
    func testSeparateTablesAndProse() {
        let data = [field("A",0.1,0.9),field("B",0.65,0.9),field("C",0.1,0.85),field("D",0.65,0.85),
                    field("notes",0.25,0.60),field("item",0.21,0.5),field("pieces",0.76,0.5),
                    field("apple",0.21,0.44),field("8",0.77,0.44)]
        XCTAssertEqual(GridInference.detect(data).map(\.rows),[[["A","B"],["C","D"]],[["item","pieces"],["apple","8"]]])
        XCTAssertTrue(GridInference.detect(data.filter{$0.boundingBox.minX<0.5}).isEmpty)
    }
    func testGraphemeGeometryIgnoresExtraModelTokens() throws {
        let line=LocalTextLine(text:"甲👩🏼‍💻e\u{301}",x:0,y:0.5,width:0.8,height:0.1,
                               confidence:0.98,anchors:[0.1,0.2,0.3,0.5,0.7,0.9],vertical:false)
        let result=try XCTUnwrap(line.observation())
        let edges=try XCTUnwrap(result.selectionEdges)
        XCTAssertEqual(edges.count,4)
        XCTAssertEqual(edges,edges.sorted())
        XCTAssertEqual(edges.last,1)
        let emoji=try XCTUnwrap(result.text.range(of:"👩🏼‍💻"))
        XCTAssertGreaterThan(result.boundingBox(for:emoji)?.width ?? 0,0.1)
    }
    func testMixedScriptSelectionUsesMeasuredCJKWidth() throws {
        let line=LocalTextLine(text:"拾i",x:0.2,y:0.2,width:0.2,height:0.1,
                               confidence:0.99,anchors:[0.5,0.91],vertical:false)
        let o=try XCTUnwrap(line.observation())
        XCTAssertEqual(ReadingFocus.letter(CGPoint(x:0.33,y:0.25),in:o),0)
        XCTAssertEqual(ReadingFocus.letter(CGPoint(x:0.36,y:0.25),in:o),1)
        XCTAssertEqual(ReadingFocus.piece(o,range:0..<1).width,0.141,accuracy:0.0001)
    }
    func testPendingDocumentCancellationAndLateReplyAreIdempotent() async {
        let ticket=OCRPageTicket()
        ticket.finish()
        let aborted:Data?=await withCheckedContinuation{ continuation in
            XCTAssertFalse(ticket.register(continuation))
        }
        XCTAssertNil(aborted)
        let second=OCRPageTicket()
        let answer:Data?=await withCheckedContinuation{ continuation in
            XCTAssertTrue(second.register(continuation))
            second.finish(Data([1]))
            second.finish(Data([2]))
            second.finish()
        }
        XCTAssertEqual(answer,Data([1]))
    }
}
