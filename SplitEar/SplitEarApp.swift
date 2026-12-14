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

            channel("Discord", pan: $router.discordPan, volume: $router.discordVolume)
            channel("Browser (YouTube)", pan: $router.browserPan, volume: $router.browserVolume)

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

    private func channel(_ title: String, pan: Binding<Float>, volume: Binding<Float>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline.bold())
            HStack {
                Text("L").font(.caption)
                Slider(value: pan, in: -1...1)
                Text("R").font(.caption)
            }
            HStack {
                Image(systemName: "speaker.fill").font(.caption)
                Slider(value: volume, in: 0...1)
                Image(systemName: "speaker.wave.3.fill").font(.caption)
            }
        }
    }
}
