#if DEBUG
import AppKit
import SwiftUI

extension LoomQA{
    static func testColors()async throws{
        guard let blue=PinColor("#0485F7"),let red=PinColor("red"),let alpha=PinColor("rgba(4, 133, 247, 0.5)") else{throw StudioError("基础颜色解析失败")}
        let suite="local.pinloom.colorcheck."+UUID().uuidString
        let d=UserDefaults(suiteName:suite)!
        defer{d.removePersistentDomain(forName:suite)}
        func format(_ template:String,_ color:PinColor)->String{ColorTemplate(label:"",syntax:template).format(color)}
        check(PinColor.names.count==149 && PinColor.names.allSatisfy({PinColor($0.key)?.hex=="#"+$0.value.uppercased()}),"all 148 CSS color keywords plus transparent")
        check(PinColor("RebeccaPurple")?.hex=="#663399" && PinColor("LIGHTSLATEGREY")?.hex=="#778899","case-insensitive complex CSS names")
        check(PinColor("hsl(0.5turn 100% 50%)")?.hex=="#00FFFF" && PinColor("hsla(-120deg 100% 50% / 25%)")?.hex=="#0000FF40","turn, degrees, space syntax and alpha percentage")
        check(PinColor("4,133,247,128")?.hex=="#0485F780" && alpha.hex=="#0485F780","RGBA decimal bytes and CSS alpha")
        check(PinColor("300,0,0")==nil && PinColor("rgba(4,0,NaN,0)")==nil && PinColor("hsl(1e309rad,50%,10%)")==nil,"reject out-of-range and non-finite colors")
        check(blue.formats[4].1=="251,118,0,8" && blue.formats[2].1=="208,98,97" && blue.formats[3].1=="208,97,49","CMYK, HSV and HSL reference conversion")
        check(format("--brand: #%ReX%GrX%BlX;",blue)=="--brand: #0485F7;" && format("%Reh%Grh%Blh",blue)=="08f","format template and one-digit color")
        check(format("%Ref,%Grf,%Blf",blue)=="0.016,0.522,0.969" && format("%AlF %% %Alb",alpha)==".5 % 128","fraction, alpha byte and escaped percent")
        check(format("%Na",red)=="red" && format("%Na",blue)=="#0485F7","named color lookup and non-keyword")
        let lab=format("%LabL %LabA %LabB",red)
        let ok=format("%OkL %OkA %OkB %OkC %OkH",red)
        let xyz=format("%XyX %XyY %XyZ",red)
        print("Color spaces",lab,ok,xyz)
        check(lab.hasPrefix("54.29") && ok.hasPrefix("0.628 0.2249 0.1258") && xyz=="41.2391 21.2639 1.9331","D50 Lab, Oklab and D65 XYZ primary red")
        check(format("%Hi %Si %In",red)=="0 100 33.3333","HSI red")
        check(ColorTemplate.active(d).count==2 && ColorTemplate.formatted(blue,defaults:d).1==blue.hex,"default active format list")
        ColorTemplate.advance(-1,defaults:d)
        check(ColorTemplate.formatted(blue,defaults:d).1=="rgb(4, 133, 247)","backwards cycle wraps to enabled format")
        let rules=[ColorTemplate(label:"样式",syntax:"c=#%Rex%Grx%Blx"),.init(label:"隐藏",syntax:"hide",enabled:false),.init(label:"CSS",syntax:"--x:%Re;")]
        let data=try JSONEncoder().encode(rules)
        d.set(data,forKey:ColorTemplate.key)
        check(ColorTemplate.formatted(blue,defaults:d).1=="--x:4;" && ColorTemplate.decode(data)==rules,"ordered templates skip disabled entries")
        check(PortableSettings.valid(.data(data),for:ColorTemplate.key) && !PortableSettings.valid(.data(Data()),for:ColorTemplate.key),"configuration validates color templates")
        var disabled=rules;for i in disabled.indices{disabled[i].enabled=false}
        check(!ColorTemplate.valid(disabled) && !ColorTemplate.valid([rules[0],rules[0]]),"reject duplicate identities and an empty active list")
        let chip=Loom.bitmap(.init(width:125,height:105),scale:2){r in blue.color.setFill();r.fill()}!
        let point=PixelReadout.read(chip,at:.init(x:44.5,y:71),in:.init(origin:.zero,size:chip.size),frame:CGRect(x:45,y:43,width:125,height:105),primaryHeight:820,selected:.init(x:37,y:50,width:49,height:33))
        check(point?.relative==CGPoint(x:15,y:24) && point?.pixel==CGPoint(x:89,y:68) && point?.screen==CGPoint(x:89,y:706),"independent relative, global and Retina pixel coordinates")
        try save("pin-color-alpha.png",alpha.render()?.loomPNG)
        try await render(ColorTemplatePanel(rules:rules,current:rules.first?.id),size:.init(width:759,height:561),name:"custom-colors")
        try await render(ColorTemplatePanel(),size:.init(width:704,height:498),name:"custom-colors-dark")
        try await render(StudioPrefs(page:.capture),size:.init(width:826,height:610),name:"capture-prefs")
    }
}
#endif
