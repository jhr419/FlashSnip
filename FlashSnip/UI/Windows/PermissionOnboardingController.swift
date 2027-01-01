// FlashSnip • modified from macshot (GPL-3.0) on 2026-12-30. See NOTICE.md.
import Cocoa
import CoreGraphics
import SwiftUI

/// A custom onboarding window shown on first launch (or when screen recording
/// permission is missing). Guides the user step-by-step instead of letting
/// macOS throw its own generic dialogs.
class PermissionOnboardingController: NSWindowController {

    // Called when the user has granted permission and we're ready to go
    var onPermissionGranted: (() -> Void)?

    /// Called when the window closes without permission being granted (e.g. the
    /// user dismisses it with the title-bar red-X), so the owner can drop its
    /// reference and the poll timer stops.
    var onClose: (() -> Void)?

    private var pollTimer: Timer?
    private var permissionGranted = false

    /// Someone who has used FlashSnip before is asked to turn the permission
    /// back on (macOS can require it again after an update, e.g. when the
    /// signing identity changes) rather than greeted as a new user.
    private let isReturningUser: Bool

    private static let grantedBeforeKey = "screenRecordingGrantedBefore"
    /// The native request runs at most once per process (see `openSettings`).
    private static var didRequestScreenRecordingAccess = false
    /// Whether the user opened the Screen Recording pane from this window in
    /// this process. After that, captures are allowed to try even while the
    /// preflight still says no (see `AppDelegate.prepareToStartCapture`).
    private(set) static var didOpenScreenRecordingSettings = false

    /// Remembers users who previously granted screen access.
    static func isReturningUser(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: grantedBeforeKey) || defaults.bool(forKey: "SUHasLaunchedBefore")
    }

    static func rememberGranted(_ defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: grantedBeforeKey)
    }

    /// The Terminal command that clears every privacy record macOS keeps for
    /// this app (#496). A record written for a build signed by another Team ID
    /// stores that build's code requirement; macOS ignores it for the new
    /// build but still shows it as on. Toggling the switch keeps the stale
    /// requirement, and removing it with "−" can leave the system prompt
    /// silent until a reboot (FB22261705). `tccutil reset` deletes the records
    /// so the next request starts clean. `All` also covers Accessibility and
    /// Input Monitoring, which went stale the same way.
    static func permissionResetCommand(bundleID rawBundleID: String) -> String {
        // An empty argument could read as "every app"; never emit that.
        let bundleID = rawBundleID.isEmpty ? "local.pinloom.desktop" : rawBundleID
        let isPlain = bundleID.unicodeScalars.allSatisfy {
            CharacterSet.alphanumerics.contains($0) && $0.isASCII || $0 == "." || $0 == "-"
        }
        let quoted = isPlain ? bundleID : "'" + bundleID.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return "tccutil reset All \(quoted)"
    }

    init(returningUser:Bool = PermissionOnboardingController.isReturningUser()) {
        isReturningUser=returningUser
        let win=NSWindow(contentRect:NSRect(x:0,y:0,width:470,height:400),styleMask:[.titled,.closable,.fullSizeContentView],backing:.buffered,defer:false)
        win.title=returningUser ? "重新允许 FlashSnip 截取屏幕":"允许 FlashSnip 截取屏幕";win.titleVisibility = .hidden
        win.titlebarAppearsTransparent=true;win.isReleasedWhenClosed=false
        super.init(window:win)
        win.delegate=self
        let view=NSHostingView(rootView:AccessPanel(retry:returningUser,proceed:{[weak self] in self?.request()},later:{[weak self] in self?.window?.performClose(nil)}).ignoresSafeArea())
        view.sizingOptions=[]
        win.contentView=view;win.setContentSize(.init(width:470,height:400));win.center()
    }
    required init?(coder:NSCoder){fatalError()}
    deinit {pollTimer?.invalidate()}
    static func hasScreenRecordingPermission()->Bool {CGPreflightScreenCaptureAccess()}
    static func checkPermissionSync(completion:@escaping(Bool)->Void){completion(hasScreenRecordingPermission())}
    func show() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps:true)
        window?.makeKeyAndOrderFront(nil)
        pollTimer?.invalidate()
        pollTimer=Timer.scheduledTimer(withTimeInterval:1,repeats:true){[weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
    }
    private func check() {
        if !permissionGranted && Self.hasScreenRecordingPermission(){
            Self.rememberGranted();permissionGranted=true;window?.close()
        }
    }
    private func request() {
        if !Self.didRequestScreenRecordingAccess {
            Self.didRequestScreenRecordingAccess=true
            _=CGRequestScreenCaptureAccess()
        }
        check()
        guard !permissionGranted else { return }
        Self.didOpenScreenRecordingSettings=true
        if let url=URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"){NSWorkspace.shared.open(url)}
    }
}
extension PermissionOnboardingController:NSWindowDelegate {
    func windowWillClose(_ notification:Notification) {
        pollTimer?.invalidate();pollTimer=nil
        let event = permissionGranted ? onPermissionGranted : onClose
        onPermissionGranted=nil;onClose=nil;event?()
        Loom.delegate?.returnFocusIfNeeded()
    }
}

struct AccessPanel:View {
    let retry:Bool
    let proceed:()->Void
    let later:()->Void
    @State private var requested=false
    var body:some View {
        VStack(alignment:.leading,spacing:0){
            HStack(spacing:16){
                Image(nsImage:NSApplication.shared.applicationIconImage).resizable().frame(width:62,height:62)
                VStack(alignment:.leading,spacing:6){
                    Text(retry ? "重新允许 FlashSnip 截取屏幕" : "允许 FlashSnip 截取屏幕").font(.title2.bold())
                    Text("截图、长截图和录屏需要这项系统权限。").font(.callout).foregroundStyle(.secondary)
                }
            }
            VStack(alignment:.leading,spacing:15) {
                row("1","点击下方按钮，打开「隐私与安全性」。")
                row("2","在「屏幕与系统录音」中开启「FlashSnip」或 FlashSnip。")
                row("3","如果系统提示，请退出并重新打开 FlashSnip。")
            }.padding(18).frame(maxWidth:.infinity,alignment:.leading)
                .background(.background,in:RoundedRectangle(cornerRadius:12)).padding(.vertical,20)
            Text("你可以稍后再设置。编辑本地图片、识别文字、拼图和剪贴板贴图均可直接使用。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            Spacer()
            HStack{
                if requested || retry { Button("重新启动"){AppDelegate.relaunchApp()}.buttonStyle(.link) }
                Spacer()
                Button("稍后",action:later).keyboardShortcut(.cancelAction)
                Button("打开系统设置"){requested=true;proceed()}.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }.controlSize(.large)
        }.padding(.horizontal,28).padding(.top,38).padding(.bottom,24).background(Color(nsColor:.windowBackgroundColor))
    }
    private func row(_ num:String,_ text:String)->some View {
        HStack(spacing:11){
            Text(num).font(.callout.bold()).foregroundStyle(Loom.blue).frame(width:23,height:23).background(Loom.blue.opacity(0.1),in:Circle())
            Text(text).font(.system(size:13)).fixedSize(horizontal:false,vertical:true)
        }
    }
}
