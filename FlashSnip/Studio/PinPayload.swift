import AppKit
import ImageIO
import UniformTypeIdentifiers
import CoreImage

enum PinKind: String, Codable {
    case image = "图片", color = "颜色", text = "文字", files = "文件", animation = "动图", formula = "公式", live = "窗口"
    var icon: String {
        switch self {
        case .image: return "photo"
        case .color: return "paintpalette"
        case .text: return "text.alignleft"
        case .files: return "folder"
        case .animation: return "play.rectangle"
        case .formula: return "function"
        case .live: return "macwindow"
        }
    }
}

struct PinColor {
    let color: NSColor
    let rgba: [CGFloat]
    var hex: String { "#" + rgba.prefix(rgba[3] < 1 ? 4 : 3).map{String(format:"%02X",Int(($0*255).rounded()))}.joined() }
    let original:String
    var formats:[(String,String)]{
        let v=ColorValues(self)
        let alpha=rgba[3]<1
        let rgb=alpha ? "%Re,%Gr,%Bl,%Al":"%Re,%Gr,%Bl"
        let rgbFloat=alpha ? "%Ref,%Grf,%Blf,%Alf":"%Ref,%Grf,%Blf"
        func render(_ format:String)->String{ColorTemplate(label:"",syntax:format).format(self)}
        return [("HEX",hex),(alpha ? "RGBA":"RGB",render(rgb)),("HSV",render("%Hu,%Sb,%Va")),("HSL",render("%Hu,%Sl,%Li")),("CMYK",render("%Cy,%Ma,%Ye,%Ke")),
                ("CSS",render(alpha ? "rgba(%Re, %Gr, %Bl, %Alf)":"rgb(%Re, %Gr, %Bl)")),
                ("浮点",render(rgbFloat)),("HEX",String(hex.dropFirst())),("名称",v.value("Na")),("Oklch",render("oklch(%OkL %OkC %OkH)"))]
    }
    init?(_ value: String) {
        let s = value.lowercased().trimmingCharacters(in:.whitespacesAndNewlines)
        guard (1...90).contains(s.count) else { return nil }
        var components: [CGFloat] = []
        original=value.trimmingCharacters(in:.whitespacesAndNewlines)
        let names=Self.names
        if s.hasPrefix("#") || s.hasPrefix("0x") || names[s] != nil {
            var chars = Array(names[s] ?? String(s.dropFirst(s.hasPrefix("#") ? 1 : 2)))
            guard [3,4,6,8].contains(chars.count), chars.allSatisfy(\.isHexDigit) else { return nil }
            if chars.count<=4 { chars = chars.flatMap{[$0,$0]} }
            for i in stride(from:0,to:chars.count,by:2) {
                guard let b = UInt8(String(chars[i...i+1]),radix:16) else { return nil }
                components.append(CGFloat(b)/255)
            }
        } else {
            let kind = s.prefix(while: { $0.isLetter })
            guard ["","rgb","rgba","hsl","hsla","hsv"].contains(String(kind)) else { return nil }
            if !kind.isEmpty && (!s.hasSuffix(")") || !s.contains("(")) { return nil }
            if kind.isEmpty && !s.contains(",") { return nil }
            let raw = s.dropFirst(kind.count).trimmingCharacters(in:CharacterSet(charactersIn:" ()"))
            let parts = raw.split(whereSeparator:{ ", /".contains($0) })
            guard parts.count == 3 || parts.count == 4 else { return nil }
            let nums:[CGFloat]=parts.enumerated().compactMap{index,part in
                var raw=String(part);var multiplier:Double=1
                if raw.hasSuffix("%"){raw.removeLast()}
                else if kind.hasPrefix("hs"),index==0{
                    for (unit,scale) in [("turn",360.0),("grad",0.9),("rad",180.0/Double.pi),("deg",1.0)] where raw.hasSuffix(unit){
                        raw=String(raw.dropLast(unit.count));multiplier=scale;break
                    }
                }
                return Double(raw).map{CGFloat($0*multiplier)}
            }
            guard nums.count == parts.count, nums.allSatisfy({ $0.isFinite }) else { return nil }
            if kind.hasPrefix("hs") {
                let hue = nums[0].truncatingRemainder(dividingBy:360)
                let light = nums[2]/100
                let s = nums[1]/100
                guard (0...1).contains(light), (0...1).contains(s) else { return nil }
                let value = kind == "hsv" ? light : light+s*min(light,1-light)
                let sat = kind == "hsv" ? s : value == 0 ? 0 : 2*(1-light/value)
                let hsv = NSColor(calibratedHue:(hue<0 ? hue+360:hue)/360,saturation:sat,brightness:value,alpha:1)
                components = [hsv.redComponent,hsv.greenComponent,hsv.blueComponent]
            } else {
                for i in 0...2 { components.append(nums[i]/(parts[i].hasSuffix("%") ? 100:255)) }
            }
            if nums.count == 4 { components.append(nums[3]/(parts[3].hasSuffix("%") ? 100 : kind.isEmpty ? 255:1)) }
        }
        if components.count==3 { components.append(1) }
        guard components.count==4,components.allSatisfy({ (0...1).contains($0) }) else { return nil }
        rgba = components
        color = NSColor(srgbRed:components[0],green:components[1],blue:components[2],alpha:components[3])
    }
    func render() -> NSImage? {
        Loom.bitmap(CGSize(width:278,height:232),scale:2) { frame in
            NSColor.white.setFill(); NSBezierPath(roundedRect:frame,xRadius:13,yRadius:13).fill()
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect:frame,xRadius:13,yRadius:13).addClip()
            let sample = CGRect(x:0,y:135,width:frame.width,height:97)
            if rgba[3]<1 {
                NSColor(white:0.85,alpha:1).setFill()
                for x in 0...27 { for y in 0...9 where (x+y)%2 == 0 { CGRect(x:x*10,y:y*10+135,width:10,height:10).fill() } }
            }
            color.setFill();sample.fill()
            NSGraphicsContext.restoreGraphicsState()
            let style=NSMutableParagraphStyle();style.lineBreakMode = .byTruncatingMiddle
            let size:CGFloat=original.count<13 ? 19:original.count>26 ? 12:14
            (original as NSString).draw(in:CGRect(x:16,y:102,width:247,height:24),withAttributes:[.font:NSFont.monospacedSystemFont(ofSize:size,weight:.bold),.paragraphStyle:style,.foregroundColor:NSColor(white:0.12,alpha:1)])
            let lines=formats
            for (line,i) in [1,2,3,7].enumerated() {
                let f = lines[i]
                let y = 78-22*line
                (f.0 as NSString).draw(at:CGPoint(x:17,y:y),withAttributes:[.font:NSFont.systemFont(ofSize:13,weight:.medium),.foregroundColor:NSColor.gray])
                (f.1 as NSString).draw(at:CGPoint(x:80,y:y),withAttributes:[.font:NSFont.monospacedSystemFont(ofSize:14,weight:.medium),.foregroundColor:NSColor(white:0.16,alpha:1)])
            }
        }
    }
}

