import Foundation

extension OfficeArchive {
    static func safeField(_ cell:String)->String{
        let trimmed=cell.drop(while:{$0.isWhitespace})
        let dangerous=trimmed.first.map{"=+-@".contains($0)}==true && Double(cell)==nil
        return (dangerous ? "'":"")+cell
    }
    static func tableHTML(_ matrix:TableContent,style:TableStyle)->String{
        var out="<html><head><meta charset=\"utf-8\"></head><body><table style=\"border-collapse:collapse\">"
        for (r,row) in matrix.rows.enumerated(){
            out+="<tr>"
            let active=matrix.merges.filter{$0.top<=r && $0.bottom>=r}
            for (c,val) in row.enumerated(){
                let pos=CellPosition(r,c)
                let area=active.first{$0.covers(pos)} ?? .init(pos,pos)
                if pos != area.origin{continue}
                let mask=style.borderMask(area,in:matrix.all)
                var css="padding:4pt;"
                if style.header && r==0{css+="font-weight:bold;"}
                if style.alignment>0{css+="text-align:"+style.horizontal+";"}
                for (i,edge) in ["left","right","top","bottom"].enumerated() where mask & (1<<i) != 0{css+="border-"+edge+":1px solid #999999;"}
                let attrs="rowspan=\"\(area.bottom-area.top+1)\" colspan=\"\(area.right-area.left+1)\""
                out+="<td \(attrs) style=\"\(css)\">"+xml(safeField(val)).replacingOccurrences(of:"\n",with:"<br>")+"</td>"
            }
            out+="</tr>"
        }
        return out+"</table></body></html>"
    }

    private static func styles(_ style:TableStyle)->String{
        var borders="",formats=""
        for n in 0..<16{
            borders+="<border>"
            for (i,name) in ["left","right","top","bottom"].enumerated(){
                borders+=n & (1<<i) != 0 ? "<\(name) style=\"thin\"><color rgb=\"FF9AA4B0\"/></\(name)>":"<\(name)/>"
            }
            borders+="<diagonal/></border>"
        }
        for font in 0...1{
            for mask in 0..<16{
                formats+="<xf numFmtId=\"0\" fontId=\"\(font)\" fillId=\"0\" borderId=\"\(mask)\" xfId=\"0\" applyAlignment=\"1\" applyBorder=\"1\" applyFont=\"1\"><alignment horizontal=\"\(style.horizontal)\" vertical=\"center\" wrapText=\"1\"/></xf>"
            }
        }
        return declaration+"""
        <styleSheet xmlns="\(ns)spreadsheetml/2006/main">
        <fonts count="2"><font><sz val="11"/><name val="Calibri"/></font><font><b/><sz val="11"/><name val="Calibri"/></font></fonts>
        <fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills>
        <borders count="16">\(borders)</borders>
        <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
        <cellXfs count="32">\(formats)</cellXfs>
        <cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>
        </styleSheet>
        """
    }
    static func workbook(_ table:[[String]])->Data{workbook(TableContent(table),style:TableStyle())}
    static func workbook(_ matrix:TableContent,style:TableStyle)->Data{
        let top="xl/workbook.xml",sheet="xl/worksheets/sheet1.xml"
        let excel=ns+"spreadsheetml/2006/main"
        let extra="""
        <Override PartName="/\(sheet)" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>
        <Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>
        """
        var files=package(top,content:"spreadsheetml.sheet",extra:extra)
        files.append(("xl/styles.xml",styles(style)))
        files.append((top,declaration+"""
        <workbook xmlns="\(excel)" xmlns:r="\(nsRel)"><sheets><sheet name="识别表格" sheetId="1" r:id="rId1"/></sheets></workbook>
        """))
        files.append(("xl/_rels/workbook.xml.rels",declaration+"""
        <Relationships xmlns="\(ns)package/2006/relationships"><Relationship Id="rId1" Type="\(nsRel)/worksheet" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Type="\(nsRel)/styles" Target="styles.xml"/></Relationships>
        """))
        var rows="",columns=""
        for (i,width) in matrix.columnWidths.enumerated(){
            columns+="<col min=\"\(i+1)\" max=\"\(i+1)\" width=\"\(max(4,min(255,Int(width/7))))\" customWidth=\"1\"/>"
        }
        for (r,row) in matrix.rows.enumerated(){
            rows+="<row r=\"\(r+1)\">"
            let active=matrix.merges.filter{$0.top<=r && $0.bottom>=r}
            for (c,value) in row.enumerated(){
                let cell=CellPosition(r,c)
                let area=active.first{$0.covers(cell)} ?? .init(cell,cell)
                if cell != area.origin{continue}
                let styleID=style.borderMask(area,in:matrix.all)+(style.header && r==0 ? 16:0)
                let tag="<c r=\"\(cell.name)\" s=\"\(styleID)\""
                // Never turn OCR strings into formulas or truncate long IDs.
                if value.range(of:#"^-?(?:0|[1-9][0-9]{0,11})(?:\.[0-9]{1,7})?$"#,options:.regularExpression) != nil{
                    rows+=tag+"><v>\(value)</v></c>"
                }else{
                    rows+=tag+" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(xml(value))</t></is></c>"
                }
            }
            rows+="</row>"
        }
        var merge=""
        if !matrix.merges.isEmpty{
            merge="<mergeCells count=\"\(matrix.merges.count)\">"+matrix.merges.map{"<mergeCell ref=\"\($0.name)\"/>"}.joined()+"</mergeCells>"
        }
        files.append((sheet,declaration+"""
        <worksheet xmlns="\(excel)"><sheetFormatPr defaultColWidth="20" defaultRowHeight="20"/><cols>\(columns)</cols><sheetData>\(rows)</sheetData>\(merge)</worksheet>
        """))
        return zip(files)
    }
}
