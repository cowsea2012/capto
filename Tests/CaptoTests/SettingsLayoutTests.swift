import Testing
import AppKit
import EditorCore
@testable import Capto
import MacPlatform

@MainActor struct SettingsLayoutTests {
    @Test func eachPageKeepsGroupsAndControlsSeparated() throws {
        _=NSApplication.shared
        let suite="Capto.SettingsLayoutTests.\(UUID().uuidString)"
        let defaults=try #require(UserDefaults(suiteName:suite)); defer { defaults.removePersistentDomain(forName:suite) }
        let controller=SettingsWindowController(destination:RecordingDestination(defaults:defaults),actions:.init(
            loginEnabled:{ false },setLogin:{ _ in },captureChoice:{ nil },setCapture:{ _ in },
            toolKeys:{ [:] },setToolKeys:{ _ in },stopChoice:{ .recordingStopDefault },setStop:{ _ in },openPermissions:{},checkUpdates:{},continueUpdate:{}))
        let tabs=try #require(controller.window?.contentViewController as? NSTabViewController)
        #expect(tabs.tabViewItems.count == 5)
        func groups(_ view: NSView) -> [SettingsGroup] {
            view.subviews.flatMap { ($0 as? SettingsGroup).map { [$0] } ?? groups($0) }
        }
        for (index,item) in tabs.tabViewItems.enumerated() {
            tabs.selectedTabViewItemIndex=index
            let view=try #require(item.viewController?.view)
            view.frame=NSRect(x:0,y:0,width:660,height:500); view.layoutSubtreeIfNeeded()
            let pageGroups=groups(view); #expect(!pageGroups.isEmpty)
            for group in pageGroups {
                #expect(group.frame.height > 60)
                let stack=try #require(group.subviews.first as? NSStackView)
                #expect(stack.frame.minY >= 15); #expect(stack.frame.maxY <= group.bounds.maxY-15)
                let frames=stack.arrangedSubviews.map { $0.frame }.sorted { $0.minY < $1.minY }
                for pair in zip(frames,frames.dropFirst()) { #expect(pair.0.maxY <= pair.1.minY) }
            }
        }
    }
}
