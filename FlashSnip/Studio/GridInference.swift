import CoreGraphics
import Foundation

/// Conservative fallback for screenshots of column-aligned data. Only
/// repeated complete rows establish a column layout. Incomplete rows between
/// them preserve the positions of blank cells. A page heading or footnote
/// outside that run remains ordinary document text.
nonisolated enum GridInference {
    struct Table {
        var rows: [[String]]
        var area: CGRect
    }
    private typealias Row = [OCRTextObservation]
    private static func nearby(_ a:Row,_ b:Row) -> Bool {
        guard let u=a.first?.boundingBox,let v=b.first?.boundingBox else{return false}
        return abs(u.midY-v.midY) < 3.6*max(u.height,v.height)
    }
    private static func assignment(_ row:Row,reference:Row) -> [String]? {
        guard row.count<=reference.count,!row.isEmpty else{return nil}
        var output=[String](repeating:"",count:reference.count)
        var next=0
        for (offset,field) in row.enumerated() {
            let r=field.boundingBox
            var best=CGFloat.greatestFiniteMagnitude
            var column:Int?
            let last=reference.count-(row.count-offset)
            guard last>=next else{return nil}
            for i in next...last {
                let a=reference[i].boundingBox
                let lo=i==0 ? 1:a.midX-reference[i-1].boundingBox.midX
                let hi=i+1==reference.count ? 1:reference[i+1].boundingBox.midX-a.midX
                let distance=min(abs(r.minX-a.minX),abs(r.midX-a.midX),abs(r.maxX-a.maxX))
                let tolerance=max(0.006,min(0.04,min(lo,hi)*0.22))
                if distance<=tolerance && distance<best {
                    best=distance
                    column=i
                }
            }
            guard let column else{return nil}
            output[column]=field.text
            next=column+1
        }
        return output
    }
    static func detect(_ lines:[OCRTextObservation]) -> [Table] {
        let rows=PageReader.order(lines)
        var tables=[Table]()
        var i=0
        while i+1<rows.count {
            let first=rows[i]
            guard (2...100).contains(first.count) else{i+=1;continue}
            var data=[first.map(\.text)],confirmed=1,j=i+1
            while j<rows.count,nearby(rows[j-1],rows[j]),j-i-confirmed<3,
                  let line=assignment(rows[j],reference:first) {
                data.append(line)
                if rows[j].count==first.count {confirmed=data.count}
                j+=1
            }
            guard confirmed>=2 else{i+=1;continue}
            let area=rows[i..<(i+confirmed)].joined().reduce(CGRect.null){$0.union($1.boundingBox)}
            if !area.isNull {tables.append(Table(rows:Array(data.prefix(confirmed)),area:area))}
            i+=confirmed
        }
        return tables
    }
}
