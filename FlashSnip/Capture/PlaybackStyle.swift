import AppKit
import AVFoundation
import CoreImage

nonisolated struct PlaybackProgress:Codable,Equatable,Sendable {
    enum Kind:String,Codable,CaseIterable,Sendable{case bar,countdown,elapsed}
    var visible=false
    var kind:Kind = .bar
    var size=1.0
    var foreground=VideoRGBA(0.12,0.62,1)
    var background=VideoRGBA(0.06,0.08,0.13,0.72)
    var top=false
    init(){}
    private enum CodingKeys:CodingKey{case visible,kind,size,foreground,background,top}
    init(from decoder:Decoder)throws{
        let c=try decoder.container(keyedBy:CodingKeys.self)
        visible=(try? c.decode(Bool.self,forKey:.visible)) ?? false
        kind=(try? c.decode(Kind.self,forKey:.kind)) ?? .bar
        size=VideoProjectLimits.clamp((try? c.decode(Double.self,forKey:.size)) ?? 1,0.5...4,1)
        if let value=try? c.decode(VideoRGBA.self,forKey:.foreground){foreground=value}
        if let value=try? c.decode(VideoRGBA.self,forKey:.background){background=value}
        top=(try? c.decode(Bool.self,forKey:.top)) ?? false
    }
}
nonisolated extension VideoRGBA{
    var cgDisplay:CGColor{CGColor(srgbRed:r,green:g,blue:b,alpha:a)}
    var ciDisplay:CIColor{CIColor(red:r,green:g,blue:b,alpha:a)}
}
nonisolated final class PlaybackMeter:@unchecked Sendable {
    let style:PlaybackProgress
    let start:Double
    let end:Double
    private let cache=NSCache<NSString,CIImage>()
    init(_ style:PlaybackProgress,from:Double,to:Double){
        self.style=style;start=from;end=to;cache.countLimit=48
    }
    static func clock(_ seconds:Int)->String{
        let n=max(0,seconds)
        return n<3600 ? String(format:"%02d:%02d",n/60,n%60):String(format:"%d:%02d:%02d",n/3600,n/60%60,n%60)
    }
    func position(_ now:Double,_ map:VideoTimelineMapping)->(Double,Double){
        let a=map.compositionTime(at:start)
        var b=map.compositionTime(at:end)
        if let last=map.entries.last,last.factor==0,last.sourceStart<=end{b=max(b,last.compEnd)}
        let duration=max(0.001,b-a)
        return (min(duration,max(0,now-a)),duration)
    }
    func draw(on base:CIImage,at now:Double,map:VideoTimelineMapping)->CIImage{
        let canvas=base.extent
        guard style.visible,now.isFinite,canvas.width>1,canvas.height>1,canvas.isFiniteRect else{return base}
        let (elapsed,total)=position(now,map)
        guard total.isFinite,elapsed.isFinite,total<60*60*24*365 else{return base}
        let scale=max(0.15,min(canvas.width,canvas.height)/720)*style.size
        if style.kind == .bar{
            let height=min(canvas.height,max(2,(4.5*scale).rounded()))
            let box=CGRect(x:canvas.minX,y:style.top ? canvas.maxY-height:canvas.minY,width:canvas.width,height:height)
            let shadow=CIImage(color:style.background.ciDisplay).cropped(to:box).composited(over:base)
            let w=(box.width*(elapsed/total)).rounded()
            if w<1{return shadow}
            let progress=CGRect(x:box.minX,y:box.minY,width:w,height:box.height)
            return CIImage(color:style.foreground.ciDisplay).cropped(to:progress).composited(over:shadow)
        }
        let label=Self.clock(Int(style.kind == .countdown ? ceil(total-elapsed):floor(elapsed)))
        let font=max(9,27*scale)
        let key=(label+"|\(Int(font*10))") as NSString
        if cache.object(forKey:key)==nil,let pill=OverlayTextCache.render(text:label,fontSize:font,weight:.semibold,
            color:style.foreground.cgDisplay,background:style.background.cgDisplay,
            padding:.init(width:font*0.58,height:font*0.31),radius:font*0.45,maxWidth:canvas.width*0.8,border:false){
            cache.setObject(pill,forKey:key)
        }
        guard let sprite=cache.object(forKey:key) else{return base}
        let margin=max(3,min(canvas.width,canvas.height)*0.03)
        let x=canvas.maxX-margin-sprite.extent.width
        let y=style.top ? canvas.maxY-margin-sprite.extent.height:canvas.minY+margin
        return sprite.transformed(by:.init(translationX:x.rounded(),y:y.rounded())).composited(over:base).cropped(to:canvas)
    }
}
private extension CGRect {
    nonisolated var isFiniteRect:Bool{width.isFinite && height.isFinite && minX.isFinite && minY.isFinite}
}

nonisolated struct PlaybackMix:Codable,Equatable,Sendable {
    struct Channel:Codable,Equatable,Sendable {
        var gain=1.0
        var muted=false
        var level:Double{muted ? 0:VideoProjectLimits.clamp(gain,0...1,1)}
    }
    var channels:[Channel]=[]
    var combine=false
    subscript(_ index:Int)->Channel{
        get{channels.indices.contains(index) ? channels[index]:Channel()}
        set{
            guard (0..<64).contains(index) else{return}
            while channels.count<=index{channels.append(Channel())}
            channels[index]=newValue
        }
    }
    var changed:Bool{channels.contains{$0.level != 1} || combine}
    func levels(_ count:Int)->[Float]{
        let result=(0..<count).map{Float(self[$0].level)}
        let normalizer=max(1,result.reduce(0,+))
        return result.map{$0/normalizer}
    }
    func mix(for tracks:[AVAssetTrack])->AVAudioMix?{
        guard !tracks.isEmpty,(tracks.count>1 || changed) else{return nil}
        let values=levels(tracks.count)
        let output=AVMutableAudioMix()
        output.inputParameters=zip(tracks,values).map{track,volume in
            let p=AVMutableAudioMixInputParameters(track:track)
            p.setVolume(volume,at:.zero)
            p.audioTimePitchAlgorithm = .timeDomain
            return p
        }
        return output
    }
}