struct PinPayload {
    var kind: PinKind = .image
    var image: NSImage
    var text: String? = nil
    var html: String? = nil
    var paths: [String] = []
    var animation: Data? = nil
    var source: PinSource? = nil
    var editable: CaptureAnnotationData? = nil
    var art: FormulaArt? = nil
    var title: String = ""

    static func read(_ pb: NSPasteboard = .general) async -> PinPayload? {
        let urls = pb.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL] ?? []
        if !urls.isEmpty,let content=files(urls),PinOption.enabled(content.kind) {return content}
        guard let item = pb.pasteboardItems?.first else { return nil }
        for type in [UTType.gif.identifier,UTType.webP.identifier,UTType.png.identifier] where PinOption.enabled(.image) {
            if let data = item.data(forType:.init(type)), let payload = animated(data) { return payload }
        }
        if PinOption.enabled(.image),[NSPasteboard.PasteboardType.png, .tiff, .init("public.jpeg"), .init("org.webmproject.webp")].contains(where:item.types.contains),
           let image = NSImage(pasteboard:pb), image.isValid { return PinPayload(image:image) }
        let plain = item.string(forType:.string)
        if let plain, PinOption.enabled(.color), let color = PinColor(plain), let image = color.render() {
            return PinPayload(kind:.color,image:image,text:plain,title:color.hex)
        }
        let rich = textRepresentation(of:item)
        if let value = plain?.isEmpty == false ? plain : rich?.string, !value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
            if value.count>2048 && PinOption.flag("pinLongTextConfirm") && !Loom.confirm("贴出这段长文字？","共 "+String(value.count)+" 个字符。长文可在贴图中选择和滚动。",ok:"贴出"){return nil}
            if let result=await fromText(value,html:rich?.html,forceText:!PinOption.enabled(.formula),clipboard:true),PinOption.enabled(result.kind){return result}
            return nil
        }
        if PinOption.enabled(.image),case .image(let image) = ClipboardPinService.image(from:item) { return PinPayload(image:image) }
        return nil
    }
    /// Only persist the formatting-only representation. RTF and HTML are
    /// accepted even when the app that copied them omitted public.utf8-plain-text.
    private static func textRepresentation(of item:NSPasteboardItem) -> (string: String, html: String)? {
        if let markup = item.data(forType:.html) {
            let safe = ClipboardTextPinRenderer.sanitizedHTML(markup)
            if let formatted = ClipboardTextPinRenderer.attributedString(html:safe), formatted.length>0 {
                return (formatted.string, String(decoding:safe,as:UTF8.self))
            }
        }
        let value = item.data(forType:.rtf).flatMap{ClipboardTextPinRenderer.attributedString(rtf:$0)}
            ?? item.data(forType:.rtfd).flatMap{ClipboardTextPinRenderer.attributedString(rtfd:$0)}
        guard let value, value.length>0, !ClipboardTextPinRenderer.containsAttachments(value),
              let markup = try? value.data(from:NSRange(location:0,length:value.length),documentAttributes:[
                .documentType:NSAttributedString.DocumentType.html,
                .characterEncoding:String.Encoding.utf8.rawValue
              ]) else{return nil}
        let safe = ClipboardTextPinRenderer.sanitizedHTML(markup)
        guard !safe.isEmpty else{return nil}
        return (value.string, String(decoding:safe,as:UTF8.self))
    }
    static func fromText(_ plain:String,rich:NSImage? = nil,html:String? = nil,forceText: Bool = false,clipboard:Bool=false) async -> PinPayload? {
        if !forceText {
            if (!clipboard || PinOption.enabled(.color)),let color = PinColor(plain), let image = color.render() { return PinPayload(kind:.color,image:image,text:plain,title:color.hex) }
            if let source = FormulaReader.candidate(plain), let art = try? await FormulaTypesetter.shared.render(source) {
                return PinPayload(kind:.formula,image:art.image,text:source,art:art,title:String(source.prefix(34)))
            }
        }
        guard let image=rich ?? PinText.render(plain,html:html) else{return nil}
        return PinPayload(kind:.text,image:image,text:plain,html:html,title:String(plain.prefix(34)).replacingOccurrences(of:"\n",with:" "))
    }
    static func animated(_ data: Data) -> PinPayload? {
        guard let src = CGImageSourceCreateWithData(data as CFData,nil), CGImageSourceGetCount(src)>1,
              let first = CGImageSourceCreateImageAtIndex(src,0,nil) else { return nil }
        return PinPayload(kind:.animation,image:NSImage(cgImage:first,size:.zero),animation:data)
    }
    static func files(_ urls:[URL]) -> PinPayload? {
        let urls = urls.filter(\.isFileURL)
        guard let first = urls.first else { return nil }
        if urls.count == 1 {
            let type = UTType(filenameExtension:first.pathExtension.lowercased())
            if type?.conforms(to:.image)==true, let data = try? Data(contentsOf:first,options:.mappedIfSafe) {
                if var payload = animated(data) { payload.title = first.lastPathComponent;return payload }
                if let image = NSImage(data:data),image.isValid { return PinPayload(image:image,title:first.lastPathComponent) }
            }
        }
        let shown = min(8,urls.count)
        guard let image = Loom.bitmap(CGSize(width:355,height:shown*52+20+(urls.count>shown ? 27:0)),scale:2,{ r in
            NSColor.white.setFill();NSBezierPath(roundedRect:r,xRadius:12,yRadius:12).fill()
            let style = NSMutableParagraphStyle();style.lineBreakMode = .byTruncatingMiddle
            for (i,url) in urls.prefix(shown).enumerated() {
                let y = r.height-55-CGFloat(i*52)
                let value = try? url.resourceValues(forKeys:[.fileSizeKey,.isDirectoryKey])
                let amount = value?.isDirectory == true ? "文件夹" : ByteCountFormatter.string(fromByteCount:Int64(value?.fileSize ?? 0),countStyle:.file)
                NSWorkspace.shared.icon(forFile:url.path).draw(in:CGRect(x:13,y:y+4,width:35,height:35))
                (url.lastPathComponent as NSString).draw(in:CGRect(x:58,y:y+19,width:278,height:21),withAttributes:[.font:NSFont.systemFont(ofSize:14,weight:.medium),.foregroundColor:NSColor(white:0.1,alpha:1),.paragraphStyle:style])
                (amount as NSString).draw(at:CGPoint(x:58,y:y+2),withAttributes:[.font:NSFont.systemFont(ofSize:11),.foregroundColor:NSColor.gray])
            }
            if urls.count>shown { ("共 \(urls.count) 个文件" as NSString).draw(at:CGPoint(x:58,y:12),withAttributes:[.font:NSFont.systemFont(ofSize:12),.foregroundColor:NSColor.darkGray]) }
        }) else { return nil }
        return PinPayload(kind:.files,image:image,paths:urls.map(\.path),title:first.lastPathComponent+(urls.count==1 ? "" : " 等 \(urls.count) 项"))
    }
}

struct PinTransform: Codable, Equatable {
    var turns = 0
    var horizontal = false
    var vertical = false
    var gray = false
    var invert = false
    var brightness: Double = 0
    func render(_ source:NSImage) -> NSImage {
        if self == PinTransform() { return source }
        guard let cg = source.loomCG else { return source }
        var input = CIImage(cgImage:cg)
        if turns != 0 { input = input.oriented([.up,.right,.down,.left][(turns%4+4)%4]) }
        if horizontal { input = input.oriented(.upMirrored) }
        if vertical { input = input.oriented(.downMirrored) }
        if gray || brightness != 0 {
            input = input.applyingFilter("CIColorControls",parameters:[kCIInputSaturationKey:gray ? 0 : 1,kCIInputBrightnessKey:brightness])
        }
        if invert { input = input.applyingFilter("CIColorInvert") }
        guard let output = Loom.ci.createCGImage(input,from:input.extent) else { return source }
        let size = turns%2 == 0 ? source.size : CGSize(width:source.size.height,height:source.size.width)
        return NSImage(cgImage:output,size:size)
    }
}
