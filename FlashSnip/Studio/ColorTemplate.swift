import Foundation
import AppKit

struct ColorTemplate:Identifiable,Codable,Equatable{
    var id=UUID()
    var label:String
    var syntax:String
    var enabled:Bool=true
    static let builtin:[ColorTemplate]=[
        .init(label:"#HEX",syntax:"#%ReX%GrX%BlX"),
        .init(label:"RGB",syntax:"rgb(%Re, %Gr, %Bl)"),
        .init(label:"HSV",syntax:"hsv(%Hu, %Sb%, %Va%)",enabled:false),
        .init(label:"HSL",syntax:"hsl(%Hu, %Sl%, %Li%)",enabled:false),
        .init(label:"CMYK",syntax:"%Cy, %Ma, %Ye, %Ke",enabled:false),
        .init(label:"RGBA",syntax:"rgba(%Re, %Gr, %Bl, %Alf)",enabled:false),
        .init(label:"浮点",syntax:"%Ref, %Grf, %Blf, %Alf",enabled:false),
        .init(label:"HEX",syntax:"%ReX%GrX%BlX",enabled:false),
        .init(label:"Oklch",syntax:"oklch(%OkL %OkC %OkH)",enabled:false)
    ]
    static let key="loomColorTemplates"
    static func valid(_ rules:[ColorTemplate])->Bool{
        (1...60).contains(rules.count) && rules.contains(where:\.enabled) && Set(rules.map(\.id)).count==rules.count &&
        rules.allSatisfy{rule in
            !rule.label.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && !rule.syntax.isEmpty &&
            rule.label.count<=32 && rule.syntax.count<=400 && !rule.label.contains(where:\.isNewline) &&
            !rule.syntax.contains(where:\.isNewline) && !rule.syntax.contains("\0")
        }
    }
    static func decode(_ data:Data?)->[ColorTemplate]?{
        guard let data,data.count<=128_000,let list=try? JSONDecoder().decode([ColorTemplate].self,from:data),valid(list) else{return nil}
        return list
    }
    private static var lastData:Data?
    private static var cached=[ColorTemplate]()
    static func saved(_ d:UserDefaults = .standard)->[ColorTemplate]{
        let bytes=d.data(forKey:key)
        if bytes==lastData && !cached.isEmpty{return cached}
        lastData=bytes;cached=decode(bytes) ?? builtin;return cached
    }
    static func active(_ d:UserDefaults = .standard)->[ColorTemplate]{saved(d).filter(\.enabled)}
    static func advance(_ by:Int=1,defaults:UserDefaults = .standard){
        let count=active(defaults).count
        let idx=defaults.integer(forKey:"loomColorFormat")%count
        defaults.set((idx+count+by%count)%count,forKey:"loomColorFormat")
    }
    static func formatted(_ pin:PinColor,defaults:UserDefaults = .standard)->(String,String){
        let enabled=active(defaults)
        let item=enabled[max(0,defaults.integer(forKey:"loomColorFormat"))%enabled.count]
        return (item.label,item.format(pin))
    }
    static let pattern=try! NSRegularExpression(pattern:#"%(?:Re|Gr|Bl|Al|Cy|Ma|Ye|Ke)[bxXhHfF]?|%(?:Hu|Sl|Li|Sb|Va|Na|Hi|Si|In|LabL|LabA|LabB|OkL|OkA|OkB|OkC|OkH|XyX|XyY|XyZ)|%%"#)
    func format(_ pin:PinColor)->String{
        let matches=Self.pattern.matches(in:syntax,range:NSRange(location:0,length:syntax.utf16.count))
        let result=NSMutableString(string:syntax)
        let values=ColorValues(pin)
        for hit in matches.reversed(){
            let token=String(result.substring(with:hit.range).dropFirst())
            let replacement=values.value(token)
            result.replaceCharacters(in:hit.range,with:replacement)
        }
        return result as String
    }
}

struct ColorValues{
    let rgba:[Double]
    let source:PinColor
    let cmyk:[Double]
    let hue:Int
    let light:Double
    let saturationHSL:Double
    let saturationHSV:Double
    let valueHSV:Double
    init(_ pin:PinColor){
        source=pin;rgba=pin.rgba.map(Double.init)
        let r=rgba[0],g=rgba[1],b=rgba[2]
        let top=max(r,g,b),low=min(r,g,b),spread=top-low
        light=(top+low)*0.5
        let divisor=light<0.5 ? top+low:(1-top)+(1-low)
        saturationHSL=divisor<=0 ? 0:min(1,spread/divisor)
        saturationHSV=top>0 ? spread/top:0
        valueHSV=top
        let angle:Double
        if spread==0{angle=0}
        else if top==r{angle=60*(g-b)/spread}
        else if top==g{angle=60*(2+(b-r)/spread)}
        else{angle=60*(4+(r-g)/spread)}
        hue=(Int(angle.rounded())+360)%360
        cmyk=top==0 ? [0,0,0,1]:[(top-r)/top,(top-g)/top,(top-b)/top,1-top]
    }
    static func fixed(_ d:Double,places:Int=3)->String{
        let raw=String(format:"%.*f",locale:Locale(identifier:"en_US_POSIX"),places,d)
        var compact=raw
        if compact.contains("."){while compact.last=="0"{compact.removeLast()};if compact.last=="."{compact.removeLast()}}
        return compact=="-0" ? "0":compact
    }
    static func channel(_ v:Double,_ suffix:String)->String{
        let byte=min(255,max(0,Int((v*255).rounded())))
        switch suffix{
        case "x","X":return String(format:suffix=="x" ? "%02x":"%02X",byte)
        case "h","H":return String(format:suffix=="h" ? "%x":"%X",byte>>4)
        case "f","F":
            let s=fixed(v)
            return suffix=="F" && s.hasPrefix("0.") ? String(s.dropFirst()):s
        default:return String(byte)
        }
    }
    func value(_ token:String)->String{
        switch token{
        case "%":return "%"
        case "Na":return PinColor.reverseNames[String(source.hex.dropFirst()).lowercased()] ?? source.hex
        case "Hu":return String(hue)
        case "Sl":return String(Int((saturationHSL*100).rounded()))
        case "Li":return String(Int((light*100).rounded()))
        case "Sb":return String(Int((saturationHSV*100).rounded()))
        case "Va":return String(Int((valueHSV*100).rounded()))
        default:break
        }
        if let i=["Re","Gr","Bl","Al","Cy","Ma","Ye","Ke"].firstIndex(of:String(token.prefix(2))){
            return Self.channel(i<4 ? rgba[i]:cmyk[i-4],String(token.dropFirst(2)))
        }
        return Self.fixed(advanced(token),places:4)
    }
    /// sRGB D65, CIE XYZ D65 (Y=100), CIELAB adapted to D50, and OKLab.
    private func advanced(_ token:String)->Double{
        let a=rgba[0],b=rgba[1],c=rgba[2]
        let total=a+b+c
        if token=="In"{return 100*total/3}
        if token=="Si"{return total>0 ? 100*(1-3*min(a,b,c)/total):0}
        if token=="Hi"{
            let theta=atan2(sqrt(3)*(b-c),2*a-b-c)*180/Double.pi
            return theta<0 ? theta+360:theta
        }
        func linear(_ v:Double)->Double{v<=0.04045 ? v/12.92:pow((v+0.055)/1.055,2.4)}
        let r=linear(a),g=linear(b),blue=linear(c)
        let x=0.4123908*r+0.35758434*g+0.18048079*blue
        let y=0.21263901*r+0.71516868*g+0.07219232*blue
        let z=0.01933082*r+0.11919478*g+0.95053215*blue
        if token=="XyX"{return x*100}
        if token=="XyY"{return y*100}
        if token=="XyZ"{return z*100}
        if token.hasPrefix("Lab"){
            func f(_ t:Double)->Double{t>216/24389 ? cbrt(t):(24389*t/27+16)/116}
            let fx=f((1.04792982*x+0.02294679*y-0.05019223*z)/0.96429568)
            let fy=f(0.02962782*x+0.99043448*y-0.01707383*z)
            let fz=f((-0.00924306*x+0.01505514*y+0.75187429*z)/0.82510460)
            return token=="LabL" ? 116*fy-16:token=="LabA" ? 500*(fx-fy):200*(fy-fz)
        }
        let l=cbrt(0.4122214708*r+0.5363325363*g+0.0514459929*blue)
        let m=cbrt(0.2119034982*r+0.6806995451*g+0.1073969566*blue)
        let s=cbrt(0.0883024619*r+0.2817188376*g+0.6299787005*blue)
        let u=1.9779984951*l-2.428592205*m+0.4505937099*s
        let v=0.0259040371*l+0.7827717662*m-0.808675766*s
        switch token{
        case "OkL":return 0.2104542553*l+0.793617785*m-0.0040720468*s
        case "OkA":return u
        case "OkB":return v
        case "OkC":return hypot(u,v)
        default:
            guard hypot(u,v)>0.000001 else{return 0}
            let degrees=atan2(v,u)*180/Double.pi
            return degrees<0 ? degrees+360:degrees
        }
    }
}
