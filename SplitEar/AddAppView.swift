import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// The small "Add App" window: open apps (playing ones first), a search field,
/// and a button to pick any app from the Applications folder.
struct AddAppView: View {
    @ObservedObject var router: Router
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var selection: Set<String> = []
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

    private var selectedApps: [RunningAppInfo] {
        PickerModel.selectedApps(candidates, selection: selection)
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

            Text("Tip: ⌘-click or Shift-click to select several apps.")
                .font(.caption)
                .foregroundStyle(.secondary)

            Button("Choose from Applications folder…", action: chooseFromApplications)
                .buttonStyle(.link)

            if let message {
                Text(message).font(.caption).foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(selectedApps.count > 1 ? "Add \(selectedApps.count) Apps" : "Add", action: addSelected)
                    .keyboardShortcut(.defaultAction)
                    .disabled(selectedApps.isEmpty)
            }
        }
        .padding()
        .frame(width: 320, height: 400)
        .onAppear(perform: reload)
    }

    private func reload() { reload(keepMessage: false) }

    private func reload(keepMessage: Bool) {
        query = ""
        selection = []
        if !keepMessage { message = nil }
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
        let apps = selectedApps
        guard !apps.isEmpty else { return }
        for app in apps {
            router.add(bundleID: app.bundleID, name: app.name, appPath: app.appPath)
        }
        dismiss()
    }

    private func chooseFromApplications() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }

        var problems: [String] = []
        var addedAny = false
        for url in panel.urls {
            let bundle = Bundle(url: url)
            let result = PickerModel.checkChosen(bundleID: bundle?.bundleIdentifier,
                                                 added: Set(router.routes.map(\.bundleID)),
                                                 ownBundleID: Bundle.main.bundleIdentifier ?? "")
            guard result == .ok, let bundle, let id = bundle.bundleIdentifier else {
                let appName = url.deletingPathExtension().lastPathComponent
                problems.append("\(appName): \(result.message ?? "")")
                continue
            }
            let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? url.deletingPathExtension().lastPathComponent
            router.add(bundleID: id, name: name, appPath: url.path)
            addedAny = true
        }
        if problems.isEmpty {
            dismiss()
        } else {
            // Keep the window open so the user sees which apps weren't added.
            message = problems.joined(separator: "\n")
            if addedAny { reload(keepMessage: true) }
        }
    }
}
