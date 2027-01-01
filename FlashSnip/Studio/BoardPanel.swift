import SwiftUI
import Combine
import UniformTypeIdentifiers
import AppKit

struct BoardPanel:View {
    @ObservedObject var model:BoardSession
    @State private var left=true
    @State private var right=true
    @State private var expandedMargins=false
    @State private var target=false
    @AppStorage("closeBoardAftercopy") private var closeCopy=false
    @AppStorage("closeBoardAftersave") private var closeSave=false
    @State private var lockRatio:CGFloat?
    @State private var layerID:UUID?
    private var count:Int {model.state.tiles.count}
    var body:some View {
        VStack(spacing:0) {
            HStack(spacing:12) {
                StudioTitle(title:"拼接图片")
                Button {left.toggle()} label:{Image(systemName:"sidebar.left")}.help("图片列表")
                Spacer()
                Picker("",selection:Binding(get:{model.state.mode},set:{model.changeMode($0)})) {
                    ForEach(BoardMode.allCases,id:\.self) { m in Text(m.rawValue).tag(m) }
                }.labelsHidden().pickerStyle(.segmented).frame(width:212)
                Spacer()
                Button {model.undo()} label:{Image(systemName:"arrow.uturn.backward")}.keyboardShortcut("z").disabled(model.undoList.isEmpty).help("撤销")
                Button {model.redo()} label:{Image(systemName:"arrow.uturn.forward")}.keyboardShortcut("z",modifiers:[.command,.shift]).disabled(model.redoList.isEmpty).help("重做")
                Menu {
                    Toggle("复制后关闭窗口",isOn:$closeCopy);Toggle("保存后关闭窗口",isOn:$closeSave)
                } label:{Image(systemName:"gearshape")}.menuIndicator(.hidden).fixedSize()
                Button {right.toggle()} label:{Image(systemName:"sidebar.right")}.help("拼接设置")
            }.buttonStyle(.borderless).padding(.trailing,18)
            Divider()
            HStack(spacing:0) {
                if left {layers.frame(width:175);Divider()}
                VStack(spacing:0) {
                    if count == 0 {empty} else { BoardPreview(model:model) }
                    Divider()
                    HStack(spacing:9) {
                        Button { model.zoom=max(0.1,model.zoom/1.25) } label:{Image(systemName:"minus.magnifyingglass")}
                        Button("\(Int((model.zoom*100).rounded()))%") {model.zoom=1}.monospacedDigit().help("恢复适应窗口")
                        Button {model.zoom=min(12,model.zoom*1.25)} label:{Image(systemName:"plus.magnifyingglass")}
                        Spacer()
                        if count>0 { Text("\(Int(model.layout.size.width)) × \(Int(model.layout.size.height)) px").foregroundStyle(.secondary).monospacedDigit() }
                    }.buttonStyle(.borderless).font(.caption).padding(.horizontal,14).frame(height:36)
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
                if right { Divider();inspector.frame(width:228) }
            }
            Divider()
            HStack(spacing:10) {
                Button {model.files()} label:{Label("添加图片",systemImage:"plus")}.keyboardShortcut("o")
                Menu {
                    Button("从剪贴板粘贴") {model.paste()}.keyboardShortcut("v")
                    Button("添加全部可见贴图") {model.add(PinLibrary.shared.visible.map(\.image))}
                    Button("添加选中的贴图") {model.add(PinLibrary.shared.visible.filter{PinLibrary.shared.selected.contains($0.id)}.map(\.image))}
                    Button("截屏加入拼图") {NotificationCenter.default.post(name:.loomCaptureForBoard,object:nil)}.keyboardShortcut("d",modifiers:.option)
                    let recent=ScreenshotHistory.shared.entries
                    if !recent.isEmpty {
                        Menu("最近截图") { ForEach(recent.prefix(12),id:\.id) { entry in
                            Button("\(entry.pixelWidth) × \(entry.pixelHeight) · \(entry.timeAgoString)") {if let i=ScreenshotHistory.shared.loadImage(for:entry){model.add([i])}}
                        }}
                    }
                } label:{Text("更多来源")}.fixedSize()
                if !model.layout.safe {Text("画布过大，请缩小尺寸").foregroundStyle(.orange).font(.caption)}
                else if !model.help.isEmpty { Text(model.help).font(.callout).foregroundStyle(.secondary).lineLimit(1) }
                Spacer()
                HStack(spacing:8) {
                    Button {model.export("pin")} label:{Image(systemName:"pin")}.help("贴到屏幕")
                    Button("进入编辑"){model.export("edit")}
                    Button("保存…"){model.export("save")}.keyboardShortcut("s")
                    Button("复制拼图"){model.export("copy")}.buttonStyle(.borderedProminent).keyboardShortcut("c")
                }.disabled(count==0 || !model.layout.safe)
            }.padding(.horizontal,16).frame(height:54)
        }.background(Color(nsColor:.windowBackgroundColor))
            .onDrop(of:[UTType.image,UTType.fileURL],isTargeted:$target) { items in ImageIntake.load(items){model.add($0)};return true }
            .overlay { if target { RoundedRectangle(cornerRadius:14).stroke(Loom.blue,lineWidth:4).allowsHitTesting(false) } }
    }
    private var empty:some View {
        VStack(spacing:14) {
            Image(systemName:"rectangle.stack.badge.plus").font(.system(size:39,weight:.light)).foregroundStyle(Loom.blue)
            Text("把图片拖到这里").font(.title3.weight(.semibold))
            Text("也可以用 ⌘V 粘贴，或按 ⌥D 直接截图").foregroundStyle(.secondary).font(.callout)
            Button("选择图片…") {model.files()}.controlSize(.large)
        }.frame(maxWidth:.infinity,maxHeight:.infinity).background(Color(nsColor:.underPageBackgroundColor).opacity(0.6))
    }
    private var layers:some View {
        VStack(spacing:0) {
            HStack {
                Text("图片").fontWeight(.medium);Text("\(count)").foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                Button { model.move(-1) } label:{ Image(systemName:"chevron.up") }.help("上移一层")
                Button { model.move(1) } label:{ Image(systemName:"chevron.down") }.help("下移一层")
                Button {model.discard()} label:{Image(systemName:"trash")}.disabled(model.selection.isEmpty).keyboardShortcut(.delete,modifiers:[])
            }.buttonStyle(.borderless).padding(.horizontal,12).frame(height:42)
            ScrollView {
                LazyVStack(spacing:4) {
                    ForEach(model.state.tiles) {tile in
                        HStack(spacing:7) {
                            if let image=model.pictures[tile.id] {Image(nsImage:image).resizable().scaledToFit().frame(width:48,height:43).clipShape(RoundedRectangle(cornerRadius:4))}
                            VStack(alignment:.leading,spacing:5){
                                Text(tile.title).font(.system(size:12,weight:.medium)).lineLimit(1).truncationMode(.middle)
                                Text("\(Int(tile.size.width)) × \(Int(tile.size.height))").font(.system(size:10)).foregroundStyle(.secondary)
                            }; Spacer(minLength:0)
                        }.padding(7).background(model.selection.contains(tile.id) ? Loom.blue.opacity(0.13):Color.clear,in:RoundedRectangle(cornerRadius:8))
                            .contentShape(Rectangle()).onTapGesture{model.select(tile.id)}
                            .onDrag {layerID=tile.id;return NSItemProvider(object:tile.id.uuidString as NSString)}
                            .onDrop(of:[UTType.text],isTargeted:nil){_ in
                                guard let from=layerID,let start=model.state.tiles.firstIndex(where:{$0.id==from}),let end=model.state.tiles.firstIndex(where:{$0.id==tile.id}) else {return false}
                                model.modify{ value in let moved=value.tiles.remove(at:start);value.tiles.insert(moved,at:end) }
                                layerID=nil;return true
                            }.contextMenu { Button("置于顶层"){model.selection=[tile.id];model.reorder(top:true)}
                                Button("置于底层"){model.selection=[tile.id];model.reorder(top:false)}
                                Button("移除"){ model.selection=[tile.id];model.discard() }
                            }
                    }
                }.padding(.horizontal,7)
            }
            if count>0 {Button("全选图片"){model.selection=Set(model.state.tiles.map(\.id))}.buttonStyle(.borderless).keyboardShortcut("a").padding(.vertical,10)}
        }
    }
    private func stateVal<T>(_ path:WritableKeyPath<BoardState,T>)->Binding<T>{
        Binding(get:{model.state[keyPath:path]},set:{value in model.modify{$0[keyPath:path]=value}})
    }
    private func number(_ binding:Binding<Double>,min:Double=0,max:Double=100000)->some View {
        TextField("",value:Binding(get:{Int(binding.wrappedValue.rounded())},set:{binding.wrappedValue=Swift.max(min,Swift.min(max,Double($0)))}),format:.number.grouping(.never))
            .frame(width:63).multilineTextAlignment(.trailing).monospacedDigit()
    }
    private func dimension(_ width:Bool)->some View {
        let path:WritableKeyPath<BoardState,Double?>=width ? \.fixedWidth:\.fixedHeight
        let available=width ? model.layout.size.width:model.layout.size.height
        let active=model.state[keyPath:path] != nil
        return HStack(spacing:6){
            Toggle(width ? "固定宽度":"固定高度",isOn:Binding(get:{active},set:{v in
                if !v {lockRatio=nil};model.modify{$0[keyPath:path]=v ? available:nil}
            }))
            Spacer()
            number(Binding(get:{model.state[keyPath:path] ?? available},set:{v in
                model.modify{ s in s[keyPath:path]=v
                    if let ratio=lockRatio {
                        if width {s.fixedHeight=max(1,min(100000,(v/ratio).rounded()))} else {s.fixedWidth=max(1,min(100000,(v*ratio).rounded()))}
                    }
                }}),min:1).disabled(!active)
            Text("px").foregroundStyle(.secondary)
        }
    }
    private var inspector:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:13) {
                HStack {Text("画布尺寸").fontWeight(.semibold);Spacer()
                    Button {lockRatio = lockRatio == nil ? model.layout.size.width/model.layout.size.height:nil} label:{Image(systemName:lockRatio == nil ? "lock.open":"lock")}
                        .buttonStyle(.borderless).disabled(model.state.fixedWidth==nil || model.state.fixedHeight==nil).help("锁定画布比例")
                }
                dimension(true);dimension(false)
                Divider()
                if model.state.mode == .free {
                    Text("图层与对齐").fontWeight(.semibold)
                    HStack {
                        ForEach(Array(PinAlignment.allCases.prefix(6).enumerated()),id:\.offset){ n,mode in
                            Button {model.align(mode)} label:{ Image(systemName:["align.horizontal.left","align.horizontal.center","align.horizontal.right","align.vertical.top","align.vertical.center","align.vertical.bottom"][n]).frame(width:24) }.help(mode.rawValue)
                        }
                    }.buttonStyle(.borderless).disabled(model.selection.isEmpty)
                    HStack {
                        Button("置顶"){model.reorder(top:true)}
                        Button("置底"){model.reorder(top:false)}
                        Button("自动排列"){model.grid()}
                    }.controlSize(.small)
                    Text("拖动图片移动，拖右下角缩放。按住 ⌘ 可临时关闭吸附。").font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("排列").fontWeight(.semibold)
                    Picker("对齐",selection:stateVal(\.align)){
                        Text(model.state.mode == .vertical ? "左对齐":"顶部").tag(0);Text("居中").tag(1);Text(model.state.mode == .vertical ? "右对齐":"底部").tag(2)
                    }.pickerStyle(.segmented).labelsHidden()
                    Toggle(model.state.mode == .vertical ? "统一图片宽度":"统一图片高度",isOn:stateVal(\.stretch))
                }
                Divider()
                HStack {Text("间距");Spacer();number(stateVal(\.gap),max:2000);Text("px").foregroundStyle(.secondary)}
                if model.state.mode != .free {
                    Toggle("逐个调整间距",isOn:stateVal(\.individual))
                    if model.state.individual,let i=model.selectedIndex,i<count-1 {
                        HStack { Text("第 \(i+1) 张之后");Spacer()
                            number(Binding(get:{model.state.tiles.indices.contains(i) ? model.state.tiles[i].gap ?? model.state.gap:0},set:{v in
                                if model.state.tiles.indices.contains(i){model.modify{$0.tiles[i].gap=v}}
                            }),max:2000)
                        }
                    }
                }
                HStack {Button {expandedMargins.toggle()} label:{ Image(systemName:expandedMargins ? "chevron.down":"chevron.right") }.buttonStyle(.borderless)
                    Text("外边距"); Spacer()
                    if !expandedMargins {
                        number(Binding(get:{model.state.margin[0]},set:{v in model.modify{$0.margin=Array(repeating:v,count:4)}}),max:5000)
                        Text("px").foregroundStyle(.secondary)
                    }
                }
                if expandedMargins {
                    ForEach(0..<4,id:\.self){i in HStack {Text(["上","右","下","左"][i]); Spacer()
                        number(Binding(get:{model.state.margin[i]},set:{v in model.modify{$0.margin[i]=v}}),max:5000)
                    }}
                }
                Divider()
                Text("背景").fontWeight(.semibold)
                HStack {
                    ForEach(BoardFill.allCases,id:\.self) {type in
                        Button { model.modify{$0.fill=type} } label:{
                            VStack(spacing:6) {
                                ZStack {
                                    RoundedRectangle(cornerRadius:6).fill(type == .paper ? Color.white : type == .dark ? Color.black : type == .tint ? Color(nsColor:PinColor(model.state.rgb)?.color ?? .systemBlue):Color.clear)
                                    if type == .none || type == .edge {Image(systemName:type == .none ? "checkerboard.rectangle":"wand.and.stars")}
                                }.frame(width:28,height:25).overlay(RoundedRectangle(cornerRadius:6).stroke(model.state.fill==type ? Loom.blue:.secondary.opacity(0.4),lineWidth:model.state.fill==type ? 2:1))
                                Text(type.rawValue).font(.system(size:10))
                            }.frame(width:32)
                        }.buttonStyle(.plain)
                    }
                }
                if model.state.fill == .tint {
                    HStack {
                        TextField("#RRGGBB",text:stateVal(\.rgb))
                        ColorPicker("",selection:Binding(get:{Color(nsColor:model.background)},set:{color in
                            guard let c=NSColor(color).usingColorSpace(.sRGB) else {return}
                            let val=String(format:"#%02X%02X%02X",Int(c.redComponent*255),Int(c.greenComponent*255),Int(c.blueComponent*255))
                            model.modify{$0.rgb=val}
                        }),supportsOpacity:false).labelsHidden()
                    }
                }
            }.padding(14).font(.system(size:12.5))
        }
    }
}

