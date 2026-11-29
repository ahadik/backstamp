import SwiftUI
import AppKit
import MapKit
import BackstampCore

@main
struct BackstampApp: App {
    @State private var model = AppModel()
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("Backstamp", id: "main") {
            RootView()
                .environment(model)
                .frame(minWidth: 1000, minHeight: 600)
                .background(Theme.bg)
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified(showsTitle: false))
        .defaultSize(width: 1400, height: 900)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Import Photos…") { model.importPhotosFromPicker() }
                    .keyboardShortcut("o", modifiers: [.command])
                Button("Import Folder…") { model.importFolderFromPicker() }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo Last Edit") { model.session.undoLastEdit() }
                    .keyboardShortcut("z", modifiers: [.command])
                    .disabled(model.session.metadataHistory.isEmpty || model.applyBusy)
            }
            CommandGroup(replacing: .pasteboard) { }
        }
    }
}

/// Installs the document-level keyboard handling and reports startup failures.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var keyMonitor: Any?
    private var snapshotSignal: DispatchSourceSignal?

    /// Development aid: with BACKSTAMP_SNAPSHOT set to a file path, SIGUSR1 writes
    /// a PNG rendering of the main window there (no screen-recording permission needed).
    private func installSnapshotHandler() {
        guard let path = ProcessInfo.processInfo.environment["BACKSTAMP_SNAPSHOT"] else { return }
        signal(SIGUSR1, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        source.setEventHandler {
            // Activate first so the capture shows the key-window appearance, then
            // give AppKit a moment to redraw the toolbar before rendering.
            NSApp.activate(ignoringOtherApps: true)
            NSApp.windows.first(where: { $0.isVisible && $0.title == "Backstamp" })?.makeKeyAndOrderFront(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { Self.writeSnapshot(to: path) }
        }
        source.resume()
        snapshotSignal = source
    }

    private static func writeSnapshot(to path: String) {
        do {
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.title == "Backstamp" }) ?? NSApp.mainWindow,
                  let content = window.contentView,
                  let view = content.superview ?? Optional(content),
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            FileHandle.standardError.write(Data("[snapshot] toolbar items=\(window.toolbar?.items.map(\.itemIdentifier.rawValue) ?? []) style=\(window.toolbarStyle.rawValue)\n".utf8))
            if ProcessInfo.processInfo.environment["BACKSTAMP_VIEWDUMP"] != nil {
                var lines: [String] = []
                func dump(_ v: NSView, _ depth: Int) {
                    let inWin = v.convert(v.bounds, to: nil)
                    let top = window.frame.height - inWin.maxY
                    let name = String(describing: type(of: v))
                    let interesting = inWin.minX >= window.frame.width - 330 || name.contains("Scroll") || name.contains("Clip") || name == "DocumentView" || name.contains("Split") || name.contains("Inspector") || name.contains("Titlebar") || name.contains("Toolbar")
                    if interesting && depth < 14 {
                        var extra = ""
                        if let l = v.layer { extra += " layer.bounds=\(Int(l.bounds.origin.x)),\(Int(l.bounds.origin.y)) pos=\(Int(l.position.x)),\(Int(l.position.y)) anchor=\(l.anchorPoint) tx=\(Int(l.affineTransform().ty))" }
                        if let c = v as? NSClipView { extra += " clipBoundsOrigin=\(c.bounds.origin)" }
                        if let sv = v as? NSScrollView { extra += " contentInsets=\(sv.contentInsets) auto=\(sv.automaticallyAdjustsContentInsets)" }
                        extra += " safe=\(v.safeAreaInsets.top) addl=\(v.additionalSafeAreaInsets.top)"
                        lines.append(String(repeating: "  ", count: depth) + "\(name) win=(\(Int(inWin.minX)),top \(Int(top)),\(Int(inWin.width))x\(Int(inWin.height))) bounds.origin=\(v.bounds.origin) hidden=\(v.isHidden)\(extra)")
                    }
                    for sub in v.subviews { dump(sub, depth + 1) }
                }
                dump(view, 0)
                FileHandle.standardError.write(Data((lines.prefix(120).joined(separator: "\n") + "\n").utf8))
            }
            if ProcessInfo.processInfo.environment["BACKSTAMP_MAPDEBUG"] != nil {
                func walk(_ v: NSView) {
                    if let map = v as? MKMapView {
                        let visible = map.annotations(in: map.visibleMapRect)
                        var out = "[mapdebug] frame=\(map.frame) annotations=\(map.annotations.count) visible=\(visible.count) region=\(map.region.center) span=\(map.region.span)\n"
                        for a in map.annotations.prefix(6) {
                            let av = map.view(for: a)
                            out += "  \(type(of: a)) coord=\(a.coordinate) view=\(av.map { "\($0.frame) hidden=\($0.isHidden) super=\($0.superview != nil) img=\($0.image?.size ?? .zero)" } ?? "nil")\n"
                        }
                        let views = map.annotations.compactMap { map.view(for: $0) }
                        out += "  views=\(views.count) hidden=\(views.filter(\.isHidden).count) shownTypes=\(views.filter { !$0.isHidden }.map { String(describing: type(of: $0.annotation!)) }.prefix(5))\n"
                        out += "  subviews=\(map.subviews.map { String(describing: type(of: $0)) })\n"
                        FileHandle.standardError.write(Data(out.utf8))
                    }
                    v.subviews.forEach(walk)
                }
                walk(view)
            }
            if let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: path))
            }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        installSnapshotHandler()
        // The inspector split's divider shows the window background through it;
        // the default is black in dark mode, which reads as a gap in the toolbar.
        if ProcessInfo.processInfo.environment["BACKSTAMP_WINDOWBG"] != "off" {
            for window in NSApp.windows { window.backgroundColor = Theme.surfaceNS }
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard let model = AppModel.shared else { return event }
            return model.handleKeyDown(event) ? nil : event
        }
        if let message = AppModel.shared?.startupError {
            // Surface the failure in a dialog and exit cleanly.
            let alert = NSAlert()
            alert.alertStyle = .critical
            alert.messageText = "Backstamp failed to launch"
            alert.informativeText = "Backstamp could not start:\n\n\(message)"
            alert.runModal()
            NSApp.terminate(nil)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
