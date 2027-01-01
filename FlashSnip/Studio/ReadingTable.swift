import Foundation
import AppKit
import Combine

nonisolated struct CellPosition:Hashable {
    var row:Int
    var col:Int
    init(_ r:Int,_ c:Int){row=r;col=c}
    static let first=CellPosition(0,0)
    var name:String{OfficeArchive.colName(col)+String(row+1)}
}

nonisolated struct CellArea:Equatable,Hashable {
    var top:Int
    var left:Int
    var bottom:Int
    var right:Int
    init(_ a:CellPosition,_ b:CellPosition){
        top=min(a.row,b.row);bottom=max(a.row,b.row)
        left=min(a.col,b.col);right=max(a.col,b.col)
    }
    init(_ r:Int,_ c:Int,_ y:Int,_ x:Int){self.init(.init(r,c),.init(y,x))}
    var origin:CellPosition{.init(top,left)}
    var last:CellPosition{.init(bottom,right)}
    var name:String{origin==last ? origin.name:origin.name+":"+last.name}
    var count:Int{(right-left+1)*(bottom-top+1)}
    func covers(_ p:CellPosition)->Bool{p.row>=top && p.row<=bottom && p.col>=left && p.col<=right}
    func overlaps(_ a:CellArea)->Bool{top<=a.bottom && bottom>=a.top && left<=a.right && right>=a.left}
    func union(_ a:CellArea)->CellArea{CellArea(min(top,a.top),min(left,a.left),max(bottom,a.bottom),max(right,a.right))}
    func moved(_ dy:Int,_ dx:Int)->CellArea{CellArea(top+dy,left+dx,bottom+dy,right+dx)}
    var flipped:CellArea{CellArea(left,top,right,bottom)}
}

