import AppKit
// Bundle launch is single-instance via LaunchServices; direct CLI launches also refuse duplicates.
let app=NSApplication.shared
if let identifier=Bundle.main.bundleIdentifier,
   let existing=NSRunningApplication.runningApplications(withBundleIdentifier:identifier).first(where:{$0.processIdentifier != ProcessInfo.processInfo.processIdentifier}) {
    existing.activate(options:[.activateAllWindows]); exit(0)
}
app.setActivationPolicy(.regular)
MainActor.assumeIsolated {
    let delegate=AppController()
    app.delegate=delegate
    app.run()
}
