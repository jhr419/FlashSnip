import AppKit
import SwiftUI
import UniformTypeIdentifiers
import CoreImage
import CoreImage.CIFilterBuiltins

/// Closure-based menu actions must own their target for the duration of tracking.
final class LoomItem: NSMenuItem {
    private var event: (() -> Void)?
    init(_ label: String, _ symbol: String? = nil, key: String = "", mods: NSEvent.ModifierFlags = .command,
         checked: Bool = false, enabled: Bool = true, action: @escaping () -> Void) {
        event = action
        super.init(title: label, action: #selector(invoke), keyEquivalent: key)
        target = self
        if let symbol { image = NSImage(systemSymbolName: symbol, accessibilityDescription: label); keepImageVisible() }
        keyEquivalentModifierMask = mods
        state = checked ? .on : .off
        isEnabled = enabled
    }
    required init(coder: NSCoder) { fatalError("init(coder:)") }
    @objc private func invoke() { event?() }
}

extension NSMenu {
    @discardableResult func loom(_ title: String, _ symbol: String? = nil, key: String = "", mods: NSEvent.ModifierFlags = .command,
                                  checked: Bool = false, enabled: Bool = true, action: @escaping () -> Void) -> LoomItem {
        let it = LoomItem(title, symbol, key: key, mods: mods, checked: checked, enabled: enabled, action: action)
        addItem(it)
        return it
    }
    @discardableResult func branch(_ title: String, _ symbol: String? = nil) -> NSMenu {
        let it = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        if let symbol { it.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title); it.keepImageVisible() }
        let sub = NSMenu(title: title); sub.autoenablesItems = false
        it.submenu = sub; addItem(it)
        return sub
    }
    func divider() { addItem(.separator()) }
}

/// Keeps each window and its editing state alive only for as long as needed.
final class LoomWindow: NSWindowController, NSWindowDelegate {
    static var active: [String:LoomWindow] = [:]
    let identifier: String
    weak var reading:ReadingSession?
    var closed: (() -> Void)?
    var canClose: (() -> Bool)?
    func windowShouldClose(_ sender: NSWindow) -> Bool { canClose?() ?? true }
    private init(id: String, title: String, view: NSView, size: NSSize, minimum: NSSize, resizable: Bool) {
        identifier = id
        var style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
        if resizable { style.insert(.resizable) }
        let win = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: false)
        win.title = title
        win.titlebarAppearsTransparent = true
        win.titleVisibility = .hidden
        win.isReleasedWhenClosed = false
        win.contentMinSize = minimum
        win.isMovableByWindowBackground = false
        win.tabbingMode = .disallowed
        win.contentView = view
        win.setContentSize(size)
        win.center()
        super.init(window: win)
        win.delegate = self
        if resizable && !id.hasPrefix("reader-") { _ = win.setFrameAutosaveName("Studio." + id) }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:)") }
    @discardableResult static func present<V: View>(id: String, title: String, size: CGSize, minimum: CGSize? = nil, content: () -> V) -> LoomWindow {
        if let c = active[id] { c.front(); return c }
        let host = NSHostingView(rootView: content().modifier(StudioSkin()).ignoresSafeArea(.container, edges: .top))
        host.sizingOptions = []
        let c = LoomWindow(id: id, title: title, view: host, size: size, minimum: minimum ?? size, resizable: minimum != nil)
        active[id] = c
        c.front()
        return c
    }
    func front() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        window?.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_ notification: Notification) {
        Self.active[identifier] = nil
        closed?()
        DispatchQueue.main.async { (NSApp.delegate as? AppDelegate)?.returnFocusIfNeeded() }
    }
}

