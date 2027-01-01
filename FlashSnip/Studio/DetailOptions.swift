import SwiftUI
import AppKit

/// An isolated draft keeps clicking outside or pressing Escape non-destructive.
struct DetailOptions:View {
    let layer:Annotation
    @State var draft:AnnotationDetails
    @State var fill:RectFillStyle
    @State var number:Int
    let commit:(AnnotationDetails?,RectFillStyle,Int)->Void
    @FocusState private var editing:Bool
    private var noteTool:Bool{layer.tool == .arrow || layer.tool == .line || layer.tool == .number}
    static func size(_ tool:AnnotationTool)->CGSize{
        switch tool{
        case .number:return .init(width:364,height:516)
        case .arrow,.line:return .init(width:364,height:440)
        case .ellipse:return .init(width:358,height:410)
        case .loupe:return .init(width:346,height:286)
        default:return .init(width:338,height:260)
        }
    }
    var body:some View{
        let size=Self.size(layer.tool)
        VStack(alignment:.leading,spacing:11){
            HStack{
                Label(layer.tool.detailTitle ?? "标注选项",systemImage:symbol).font(.headline)
                Spacer()
                Button("还原"){draft=AnnotationDetails();number=layer.number ?? 1;fill=layer.rectFillStyle}
                    .buttonStyle(.link)
            }
            DetailSample(layer:layer,style:draft,fill:fill,number:number)
                .frame(height:layer.tool == .ellipse ? 126:82)
                .clipShape(RoundedRectangle(cornerRadius:8))
                .overlay(RoundedRectangle(cornerRadius:8).stroke(.separator.opacity(0.5)))
            if layer.tool == .ellipse {arcControls}
            if layer.tool == .number {badgeControls}
            if noteTool {captionControls}
            if layer.tool == .loupe {
                Picker("镜片形状",selection:$draft.squareLens){Text("圆形").tag(false);Text("圆角方形").tag(true)}.pickerStyle(.segmented)
                Picker("引导线",selection:$draft.connector){
                    ForEach(AnnotationDetails.Connector.allCases,id:\.self){v in Text(v.rawValue).tag(v)}
                }.pickerStyle(.segmented)
                hint("移动放大镜或取样点时，连线会跟随两端位置。")
            }
            if layer.tool == .text {
                Toggle("显示指向箭头",isOn:Binding(get:{draft.pointer != nil},set:{yes in
                    draft.pointer=yes ? CGPoint(x:layer.boundingRect.width/2+55,y:-layer.boundingRect.height/2-35):nil
                }))
                hint("应用后拖动橙色端点。按住 ⇧ 可沿 45° 方向移动。")
            }
            Spacer(minLength:0)
            HStack{
                if noteTool && !draft.note.isEmpty{
                    Button("删除说明"){draft.note="";save()}.buttonStyle(.link)
                }
                Spacer()
                Button("取消"){PopoverHelper.dismiss()}.keyboardShortcut(.cancelAction)
                Button("应用"){save()}.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(!draft.valid)
            }
        }.padding(16).frame(width:size.width,height:size.height).background(Color(nsColor:.windowBackgroundColor))
            .onAppear{if noteTool{editing=true}}
    }
    private var symbol:String{
        switch layer.tool{
        case .ellipse:return "chart.pie"
        case .number:return "number.circle"
        case .loupe:return "magnifyingglass"
        case .text:return "arrow.down.right"
        default:return "text.bubble"
        }
    }
    private func save(){
        var d=draft
        d.note=String(d.note.trimmingCharacters(in:.whitespacesAndNewlines).prefix(1200))
        guard d.valid else{return}
        commit(d==AnnotationDetails() ? nil:d,fill,number)
    }
    private func hint(_ s:String)->some View{
        Text(s).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
    }
    private func row(_ title:String,_ value:Binding<CGFloat>,_ range:ClosedRange<CGFloat>,_ suffix:String="°")->some View{
        HStack{
            Text(title).frame(width:50,alignment:.leading)
            Slider(value:Binding(get:{value.wrappedValue},set:{value.wrappedValue=$0.rounded()}),in:range)
            Text("\(Int(value.wrappedValue.rounded()))"+suffix).monospacedDigit().frame(width:44,alignment:.trailing)
        }
    }
    @ViewBuilder private var arcControls:some View{
        HStack{
            Button("椭圆"){draft.sweep=360;draft.hole=0}
            Button("扇形"){draft.sweep=105;draft.hole=0;fill = .strokeAndFill}
            Button("圆环"){draft.sweep=360;draft.hole=0.62;fill = .fill}
            Button("环形扇区"){draft.sweep=240;draft.hole=0.55;fill = .fill}
        }.controlSize(.small)
        Picker("填充",selection:$fill){
            Text("描边").tag(RectFillStyle.stroke)
            Text("半透明").tag(RectFillStyle.strokeAndFill)
            Text("实心").tag(RectFillStyle.fill)
        }.pickerStyle(.segmented)
        row("起点",$draft.start,0...360)
        row("角度",$draft.sweep,1...360)
        row("内径",Binding(get:{100*draft.hole},set:{draft.hole=$0/100}),0...94,"%")
        hint("蓝点旋转，橙点调角度，青色点调内径。按住 ⇧ 可分档调整。")
    }
    @ViewBuilder private var badgeControls:some View{
        HStack{
            Picker("外观",selection:$draft.badge){
                ForEach(AnnotationDetails.Badge.allCases,id:\.self){b in Text(b.rawValue).tag(b)}
            }
            Spacer()
            Stepper("序号 \(number)",value:$number,in:layer.numberFormat.lower...layer.numberFormat.upper)
        }
        HStack{
            Toggle("自定数字颜色",isOn:Binding(get:{!draft.badgeInk.isEmpty},set:{draft.badgeInk=$0 ? "#FFFFFF":""}))
            if !draft.badgeInk.isEmpty{chip("数字",$draft.badgeInk)}
        }.disabled(draft.badge == .ring || draft.badge == .plain)
    }
    private func chip(_ label:String,_ hex:Binding<String>)->some View{
        ColorPicker(label,selection:Binding(get:{Color(nsColor:PinColor(hex.wrappedValue)?.color ?? .white)},set:{color in
            guard let rgb=NSColor(color).usingColorSpace(.sRGB) else{return}
            hex.wrappedValue="#"+[rgb.redComponent,rgb.greenComponent,rgb.blueComponent].map{String(format:"%02X",Int((min(1,max(0,$0))*255).rounded()))}.joined()
        }),supportsOpacity:false)
    }
    @ViewBuilder private var captionControls:some View {
        TextField("输入说明文字",text:$draft.note).textFieldStyle(.roundedBorder).focused($editing).onSubmit{save()}
        HStack{
            Picker("字体",selection:$draft.fontName){
                Text("系统字体").tag("")
                ForEach(NSFontManager.shared.availableFontFamilies.sorted(),id:\.self){f in Text(f).tag(f)}
            }.frame(maxWidth:200)
            Spacer()
            Toggle("粗体",isOn:$draft.bold)
            Toggle("斜体",isOn:$draft.italic)
        }
        HStack{
            Toggle("自动字号",isOn:Binding(get:{draft.size==0},set:{draft.size=$0 ? 0:18}))
            if draft.size != 0{
                Slider(value:Binding(get:{draft.size},set:{draft.size=$0.rounded()}),in:8...96)
                Text("\(Int(draft.size)) pt").monospacedDigit()
            }
        }
        Picker("背景",selection:$draft.backing){
            ForEach(AnnotationDetails.Backing.allCases,id:\.self){b in Text(b.rawValue).tag(b)}
        }.pickerStyle(.segmented)
        if draft.backing == .custom{
            HStack{chip("文字",$draft.foreground);chip("底色",$draft.background)}
        }
        HStack{
            if layer.tool != .number{Toggle("跟随方向",isOn:$draft.follow)}
            Toggle("引导线",isOn:$draft.leader)
            Spacer()
            Button("说明归位"){draft.offset = .zero}.buttonStyle(.link)
        }
        hint("应用后选中标注，拖动说明可单独调整位置。")
    }
}

