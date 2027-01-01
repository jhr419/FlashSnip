import SwiftUI
import AppKit
import Carbon

struct ReadingGrid: View {
    @ObservedObject var model:ReadingSession
    @ObservedObject var grid:TableEditor
    @AppStorage("loomTableClosePin") var closePin=false
    private var active:CellArea{grid.content.selection}
    var body:some View{
        VStack(spacing:0){
            HStack(spacing:8){
                if model.sheets.count>1{
                    Picker("表格",selection:$model.tableIndex){
                        ForEach(model.sheets.indices,id:\.self){i in Text("表 \(i+1)").tag(i)}
                    }.labelsHidden().fixedSize()
                }
                Button{grid.undo()}label:{Image(systemName:"arrow.uturn.backward")}.disabled(grid.previous.isEmpty).help("撤销")
                Button{grid.redo()}label:{Image(systemName:"arrow.uturn.forward")}.disabled(grid.upcoming.isEmpty).help("重做")
                Spacer(minLength:2)
                Menu("编辑"){
                    Button("清空内容"){grid.change{$0.blank($0.selection)}}
                    Button("合并单元格"){grid.change{$0.merge()}}.disabled(!grid.canMerge)
                    Button("拆分单元格"){grid.change{$0.split()}}.disabled(!grid.canSplit)
                    Divider()
                    Button("上方插入行"){grid.change{$0.insert(row:true,before:true)}}
                    Button("下方插入行"){grid.change{$0.insert(row:true)}}
                    Button("左侧插入列"){grid.change{$0.insert(row:false,before:true)}}
                    Button("右侧插入列"){grid.change{$0.insert(row:false)}}
                    Button("删除选中行"){grid.change{$0.remove(row:true)}}
                    Button("删除选中列"){grid.change{$0.remove(row:false)}}
                    Button("转置行列"){grid.change{$0.transpose()}}
                }.fixedSize()
                Menu("排序"){
                    Toggle("数据包含标题",isOn:$grid.style.header)
                    Divider()
                    Button("按此列升序"){grid.sort(1)}.disabled(!grid.content.canSort)
                    Button("按此列降序"){grid.sort(-1)}.disabled(!grid.content.canSort)
                    Button("恢复原始行序"){grid.sort(0)}.disabled(!grid.content.canSort)
                    if !grid.content.canSort{Text("请先拆分跨行合并")}
                }.fixedSize()
                Menu {
                    Picker("导出边框",selection:$grid.style.border){Text("无边框").tag(0);Text("外边框").tag(1);Text("所有边框").tag(2)}
                    Picker("对齐",selection:$grid.style.alignment){Text("自动").tag(0);Text("靠左").tag(1);Text("居中").tag(2);Text("靠右").tag(3)}
                    Picker("字号",selection:$grid.fontSize){Text("小").tag(CGFloat(11));Text("中").tag(CGFloat(13));Text("大").tag(CGFloat(16))}
                    Divider()
                    Toggle("数据包含标题",isOn:$grid.style.header)
                    Toggle("识别后关闭源贴图",isOn:$closePin)
                    Button("复制选中区域"){grid.copy(true)}
                    Button("在表格应用中打开副本…"){grid.open()}
                }label:{Image(systemName:"gearshape")}.menuIndicator(.hidden).fixedSize().help("表格设置")
            }.padding(.horizontal,12).frame(height:42)
            Divider()
            HStack(spacing:8){
                Text(active.name).font(.system(size:12,design:.monospaced)).lineLimit(1).frame(minWidth:46)
                Divider().padding(.vertical,5)
                Text(grid.content.cell(active.origin)).lineLimit(1).textSelection(.enabled)
                Spacer()
                Button{grid.copy(true)}label:{Image(systemName:"doc.on.doc")}.buttonStyle(.plain).help("复制选中区域")
            }.padding(.horizontal,10).frame(height:30).background(Color(nsColor:.textBackgroundColor))
            Divider()
            TableScroll(grid:grid).frame(maxWidth:.infinity,maxHeight:.infinity)
            Divider()
            HStack(spacing:8){
                if active.count>1{
                    let stats=grid.content.stats()
                    Text("计数 \(stats.count)")
                    if stats.numbers>0{
                        Text("平均 "+stats.mean.formatted(.number.precision(.fractionLength(0...4))))
                        Text("求和 "+stats.sum.formatted(.number.precision(.fractionLength(0...4))))
                    }
                }else{Text("双击编辑 · 拖动多选").foregroundStyle(.secondary)}
                Spacer(minLength:4)
                Button{grid.scale=max(0.5,grid.scale-0.1)}label:{Image(systemName:"minus.magnifyingglass")}
                Button("\(Int((grid.scale*100).rounded()))%"){grid.scale=1}
                Button{grid.scale=min(3,grid.scale+0.1)}label:{Image(systemName:"plus.magnifyingglass")}
            }.buttonStyle(.borderless).font(.system(size:11.5)).lineLimit(1).minimumScaleFactor(0.7).monospacedDigit().padding(.horizontal,11).frame(height:34)
        }
    }
}

