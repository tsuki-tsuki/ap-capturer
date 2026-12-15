import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var controller: CaptureController?
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Direct executable launches do not always pick up Launch Services' icon.
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let icon = NSImage(contentsOf: url) {
            NSApplication.shared.applicationIconImage = icon
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) { controller?.terminate() }
}

// Match upstream src/ui/app.luau: charcoal theme, 28-point buttons,
// header, expanding source/status panel, and the bottom export row.
private struct CaptureButtonStyle: ButtonStyle {
    var primary = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13))
            .padding(.horizontal, 10).frame(height: 28)
            .foregroundStyle(primary ? Color(red: 0.094, green: 0.094, blue: 0.094) : Color(white: 0.933))
            .background(primary ? Color(white: configuration.isPressed ? 0.8 : 0.894) :
                Color(white: configuration.isPressed ? 0.239 : 0.149), in: RoundedRectangle(cornerRadius: 5))
            .opacity(enabled ? 1 : 0.45)
    }
}

@main
struct APCaptureApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var controller = CaptureController()

    var body: some Scene {
        WindowGroup("AP Capture") {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 8) {
                    Text("Kibo bag").font(.system(size: 24, weight: .semibold))
                    Spacer(minLength: 8)
                    if controller.running {
                        Button("Stop listener") { controller.stop() }
                            .buttonStyle(CaptureButtonStyle()).disabled(controller.busy)
                    } else {
                        Button("Start listener") { controller.start() }
                            .buttonStyle(CaptureButtonStyle(primary: true)).disabled(controller.busy)
                    }
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(controller.sourceTitle).font(.system(size: 14, weight: .semibold))
                        .lineLimit(1).truncationMode(.tail)
                    Text(controller.notice).font(.system(size: 13))
                        .foregroundStyle(Color(white: 0.702)).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Color(white: 0.098), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(white: 0.169), lineWidth: 1))
                HStack(spacing: 8) {
                    Text(controller.exportFeedback).font(.system(size: 12))
                        .foregroundStyle(Color(white: 0.702)).textSelection(.enabled)
                    Spacer(minLength: 0)
                    Button("Copy JSON") { controller.copyJSON() }
                        .buttonStyle(CaptureButtonStyle())
                        .disabled(!controller.running || !controller.hasInventory || controller.busy)
                    Button("Export JSON") { controller.exportJSON() }
                        .buttonStyle(CaptureButtonStyle(primary: true))
                        .disabled(!controller.running || !controller.hasInventory || controller.busy)
                }
            }
            .foregroundStyle(Color(white: 0.933))
            .padding(20)
            .frame(minWidth: 500, minHeight: 235)
            .background(Color(white: 0.063))
            .preferredColorScheme(.dark)
            .onAppear { delegate.controller = controller }
        }
        .defaultSize(width: 580, height: 250)
        .windowResizability(.contentMinSize)
    }
}
