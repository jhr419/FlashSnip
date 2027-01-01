import AppKit
import SwiftUI
import UniformTypeIdentifiers
import Combine

final class SaveOptions:ObservableObject{
    let source:ImageEncoder.PreparedImage
    weak var panel:NSSavePanel?
    @Published var width:Int
    @Published var height:Int
    @Published var locked=true
    @Published var chosen:String
    @Published var quality:Double
    @Published var aspect:Double
    @Published var folders=UserDefaults.standard.stringArray(forKey:"loomSaveFolders") ?? []
    @Published var copyFile=UserDefaults.standard.bool(forKey:"loomCopyFile")
    @Published var copyPath=ImageSaveService.copyPathAfterSave
    @Published var remember=UserDefaults.standard.object(forKey:"loomRememberSaveFormat") as? Bool ?? true
    var baseW:Int{source.image.pixels.width}
    var baseH:Int{source.image.pixels.height}
    var format:ImageEncoder.Format?{ImageEncoder.Format(rawValue:chosen)}
    var type:UTType {format?.utType ?? (chosen=="gif" ? .gif:.pdf)}
    var suffix:String {format?.fileExtension ?? chosen}
    var valid:Bool {
        width>=1 && height>=1 && width<=100_000 && height<=100_000 && width*height<=100_000_000 &&
        (format != .webp || max(width,height)<=ImageEncoder.webPMaximumDimension) &&
        (chosen != "gif" || max(width,height)<=65535)
    }
    init(_ prepared:ImageEncoder.PreparedImage,panel:NSSavePanel?=nil){
        source=prepared;self.panel=panel
        let src=prepared.image
        let d=UserDefaults.standard
        var key=prepared.format.rawValue
        if d.object(forKey:"loomRememberSaveFormat") as? Bool ?? true,let last=d.string(forKey:"loomLastSaveFormat"),
           ImageEncoder.availableFormats.contains(where:{$0.rawValue==last}) || ["pdf","gif"].contains(last){key=last}
        chosen=key;quality=prepared.quality
        let scaled=prepared.downscaleRetina && src.pointSize.width<CGFloat(src.pixels.width)
        width=scaled ? max(1,Int(src.pointSize.width)):src.pixels.width
        height=scaled ? max(1,Int(src.pointSize.height)):src.pixels.height
        aspect=Double(src.pixels.width)/Double(src.pixels.height)
    }
    var result:ImageEncoder.PreparedImage{
        var configured=source
        configured.quality=max(0,min(1,quality))
        configured.target=CGSize(width:width,height:height)
        configured.format=format ?? .png
        configured.extra=format==nil ? chosen:nil
        configured.downscaleRetina=width==Int(source.image.pointSize.width) && width<baseW
        return configured
    }
    func setFormat(_ value:String){
        chosen=value
        guard let panel else{return}
        let existing=panel.nameFieldStringValue as NSString
        let prefix=existing.pathExtension.isEmpty ? existing as String:existing.deletingPathExtension
        panel.allowedContentTypes=[type]
        panel.nameFieldStringValue=prefix+"."+suffix
    }
    func setWidth(_ n:Int){
        width=max(1,min(100000,n))
        if locked{height=max(1,Int((Double(width)/max(0.00001,aspect)).rounded()))}
    }
    func setHeight(_ n:Int){
        height=max(1,min(100000,n))
        if locked{width=max(1,Int((Double(height)*aspect).rounded()))}
    }
    func setPercent(_ p:Int){
        width=max(1,Int((Double(baseW)*Double(max(1,min(1000,p)))/100).rounded()))
        height=max(1,Int((Double(baseH)*Double(max(1,min(1000,p)))/100).rounded()))
        aspect=Double(baseW)/Double(baseH);locked=true
    }
    func rememberOptions(){
        let d=UserDefaults.standard
        d.set(quality,forKey:"imageQuality")
        d.set(remember,forKey:"loomRememberSaveFormat")
        if remember {d.set(chosen,forKey:"loomLastSaveFormat")}
        else {d.removeObject(forKey:"loomLastSaveFormat")}
        d.set(copyFile,forKey:"loomCopyFile");ImageSaveService.copyPathAfterSave=copyPath
    }
    func favorite(){
        guard let url=panel?.directoryURL,url.isFileURL else{return}
        let path=url.standardizedFileURL.path
        if !folders.contains(path){folders.insert(path,at:0)}
        saveFolders()
    }
    func saveFolders(){UserDefaults.standard.set(Array(folders.prefix(20)),forKey:"loomSaveFolders")}
    func classic(){
        UserDefaults.standard.set(true,forKey:"loomClassicSave")
        panel?.accessoryView=nil
    }
    func attach(){
        guard let panel else{return}
        if UserDefaults.standard.bool(forKey:"loomClassicSave") {
            chosen=source.format.rawValue
            return
        }
        let host=NSHostingView(rootView:SaveAccessory(model:self))
        host.sizingOptions=[]
        host.frame=CGRect(x:0,y:0,width:484,height:245)
        panel.accessoryView=host
        setFormat(chosen)
        panel.prompt="保存"
        panel.nameFieldLabel="文件名"
        panel.canSelectHiddenExtension=true
    }
}
struct SaveAccessory:View {
    @ObservedObject var model:SaveOptions
    var body:some View{
        VStack(spacing:10) {
            HStack(spacing:14){
                Image(decorative:model.source.image.pixels,scale:1)
                    .resizable().interpolation(.high).aspectRatio(contentMode:.fit)
                    .frame(width:94,height:60).background(Color.secondary.opacity(0.12),in:RoundedRectangle(cornerRadius:6))
                    .clipShape(RoundedRectangle(cornerRadius:6))
                VStack(alignment:.leading,spacing:4){
                    Text("导出预览").font(.system(size:13,weight:.semibold))
                    Text("\(model.width) × \(model.height) px  ·  "+model.suffix.uppercased()).monospacedDigit().foregroundStyle(.secondary)
                }
                Spacer()
                Button("使用经典窗口"){model.classic()}.buttonStyle(.link).help("移除预览与尺寸选项。可在“外观”中切回。")
            }
            Divider()
            HStack(spacing:12){
                Text("格式").foregroundStyle(.secondary)
                Picker("",selection:Binding(get:{model.chosen},set:model.setFormat)){
                    ForEach(ImageEncoder.availableFormats,id:\.rawValue){f in Text(f.displayName).tag(f.rawValue)}
                    Text("GIF").tag("gif");Text("PDF").tag("pdf")
                }.labelsHidden().frame(width:108)
                if model.format?.hasQuality == true {
                    Text("质量").foregroundStyle(.secondary)
                    Slider(value:$model.quality,in:0.01...1,step:0.01).frame(width:108)
                    Text("\(Int((model.quality*100).rounded()))%").monospacedDigit()
                }else{
                    Text(model.chosen=="tiff" ? "无损压缩  ·  300 DPI":model.chosen=="bmp" ? "白色背景":model.chosen=="gif" ? "单帧 · 256 色":model.chosen=="pdf" ? "单页文档":"保留透明区域").foregroundStyle(.secondary).font(.callout)
                }
                Spacer(minLength:0)
                Menu{
                    Button("收藏当前文件夹"){model.favorite()}
                    if !model.folders.isEmpty{
                        Divider()
                        ForEach(model.folders,id:\.self){path in
                            Button((path as NSString).abbreviatingWithTildeInPath){model.panel?.directoryURL=URL(fileURLWithPath:path)}
                        }
                        Divider()
                        Menu("移除收藏"){ForEach(model.folders,id:\.self){path in Button(path){model.folders.removeAll{$0==path};model.saveFolders()}}}
                    }
                }label:{Image(systemName:"folder.badge.plus")}.fixedSize().help("常用位置")
            }
            HStack(spacing:7){
                Text("尺寸").foregroundStyle(.secondary)
                TextField("宽",value:Binding(get:{model.width},set:model.setWidth),format:.number.grouping(.never))
                    .multilineTextAlignment(.trailing).frame(width:65)
                Button{
                    model.locked.toggle()
                    if model.locked{model.aspect=Double(model.width)/Double(max(1,model.height))}
                } label:{Image(systemName:model.locked ? "link":"link.badge.plus").frame(width:21)}.buttonStyle(.borderless).help("锁定宽高比例")
                TextField("高",value:Binding(get:{model.height},set:model.setHeight),format:.number.grouping(.never))
                    .multilineTextAlignment(.trailing).frame(width:65)
                Text("px").foregroundStyle(.secondary)
                Spacer()
                Menu("\(Int((Double(model.width)*100/Double(model.baseW)).rounded()))%"){
                    ForEach([10,25,50,75,100,125,150,200,300],id:\.self){n in Button("\(n)%"){model.setPercent(n)}}
                }.frame(width:72)
                Button{model.setPercent(100)}label:{Image(systemName:"arrow.counterclockwise")}.fixedSize().help("还原尺寸")
                SizeMenu(preset:SizePreset(name:"当前尺寸",width:model.width,height:model.height,lock:model.locked)){p in
                    model.width=p.width;model.height=p.height;model.locked=p.lock;model.aspect=Double(p.width)/Double(p.height)
                }
            }
            HStack {
                Text(model.format == .avif && model.quality>0.98 && model.valid ? "系统无法写入最高质量时将以 98% 重试":model.valid ? "原始尺寸  \(model.baseW) × \(model.baseH) px":"尺寸超出格式限制，请先缩小。").font(.callout)
                    .foregroundStyle(model.valid ? Color.secondary:.orange)
                Spacer()
                Toggle("记住格式",isOn:$model.remember)
            }
            Divider()
            HStack(spacing:14){
                Text("保存后").foregroundStyle(.secondary);Toggle("复制文件",isOn:$model.copyFile);Toggle("复制路径",isOn:$model.copyPath)
                Spacer()
                Button("收藏当前文件夹"){model.favorite()}.buttonStyle(.link)
            }
        }.font(.system(size:12)).padding(.horizontal,13).frame(width:484,height:245)
    }
}
