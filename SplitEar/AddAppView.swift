import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// The small "Add App" window: open apps (playing ones first), a search field,
/// and a button to pick any app from the Applications folder.
struct AddAppView: View {
    @ObservedObject var router: Router
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var selection: String?
    @State private var running: [RunningAppInfo] = []
    @State private var playingApps: Set<String> = []
    @State private var message: String?

    private var candidates: [PickerCandidate] {
        PickerModel.candidates(running: running,
                               added: Set(router.routes.map(\.bundleID)),
                               playing: playingApps,
                               ownBundleID: Bundle.main.bundleIdentifier ?? "",
                               query: query)
    }

    private var selectedCandidate: PickerCandidate? {
        candidates.first { $0.id == selection }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Search", text: $query)
                .textFieldStyle(.roundedBorder)

            List(candidates, selection: $selection) { candidate in
                HStack(spacing: 8) {
                    AppIcon(path: candidate.app.appPath)
                    Text(candidate.app.name)
                    Spacer()
                    if !candidate.isSupported {
                        Text("not supported yet").font(.caption).foregroundStyle(.secondary)
                    } else if candidate.isPlaying {
                        Text("● playing").font(.caption).foregroundStyle(.green)
                    }
                }
                .opacity(candidate.isSupported ? 1 : 0.5)
                .tag(candidate.id)
                .selectionDisabled(!candidate.isSupported)
            }
            .listStyle(.bordered)

            Button("Choose from Applications folder…", action: chooseFromApplications)
                .buttonStyle(.link)

            if let message {
                Text(message).font(.caption).foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Add", action: addSelected)
                    .keyboardShortcut(.defaultAction)
                    .disabled(selectedCandidate?.isSupported != true)
            }
        }
        .padding()
        .frame(width: 320, height: 400)
        .onAppear(perform: reload)
    }

    private func reload() {
        query = ""
        selection = nil
        message = nil
        running = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app in
                guard let id = app.bundleIdentifier, let url = app.bundleURL else { return nil }
                return RunningAppInfo(bundleID: id,
                                      name: app.localizedName ?? url.deletingPathExtension().lastPathComponent,
                                      appPath: url.path)
            }
        playingApps = Set(CA.audioProcesses().filter(\.isRunningOutput).map(\.ownerBundleID))
    }

    private func addSelected() {
        guard let candidate = selectedCandidate, candidate.isSupported else { return }
        router.add(bundleID: candidate.app.bundleID, name: candidate.app.name, appPath: candidate.app.appPath)
        dismiss()
    }

    private func chooseFromApplications() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let bundle = Bundle(url: url)
        let result = PickerModel.checkChosen(bundleID: bundle?.bundleIdentifier,
                                             added: Set(router.routes.map(\.bundleID)),
                                             ownBundleID: Bundle.main.bundleIdentifier ?? "")
        guard result == .ok, let bundle, let id = bundle.bundleIdentifier else {
            message = result.message
            return
        }
        let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
        router.add(bundleID: id, name: name, appPath: url.path)
        dismiss()
    }
}
