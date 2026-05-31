import SwiftUI

@main
struct Solar_System_ModelApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .frame(minWidth: 1100, minHeight: 680)
        }
        .defaultSize(width: 1200, height: 720)
        .windowResizability(.contentMinSize)
    }
}
