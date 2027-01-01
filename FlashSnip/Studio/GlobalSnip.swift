import AppKit
import Combine
import Carbon

/// Only listens to mouse presses, drags and releases. The tap is removed when
/// there is no valid assignment, when paused, and when the app quits.
@MainActor final class GlobalSnip:ObservableObject {
    static let shared=GlobalSnip()
    @Published private(set) var running=false
    private var source:CFRunLoopSource?
    private var tap:CFMachPort?
    private var preview:NSPanel?
    private var box:DragBox?
    private var screen:NSScreen?
    private var order:MouseCommand?
    private var start=CGPoint.zero
    private var button:Int?
    private var expiry:Timer?
    static func selection(_ start:CGPoint,_ end:CGPoint,in screen:CGRect)->CGRect{
        let r=CGRect(x:min(start.x,end.x),y:min(start.y,end.y),width:abs(start.x-end.x),height:abs(start.y-end.y)).intersection(screen)
        return r.isNull ? .zero:r.offsetBy(dx:-screen.minX,dy:-screen.minY)
    }
    private func abandon(){
        expiry?.invalidate();expiry=nil
        preview?.orderOut(nil);preview?.close();preview=nil;box=nil;button=nil;order=nil;screen=nil
    }
    func stop(){
        abandon()
        if let tap{CGEvent.tapEnable(tap:tap,enable:false);CFMachPortInvalidate(tap)}
        if let source{CFRunLoopRemoveSource(CFRunLoopGetMain(),source,.commonModes)}
        tap=nil;source=nil
        if running{running=false}
    }
    func configure(){
        let active=MouseBook.shared.configured && !UserDefaults.standard.bool(forKey:"loomPauseKeys") && AXIsProcessTrusted() && CGPreflightScreenCaptureAccess()
        guard active else{stop();return}
        if let tap,CFMachPortIsValid(tap){CGEvent.tapEnable(tap:tap,enable:true);return}
        stop()
        let events:[CGEventType]=[.leftMouseDown,.leftMouseDragged,.leftMouseUp,.rightMouseDown,.rightMouseDragged,.rightMouseUp,.otherMouseDown,.otherMouseDragged,.otherMouseUp]
        let mask=events.reduce(CGEventMask(0)){$0|(1<<$1.rawValue)}
        guard let port=CGEvent.tapCreate(tap:.cgSessionEventTap,place:.headInsertEventTap,options:.defaultTap,eventsOfInterest:mask,callback:{_,type,event,_ in
            let swallow=MainActor.assumeIsolated{GlobalSnip.shared.consume(type,event)}
            return swallow ? nil:Unmanaged.passUnretained(event)
        },userInfo:nil) else{return}
        let source=CFMachPortCreateRunLoopSource(nil,port,0)
        self.tap=port;self.source=source
        CFRunLoopAddSource(CFRunLoopGetMain(),source,.commonModes)
        CGEvent.tapEnable(tap:port,enable:true)
        running=true
    }
    private func consume(_ type:CGEventType,_ event:CGEvent)->Bool{
        if type == .tapDisabledByTimeout {
            abandon()
            if let tap{CGEvent.tapEnable(tap:tap,enable:true)}
            return false
        }
        if type == .tapDisabledByUserInput{abandon();return false}
        let index=Int(event.getIntegerValueField(.mouseEventButtonNumber))
        let point=CGPoint(x:event.location.x,y:ScriptRouter.top-event.location.y)
        switch type {
        case .leftMouseDown,.rightMouseDown,.otherMouseDown:
            if button != nil {abandon()}
            let flags=event.flags
            let mods=(flags.contains(.maskAlternate) ? optionKey:0)|(flags.contains(.maskShift) ? shiftKey:0)|(flags.contains(.maskControl) ? controlKey:0)|(flags.contains(.maskCommand) ? cmdKey:0)
            guard mods != 0,let command=MouseBook.shared.action(button:index,mods:mods,verb:.drag,global:true),
                  NSApp.modalWindow==nil, Loom.delegate?.canStartGlobalDrag==true,
                  !HotkeyManager.shared.isSuspended,!HotkeyManager.shared.userPaused,
                  !ProcessFilter.excludes(MouseBook.shared.ignore,app:NSWorkspace.shared.frontmostApplication),
                  let display=NSScreen.screens.first(where:{$0.frame.contains(point)}) else{return false}
            button=index;screen=display;order=command;start=point
            expiry=Timer.scheduledTimer(withTimeInterval:90,repeats:false){_ in MainActor.assumeIsolated{GlobalSnip.shared.abandon()}}
            return true
        case .leftMouseDragged,.rightMouseDragged,.otherMouseDragged:
            guard button==index,let screen else{return false}
            let r=Self.selection(start,point,in:screen.frame)
            if box==nil,max(r.width,r.height)>3{beginPreview(screen)}
            box?.region=r
            return true
        case .leftMouseUp,.rightMouseUp,.otherMouseUp:
            guard button==index,let screen,let action=order?.output else{return false}
            let r=Self.selection(start,point,in:screen.frame)
            abandon()
            guard r.width>=4,r.height>=4 else{return true}
            DispatchQueue.main.asyncAfter(deadline:.now()+0.04){
                guard NSScreen.screens.contains(screen),Loom.delegate?.canStartGlobalDrag==true else{return}
                Loom.delegate?.startStudio(.init(output:action,delay:0,rect:r,screen:screen),menu:false)
            }
            return true
        default:return false
        }
    }
    private func beginPreview(_ display:NSScreen){
        let p=NSPanel(contentRect:display.frame,styleMask:[.nonactivatingPanel,.borderless],backing:.buffered,defer:false)
        p.hidesOnDeactivate=false;p.hasShadow=false;p.isOpaque=false;p.backgroundColor = .clear;p.ignoresMouseEvents=true
        p.level = .screenSaver;p.isReleasedWhenClosed=false
        p.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.stationary,.ignoresCycle]
        let view=DragBox(frame:CGRect(origin:.zero,size:display.frame.size))
        view.shade=order?.output == .toolbar || UserDefaults.standard.bool(forKey:"loomMouseMask")
        view.factor=display.backingScaleFactor
        view.title=order?.title ?? ""
        p.contentView=view;p.orderFrontRegardless();box=view;preview=p
    }
}
final class DragBox:NSView {
    var shade=false,factor:CGFloat=1,title=""
    var region=CGRect.zero{didSet{needsDisplay=true}}
    override func draw(_ dirtyRect:NSRect){
        NSGraphicsContext.current?.cgContext.clear(dirtyRect)
        if shade{
            let mask=NSBezierPath(rect:bounds);mask.appendRect(region);mask.windingRule = .evenOdd
            NSColor.black.withAlphaComponent(0.38).setFill();mask.fill()
        }
        guard !region.isEmpty else{return}
        NSColor.controlAccentColor.setStroke()
        let stroke=NSBezierPath(rect:region.insetBy(dx:-0.7,dy:-0.7));stroke.lineWidth=1.5;stroke.stroke()
        let content=title+"   \(Int((region.width*factor).rounded())) × \(Int((region.height*factor).rounded())) px"
        let label=NSAttributedString(string:content,attributes:[.font:NSFont.monospacedDigitSystemFont(ofSize:12,weight:.semibold),.foregroundColor:NSColor.white])
        let w=label.size().width+22,h:CGFloat=26
        let x=max(bounds.minX+5,min(bounds.maxX-w-5,region.minX))
        let y=region.maxY+h+5<bounds.maxY ? region.maxY+5:max(bounds.minY+6,region.minY-h-5)
        NSColor.black.withAlphaComponent(0.81).setFill()
        NSBezierPath(roundedRect:.init(x:x,y:y,width:w,height:h),xRadius:7,yRadius:7).fill()
        label.draw(at:.init(x:x+11,y:y+(h-label.size().height)/2))
    }
}
