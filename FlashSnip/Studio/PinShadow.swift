import AppKit

/// Draw outside the content frame. This keeps the original pixels and the
/// screen coordinates used by hit testing, text recognition and export intact.
final class PinShadowView: NSView {
    static let margin:CGFloat=13
    static let tint=NSColor(srgbRed:4.0/255,green:133.0/255,blue:247.0/255,alpha:1)
    static func frame(around rect:CGRect)->CGRect {
        rect.insetBy(dx:-margin,dy:-margin)
    }
    override var isOpaque:Bool { false }
    override func hitTest(_ point:NSPoint)->NSView? {nil}
    override func draw(_ dirtyRect:NSRect) {
        guard let ctx=NSGraphicsContext.current?.cgContext else{return}
        ctx.clear(dirtyRect)
        let inner=bounds.insetBy(dx:Self.margin,dy:Self.margin)
        guard inner.width>0,inner.height>0 else{return}
        Self.paint(around:inner,in:ctx)
    }

    /// Broad penumbra, a tighter blue glow, and a crisp one-point edge.
    /// Restrict the fill to the outside even for transparent or cut-out pins.
    static func paint(around rect:CGRect,in ctx:CGContext){
        ctx.saveGState()
        defer{ctx.restoreGState()}
        ctx.addRect(frame(around:rect))
        ctx.addRect(rect)
        ctx.clip(using:.evenOdd)
        let outer=rect.insetBy(dx:-1,dy:-1)
        let shape=CGPath(roundedRect:outer,cornerWidth:1.25,cornerHeight:1.25,transform:nil)
        ctx.setFillColor(tint.cgColor)
        for (blur,strength) in [(CGFloat(8),CGFloat(0.48)),(3,0.70)]{
            ctx.setShadow(offset:.zero,blur:blur,color:tint.withAlphaComponent(strength).cgColor)
            ctx.addPath(shape);ctx.fillPath()
        }
    }
}

/// A window-server child follows every move (including animated moves). It
/// never receives clicks, appears in the window menu or becomes a key window.
final class PinShadowPanel: NSPanel {
    override var canBecomeMain:Bool {false}
    override var canBecomeKey:Bool {false}

    init(for pin:PinPanel){
        let rect=PinShadowView.frame(around:pin.frame)
        super.init(contentRect:rect, styleMask:[.borderless,.nonactivatingPanel], backing:.buffered, defer:false)
        isReleasedWhenClosed=false
        animationBehavior = .none
        backgroundColor = .clear
        isOpaque=false
        hasShadow=false
        ignoresMouseEvents=true
        isExcludedFromWindowsMenu=true
        hidesOnDeactivate=false
        collectionBehavior=pin.collectionBehavior
        level=pin.level
        alphaValue=pin.alphaValue
        setAccessibilityElement(false)
        let surface=PinShadowView(frame:CGRect(origin:.zero,size:rect.size))
        surface.autoresizingMask=[.width,.height]
        surface.setAccessibilityElement(false)
        contentView=surface
    }

    func match(_ pin:PinPanel) {
        if level != pin.level {level=pin.level}
        if alphaValue != pin.alphaValue {alphaValue=pin.alphaValue}
        let rect=PinShadowView.frame(around:pin.frame)
        if frame != rect {setFrame(rect,display:true)}
        if parent !== pin {pin.addChildWindow(self,ordered:.below)}
        if !isVisible {order(.below,relativeTo:pin.windowNumber)}
    }
    func remove(){
        parent?.removeChildWindow(self)
        orderOut(nil)
        close()
    }
}