struct TableContent:Equatable {
    var rows:[[String]]
    var merges:[CellArea]
    var order:[Int]
    var columnWidths:[CGFloat]
    var selection=CellArea(0,0,0,0)
    var rowCount:Int{rows.count}
    var cols:Int{columnWidths.count}
    var all:CellArea{.init(0,0,rowCount-1,cols-1)}
    init(_ input:[[String]],merged:[CellArea]=[]){
        let width=max(1,input.map(\.count).max() ?? 1)
        rows=input.isEmpty ? [[""]]:input.map{row in row+Array(repeating:"",count:width-row.count)}
        columnWidths=Array(repeating:124,count:width)
        order=Array(rows.indices)
        merges=[]
        for area in merged where area.count>1 && all.covers(area.origin) && all.covers(area.last) && !merges.contains(where:{$0.overlaps(area)}){merges.append(area)}
        selection=expanded(selection)
    }
    func cell(_ p:CellPosition)->String{
        guard rows.indices.contains(p.row),rows[p.row].indices.contains(p.col) else{return ""}
        return rows[p.row][p.col]
    }
    func clamp(_ p:CellPosition)->CellPosition{.init(min(rowCount-1,max(0,p.row)),min(cols-1,max(0,p.col)))}
    func expanded(_ area:CellArea)->CellArea{
        var result=CellArea(clamp(area.origin),clamp(area.last))
        repeat {
            let before=result
            for merge in merges where merge.overlaps(result){result=result.union(merge)}
            if before==result{return result}
        }while true
    }
    func slice(_ area:CellArea)->TableContent{
        let bounds=expanded(area)
        var result=TableContent((bounds.top...bounds.bottom).map{r in Array(rows[r][bounds.left...bounds.right])},
                                merged:merges.filter{$0.overlaps(bounds)}.map{$0.moved(-bounds.top,-bounds.left)})
        result.columnWidths=Array(columnWidths[bounds.left...bounds.right])
        return result
    }
    static func number(_ source:String)->Double?{
        var clean=source.trimmingCharacters(in:.whitespacesAndNewlines)
        let percent=clean.hasSuffix("%")
        if percent{clean.removeLast()}
        if clean.first.map({"￥¥$€£".contains($0)})==true{clean.removeFirst()}
        if clean.contains(",") {
            guard clean.range(of:#"^[+-]?\d{1,3}(,\d{3})+(\.\d+)?$"#,options:.regularExpression) != nil else{return nil}
            clean=clean.replacingOccurrences(of:",",with:"")
        }
        guard let n=Double(clean),n.isFinite else{return nil}
        return percent ? n/100:n
    }
    func stats()->(count:Int,numbers:Int,sum:Double,mean:Double){
        var n=0,total=0.0,count=0
        for r in selection.top...selection.bottom{
            for c in selection.left...selection.right{
                let s=rows[r][c]
                if !s.isEmpty{count+=1}
                if let number=Self.number(s){n+=1;total+=number}
            }
        }
        return(count,n,total,n>0 ? total/Double(n):0)
    }
    var canSort:Bool{!merges.contains{$0.bottom != $0.top}}
    mutating func sort(_ direction:Int,header:Bool){
        guard canSort else{return}
        let column=selection.left
        let keep=header && direction != 0 ? 1:0
        let before=rows,positions=order
        var permutation=Array(0..<keep)
        permutation+=Array(keep..<rowCount).sorted{a,b in
            if direction==0{return positions[a]<positions[b]}
            let va=before[a][column],vb=before[b][column]
            if va.isEmpty != vb.isEmpty{return vb.isEmpty}
            let na=Self.number(va),nb=Self.number(vb)
            if let na,let nb,na != nb{return direction==1 ? na<nb:na>nb}
            if (na != nil) != (nb != nil){return na != nil}
            let compare=va.localizedStandardCompare(vb)
            return compare == .orderedSame ? a<b:compare == (direction==1 ? .orderedAscending:.orderedDescending)
        }
        rows=permutation.map{before[$0]};order=permutation.map{positions[$0]}
        let indices=Dictionary(uniqueKeysWithValues:permutation.enumerated().map{($0.element,$0.offset)})
        merges=merges.map{m in m.moved((indices[m.top] ?? m.top)-m.top,0)}
        let r=indices[selection.top] ?? 0
        selection=expanded(.init(r,column,r,column))
    }
    mutating func blank(_ range:CellArea){
        for r in range.top...range.bottom {for c in range.left...range.right{rows[r][c]=""}}
    }
    mutating func merge(){
        let region=selection,first=cell(region.origin)
        guard region.count>1 else{return}
        merges.removeAll{$0.overlaps(region)};blank(region)
        rows[region.top][region.left]=first;merges.append(region)
    }
    mutating func split(){
        let area=selection;merges.removeAll{$0.overlaps(area)}
    }
    mutating func transpose(){
        let old=rows
        rows=(0..<cols).map{c in old.map{$0[c]}}
        order=Array(rows.indices);columnWidths=Array(repeating:124,count:old.count)
        merges=merges.map(\.flipped)
        selection=selection.flipped
    }
    mutating func insert(row:Bool,before:Bool=false){
        if !row {let oldOrder=order,oldWidths=columnWidths
            transpose()
            let pos=before ? selection.top:selection.bottom+1
            insert(row:true,before:before);transpose()
            order=oldOrder;columnWidths=oldWidths;columnWidths.insert(124,at:pos)
            return
        }
        let pos=before ? selection.top:selection.bottom+1
        let rank=pos==0 ? 0:order[pos-1]+1
        order=order.map{$0>=rank ? $0+1:$0};order.insert(rank,at:pos)
        rows.insert(Array(repeating:"",count:cols),at:pos)
        merges=merges.map{a in
            if a.top>=pos{return a.moved(1,0)}
            if a.bottom>=pos{return .init(a.top,a.left,a.bottom+1,a.right)}
            return a
        }
        selection=expanded(.init(pos,selection.left,pos,selection.left))
    }
    mutating func remove(row:Bool){
        if !row{
            let oldOrder=order;var widths=columnWidths
            widths.removeSubrange(selection.left...selection.right)
            transpose();remove(row:true);transpose()
            order=oldOrder;columnWidths=widths.isEmpty ? [124]:widths
            return
        }
        let start=selection.top,end=selection.bottom,amount=end-start+1,c=selection.left
        let before=rows
        rows.removeSubrange(start...end);order.removeSubrange(start...end)
        if rows.isEmpty{rows=[Array(repeating:"",count:cols)];order=[0]}
        var kept=[CellArea]()
        for m in merges{
            if m.bottom<start{kept.append(m);continue}
            if m.top>end{kept.append(m.moved(-amount,0));continue}
            if m.top>=start && m.bottom<=end{continue}
            let newTop=min(m.top,start),newBottom=max(start-1,m.bottom-amount)
            if newTop>newBottom{continue}
            let reduced=CellArea(newTop,m.left,newBottom,m.right)
            if m.top>=start {rows[newTop][m.left]=before[m.top][m.left]}
            if reduced.count>1{kept.append(reduced)}
        }
        merges=kept;selection=expanded(.init(start,c,start,c))
    }
}

struct TableStyle:Equatable{
    var border:Int
    var alignment:Int
    var header:Bool
    init(_ d:UserDefaults = .standard){
        border=min(2,max(0,d.integer(forKey:"loomTableBorders")))
        alignment=min(3,max(0,d.integer(forKey:"loomTableAlignment")))
        header=d.bool(forKey:"loomTableHeader")
    }
    var horizontal:String{["general","left","center","right"][alignment]}
    func borderMask(_ area:CellArea,in full:CellArea)->Int{
        guard border==1 else{return border==2 ? 15:0}
        return (area.left==full.left ? 1:0)+(area.right==full.right ? 2:0)+(area.top==full.top ? 4:0)+(area.bottom==full.bottom ? 8:0)
    }
}

final class TableEditor:ObservableObject,Identifiable{
    let id=UUID()
    @Published var content:TableContent
    @Published var style=TableStyle(){didSet{
        let d=settings
        d.set(style.border,forKey:"loomTableBorders");d.set(style.alignment,forKey:"loomTableAlignment");d.set(style.header,forKey:"loomTableHeader")
    }}
    @Published var scale:CGFloat=1
    var settings:UserDefaults = .standard
    @Published var fontSize:CGFloat=13
    @Published private(set) var previous=[TableContent]()
    @Published private(set) var upcoming=[TableContent]()
    weak var canvas:GridSurface?
    init(_ rows:[[String]],merges:[CellArea]=[],style:TableStyle=TableStyle(),defaults:UserDefaults = .standard){
        settings=defaults;self.style=style
        var table=TableContent(rows,merged:merges)
        let direction=defaults.integer(forKey:"loomTableSort")
        if direction==1 || direction == -1{table.sort(direction,header:style.header)}
        content=table
    }
    func commit(){canvas?.finish(true)}
    var canMerge:Bool{content.selection.count>1 && !content.merges.contains(content.selection)}
    var canSplit:Bool{let area=content.selection;return content.merges.contains{$0.overlaps(area)}}
    var selected:TableContent{content.slice(content.selection)}
    func select(_ area:CellArea){let next=content.expanded(area);if next != content.selection{content.selection=next}}
    func change(_ action:(inout TableContent)->Void){
        commit()
        var draft=content
        action(&draft)
        guard draft != content else{return}
        previous.append(content);if previous.count>60{previous.removeFirst()}
        upcoming=[];content=draft
    }
    func undo(){commit();if let old=previous.popLast(){upcoming.append(content);content=old}}
    func redo(){commit();if let new=upcoming.popLast(){previous.append(content);content=new}}
    func set(_ str:String,at p:CellPosition){
        guard content.all.covers(p) else{return}
        change{$0.rows[p.row][p.col]=str}
    }
    func sort(_ direction:Int){
        guard content.canSort else{return}
        let direction=direction==2 ? -1:direction
        let header=style.header;change{$0.sort(direction,header:header)}
        settings.set(direction,forKey:"loomTableSort")
    }
    func save(_ ext:String,selection:Bool){
        commit()
        let output=selection ? selected:content
        var rows=output.rows,format=ext
        if ext=="csv" && !output.merges.isEmpty {
            let dialog=NSAlert()
            dialog.messageText="CSV 会把合并区域拆成多个单元格"
            dialog.informativeText="可以只保留左上角的内容、填充合并区域内的每个单元格，或用 XLSX 保留合并与格式。"
            for item in ["只保留左上角","填充每一格","改存 XLSX","取消"]{dialog.addButton(withTitle:item)}
            dialog.buttons.last?.keyEquivalent="\u{1b}"
            switch dialog.runModal(){
            case .alertFirstButtonReturn:break
            case .alertSecondButtonReturn:rows=output.expandedValues()
            case .alertThirdButtonReturn:format="xlsx"
            default:return
            }
        }
        let bytes=format=="xlsx" ? OfficeArchive.workbook(output,style:style):Data(("\u{FEFF}"+OfficeArchive.csv(rows)).utf8)
        Loom.save(data:bytes,title:selection ? "选中区域":"识别表格",ext:format)
    }
    func open(){
        commit()
        let url=TmpScratchDirectory.makeURL(filename:"识别表格.xlsx")
        do{
            try OfficeArchive.workbook(content,style:style).write(to:url,options:.withoutOverwriting)
            if !NSWorkspace.shared.open(url){throw StudioError("没有找到能打开 XLSX 的应用。请先保存表格。")}
        }catch{Loom.warn(error.localizedDescription)}
    }
    func copy(_ selection:Bool,to pb:NSPasteboard = .general){
        commit()
        let matrix=selection ? selected:content
        let html=OfficeArchive.tableHTML(matrix,style:style)
        let text=matrix.rows.map{$0.map{OfficeArchive.safeField($0)}.joined(separator:"\t")}.joined(separator:"\n")
        pb.clearContents();pb.setString(text,forType:.string);pb.setString(html,forType:.html)
    }
}