struct DetailSample:NSViewRepresentable {
    let layer:Annotation
    let style:AnnotationDetails
    let fill:RectFillStyle
    let number:Int
    final class Preview:NSView{
        var item:Annotation?{didSet{needsDisplay=true}}
        override func draw(_ dirtyRect:NSRect){
            NSColor(srgbRed:0.89,green:0.93,blue:0.98,alpha:1).setFill()
            bounds.fill()
            guard let ctx=NSGraphicsContext.current,let item else{return}
            let m=bounds.midY
            switch item.tool{
            case .ellipse:
                item.startPoint = .init(x:bounds.midX-55,y:m-51)
                item.endPoint = .init(x:bounds.midX+55,y:m+51)
            case .number:
                let tip=item.startPoint != item.endPoint
                item.startPoint = .init(x:58,y:m)
                item.endPoint = tip ? .init(x:16,y:m-22):item.startPoint
                item.strokeWidth=4
            case .arrow,.line:
                item.startPoint = .init(x:19,y:m-21)
                item.endPoint = .init(x:bounds.maxX-19,y:m+21)
                item.controlPoint=nil;item.anchorPoints=nil
            case .text:
                item.text="说明";item.fontSize=20;item.textImage=nil
                item.startPoint = .init(x:62,y:m-19)
                item.endPoint = .init(x:130,y:m+19)
                item.textAlignment = .center
                item.textDrawRect=item.boundingRect
                item.attributedText=NSAttributedString(string:"说明",attributes:[.foregroundColor:item.color])
                item.reRenderTextImage()
                if item.details?.pointer != nil {item.details?.pointer = .init(x:120,y:-17)}
            case .loupe:
                item.startPoint = .init(x:bounds.midX+22,y:m-31)
                item.endPoint = .init(x:bounds.midX+84,y:m+31)
                item.loupeSourceRect = .init(x:bounds.midX-79,y:m-15,width:30,height:30)
                item.loupeOutlineEnabled=true;item.outlineColor=item.color
            default:return
            }
            item.draw(in:ctx)
        }
    }
    func makeNSView(context:Context)->Preview{Preview()}
    func updateNSView(_ nsView:Preview,context:Context){
        let a=layer.clone()
        a.rotation=0;a.strokeWidth=min(6,a.strokeWidth);a.rectFillStyle=fill
        var s=style;s.offset = .zero
        if s.note.isEmpty && (a.tool == .arrow || a.tool == .line){s.note="说明"}
        a.erasures=[];a.number=number;a.details=s
        nsView.item=a
    }
}