private struct BoardPreview:View {
    @ObservedObject var model:BoardSession
    @State private var baseZoom: CGFloat = 1
    var body:some View {
        GeometryReader { proxy in
            let layout=model.layout
            let scale=max(0.00001,min((proxy.size.width-54)/layout.size.width,(proxy.size.height-54)/layout.size.height)*model.zoom)
            let w=scale*layout.size.width,h=scale*layout.size.height
            ScrollView([.horizontal,.vertical]){
                ZStack(alignment:.topLeading) {
                    if model.state.fill == .none {
                        Canvas {ctx,size in
                            ctx.fill(Path(CGRect(origin:.zero,size:size)),with:.color(.white))
                            for x in stride(from:0,to:Int(size.width),by:10) { for y in stride(from:(x/10)%2*10,to:Int(size.height),by:20) {
                                ctx.fill(Path(CGRect(x:x,y:y,width:10,height:10)),with:.color(.gray.opacity(0.2)))
                            } }
                        }.frame(width:w,height:h)
                    } else {Rectangle().fill(Color(nsColor:model.background)).frame(width:w,height:h)}
                    ForEach(model.state.tiles.reversed(),id:\.id) {tile in
                        if let r=layout.tiles[tile.id],let image=model.pictures[tile.id] {
                            tileView(tile,r:r,scale:scale,img:image)
                        }
                    }
                    if let x=model.snapX {Rectangle().fill(.pink).frame(width:1,height:h).offset(x:x*scale).allowsHitTesting(false)}
                    if let y=model.snapY {Rectangle().fill(.pink).frame(width:w,height:1).offset(y:y*scale).allowsHitTesting(false)}
                }.frame(width:w,height:h,alignment:.topLeading).clipped()
                    .shadow(color:.black.opacity(0.14),radius:8,y:3)
                    .padding(24).frame(minWidth:proxy.size.width,minHeight:proxy.size.height)
            }.background(Color(nsColor:.underPageBackgroundColor).opacity(0.65))
                .simultaneousGesture(MagnifyGesture().onChanged{v in model.zoom=min(12,max(0.1,baseZoom*v.magnification))}.onEnded{_ in baseZoom=model.zoom})
        }
    }
    private func tileView(_ tile:BoardTile,r:CGRect,scale:CGFloat,img:NSImage) -> some View {
        let selected=model.selection.contains(tile.id)
        return Image(nsImage:img).resizable().frame(width:r.width*scale,height:r.height*scale)
            .contentShape(Rectangle()).onTapGesture{model.select(tile.id)}
            .gesture(DragGesture(minimumDistance:2,coordinateSpace:.global).onChanged{v in model.drag(tile.id,move:v.translation,resize:false,scale:scale)}.onEnded{_ in model.endDrag()})
            .overlay(Rectangle().stroke(selected ? Loom.blue:Color.clear,lineWidth:1.6).allowsHitTesting(false))
            .overlay(alignment:.bottomTrailing) {
                if selected && model.state.mode == .free {
                    Rectangle().fill(.white).frame(width:11,height:11).overlay(Rectangle().stroke(Loom.blue,lineWidth:2))
                        .padding(3).contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance:1,coordinateSpace:.global).onChanged{v in model.drag(tile.id,move:v.translation,resize:true,scale:scale)}.onEnded{_ in model.endDrag()})
                }
            }
            .offset(x:r.minX*scale,y:r.minY*scale)
    }
}
extension Notification.Name {static let loomCaptureForBoard=Notification.Name("local.pinloom.captureForBoard")}