enum Loom {
    static var delegate: AppDelegate? { NSApp.delegate as? AppDelegate }
    nonisolated static var storage:URL{
        #if DEBUG
        if let path=ProcessInfo.processInfo.environment["PINLOOM_QA_PATH"] {return URL(fileURLWithPath:path).appendingPathComponent("support")}
        let folder="local.pinloom.debug"
        #else
        let folder="local.pinloom"
        #endif
        let support=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first ??
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return support.appendingPathComponent(folder,isDirectory:true)
    }
    static var blue: Color {Color(nsColor:ToolbarLayout.accentColor)}
    static let ci = CIContext(options: [.cacheIntermediates: false])
    static func paste(_ text: String, as type: NSPasteboard.PasteboardType = .string) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: type)
        if type != .string { NSPasteboard.general.setString(text, forType: .string) }
    }
    static func warn(_ text: String) { delegate?.showFailureToast(text) }
    static func confirm(_ title: String, _ message: String, ok: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title; alert.informativeText = message
        alert.addButton(withTitle: ok); alert.addButton(withTitle: "取消")
        return alert.runModal() == .alertFirstButtonReturn
    }
    static func prompt(_ title: String, initial: String = "", hint: String = "", ok: String = "确定") -> String? {
        let alert = NSAlert(); alert.messageText = title
        let field = NSTextField(string: initial); field.placeholderString = hint
        field.frame = NSRect(x: 0,y: 0,width: 310,height: 26)
        alert.accessoryView = field; alert.window.initialFirstResponder = field
        alert.addButton(withTitle: ok); alert.addButton(withTitle: "取消")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
    static func pick(_ types: [UTType] = [.image], many: Bool = false, folders: Bool = false) -> [URL] {
        let p = NSOpenPanel()
        if !types.isEmpty { p.allowedContentTypes = types }
        p.canChooseDirectories = folders
        p.allowsMultipleSelection = many
        p.prompt = "添加"
        NSApp.activate(ignoringOtherApps: true)
        return p.runModal() == .OK ? p.urls : []
    }
    static func save(data: Data?, title: String, ext: String) {
        guard let data, !data.isEmpty else { warn("无法导出此内容，请检查格式。"); return }
        let p = NSSavePanel()
        p.nameFieldStringValue = title + "." + ext
        if let type = UTType(filenameExtension: ext) { p.allowedContentTypes = [type] }
        NSApp.activate(ignoringOtherApps: true)
        guard p.runModal() == .OK, let url = p.url else { return }
        do { try data.write(to: url, options: .atomic) } catch { warn(error.localizedDescription) }
    }
    static func bitmap(_ size: CGSize, scale: CGFloat = 1, _ body: (CGRect) -> Void) -> NSImage? {
        let width = (size.width * scale).rounded(), height = (size.height * scale).rounded()
        guard width > 0, height > 0, width <= 100_000, height <= 100_000, width * height <= 100_000_000,
              let ctx = CGContext(data: nil, width: Int(width), height: Int(height), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        ctx.scaleBy(x: width/size.width, y: height/size.height)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        body(CGRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        guard let image = ctx.makeImage() else { return nil }
        return NSImage(cgImage: image, size: size)
    }
    static func printImage(_ image: NSImage) {
        let printInfo = NSPrintInfo.shared.copy() as! NSPrintInfo
        printInfo.horizontalPagination = .fit; printInfo.verticalPagination = .fit
        printInfo.isHorizontallyCentered = true; printInfo.isVerticallyCentered = true
        let v = NSImageView(frame: CGRect(origin: .zero, size: image.size))
        v.image = image
        NSPrintOperation(view: v, printInfo: printInfo).run()
    }
}

extension NSImage {
    var loomCG: CGImage? { cgImage(forProposedRect: nil, context: nil, hints: nil) }
    var loomPixelSize: CGSize {
        guard let cg = loomCG else { return size }
        return CGSize(width: cg.width, height: cg.height)
    }
    var loomPNG: Data? {
        guard let cg = loomCG else { return nil }
        return ImageEncoder.encodeWithCGImageDestination(cgImage: cg, type: UTType.png.identifier, lossyQuality: nil,
                                                         dpi: CGFloat(cg.width) / max(1, size.width) * 72)
    }
    func scaled(to size: CGSize) -> NSImage? {
        Loom.bitmap(size) { r in NSGraphicsContext.current?.imageInterpolation = .high; self.draw(in: r) }
    }
}

struct StudioTitle: View {
    @AppStorage("loomUIFont") private var face=""
    var title: String
    var subtitle: String = ""
    var body: some View {
        HStack(spacing: 10) {
            Text(title).font(LoomTheme.font(face,size:15,weight:.semibold))
            if !subtitle.isEmpty { Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1) }
        }.padding(.leading, 84).frame(height: 50)
    }
}

struct LoomKey: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 11.5, weight: .medium, design: .rounded))
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
            .foregroundStyle(.secondary).fixedSize()
    }
}