extension OverlayView {
    func openLayerOptions(_ item:Annotation,anchor:NSView?=nil,at p:CGPoint?=nil){
        guard item.tool.detailTitle != nil,item.linkStyle==nil,state == .selected,annotations.contains(where:{$0===item}) else{return}
        let view=DetailOptions(layer:item,draft:item.layerStyle,fill:item.rectFillStyle,number:item.number ?? 1){[weak self,weak item] style,fill,number in
            PopoverHelper.dismiss()
            guard let self,let item else{return}
            self.editLayer(item,style:style,fill:fill,number:number)
            self.window?.makeFirstResponder(self)
        }
        let host=NSHostingView(rootView:view),size=DetailOptions.size(item.tool)
        host.frame=CGRect(origin:.zero,size:size)
        if let anchor,anchor.window != nil{
            PopoverHelper.show(host,size:size,relativeTo:anchor.bounds,of:anchor,preferredEdge:.minY)
        }else{
            let point=p ?? canvasToView(item.shapeCenter)
            let x=min(visibleRect.maxX-12,max(visibleRect.minX+12,point.x))
            let y=min(visibleRect.maxY-12,max(visibleRect.minY+12,point.y))
            PopoverHelper.showAtPoint(host,size:size,at:.init(x:x,y:y),in:self,preferredEdge:x>visibleRect.midX ? .minX:.maxX)
        }
    }
}