struct TableScroll:NSViewRepresentable{
    @ObservedObject var grid:TableEditor
    func makeNSView(context:Context)->NSScrollView{
        let scroller=NSScrollView()
        scroller.hasVerticalScroller=true;scroller.hasHorizontalScroller=true
        scroller.autohidesScrollers=true;scroller.drawsBackground=true;scroller.backgroundColor = .textBackgroundColor
        scroller.documentView=GridSurface(grid)
        return scroller
    }
    func updateNSView(_ scroll:NSScrollView,context:Context){
        (scroll.documentView as? GridSurface)?.refresh()
    }
}

/// Draw only visible rows and columns. Keep one live NSTextField for the
/// active cell, including for merged ranges and Chinese input methods.
final class GridSurface:NSView,NSTextFieldDelegate{
    let model:TableEditor
    private var anchor=CellPosition.first
    private var dragRows=false,dragColumns=false
    private var grabColumn:Int?
    private var original:CGFloat=0
    private var startX:CGFloat=0
    private var textField:NSTextField?
    private var editing:CellPosition?
    private var data:TableContent{model.content}
    private var row:CGFloat{max(26,model.fontSize+18)*model.scale}
    private var heading:CGFloat{27*model.scale}
    private var gutter:CGFloat{max(39,CGFloat(String(data.rowCount).count)*8+14)*model.scale}
    private var xs=[CGFloat]()
    private var font:NSFont{NSFont.systemFont(ofSize:model.fontSize*model.scale)}
    override var isFlipped:Bool{true}
    override var acceptsFirstResponder:Bool{true}
    init(_ m:TableEditor){model=m;super.init(frame:.zero);model.canvas=self;refresh()}
    required init?(coder:NSCoder){fatalError()}
    func refresh(){
        xs=[gutter]
        for w in data.columnWidths{xs.append((xs.last ?? gutter)+w*model.scale)}
        setFrameSize(CGSize(width:xs.last ?? 1,height:heading+row*CGFloat(data.rowCount)))
        if let p=editing,let field=textField {
            field.frame=boundsOf(data.expanded(.init(p,p))).insetBy(dx:1,dy:1)
            field.font=font
        }
        needsDisplay=true
    }
    private func boundsOf(_ area:CellArea)->CGRect{
        guard xs.indices.contains(area.left),xs.indices.contains(area.right+1) else{return .zero}
        return CGRect(x:xs[area.left],y:heading+CGFloat(area.top)*row,width:xs[area.right+1]-xs[area.left],height:CGFloat(area.bottom-area.top+1)*row)
    }
    private func cell(_ p:CGPoint)->CellPosition{
        let r=max(0,Int(floor((p.y-heading)/row)))
        let c=max(0,(xs.firstIndex{$0>p.x} ?? xs.count)-1)
        return data.clamp(.init(r,c))
    }
    private func range(_ p:CGPoint)->CellArea{
        let v=cell(p)
        if p.x<gutter && p.y<heading{return data.all}
        if p.y<heading{return .init(0,v.col,data.rowCount-1,v.col)}
        if p.x<gutter{return .init(v.row,0,v.row,data.cols-1)}
        return .init(v,v)
    }
    private func label(_ value:String,rect:CGRect,header:Bool=false,bold:Bool=false,align:NSTextAlignment = .left){
        guard rect.width>2,!value.isEmpty else{return}
        let paragraph=NSMutableParagraphStyle();paragraph.alignment=header ? .center:align;paragraph.lineBreakMode = .byTruncatingTail
        let f=header ? NSFont.monospacedDigitSystemFont(ofSize:11*model.scale,weight:.medium):bold ? .boldSystemFont(ofSize:font.pointSize):font
        let height=ceil(f.ascender-f.descender+f.leading)+1
        let r=CGRect(x:rect.minX+6*model.scale,y:rect.midY-height/2,width:max(1,rect.width-12*model.scale),height:height)
        (value as NSString).draw(in:r,withAttributes:[.font:f,.foregroundColor:header ? NSColor.secondaryLabelColor:NSColor.labelColor,.paragraphStyle:paragraph])
    }
    override func draw(_ dirtyRect:NSRect){
        guard xs.count==data.cols+1 else{return}
        NSColor.textBackgroundColor.setFill();dirtyRect.fill()
        let first=cell(.init(x:dirtyRect.minX,y:dirtyRect.minY))
        let last=cell(.init(x:dirtyRect.maxX,y:dirtyRect.maxY))
        func background(_ rect:CGRect,_ selected:Bool,_ header:Bool=false){
            let path=NSBezierPath(rect:rect)
            if header{NSColor.controlBackgroundColor.setFill();path.fill()}
            if selected{ToolbarLayout.accentColor.withAlphaComponent(header ? 0.18:0.10).setFill();path.fill()}
            NSColor.separatorColor.setStroke();path.lineWidth=0.65;path.stroke()
        }
        for c in first.col...last.col {
            let r=CGRect(x:xs[c],y:0,width:xs[c+1]-xs[c],height:heading)
            background(r,(data.selection.left...data.selection.right).contains(c),true)
            label(OfficeArchive.colName(c),rect:r,header:true)
        }
        var drawn=Set<CellArea>()
        for r in first.row...last.row{
            let h=CGRect(x:0,y:heading+row*CGFloat(r),width:gutter,height:row)
            background(h,(data.selection.top...data.selection.bottom).contains(r),true);label(String(r+1),rect:h,header:true)
            let merges=data.merges.filter{$0.top<=r && $0.bottom>=r}
            for c in first.col...last.col{
                let p=CellPosition(r,c)
                let area=merges.first{$0.covers(p)} ?? .init(p,p)
                guard drawn.insert(area).inserted else{continue}
                let rect=boundsOf(area)
                let value=data.cell(area.origin)
                background(rect,area.overlaps(data.selection))
                let align:NSTextAlignment
                switch model.style.alignment {case 1:align = .left;case 2:align = .center;case 3:align = .right;default:align=TableContent.number(value) != nil ? .right:.natural}
                label(value,rect:rect,bold:model.style.header && area.top==0,align:align)
            }
        }
        background(CGRect(x:0,y:0,width:gutter,height:heading),data.selection==data.all,true)
        let border=NSBezierPath(rect:boundsOf(data.selection).insetBy(dx:0.8,dy:0.8))
        ToolbarLayout.accentColor.setStroke();border.lineWidth=1.6;border.stroke()
    }
    override func mouseDown(with event:NSEvent){
        finish(true)
        window?.makeFirstResponder(self)
        let point=convert(event.locationInWindow,from:nil)
        if !bounds.contains(point){return}
        if point.y<heading,let edge=xs.indices.dropFirst().first(where:{abs(xs[$0]-point.x)<4}){
            let c=edge-1
            if event.clickCount==2 {
                let width=data.rows.map{($0[c] as NSString).size(withAttributes:[.font:font]).width/model.scale}.max() ?? 40
                model.change{$0.columnWidths[c]=max(48,min(650,ceil(width)+22))}
                refresh()
            }else{grabColumn=c;startX=point.x;original=data.columnWidths[c]}
            return
        }
        let target=range(point)
        dragRows=point.x<gutter;dragColumns=point.y<heading
        if event.modifierFlags.contains(.shift){model.select(target.union(.init(anchor,anchor)))}
        else{anchor=target.origin;model.select(target)}
        if event.clickCount>=2 && point.x>=gutter && point.y>=heading{edit()}
        needsDisplay=true
    }
    override func mouseDragged(with event:NSEvent){
        let point=convert(event.locationInWindow,from:nil)
        if let c=grabColumn,data.columnWidths.indices.contains(c){
            model.content.columnWidths[c]=max(36,min(650,original+(point.x-startX)/model.scale));refresh();return
        }
        var area=CellArea(anchor,cell(point))
        if dragRows{area.left=0;area.right=data.cols-1}
        if dragColumns{area.top=0;area.bottom=data.rowCount-1}
        model.select(area);needsDisplay=true;_ = autoscroll(with:event)
    }
    override func mouseUp(with event:NSEvent){grabColumn=nil}
    private func move(_ dy:Int,_ dx:Int,extend:Bool=false){
        let a=data.selection
        let row=dy<0 ? a.top+dy:dy>0 ? a.bottom+dy:a.top
        let col=dx<0 ? a.left+dx:dx>0 ? a.right+dx:a.left
        let pos=data.clamp(.init(row,col))
        if !extend{anchor=pos}
        model.select(.init(anchor,pos));scrollToVisible(boundsOf(.init(pos,pos)));needsDisplay=true
    }
    private func edit(_ initial:String?=nil){
        let p=data.selection.origin
        let area=data.expanded(.init(p,p))
        let rect=boundsOf(area)
        let text=NSTextField(frame:rect.insetBy(dx:1,dy:1))
        text.delegate=self;text.font=font;text.stringValue=initial ?? data.cell(p)
        text.isBordered=true;text.isEditable=true;text.isSelectable=true
        text.cell?.usesSingleLineMode=true;text.focusRingType = .none
        editing=p;textField=text;addSubview(text)
        window?.makeFirstResponder(text)
        let count=text.stringValue.utf16.count
        text.currentEditor()?.selectedRange=initial==nil ? NSRange(location:0,length:count):NSRange(location:count,length:0)
    }
    func finish(_ save:Bool){
        guard let p=editing,let text=textField else{return}
        let value=text.currentEditor()?.string ?? text.stringValue
        editing=nil;textField=nil;text.delegate=nil;text.removeFromSuperview()
        if save{model.set(value,at:p)}
        needsDisplay=true
    }
    func controlTextDidEndEditing(_ obj:Notification){finish(true)}
    func control(_ control:NSControl,textView:NSTextView,doCommandBy selector:Selector)->Bool{
        let esc=selector == #selector(NSResponder.cancelOperation(_:))
        let tab=selector == #selector(NSResponder.insertTab(_:))
        let back=selector == #selector(NSResponder.insertBacktab(_:))
        let enter=selector == #selector(NSResponder.insertNewline(_:))
        guard esc || tab || back || enter else{return false}
        if !esc{textField?.stringValue=textView.string}
        finish(!esc);window?.makeFirstResponder(self)
        if !esc{move(enter ? 1:0,tab ? 1:back ? -1:0)}
        return true
    }
    override func keyDown(with event:NSEvent){
        let extend=event.modifierFlags.contains(.shift)
        switch Int(event.keyCode){
        case kVK_LeftArrow:move(0,-1,extend:extend)
        case kVK_RightArrow:move(0,1,extend:extend)
        case kVK_UpArrow:move(-1,0,extend:extend)
        case kVK_DownArrow:move(1,0,extend:extend)
        case kVK_Tab:move(0,extend ? -1:1)
        case kVK_Delete,kVK_ForwardDelete:model.change{$0.blank($0.selection)}
        case kVK_Return,kVK_ANSI_KeypadEnter,kVK_F2:edit()
        default:
            if !event.modifierFlags.contains(.command),let text=event.characters,!text.isEmpty,
               text.unicodeScalars.allSatisfy({!CharacterSet.controlCharacters.contains($0) && $0.value<0xF700}){edit(text)}
            else{super.keyDown(with:event)}
        }
    }
    override func performKeyEquivalent(with event:NSEvent)->Bool{
        guard window?.firstResponder===self,event.modifierFlags.contains(.command) else{return super.performKeyEquivalent(with:event)}
        switch Int(event.keyCode) {
        case kVK_ANSI_Z:if event.modifierFlags.contains(.shift){model.redo()}else{model.undo()}
        case kVK_ANSI_Y:model.redo()
        case kVK_ANSI_C:model.copy(true)
        case kVK_ANSI_A:model.select(data.all)
        case kVK_ANSI_V:paste(nil)
        default:return super.performKeyEquivalent(with:event)
        }
        return true
    }
    @objc func undo(_ sender:Any?){model.undo()}
    @objc func redo(_ sender:Any?){model.redo()}
    @objc func copy(_ sender:Any?){model.copy(true)}
    override func selectAll(_ sender:Any?){model.select(data.all)}
    @objc func paste(_ sender:Any?){
        if let raw=NSPasteboard.general.string(forType:.string){pasteText(raw)}
    }
    func pasteText(_ raw:String){
        guard !raw.isEmpty,raw.utf8.count<=2_000_000 else{return}
        let parts=raw.replacingOccurrences(of:"\r\n",with:"\n").trimmingCharacters(in:.newlines).components(separatedBy:"\n").map{$0.components(separatedBy:"\t")}
        let origin=data.selection.origin
        let h=origin.row+parts.count,w=origin.col+(parts.map(\.count).max() ?? 1)
        guard h<=50000,w<=1000,h*w<500000 else{Loom.warn("粘贴区域过大。");return}
        model.change{t in
            if w>t.cols{
                let addition=Array(repeating:"",count:w-t.cols)
                for i in t.rows.indices{t.rows[i]+=addition}
                t.columnWidths+=Array(repeating:124,count:w-t.cols)
            }
            if h>t.rowCount{
                let seq=(t.order.max() ?? 0)+1
                t.order+=Array(seq..<(seq+h-t.rowCount))
                t.rows+=Array(repeating:Array(repeating:"",count:t.cols),count:h-t.rowCount)
            }
            t.selection=t.expanded(.init(origin,.init(h-1,w-1)));t.split()
            for (r,line) in parts.enumerated(){for (c,value) in line.enumerated(){t.rows[r+origin.row][c+origin.col]=value}}
        }
    }
    override func menu(for event:NSEvent)->NSMenu? {
        finish(true)
        let point=convert(event.locationInWindow,from:nil)
        if !data.selection.covers(cell(point)){model.select(range(point))}
        let grid=model
        let menu=NSMenu();menu.autoenablesItems=false
        menu.loom("复制选中区域","doc.on.doc"){grid.copy(true)}
        menu.loom("复制整表","tablecells"){grid.copy(false)}
        menu.loom("清空内容","delete.left"){grid.change{$0.blank($0.selection)}}
        menu.divider()
        menu.loom("合并单元格","rectangle",enabled:grid.canMerge){grid.change{$0.merge()}}
        menu.loom("拆分单元格","rectangle.split.2x1",enabled:grid.canSplit){grid.change{$0.split()}}
        let sort=menu.branch("排序","arrow.up.arrow.down")
        for (n,title) in ["恢复原始行序","升序","降序"].enumerated(){sort.loom(title,enabled:data.canSort){grid.sort(n)}}
        menu.divider()
        menu.loom("插入行"){grid.change{$0.insert(row:true)}}
        menu.loom("插入列"){grid.change{$0.insert(row:false)}}
        menu.loom("删除选中行"){grid.change{$0.remove(row:true)}}
        menu.loom("删除选中列"){grid.change{$0.remove(row:false)}}
        menu.divider()
        menu.loom("导出选中区域…","square.and.arrow.up"){grid.save("xlsx",selection:true)}
        return menu
    }
}
