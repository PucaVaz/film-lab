import SwiftUI

@main
struct VelariumApp: App {
    init() {
        if UITestSupport.isActive { UITestSupport.seedVolumen() }
    }

    var body: some Scene {
        #if os(macOS)
        WindowGroup("Velarium") {
            PhotoBoothView()
        }
        .commands {
            CommandGroup(after: .newItem) {
                OpenToolsButton()
            }
        }

        // Ferramentas on its own: open a PNG, run any of the 17 operations, save the result.
        Window("Ferramentas", id: "ferramentas") {
            ToolsWindow()
                .preferredColorScheme(.dark)
        }
        #else
        WindowGroup {
            CameraScreen()
                .preferredColorScheme(.dark)
        }
        #endif
    }
}

#if os(macOS)
private struct OpenToolsButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Abrir Ferramentas") { openWindow(id: "ferramentas") }
            .keyboardShortcut("t", modifiers: [.command, .shift])
    }
}
#endif
