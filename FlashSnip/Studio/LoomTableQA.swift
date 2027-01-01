#if DEBUG
import Foundation
import AppKit
import SwiftUI

extension LoomQA {
    static func testTable() async throws{
        var style=TableStyle()
        style.header=true;style.alignment=2;style.border=2
        let suite="local.pinloom.grid."+UUID().uuidString
        let defaults=UserDefaults(suiteName:suite)!
        defer{defaults.removePersistentDomain(forName:suite)}
        let grid=TableEditor([["项目","英文","数量"],["蓝莓","Blueberry","56"],["苹果","Apple","19"],["合计","Total","75"]],style:style,defaults:defaults)
        let model=ReadingSession(image:fixture(),mode:.table)
        model.sheets=[grid]
        let canvas=GridSurface(grid)
        let win=NSWindow(contentRect:NSRect(x:0,y:0,width:590,height:330),styleMask:.borderless,backing:.buffered,defer:false)
        win.isReleasedWhenClosed=false;win.contentView=NSView(frame:win.frame)
        win.contentView?.addSubview(canvas)
        win.setFrameOrigin(.init(x:-12000,y:-8000));win.alphaValue=0;win.animationBehavior = .none;win.orderBack(nil)
        defer{win.orderOut(nil);win.close()}
        func mouse(_ kind:NSEvent.EventType,_ x:Int,_ y:Int,_ clicks:Int=1) {
            let point=canvas.convert(CGPoint(x:x,y:y),to:nil)
            guard let event=NSEvent.mouseEvent(with:kind,location:point,modifierFlags:[],timestamp:10,windowNumber:win.windowNumber,context:nil,eventNumber:1,clickCount:clicks,pressure:1) else{return}
            switch kind{
            case .leftMouseDown:canvas.mouseDown(with:event)
            case .leftMouseDragged:canvas.mouseDragged(with:event)
            default:canvas.mouseUp(with:event)
            }
        }
        mouse(.leftMouseDown,191,72);mouse(.leftMouseDragged,326,99);mouse(.leftMouseUp,326,99)
        let stats=grid.content.stats()
        check(grid.content.selection.name=="B2:C3" && stats.count==4 && stats.numbers==2 && stats.mean==37.5 && stats.sum==75,"drag rectangle and live table statistics")
        mouse(.leftMouseDown,10,99)
        check(grid.content.selection.name=="A3:C3","select row header")
        mouse(.leftMouseDown,239,12)
        check(grid.content.selection.name=="B1:B4","select column header")
        mouse(.leftMouseDragged,327,12);mouse(.leftMouseUp,327,12)
        check(grid.content.selection.name=="B1:C4","drag multiple column headers")
        mouse(.leftMouseDown,163,13);mouse(.leftMouseDragged,200,13);mouse(.leftMouseUp,200,13)
        check(grid.content.columnWidths[0]==161,"drag resize column")
        mouse(.leftMouseDown,200,13,2)
        check(grid.content.columnWidths[0]<124 && grid.content.columnWidths[0]>=48,"double-click fit column")
        mouse(.leftMouseDown,57,72,2)
        let field=canvas.subviews.compactMap{$0 as? NSTextField}.first
        if let editor=field?.currentEditor(){editor.string="Berries"}else{field?.stringValue="Berries"}
        let pb=NSPasteboard.withUniqueName()
        defer{pb.releaseGlobally()}
        grid.copy(true,to:pb)
        check(field != nil && pb.string(forType:.string)=="Berries" && model.table[1][0]=="Berries","editor commits when clicking copy directly")
        grid.undo();check(model.table[1][0]=="蓝莓","undo double-click edit")
        grid.redo();check(model.table[1][0]=="Berries","redo double-click edit");grid.undo()
        grid.select(.init(2,2,2,2));grid.sort(1)
        check(grid.content.rows.map{$0[0]}==["项目","苹果","蓝莓","合计"],"numeric sort and preserve header")
        let next=TableEditor([["X"],["10"],["2"]],style:style,defaults:defaults)
        check(next.content.rows[1][0]=="2","sorting preference applies to next first column")
        grid.set("Apple II",at:.init(1,1));grid.sort(0)
        check(model.table[2][1]=="Apple II" && model.table[1][0]=="蓝莓","restore original order retaining edits")
        grid.select(.init(1,1,2,2));grid.copy(true,to:pb)
        check(pb.string(forType:.string)=="Blueberry\t56\nApple II\t19" && pb.string(forType:.html)?.contains("text-align:center")==true,"selected TSV and styled HTML")
        grid.change{$0.merge()}
        grid.copy(true,to:pb)
        check(grid.content.merges==[.init(1,1,2,2)] && !grid.content.canSort && grid.content.rows[2][2].isEmpty && pb.string(forType:.html)?.contains("rowspan=\"2\" colspan=\"2\"")==true,"rectangular merge in clipboard, disable vertical sort")
        grid.select(.init(2,2,2,2))
        check(grid.content.selection.name=="B2:C3","expand selected area around merged cells")
        grid.change{$0.split()};check(grid.content.merges.isEmpty,"split merged cell")
        grid.undo();grid.undo()
        check(model.table[2][2]=="19","undo merge and restore underlying values")
        grid.change{$0.transpose()}
        check(grid.content.cols==4 && model.table[2][1]=="56","transpose maintains cell data");grid.undo()
        grid.select(.init(1,0,1,0));grid.change{$0.insert(row:true)};grid.change{$0.insert(row:false)}
        check(grid.content.rowCount==5 && grid.content.cols==4 && model.table[3][2]=="Apple II","insert row and column")
        grid.change{$0.remove(row:false)};grid.change{$0.remove(row:true)}
        check(grid.content.rowCount==4 && grid.content.cols==3 && model.table[2][1]=="Apple II","remove row and column")
        grid.select(.init(3,2,3,2));canvas.pasteText("10\t00123\r\n20\t=SUM(C4:C5)\r\n")
        check(grid.content.selection.name=="C4:D5" && grid.content.rows[4][2]=="20" && grid.content.columnWidths.count==4,"paste TSV extends rectangular sheet")
        grid.copy(true,to:pb)
        check(pb.string(forType:.string)?.contains("'=SUM")==true,"protect clipboard from formula interpretation")
        grid.select(.init(3,0,4,1));grid.change{$0.merge()}
        check(grid.content.merges==[.init(3,0,4,1)] && model.table[3][0]=="合计","merge keeps only top-left content")
        check(grid.content.expandedValues()[4][1]=="合计" && grid.content.rows[4][1]=="","non-destructive CSV merge filling")
        let page=PrintableSheet(matrix:grid.content,style:style)
        try save("grid-print.pdf",page.dataWithPDF(inside:page.bounds))
        try save("grid-formatted.xlsx",OfficeArchive.workbook(grid.content,style:style))
        try save("grid-formatted.csv",Data(OfficeArchive.csv(grid.content.rows).utf8))
        grid.undo();grid.undo()
        grid.set("Apple",at:.init(2,1))
        grid.select(.init(1,1,2,2))
        try await render(ReadingPanel(model:model),size:.init(width:978,height:640),name:"grid-reading")
        try await render(ReadingGrid(model:model,grid:grid),size:.init(width:398,height:343),name:"grid-standalone")
        var t=TableContent([["123","A","B"]])
        t.selection=t.all;t.remove(row:true);t.selection=t.all;t.remove(row:false)
        check(t.rows==[[""]] && t.cols==1 && t.order==[0],"deleting entire table retains one editable cell")
        check(TableContent.number(" 1,234.56 ")==1234.56 && TableContent.number("￥78")==78 && TableContent.number("10%")==0.1 && TableContent.number("1,2")==nil,"numeric grouping, currency and percentages")
    }
}
#endif
