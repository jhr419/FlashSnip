import AppKit

extension TableContent {
    func expandedValues()->[[String]]{
        var output=rows
        for m in merges {
            let value=cell(m.origin)
            for r in m.top...m.bottom{for c in m.left...m.right{output[r][c]=value}}
        }
        return output
    }
}

extension TableEditor{
    func printTable(selection:Bool){
        commit()
        let table=selection ? selected:content
        let v=PrintableSheet(matrix:table,style:style)
        let info=NSPrintInfo.shared.copy() as! NSPrintInfo
        if v.bounds.width>700{info.orientation = .landscape}
        info.horizontalPagination = .fit;info.verticalPagination = .automatic
        info.isHorizontallyCentered=true;info.isVerticallyCentered=false
        NSPrintOperation(view:v,printInfo:info).run()
    }
}

final class PrintableSheet:NSView{
    let matrix:TableContent
    let style:TableStyle
    let xs:[CGFloat]
    let ys:[CGFloat]
    override var isFlipped:Bool{true}
    required init?(coder:NSCoder){fatalError()}
    init(matrix:TableContent,style:TableStyle){
        self.matrix=matrix;self.style=style
        var xx=[CGFloat(1)],yy=[CGFloat(1)]
        for x in matrix.columnWidths{xx.append((xx.last ?? 1)+max(x*0.82,36))}
        for (r,row) in matrix.rows.enumerated(){
            let active=matrix.merges.filter{$0.top<=r && $0.bottom>=r}
            var h:CGFloat=23
            for (c,s) in row.enumerated() where !s.isEmpty{
                let area=active.first{$0.covers(.init(r,c))} ?? .init(r,c,r,c)
                let size=CGSize(width:xx[area.right+1]-xx[c]-10,height:CGFloat.greatestFiniteMagnitude)
                let measured=(s as NSString).boundingRect(with:size,options:[.usesLineFragmentOrigin,.usesFontLeading],attributes:Self.attrs(style,r,s))
                h=max(h,ceil(measured.height)+9)
            }
            yy.append((yy.last ?? 1)+h)
        }
        xs=xx;ys=yy
        super.init(frame:CGRect(x:0,y:0,width:(xx.last ?? 1)+1,height:(yy.last ?? 1)+1))
    }
    static func attrs(_ style:TableStyle,_ r:Int,_ value:String)->[NSAttributedString.Key:Any]{
        let para=NSMutableParagraphStyle()
        para.lineBreakMode = .byWordWrapping
        switch style.alignment{
        case 1:para.alignment = .left
        case 2:para.alignment = .center
        case 3:para.alignment = .right
        default:para.alignment=TableContent.number(value)==nil ? .natural:.right
        }
        return [.font:style.header && r==0 ? NSFont.boldSystemFont(ofSize:11):NSFont.systemFont(ofSize:11),.paragraphStyle:para,.foregroundColor:NSColor.black]
    }
    override func draw(_ dirtyRect:NSRect){
        NSColor.white.setFill();dirtyRect.fill()
        NSColor(white:0.42,alpha:1).setStroke()
        var seen=Set<CellArea>()
        for (r,row) in matrix.rows.enumerated() where ys[r+1]>=dirtyRect.minY && ys[r]<=dirtyRect.maxY{
            let active=matrix.merges.filter{$0.top<=r && $0.bottom>=r}
            for c in row.indices {
                let area=active.first{$0.covers(.init(r,c))} ?? .init(r,c,r,c)
                guard seen.insert(area).inserted else{continue}
                let box=CGRect(x:xs[area.left],y:ys[area.top],width:xs[area.right+1]-xs[area.left],height:ys[area.bottom+1]-ys[area.top])
                if style.border==2{let p=NSBezierPath(rect:box);p.lineWidth=0.5;p.stroke()}
                let s=matrix.cell(area.origin)
                (s as NSString).draw(with:box.insetBy(dx:5,dy:4),options:[.usesLineFragmentOrigin,.usesFontLeading],attributes:Self.attrs(style,area.top,s))
            }
        }
        if style.border==1{NSBezierPath(rect:bounds.insetBy(dx:1,dy:1)).stroke()}
    }
    override func adjustPageHeightNew(_ newBottom:UnsafeMutablePointer<CGFloat>,top:CGFloat,bottom:CGFloat,limit:CGFloat){
        guard let y=ys.last(where:{$0>top+0.5 && $0<=bottom && $0>=limit}) else{return}
        if y<bounds.maxY-1{newBottom.pointee=y}
    }
}
