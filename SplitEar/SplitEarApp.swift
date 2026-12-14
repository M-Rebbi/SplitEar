import SwiftUI

@main
struct SplitEarApp: App {
    @StateObject private var router = Router()

    var body: some Scene {
        MenuBarExtra("SplitEar", systemImage: router.enabled ? "headphones.circle.fill" : "headphones") {
            ContentView(router: router)
        }
        .menuBarExtraStyle(.window)
    }
}

struct ContentView: View {
    @ObservedObject var router: Router

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle("Split audio", isOn: $router.enabled)
                .toggleStyle(.switch)
                .font(.headline)

            Text(router.status)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)

            Divider()
            Button("Quit SplitEar") { NSApplication.shared.terminate(nil) }
        }
        .padding()
        .frame(width: 280)
    }
}
