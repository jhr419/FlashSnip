import Foundation
import AppKit
import CoreImage

/// Only render pixels close to this stroke. Sample the source plus previous
/// censors in the same order used by the screenshot and pin renderers.
extension OverlayView {
    private static let repairContext=CIContext(options:[.cacheIntermediates:false])
    func paintStroke(_ mark:EraseArea,mode:CensorMode,level:Int,swatch:NSColor)->Annotation?{
        guard mark.valid,!mark.rect,mark.path.count>=2,let start=mark.path.first,
              mark.path.contains(where:{$0 != start}),let source=captureSourceImage ?? screenshotImage else{return nil}
        let path=mark.outline
        let bounds=path.boundingBoxOfPath.intersection(selectionRect)
        guard !bounds.isEmpty,!bounds.isInfinite else{return nil}
        let original=CGFloat(source.loomCG?.width ?? 0)/max(1,source.size.width)
        let scale=min(8,max(1,original))
        func align(_ rect:CGRect)->CGRect{
            let l=floor(rect.minX*scale),b=floor(rect.minY*scale)
            return CGRect(x:l/scale,y:b/scale,width:(ceil(rect.maxX*scale)-l)/scale,height:(ceil(rect.maxY*scale)-b)/scale)
        }
        let target=align(bounds)
        let layer=Annotation(tool:.pixelate,startPoint:target.origin,endPoint:.init(x:target.maxX,y:target.maxY),
                             color:swatch.withAlphaComponent(1),strokeWidth:mark.width)
        layer.censorMode=mode
        layer.brush=mark
        if mode == .solid || (mode != .erase && mark.width*scale<4) {
            layer.censorMode = .solid;return layer
        }
        let halo=mode == .erase ? min(240,max(52,mark.width*1.7)):CGFloat(min(160,max(12,level*3)))
        let box=align(target.insetBy(dx:-halo,dy:-halo).intersection(selectionRect))
        guard !box.isEmpty,box.width<1_000_000,box.height<1_000_000 else{return nil}
        let budget:CGFloat=mode == .erase ? 1_900_000:10_000_000
        let density=min(scale,sqrt(budget/(box.width*box.height)),16384/max(box.width,box.height))
        let w=max(1,Int(round(box.width*density))),h=max(1,Int(round(box.height*density)))
        let sx=CGFloat(w)/box.width,sy=CGFloat(h)/box.height
        func map(_ g:CGContext){g.scaleBy(x:sx,y:sy);g.translateBy(x:-box.minX,y:-box.minY)}
        guard let cg=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:4*w,
                               space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else{return nil}
        cg.saveGState();map(cg);cg.interpolationQuality = density==scale ? .none:.high
        let app=NSGraphicsContext(cgContext:cg,flipped:false)
        NSGraphicsContext.saveGraphicsState();NSGraphicsContext.current=app
        region.clip(cg)
        if !region.layers.isEmpty {region.drawLayers(cg)}
        else{source.draw(in:captureDrawRect,from:.zero,operation:.copy,fraction:1)}
        for a in annotations where a.tool == .pixelate && a.boundingRect.intersects(box){a.draw(in:app)}
        NSGraphicsContext.restoreGraphicsState();cg.restoreGState()
        let whole=CGRect(x:0,y:0,width:w,height:h)
        if mode == .erase {
            guard let mask=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w,
                                 space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue),
                  let values=cg.data,let stencil=mask.data else{return nil}
            map(mask)
            mask.addPath(path);mask.setFillColor(gray:1,alpha:1);mask.fillPath()
            guard pinloomRepair(values.assumingMemoryBound(to:UInt8.self),stencil.assumingMemoryBound(to:UInt8.self),Int32(w),Int32(h))==1 else{return nil}
        }else {
            guard let sourcePixels=cg.makeImage() else{return nil}
            let input=CIImage(cgImage:sourcePixels).clampedToExtent()
            let amount=max(2,CGFloat(min(48,max(2,level)))*density)
            let filtered=mode == .blur ? input.applyingFilter("CIGaussianBlur",parameters:[kCIInputRadiusKey:amount]):
                input.applyingFilter("CIPixellate",parameters:[kCIInputScaleKey:amount,"inputCenter":CIVector(x:0,y:0)])
            guard let image=Self.repairContext.createCGImage(filtered.cropped(to:whole),from:whole) else{return nil}
            cg.setBlendMode(.copy);cg.draw(image,in:whole)
        }
        // Save just the brush footprint, never a large halo of unrelated pixels.
        let crop=CGRect(x:round((target.minX-box.minX)*sx),y:round((box.maxY-target.maxY)*sy),
                        width:max(1,round(target.width*sx)),height:max(1,round(target.height*sy))).intersection(whole)
        guard !crop.isEmpty,let pixels=cg.makeImage()?.cropping(to:crop) else{return nil}
        layer.stampImage=NSImage(cgImage:pixels,size:target.size)
        return layer
    }
    func finishPaint(_ mark:EraseArea){
        let mode=markInput.paintMode
        if let a=paintStroke(mark,mode:mode,level:markInput.power,swatch:currentColor) {
            replaceMarks(annotations+[a])
        }else if mark.path.first != mark.path.last{
            showOverlayError(mode == .erase ? "需要保留一些周边背景，请缩小笔迹后重试。":"暂时无法生成遮挡，请换用实色并检查结果。")
        }
    }
}

