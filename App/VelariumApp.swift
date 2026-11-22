import SwiftUI

@main
struct VelariumApp: App {
    var body: some Scene {
        WindowGroup {
            // Step 1 of the build plan: the graded path (Tools) comes first.
            // The camera, film grid and Film tab are added on top in later steps.
            ToolsView()
        }
    }
}
