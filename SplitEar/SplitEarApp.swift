import SwiftUI
import AppKit

@main
struct SplitEarApp: App {
    @StateObject private var router = Router()

    var body: some Scene {
        MenuBarExtra("SplitEar", systemImage: router.enabled ? "headphones.circle.fill" : "headphones") {
            ContentView(router: router)
        }
        .menuBarExtraStyle(.window)

        Window("Add App", id: "add-app") {
            AddAppView(router: router)
        }
        .windowResizability(.contentSize)
    }
}

struct ContentView: View {
    @ObservedObject var router: Router
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("Split audio", isOn: $router.enabled)
                .toggleStyle(.switch)
                .font(.headline)

            if router.routes.isEmpty {
                Text("No apps yet. Add an app to send it to one ear.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .multilineTextAlignment(.center)
                    .padding(.vertical, 8)
            } else {
                ForEach($router.routes) { $route in
                    RouteRow(route: $route,
                             isPlaying: router.playing.contains(route.bundleID),
                             onRemove: { router.remove(bundleID: route.bundleID) })
                }
            }

            Button {
                openWindow(id: "add-app")
                NSApp.activate()
            } label: {
                Label("Add app…", systemImage: "plus")
                    .frame(maxWidth: .infinity)
            }

            if router.headsetWarning != .none {
                HeadsetWarningView(warning: router.headsetWarning, onUseBuiltInMic: router.useBuiltInMic)
            }

            Text(router.status)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)

            Divider()
            Button("Quit SplitEar") { NSApplication.shared.terminate(nil) }
        }
        .padding()
        .frame(width: 300)
    }
}

/// Explains why a Bluetooth headset can't be split, with a fix when there is one.
struct HeadsetWarningView: View {
    let warning: HeadsetWarning
    let onUseBuiltInMic: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Your headset mic is in use, so sound is mono and can't be split.",
                  systemImage: "exclamationmark.triangle.fill")
            switch warning {
            case .none:
                EmptyView()
            case .offerMic(let name):
                Button("Use \(name)", action: onUseBuiltInMic)
                    .help("Changes your Mac's default microphone")
            case .switching:
                Text("Switching microphone…").foregroundStyle(.secondary)
            case .chooseInApp:
                Text(warning.appInstruction ?? "")
            }
        }
        .font(.caption)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// One app in the list: icon, name, remove button, pan and volume sliders.
struct RouteRow: View {
    @Binding var route: AppRoute
    let isPlaying: Bool
    let onRemove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                AppIcon(path: route.currentPath {
                    NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)?.path
                })
                Text(route.name).font(.subheadline.bold())
                if !isPlaying {
                    Text("not playing").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: onRemove) {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Remove \(route.name)")
            }
            HStack {
                Text("L").font(.caption)
                Slider(value: $route.pan, in: -1...1)
                Text("R").font(.caption)
            }
            HStack {
                Image(systemName: "speaker.fill").font(.caption)
                Slider(value: $route.volume, in: 0...1)
                Image(systemName: "speaker.wave.3.fill").font(.caption)
            }
        }
        .opacity(isPlaying ? 1 : 0.45)
    }
}

/// The app's Finder icon, or a generic symbol when there's no bundle path.
struct AppIcon: View {
    let path: String
    var size: CGFloat = 20

    var body: some View {
        if path.isEmpty {
            Image(systemName: "app").frame(width: size, height: size)
        } else {
            Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                .resizable()
                .frame(width: size, height: size)
        }
    }
}