import SwiftUI

enum BrushPower{
    static func storageKey(_ mode:CensorMode)->String{mode == .blur ? "loomRectBlur":"loomRectBlock"}
    static func current(_ mode:CensorMode)->Int?{
        guard mode == .pixelate || mode == .blur else{return nil}
        return (UserDefaults.standard.object(forKey:storageKey(mode)) as? Int).map{max(2,min(48,$0))}
    }
}

extension OverlayView {
    func beginPaint(_ mode:CensorMode){
        markInput.paintMode=mode
        arm(.paint)
        rebuildToolbarLayout()
    }
    func configureBrush(_ menu:NSMenu){
        for mode in CensorMode.allCases {
            let title=mode == .erase ? "智能擦除":mode.label+"画笔"
            let image=mode == .erase ? "wand.and.stars":"paintbrush"
            menu.loom(title,image,checked:markInput.mode == .paint && markInput.paintMode == mode){[weak self] in self?.beginPaint(mode)}
        }
        let input=markInput
        if input.mode == .paint{
            let sizes=menu.branch("画笔直径 · \(Int(input.width)) pt","circle.dotted")
            for n in [4,8,12,18,24,32,48,64,96,128,196,260] {
                sizes.loom("\(n) pt",checked:Int(input.width)==n){[weak self] in input.width=CGFloat(n);self?.needsDisplay=true}
            }
            if input.paintMode == .blur || input.paintMode == .pixelate {
                menu.brushLevel(input.power){input.power=$0}
            }
        }
        menu.divider()
        for mode in CensorMode.allCases{
            menu.loom("矩形"+mode.label,"rectangle",checked:input.mode==nil && currentTool == .pixelate && input.settings.integer(forKey:"censorMode")==mode.rawValue){[weak self] in
                input.settings.set(mode.rawValue,forKey:"censorMode")
                self?.handleToolbarAction(.tool(.pixelate))
                self?.rebuildToolbarLayout()
            }
        }
        if input.mode==nil,let mode=CensorMode(rawValue:input.settings.integer(forKey:"censorMode")),mode == .blur || mode == .pixelate{
            menu.brushLevel(BrushPower.current(mode) ?? (mode == .blur ? 10:8)){
                input.settings.set($0,forKey:BrushPower.storageKey(mode))
            }
        }
    }
}
extension NSMenu{
    func brushLevel(_ amount:Int,apply:@escaping (Int)->Void){
        let item=NSMenuItem()
        let slider=NSHostingView(rootView:MaskLevel(value:Double(amount),apply:apply))
        slider.frame=CGRect(x:0,y:0,width:229,height:35)
        item.view=slider;addItem(item)
    }
}
