import AppKit

setvbuf(stdout, nil, _IONBF, 0)

let arguments = Array(CommandLine.arguments.dropFirst()).filter { !$0.hasPrefix("-psn_") }
let launchedAsApp = Bundle.main.bundleURL.pathExtension == "app"
let menuBarMode = (launchedAsApp && arguments.isEmpty) || arguments == ["--menubar"]

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)

    if menuBarMode {
        // One copy at a time.
        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id).count > 1 { exit(0) }
        let controller = MenuBarController()
        controller.start()
        withExtendedLifetime(controller) { app.run() }
    } else {
        atexit { Term.restore() }
        let controller = AppController(options: Options.parse(arguments))
        Task { @MainActor in await controller.run() }
        app.run()
    }
}
