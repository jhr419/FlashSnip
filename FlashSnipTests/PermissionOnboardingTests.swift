// FlashSnip • modified from macshot (GPL-3.0) on 2026-12-30. See NOTICE.md.
import Cocoa
import XCTest

/// After a signing change macOS asks existing users for Screen Recording
/// again; they should see a reassuring "turn it back on" window, not a
/// first-run welcome.
final class PermissionOnboardingTests: XCTestCase {
    func testReturningUserDetection() {
        withDefaults(["SUHasLaunchedBefore": nil, "screenRecordingGrantedBefore": nil]) {
            XCTAssertFalse(PermissionOnboardingController.isReturningUser())
        }
        withDefaults(["SUHasLaunchedBefore": true, "screenRecordingGrantedBefore": nil]) {
            XCTAssertTrue(PermissionOnboardingController.isReturningUser())
        }
        withDefaults(["SUHasLaunchedBefore": nil, "screenRecordingGrantedBefore": nil]) {
            PermissionOnboardingController.rememberGranted()
            XCTAssertTrue(PermissionOnboardingController.isReturningUser())
        }
    }

    func testReturningWindowFitsTheAccessGuideAndClosesWithoutRequesting() throws {
        var first:Data?
        for returning in [false,true] {
            let controller=PermissionOnboardingController(returningUser:returning)
            let win=try XCTUnwrap(controller.window)
            win.appearance=NSAppearance(named:.aqua)
            let content=try XCTUnwrap(win.contentView)
            content.layoutSubtreeIfNeeded()
            XCTAssertEqual(win.title.hasPrefix("重新"),returning)
            XCTAssertEqual(content.bounds.size,NSSize(width:470,height:400))
            for item in content.subviews where !item.isHidden {
                XCTAssertTrue(content.bounds.insetBy(dx:-1,dy:-1).contains(item.frame))
            }
            let bitmap=try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in:content.bounds))
            content.cacheDisplay(in:content.bounds,to:bitmap)
            let png=try XCTUnwrap(bitmap.representation(using:.png,properties:[:]))
            XCTAssertGreaterThan(png.count,5000)
            if let first {XCTAssertNotEqual(first,png,"returning access view must include restart guidance")}
            else {first=png}
            var ended=false
            controller.onClose={ended=true}
            controller.onPermissionGranted={XCTFail("closing the window cannot grant access")}
            controller.close()
            XCTAssertTrue(ended)
            XCTAssertFalse(PermissionOnboardingController.didOpenScreenRecordingSettings)
        }
    }

    func testResetCommandTargetsOnlyThisApp() {
        XCTAssertEqual(PermissionOnboardingController.permissionResetCommand(bundleID: "local.pinloom.desktop"),
                       "tccutil reset All local.pinloom.desktop")
        XCTAssertEqual(PermissionOnboardingController.permissionResetCommand(bundleID: "local.pinloom.offline"),
                       "tccutil reset All local.pinloom.offline")
        // Never let an unusual identifier become shell syntax, and never emit
        // an unscoped reset that would wipe every app's permissions.
        XCTAssertEqual(PermissionOnboardingController.permissionResetCommand(bundleID: "a b;rm 'x'"),
                       "tccutil reset All 'a b;rm '\\''x'\\'''")
        XCTAssertEqual(PermissionOnboardingController.permissionResetCommand(bundleID: ""),
                       "tccutil reset All local.pinloom.desktop")
    }

    private func allSubviews(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap { allSubviews(of: $0) }
    }
}
