import Foundation
import AppKit
import ImageIO
import ScreenCaptureKit

final class MotionFrames {
    let source: CGImageSource
    let count: Int
    private(set) var index = 0
    var speed = 1.0
    var paused = false
    var onChange: ((NSImage)->Void)?
    private var timer: Timer?
    init?(data:Data) {
        guard let src = CGImageSourceCreateWithData(data as CFData,nil),CGImageSourceGetCount(src)>1 else {return nil}
        source=src;count=CGImageSourceGetCount(src)
    }
    func suspend() { timer?.invalidate();timer=nil }
    func toggle() { paused.toggle();if paused {suspend()} else {schedule()} }
    func step(_ offset:Int) { paused=true;suspend();advance(offset) }
    private func advance(_ offset:Int) {
        index = (index+offset+count)%count
        if let cg=CGImageSourceCreateImageAtIndex(source,index,[kCGImageSourceShouldCache:false] as CFDictionary) {
            onChange?(NSImage(cgImage:cg,size:.zero))
        }
    }
    func schedule() {
        suspend()
        guard !paused else { return }
        let dict = CGImageSourceCopyPropertiesAtIndex(source,index,nil) as? [String:Any]
        var delay = 0.1
        for v in dict?.values ?? Dictionary<String,Any>().values {
            guard let values=v as? [String:Any] else {continue}
            if let n=(values["UnclampedDelayTime"] ?? values["DelayTime"]) as? NSNumber { delay=n.doubleValue;break }
        }
        timer = Timer.scheduledTimer(withTimeInterval:max(0.012,(delay<0.011 ? 0.1:delay)/speed),repeats:false){ [weak self] _ in
            MainActor.assumeIsolated { guard let self else {return};self.advance(1);self.schedule() }
        }
    }
}

/// A desktop-independent ScreenCaptureKit filter follows a window behind
/// other apps. The crop is in window coordinates and moves with the source.
final class WindowRelay {
    private var task: Task<Void,Never>?
    private weak var owner: PinWindowController?
    private var lease:SourceWindowLease?
    private let windowID: CGWindowID
    private let frame: CGRect
    private let scale: CGFloat
    init(owner:PinWindowController,window:SCWindow,crop:CGRect,scale:CGFloat) {
        self.owner = owner; self.windowID=window.windowID; self.frame=crop; self.scale=scale
        if PinOption.flag("pinHideSource",false) {
            lease=SourceWindowLease.park(window)
            if lease==nil{owner.hint("源窗口无法移动，已保留原位置。")}
        }
        let filter = SCContentFilter(desktopIndependentWindow:window)
        let config = SCStreamConfiguration()
        config.sourceRect=crop
        config.width=max(1,Int((scale*crop.width).rounded()));config.height=max(1,Int((scale*crop.height).rounded()))
        config.ignoreShadowsSingleWindow=true;config.showsCursor=false;config.captureResolution = .best
        task = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                guard let self,let target=self.owner else {return}
                if target.panel.isVisible {
                    if tick%10 == 0 {
                        let meta = CGWindowListCopyWindowInfo(.optionIncludingWindow,self.windowID) as? [[String:Any]]
                        if meta?.isEmpty != false { target.hint("源窗口已关闭 · P 固定画面");return }
                        if (meta?.first?[kCGWindowIsOnscreen as String] as? Bool) == false {
                            target.hint("源窗口已最小化")
                            try? await Task.sleep(for:.seconds(1));continue
                        }
                    }
                    if let cg = try? await SCScreenshotManager.captureImage(contentFilter:filter,configuration:config),!Task.isCancelled {
                        target.displayFrame(NSImage(cgImage:cg,size:crop.size))
                    }
                    tick += 1
                }
                try? await Task.sleep(for:.milliseconds(target.panel.isVisible ? 120:600))
            }
        }
    }
    func stop() {task?.cancel();task=nil;lease?.restore();lease=nil}
    static func open(area:CGRect,preview:NSImage,preferredID:CGWindowID? = nil) {
        let primary = NSScreen.screens.first?.frame.height ?? 0
        let global = CGRect(x:area.minX,y:primary-area.maxY,width:area.width,height:area.height)
        Task {
            guard let shareable = try? await SCShareableContent.excludingDesktopWindows(true,onScreenWindowsOnly:true) else {Loom.warn("窗口贴图需要屏幕录制权限。");return}
            let hit = CGPoint(x:global.midX,y:global.midY)
            let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] ?? []
            let ordered = list.compactMap { $0[kCGWindowNumber as String] as? CGWindowID }
            let possible = shareable.windows.filter { $0.owningApplication?.processID != getpid() && $0.windowLayer==0 && $0.frame.contains(hit) }
            guard let source = possible.first(where:{$0.windowID==preferredID}) ?? possible.min(by:{(ordered.firstIndex(of:$0.windowID) ?? .max)<(ordered.firstIndex(of:$1.windowID) ?? .max)}) else {Loom.warn("选区中心没有可跟随的窗口。");return}
            let intersection=global.intersection(source.frame)
            guard intersection.width>=2,intersection.height>=2 else {return}
            let local = intersection.offsetBy(dx:-source.frame.minX,dy:-source.frame.minY)
            let target = CGRect(x:intersection.minX,y:primary-intersection.maxY,width:intersection.width,height:intersection.height)
            let content=PinPayload(kind:.live,image:preview,source:.init(rect:target),title:source.title ?? "窗口贴图")
            if let window=PinLibrary.shared.add(content,at:target) {
                window.live = WindowRelay(owner:window,window:source,crop:local,scale:window.panel.screen?.backingScaleFactor ?? 2)
                if !PinOption.flag("pinHideSource",false){window.hint("跟随窗口 · "+LocalKeys.shared.label("freeze")+" 固定当前画面")}
            }
        }
    }
}
