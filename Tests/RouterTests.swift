import AppKit

let routerTests: [(String, () -> Void)] = [
    ("testQuitSavesPendingSliderChange", testQuitSavesPendingSliderChange),
    ("testQuitWithoutChangesDoesNotSave", testQuitWithoutChangesDoesNotSave),
]

private func freshDefaults() -> UserDefaults {
    UserDefaults(suiteName: "splitear.tests.\(UUID().uuidString)")!
}

private func postQuit() {
    NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: nil)
}

// Splitting stays off in these tests, so no audio is tapped.

func testQuitSavesPendingSliderChange() {
    MainActor.assumeIsolated {
        let store = RouteStore(defaults: freshDefaults())
        store.save([AppRoute(bundleID: "a", name: "A", appPath: "")])
        let router = Router(store: store)
        router.routes[0].pan = -1
        postQuit()   // well within the 300 ms save delay
        check(store.load().first?.pan == -1, "pan is saved on quit: \(store.load())")
    }
}

func testQuitWithoutChangesDoesNotSave() {
    MainActor.assumeIsolated {
        // An unreadable list loads as empty; quitting must not overwrite it.
        let defaults = freshDefaults()
        let unreadable = Data("nope".utf8)
        defaults.set(unreadable, forKey: "routes")
        let router = Router(store: RouteStore(defaults: defaults))
        withExtendedLifetime(router) { postQuit() }
        check(defaults.data(forKey: "routes") == unreadable, "saved data is left alone")
    }
}
