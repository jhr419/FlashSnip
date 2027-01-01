import AppKit
import SwiftUI

extension NumberFormat {
    var lower:Int { self == .decimal ? 0:1 }
    var upper:Int { self == .roman ? 3999:9999 }
    var cursorKey:String { "loomSerialCursor.\(rawValue)" }
    func bounded(_ n:Int)->Int { min(upper,max(lower,n)) }
    func next(after n:Int)->Int { min(upper,bounded(n)+1) }

    static func chinese(_ raw:Int) -> String {
        let n=min(9999,max(0,raw))
        if n==0 {return "零"}
        let chars=Array("零一二三四五六七八九")
        var s="",gap=false
        for (place,unit) in [(1000,"千"),(100,"百"),(10,"十"),(1,"")] {
            let digit=n/place%10
            if digit==0 {gap = !s.isEmpty;continue}
            if gap {s.append("零");gap=false}
            if place != 10 || !s.isEmpty || digit != 1 {s.append(chars[digit])}
            s+=unit
        }
        return s
    }
}

/// One pending override per format, consumed by a completed placement. A
/// document never changes another's counter unless continuation is enabled.
struct NumberSequence {
    var defaults:UserDefaults = .standard
    private var pending:[NumberFormat:Int]=[:]
    var shared:Bool {defaults.bool(forKey:"loomNumberGlobal")}
    var compact:Bool {defaults.object(forKey:"loomNumberCompact") as? Bool ?? true}
    var style:AnnotationDetails {
        var result=AnnotationDetails()
        let i=defaults.integer(forKey:"loomNumberLook")
        let options=AnnotationDetails.Badge.allCases
        if options.indices.contains(i){result.badge=options[i]}
        if let ink=defaults.string(forKey:"loomNumberInk"),ink.utf8.count<32,PinColor(ink) != nil {result.badgeInk=ink}
        let size=defaults.integer(forKey:"loomNumberFont")
        let tip=defaults.integer(forKey:"loomNumberPointer")
        if (50...145).contains(size),size != 100 {result.badgeScale=CGFloat(size)/100}
        if (50...250).contains(tip),tip != 100 {result.pointerScale=CGFloat(tip)/100}
        return result
    }
    func save(_ style:AnnotationDetails) {
        guard style.valid else{return}
        defaults.set(AnnotationDetails.Badge.allCases.firstIndex(of:style.badge) ?? 0,forKey:"loomNumberLook")
        defaults.set(style.badgeInk,forKey:"loomNumberInk")
        defaults.set(Int(((style.badgeScale ?? 1)*100).rounded()),forKey:"loomNumberFont")
        defaults.set(Int(((style.pointerScale ?? 1)*100).rounded()),forKey:"loomNumberPointer")
    }
    func start(_ f:NumberFormat)->Int {
        f == .decimal && defaults.bool(forKey:"loomNumberZero") ? 0:1
    }
    func next(_ f:NumberFormat,on layers:[Annotation])->Int {
        if shared,let cursor=defaults.object(forKey:f.cursorKey) as? Int {return f.bounded(cursor)}
        if !shared,let cursor=pending[f]{return cursor}
        if let last=layers.last(where:{$0.tool == .number && $0.numberFormat == f && $0.number != nil})?.number {
            return f.next(after:last)
        }
        return start(f)
    }
    mutating func set(_ n:Int,for f:NumberFormat) {
        pending[f]=nil
        if shared {defaults.set(f.bounded(n),forKey:f.cursorKey)}
        else {pending[f]=f.bounded(n)}
    }
    mutating func completed(_ layer:Annotation) {
        guard layer.tool == .number,let n=layer.number else{return}
        let f=layer.numberFormat
        pending[f]=nil
        if shared {defaults.set(f.next(after:n),forKey:f.cursorKey)}
    }
    mutating func forget(_ f:NumberFormat){pending[f]=nil}
    mutating func resetLocal(){pending.removeAll()}
    static func resetShared(_ defaults:UserDefaults = .standard){
        for f in NumberFormat.allCases {defaults.removeObject(forKey:f.cursorKey)}
    }

    /// The same gap can be closed at most once. Duplicates left on the
    /// canvas keep their number. Restart at gaps or a change of format.
    func removing(_ removed:Set<ObjectIdentifier>,from layers:[Annotation])->[Annotation] {
        let keep=layers.filter{!removed.contains(ObjectIdentifier($0))}
        guard compact else{return keep}
        var shifts:[NumberFormat:[Int:Int]]=[:]
        for f in NumberFormat.allCases {
            var all=Set<Int>(),retained=Set<Int>()
            for a in layers where a.tool == .number && a.numberFormat == f {
                guard let value=a.number,(f.lower...f.upper).contains(value) else{continue}
                all.insert(value)
                if !removed.contains(ObjectIdentifier(a)){retained.insert(value)}
            }
            guard all.count>retained.count else{continue}
            var previous = -2,delta=0
            for n in all.sorted(){
                if n != previous+1 {delta=0}
                if !retained.contains(n){delta+=1}
                else if delta>0 {shifts[f,default:[:]][n]=n-delta}
                previous=n
            }
        }
        if shifts.isEmpty {return keep}
        return keep.map { layer in
            guard layer.tool == .number,let n=layer.number,let new=shifts[layer.numberFormat]?[n] else{return layer}
            let copy=layer.clone();copy.number=new;return copy
        }
    }
}

