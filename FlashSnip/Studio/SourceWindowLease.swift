import AppKit
import ApplicationServices
import ScreenCaptureKit

/// Moving the underlying window is opt-in. Never minimize, hide the entire
/// source app or change a different window just because it has the same title.
final class SourceWindowLease {
    private let target:AXUIElement
    private let origin:CGPoint
    private let shifted:CGPoint
    private var didRelease=false
    private init(_ target:AXUIElement,_ old:CGPoint,_ offset:CGPoint){
        self.target=target;origin=old;shifted=offset
    }
    private static func get(_ element:AXUIElement,_ key:String)->CFTypeRef?{
        var value:CFTypeRef?
        guard AXUIElementCopyAttributeValue(element,key as CFString,&value) == .success else{return nil}
        return value
    }
    private static func rect(_ window:AXUIElement)->CGRect?{
        guard let position=get(window,kAXPositionAttribute),let size=get(window,kAXSizeAttribute),
              CFGetTypeID(position)==AXValueGetTypeID(),CFGetTypeID(size)==AXValueGetTypeID() else{return nil}
        var p=CGPoint.zero,s=CGSize.zero
        guard AXValueGetValue(position as! AXValue,.cgPoint,&p),AXValueGetValue(size as! AXValue,.cgSize,&s) else{return nil}
        return CGRect(origin:p,size:s)
    }
    private static func move(_ window:AXUIElement,_ point:CGPoint)->Bool{
        var point=point
        guard let value=AXValueCreate(.cgPoint,&point) else{return false}
        return AXUIElementSetAttributeValue(window,kAXPositionAttribute as CFString,value) == .success
    }
    static func close(_ a:CGRect,_ b:CGRect)->Bool{
        abs(a.minX-b.minX)<=2 && abs(a.minY-b.minY)<=2 && abs(a.width-b.width)<=2 && abs(a.height-b.height)<=2
    }
    static func park(_ source:SCWindow)->SourceWindowLease?{
        guard AXIsProcessTrusted(),let app=source.owningApplication,app.processID>0,app.processID != getpid() else{return nil}
        let ax=AXUIElementCreateApplication(app.processID)
        AXUIElementSetMessagingTimeout(ax,0.18)
        guard let windows=get(ax,kAXWindowsAttribute) as? [AXUIElement],windows.count<150 else{return nil}
        let exact=windows.filter{w in
            guard let box=rect(w),close(box,source.frame) else{return false}
            if let title=source.title,!title.isEmpty,let other=get(w,kAXTitleAttribute) as? String,other != title{return false}
            return true
        }
        guard exact.count==1,let window=exact.first,let bounds=rect(window),
              (get(window,"AXFullScreen") as? Bool) != true,
              (get(window,kAXMinimizedAttribute) as? Bool) != true else{return nil}
        var settable=DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(window,kAXPositionAttribute as CFString,&settable) == .success,settable.boolValue else{return nil}
        let desktop=ScriptRouter.local(ScriptRouter.desktop)
        guard !desktop.isNull,desktop.width>60,bounds.width>40 else{return nil}
        let right=desktop.maxX-16
        let p=CGPoint(x:right,y:bounds.minY)
        guard move(window,p) else{return nil}
        guard let actual=rect(window),actual.minX>bounds.minX+5 else{_=move(window,bounds.origin);return nil}
        return .init(window,bounds.origin,actual.origin)
    }
    func restore(){
        guard !didRelease else{return}
        didRelease=true
        guard let frame=Self.rect(target) else{return}
        // If a user has already moved it somewhere else, respect that choice.
        guard hypot(frame.origin.x-shifted.x,frame.origin.y-shifted.y)<4 else{return}
        _=Self.move(target,origin)
    }
}
