import AppKit
import Darwin
import Foundation
import ObjectiveC.runtime

@MainActor
public final class DFRBridge {
    public static let shared = DFRBridge()

    private typealias SetControlStripPresenceFn = @convention(c) (CFString, Bool) -> Void
    private typealias SetShowsCloseBoxFn = @convention(c) (Bool) -> Void
    private typealias AddRemoveTrayItemIMP = @convention(c) (AnyClass, Selector, NSTouchBarItem) -> Void
    private typealias PresentModal3IMP = @convention(c) (AnyClass, Selector, NSTouchBar, Int64, NSString) -> Void
    private typealias PresentModal2IMP = @convention(c) (AnyClass, Selector, NSTouchBar, NSString) -> Void
    private typealias DismissModalIMP = @convention(c) (AnyClass, Selector, NSTouchBar) -> Void

    private var dfrHandle: UnsafeMutableRawPointer?
    private var setControlStripPresenceFn: SetControlStripPresenceFn?
    private var setShowsCloseBoxFn: SetShowsCloseBoxFn?

    public let isAvailable: Bool

    private init() {
        let path = "/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation"
        let handle = dlopen(path, RTLD_LAZY)
        self.dfrHandle = handle

        if let handle = handle {
            if let sym1 = dlsym(handle, "DFRElementSetControlStripPresenceForIdentifier") {
                self.setControlStripPresenceFn = unsafeBitCast(sym1, to: SetControlStripPresenceFn.self)
            }
            if let sym2 = dlsym(handle, "DFRSystemModalShowsCloseBoxWhenFrontMost") {
                self.setShowsCloseBoxFn = unsafeBitCast(sym2, to: SetShowsCloseBoxFn.self)
            }
        }

        let hasTrayAdd = NSTouchBarItem.responds(to: NSSelectorFromString("addSystemTrayItem:"))
        let hasPresent3 = NSTouchBar.responds(to: NSSelectorFromString("presentSystemModalTouchBar:placement:systemTrayItemIdentifier:"))
        let hasPresent2 = NSTouchBar.responds(to: NSSelectorFromString("presentSystemModalTouchBar:systemTrayItemIdentifier:"))

        self.isAvailable = (setControlStripPresenceFn != nil) && hasTrayAdd && (hasPresent3 || hasPresent2)
    }

    public func setShowsCloseBoxWhenFrontMost(_ enabled: Bool) {
        setShowsCloseBoxFn?(enabled)
    }

    public func registerControlStripItem(_ item: NSTouchBarItem, visible: Bool) {
        let selName = visible ? "addSystemTrayItem:" : "removeSystemTrayItem:"
        let sel = NSSelectorFromString(selName)
        if let cls = object_getClass(NSTouchBarItem.self),
           let method = class_getInstanceMethod(cls, sel) {
            let imp = method_getImplementation(method)
            let fn = unsafeBitCast(imp, to: AddRemoveTrayItemIMP.self)
            fn(NSTouchBarItem.self, sel, item)
        }
        setControlStripPresenceFn?(item.identifier.rawValue as CFString, visible)
    }

    public func setControlStripPresence(identifier: NSTouchBarItem.Identifier, enabled: Bool) {
        setControlStripPresenceFn?(identifier.rawValue as CFString, enabled)
    }

    // Placement 0 anchors our custom items on the left app region while preserving the system Control Strip.
    public func presentSystemModal(_ touchBar: NSTouchBar, placement: Int64 = 0, systemTrayIdentifier: NSTouchBarItem.Identifier) {
        let sel3 = NSSelectorFromString("presentSystemModalTouchBar:placement:systemTrayItemIdentifier:")
        if let cls = object_getClass(NSTouchBar.self),
           let method = class_getInstanceMethod(cls, sel3) {
            let imp = method_getImplementation(method)
            let fn = unsafeBitCast(imp, to: PresentModal3IMP.self)
            fn(NSTouchBar.self, sel3, touchBar, placement, systemTrayIdentifier.rawValue as NSString)
            return
        }

        let sel2 = NSSelectorFromString("presentSystemModalTouchBar:systemTrayItemIdentifier:")
        if let cls = object_getClass(NSTouchBar.self),
           let method = class_getInstanceMethod(cls, sel2) {
            let imp = method_getImplementation(method)
            let fn = unsafeBitCast(imp, to: PresentModal2IMP.self)
            fn(NSTouchBar.self, sel2, touchBar, systemTrayIdentifier.rawValue as NSString)
        }
    }

    public func dismissSystemModal(_ touchBar: NSTouchBar) {
        let sel = NSSelectorFromString("dismissSystemModalTouchBar:")
        if let cls = object_getClass(NSTouchBar.self),
           let method = class_getInstanceMethod(cls, sel) {
            let imp = method_getImplementation(method)
            let fn = unsafeBitCast(imp, to: DismissModalIMP.self)
            fn(NSTouchBar.self, sel, touchBar)
            return
        }

        let legacySel = NSSelectorFromString("minimizeSystemModalFunctionBar:")
        if let cls = object_getClass(NSTouchBar.self),
           let method = class_getInstanceMethod(cls, legacySel) {
            let imp = method_getImplementation(method)
            let fn = unsafeBitCast(imp, to: DismissModalIMP.self)
            fn(NSTouchBar.self, legacySel, touchBar)
        }
    }
}
