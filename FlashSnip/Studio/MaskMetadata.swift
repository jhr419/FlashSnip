import AppKit
import SwiftUI

/// Store geometry and opaque identifiers only. No recognized text, decoded
/// barcode or avatar fingerprint is serialized into an editable project.
nonisolated struct MaskMetadata:Codable,Equatable {
    var id:UUID
    var source:CGRect?
    var adjusted:Bool
    var strength:Int
    var valid:Bool{
        if let r=source{
            guard !r.isEmpty,!r.isNull,!r.isInfinite,[r.origin.x,r.origin.y,r.width,r.height].allSatisfy({$0.isFinite && abs($0)<=10_000_000}) else{return false}
        }
        return (2...48).contains(strength)
    }
}

struct MaskLevel:View{
    @State var value:Double
    let apply:(Int)->Void
    var body:some View{
        HStack(spacing:10){
            Text("强度")
            Slider(value:$value,in:2...48,step:1,onEditingChanged:{active in if !active{apply(Int(value))}})
            Text(String(Int(value))).monospacedDigit().frame(width:24,alignment:.trailing)
        }.font(.callout).padding(.horizontal,12).frame(width:229,height:35)
    }
}

extension OverlayView{
    func configurePrivacy(_ menu:NSMenu){
        for (title,mode) in [("马赛克",CensorMode.pixelate),("高斯模糊",.blur),("实色遮挡",.solid)]{
            menu.loom(title,checked:markInput.privacy.effect==mode){[weak self] in
                guard let self else{return}
                self.markInput.privacy.settings.set(mode.rawValue,forKey:"loomMaskEffect")
                self.markInput.privacy.updateStyle(self)
            }
        }
        let settings=markInput.privacy
        if settings.effect == .solid{
            let colors=menu.branch("实色颜色","paintpalette")
            for (label,value) in [("黑色","#000000"),("白色","#FFFFFF"),("蓝色","#1C4FA6"),("深灰","#393D46")]{
                colors.loom(label,checked:settings.color.hex==value){[weak self] in
                    guard let self else{return}
                    settings.settings.set(value,forKey:"loomMaskFill");settings.updateStyle(self)
                }
            }
            colors.loom("自定义颜色值…"){[weak self] in
                guard let self,let raw=Loom.prompt("遮挡颜色",initial:settings.color.hex,hint:"#RRGGBB 或 CSS 颜色名") else{return}
                guard let pin=PinColor(raw) else{self.showOverlayError("无法识别颜色");return}
                settings.settings.set(pin.hex,forKey:"loomMaskFill")
                settings.updateStyle(self)
            }
        }else{
            let slider=NSMenuItem()
            let content=NSHostingView(rootView:MaskLevel(value:Double(settings.strength)){[weak self] level in
                guard let self else{return}
                settings.settings.set(level,forKey:settings.strengthKey);settings.updateStyle(self)
            })
            content.frame=CGRect(x:0,y:0,width:229,height:35)
            slider.view=content;menu.addItem(slider)
        }
        menu.divider()
        menu.loom("自动处理隐私信息",checked:settings.automatic){[weak self] in
            guard let self else{return}
            settings.settings.set(!settings.automatic,forKey:"loomAutoMask")
            if settings.automatic && self.markInput.mode == .privacy{settings.apply(self,records:settings.items.filter(\.sensitive),obscure:true)}
        }
        menu.loom("同步处理重复内容",checked:settings.sync){settings.settings.set(!settings.sync,forKey:"loomSyncMasks")}
        let extend=menu.branch("边缘扩展")
        for n in [0,2,3,5,8,12]{
            extend.loom("\(n) pt",checked:Int(settings.pad)==n){[weak self] in
                guard let self else{return}
                settings.settings.set(n,forKey:"loomMaskExpansion");settings.updateStyle(self,resize:true)
            }
        }
        if markInput.mode == .privacy{
            menu.loom("重新检测选区","arrow.clockwise"){[weak self] in
                guard let self else{return}
                self.markInput.privacy.start(self,force:true)
            }
        }
    }
}
