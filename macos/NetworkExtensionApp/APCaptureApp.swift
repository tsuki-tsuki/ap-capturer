import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var controller: CaptureController?
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) { controller?.stop() }
}

@main
struct APCaptureApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var controller = CaptureController()

    var body: some Scene {
        WindowGroup("AP Capture") {
            VStack(alignment: .leading, spacing: 14) {
                Text("Azur Promilia · Native Capture").font(.title2)
                Text("Only the selected process and approved servers on UDP 32001 are relayed.")
                    .font(.callout).foregroundStyle(.secondary)
                HStack {
                    TextField("Game's macOS PID", text: $controller.pidText).frame(width: 160)
                    Button("Inspect Process") { controller.inspectProcess() }
                }.disabled(controller.running || controller.busy)
                Text(controller.processDescription).font(.caption).textSelection(.enabled)
                    .lineLimit(5).frame(maxWidth: .infinity, alignment: .leading)
                TextField("Game-server IPv4 addresses, separated by commas", text: $controller.serversText)
                    .disabled(controller.running || controller.busy)
                HStack {
                    Button("Activate Extension") { controller.installExtension() }.disabled(controller.running || controller.busy)
                    Button("Start") { controller.start() }.disabled(controller.running || controller.busy)
                    Button("Stop") { controller.stop() }.disabled(!controller.running)
                    Spacer()
                    Button("Export JSON") { controller.exportJSON() }.disabled(!controller.running || controller.busy)
                }
                Text(controller.notice).font(.callout).textSelection(.enabled)
                Text("Active game flows: \(controller.activeFlows). Capture ends after 30 minutes, on process exit, or shortly after this app closes.")
                    .font(.caption).foregroundStyle(.secondary)
                Text("Experimental: return to the title screen before capture; reconnect after stopping. No packet logs are saved.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(22).frame(width: 680)
            .onAppear { delegate.controller = controller }
        }.windowResizability(.contentSize)
    }
}