extension OverlayView {
    var numberStartAt:Int { sequence.start(currentNumberFormat) }
    var nextNumberValue:Int {sequence.next(currentNumberFormat,on:annotations)}
    func setNextNumber(_ n:Int) {
        sequence.set(n,for:currentNumberFormat)
        refreshNumberOptions()
        needsDisplay=true
    }
    func numberCommitted(_ layer:Annotation) {
        sequence.completed(layer)
        numberCounter+=1
        refreshNumberOptions()
    }
    func numberForDuplicate(_ a:Annotation) {
        guard a.tool == .number else{return}
        let f=a.numberFormat
        let largest=annotations.lazy.filter{$0.tool == .number && $0.numberFormat == f}.compactMap(\.number).max()
        a.number=largest.map{f.next(after:$0)} ?? f.bounded(a.number ?? sequence.start(f))
    }
    func syncSequence(_ old:[Annotation]){
        for f in NumberFormat.allCases {
            let condition:(Annotation)->Bool={$0.tool == .number && $0.numberFormat == f}
            let last=old.last(where:condition)?.number
            let now=annotations.last(where:condition)?.number
            guard last != now else{continue}
            guard sequence.shared else{sequence.forget(f);continue}
            if let now {sequence.set(f.next(after:now),for:f)}
            else if let first=old.first(where:condition)?.number {sequence.set(first,for:f)}
        }
    }
    func chooseNumber(anchor:NSView){
        if PopoverHelper.toggleClosedIfOpen(){return}
        let f=currentNumberFormat
        let view=NumberPrompt(format:f,raw:String(nextNumberValue),start:sequence.start(f),
                              style:sequence.style,ink:opacityAppliedColor(for:.number)){[weak self] value,style in
            PopoverHelper.dismiss()
            guard let self,self.currentNumberFormat==f else{return}
            self.sequence.save(style)
            self.setNextNumber(value)
            self.window?.makeFirstResponder(self)
        }
        let host=NSHostingView(rootView:view),size=NumberPrompt.size
        host.frame=CGRect(origin:.zero,size:size)
        PopoverHelper.show(host,size:size,relativeTo:anchor.bounds,of:anchor)
    }
}

struct NumberPrompt:View {
    static let size=CGSize(width:342,height:370)
    let format:NumberFormat
    @State var raw:String
    let start:Int
    @State var style:AnnotationDetails
    let ink:NSColor
    let apply:(Int,AnnotationDetails)->Void
    @FocusState var focused:Bool
    var value:Int? {
        guard let n=Int(raw),(format.lower...format.upper).contains(n) else{return nil}
        return n
    }
    private var example:Annotation {
        let a=Annotation(tool:.number,startPoint:.zero,endPoint:.init(x:1,y:0),color:ink,strokeWidth:4)
        a.numberFormat=format
        return a
    }
    private var sample:AnnotationDetails{
        var d=style;d.note="下一步";return d
    }
    private func scale(_ label:String,_ binding:Binding<CGFloat?>,maxValue:CGFloat)->some View{
        HStack{
            Text(label)
            Slider(value:Binding(get:{binding.wrappedValue ?? 1},set:{binding.wrappedValue=abs($0-1)<0.001 ? nil:$0}),
                   in:0.5...maxValue,step:0.05)
            Text("\(Int(((binding.wrappedValue ?? 1)*100).rounded()))%").monospacedDigit().frame(width:46,alignment:.trailing)
        }
    }
    private func save(){if let value{apply(value,style)}}
    var body:some View{
        VStack(alignment:.leading,spacing:10){
            HStack{
                Label("下一个序号",systemImage:"number.circle").font(.headline)
                Spacer()
                Button("还原外观"){style=AnnotationDetails()}.buttonStyle(.link)
            }
            DetailSample(layer:example,style:sample,fill:example.rectFillStyle,number:value ?? start)
                .frame(height:72).clipShape(RoundedRectangle(cornerRadius:8))
            HStack {
                TextField("序号",text:$raw).focused($focused).textFieldStyle(.roundedBorder)
                    .onSubmit{save()}.frame(width:74)
                Button("重置"){raw=String(start)}
                Spacer()
                Text("范围 \(format.lower) – \(format.upper)").font(.caption)
                    .foregroundColor(value == nil ? .red:.secondary)
            }
            Picker("外观",selection:$style.badge) {
                ForEach(AnnotationDetails.Badge.allCases,id:\.self){b in Text(b.rawValue).tag(b)}
            }
            scale("文字大小",$style.badgeScale,maxValue:1.45)
            scale("箭头粗细",$style.pointerScale,maxValue:2.5)
            HStack{
                Toggle("自定数字颜色",isOn:Binding(get:{!style.badgeInk.isEmpty},set:{style.badgeInk=$0 ? "#FFFFFF":""}))
                Spacer()
                if !style.badgeInk.isEmpty {
                    ColorPicker("颜色",selection:Binding(get:{Color(nsColor:PinColor(style.badgeInk)?.color ?? .white)},set:{
                        guard let c=NSColor($0).usingColorSpace(.sRGB) else{return}
                        style.badgeInk="#"+[c.redComponent,c.greenComponent,c.blueComponent].map{String(format:"%02X",Int((min(1,max(0,$0))*255).rounded()))}.joined()
                    }),supportsOpacity:false).labelsHidden()
                }
            }.disabled(style.badge == .ring || style.badge == .plain)
            Spacer(minLength:0)
            HStack{
                Text("仅影响新标注").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("取消"){PopoverHelper.dismiss()}.keyboardShortcut(.cancelAction)
                Button("确定"){save()}.keyboardShortcut(.defaultAction).disabled(value==nil)
            }
        }.padding(16).frame(width:Self.size.width,height:Self.size.height)
            .background(Color(nsColor:.windowBackgroundColor)).onAppear{focused=true}
    }
}
