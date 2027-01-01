import AppKit
import SwiftUI
import Combine

struct WatermarkPanel:View {
    @State var config:Watermark
    var image:NSImage
    var size:CGSize
    var canRemove:Bool
    var commit:(Watermark?)->Void
    @State private var automatic=UserDefaults.standard.bool(forKey:"loomWatermarkAuto")
    @State private var dateFormat="yyyy-MM-dd HH:mm:ss"
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            HStack{
                Text("文字水印").font(.headline)
                Spacer()
                Menu("插入时间"){
                    ForEach(["yyyy-MM-dd HH:mm:ss","yyyy-MM-dd","HH:mm:ss","yyyy年MM月dd日","yyyyMMdd-HHmmss"],id:\.self){format in
                        Button(format){config.text+="$"+format+"$"}
                    }
                }.fixedSize()
            }
            TextEditor(text:$config.text).font(.body).frame(height:47).padding(7).scrollContentBackground(.hidden)
                .background(Color(nsColor:.textBackgroundColor),in:RoundedRectangle(cornerRadius:8))
            WatermarkPreview(config:config,screenshot:image,area:size).frame(height:132).clipShape(RoundedRectangle(cornerRadius:8))
            HStack {
                Picker("位置",selection:$config.layout){
                    ForEach(Watermark.Alignment.allCases,id:\.self){a in Text(a.rawValue).tag(a)}
                }.frame(width:135)
                Picker("字体",selection:$config.font){
                    ForEach(NSFontManager.shared.availableFontFamilies.sorted(),id:\.self){name in Text(name).tag(name)}
                }.frame(maxWidth:.infinity)
            }
            HStack{
                Toggle("粗体",isOn:$config.bold);Toggle("描边",isOn:$config.outline)
                Spacer()
                TextField("颜色",text:$config.color).frame(width:82)
                ColorPicker("",selection:Binding(get:{Color(nsColor:PinColor(config.color)?.color ?? .black)},set:{color in
                    if let rgb=NSColor(color).usingColorSpace(.sRGB){
                        config.color="#"+[rgb.redComponent,rgb.greenComponent,rgb.blueComponent].map{String(format:"%02X",Int(($0*255).rounded()))}.joined()
                    }
                }),supportsOpacity:false).labelsHidden()
            }
            slider("字号",$config.size,8...128)
            slider("不透明度",$config.opacity,0.01...1,pct:true)
            slider("角度",$config.angle,-180...180)
            if config.layout == .tiles {
                slider("水平间隔",$config.pitchX,0...500)
                slider("垂直间隔",$config.pitchY,0...400)
            }else {
                slider("边距",$config.inset,0...300)
            }
            Toggle("新截图自动添加此水印",isOn:$automatic)
            Divider()
            HStack{
                if canRemove{Button("移除水印"){UserDefaults.standard.set(false,forKey:"loomWatermarkAuto");commit(nil)}}
                Spacer()
                Button("取消"){PopoverHelper.dismiss()}.keyboardShortcut(.cancelAction)
                Button("应用"){
                    config.created=Date()
                    UserDefaults.standard.set(automatic,forKey:"loomWatermarkAuto")
                    Watermark.current=config;commit(config)
                }.disabled(config.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || PinColor(config.color)==nil)
                    .buttonStyle(.borderedProminent)
            }
        }.padding(17).frame(width:372,height:580).background(Color(nsColor:.windowBackgroundColor))
    }
    private func slider(_ label:String,_ binding:Binding<Double>,_ range:ClosedRange<Double>,pct:Bool=false)->some View{
        HStack{
            Text(label).frame(width:62,alignment:.leading)
            Slider(value:binding,in:range,step:pct ? 0.01:1)
            Text(pct ? "\(Int((binding.wrappedValue*100).rounded()))%":"\(Int(binding.wrappedValue))").monospacedDigit().frame(width:42,alignment:.trailing)
        }.font(.callout)
    }
}

struct WatermarkPreview:NSViewRepresentable {
    var config:Watermark
    var screenshot:NSImage
    var area:CGSize
    func makeNSView(context:Context)->Preview{Preview()}
    func updateNSView(_ nsView:Preview,context:Context){nsView.config=config;nsView.screenshot=screenshot;nsView.area=area;nsView.needsDisplay=true}
    final class Preview:NSView{
        var config=Watermark()
        var screenshot:NSImage?
        var area:CGSize = .zero
        override func draw(_ dirtyRect:NSRect){
            NSColor.underPageBackgroundColor.setFill();bounds.fill()
            guard area.width>0,area.height>0,let ctx=NSGraphicsContext.current?.cgContext else{return}
            ctx.saveGState();defer{ctx.restoreGState()}
            let factor=min(bounds.width/area.width,bounds.height/area.height)
            ctx.translateBy(x:bounds.midX-area.width*factor/2,y:bounds.midY-area.height*factor/2)
            ctx.scaleBy(x:factor,y:factor)
            let r=CGRect(origin:.zero,size:area)
            screenshot?.draw(in:r)
            config.paint(in:r)
        }
    }
}
extension OverlayView {
    func openWatermark(anchor:NSView?=nil){
        guard state == .selected,let image=captureSelectedRegionRaw() else{return}
        var initial=annotations.compactMap(\.watermark).last ?? Watermark.current
        initial.created=Date()
        let host=NSHostingView(rootView:WatermarkPanel(config:initial,image:image,size:selectionRect.size,canRemove:annotations.contains{$0.watermark != nil}){[weak self] value in
            PopoverHelper.dismiss()
            guard let self else{return}
            var items=self.annotations.filter{$0.watermark==nil}
            if let value {items.append(value.layer(self.selectionRect))}
            self.replaceMarks(items);self.window?.makeFirstResponder(self)
        })
        let size=CGSize(width:372,height:580)
        host.frame=CGRect(origin:.zero,size:size)
        if let anchor,anchor.window != nil{
            PopoverHelper.show(host,size:size,relativeTo:anchor.bounds,of:anchor,preferredEdge:.minX)
        }else{
            let point=CGPoint(x:visibleRect.maxX-16,y:visibleRect.midY)
            PopoverHelper.showAtPoint(host,size:size,at:point,in:self,preferredEdge:.minX)
        }
    }
    func applyAutomaticWatermark(){
        guard !isEditorMode,!isScrollCapturing,!isRecording,selectionRect.width>1,selectionRect.height>1 else{return}
        if let layer=annotations.first(where:{$0.watermark != nil}){
            layer.startPoint=selectionRect.origin;layer.endPoint=CGPoint(x:selectionRect.maxX,y:selectionRect.maxY)
            cachedCompositedImage=nil
        }else if UserDefaults.standard.bool(forKey:"loomWatermarkAuto") && !hasAutoWatermarked {
            var config=Watermark.current;config.created=Date()
            annotations.append(config.layer(selectionRect));hasAutoWatermarked=true
        }
    }
}
