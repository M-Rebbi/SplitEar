# Any-App Routing Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the hard-coded Discord/browser routing with a user-built list of apps. Each app gets a left↔right slider and a volume slider, and apps are added through a small "Add app" window.

**Architecture:** Pure, testable logic lives in four small files: `AppRoute` + `RouteStore` for data and persistence, `AppOwner` to map a process to the app that owns it, `RoutePlanner` to decide which engines to start or stop, and `PickerModel` for the picker's list. `Router` becomes a thin `@MainActor` coordinator. It runs the planner and drives one `RouteEngine` per non-neutral app on the existing serial `engineQueue`. SwiftUI provides the menu (`MenuBarExtra`) and a `Window` scene for the picker.

**Tech Stack:** Swift 5 mode (Xcode 26, Swift 6.2 compiler), SwiftUI, AppKit (`NSWorkspace`, `NSOpenPanel`), Core Audio process taps. Tests: plain Swift compiled with `swiftc` through `Tests/run.sh` (no XCTest target, no dependencies).

**Spec:** `docs/superpowers/specs/2026-12-15-any-app-routing-design.md`

## Global Constraints

- macOS 26.0 deployment target, App Sandbox off, signing identity "SplitEar Local Signing". Don't touch signing settings.
- The app target uses `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`. Mark every pure type and enum in the new files `nonisolated`, as `CA` already is, so they can be used from `engineQueue` and compile under the test script.
- New files go in `SplitEar/`. The folder is a synchronized group, so no `project.pbxproj` edits are needed. Tests go in `Tests/`, outside the app target.
- No new dependencies.
- Neutral means `abs(pan) < 0.01 && volume > 0.99`. A neutral app is **never tapped**.
- New routes start at `pan = 0`, `volume = 1`. The list starts empty: no default apps.
- UserDefaults keys: `routes` (JSON `[AppRoute]`) and `splitEnabled` (Bool).
- Empty-list text: "No apps yet. Add an app to send it to one ear." Unsupported label: "not supported yet". Greyed row label: "not playing".
- Unsupported bundle IDs: `com.apple.Safari`.
- Keep the `dev.splitear` logging and `-SplitEarAutoEnable`. `-SplitEarDebugProcess <exe>` becomes an unsaved route panned fully left.
- Commit at the end of each task on branch `fix/tap-permission-and-routing`, ending the message with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus

1. **A routed app quits and relaunches.** Its engine must stop when its processes disappear, and start again with the new process IDs. Pinned in Task 3: `testAppQuitStopsEngine` and `testRelaunchRestartsWithNewIDs`.
2. **A slider is dragged through the centre.** Crossing into neutral must stop the engine, and leaving neutral must start it, with no leftover engine. Pinned in Task 3: `testBecomingNeutralStops`.
3. **The output device changes (headphones unplugged).** Every active engine restarts on the new device. Pinned in Task 3: `testOutputChangeRestartsAll`.
4. **An app is removed while it's playing.** Its engine must stop. Pinned in Task 3: `testRemovedRouteStops`.
5. **Saved data is corrupt or from an older version.** Loading must return an empty list instead of crashing. Pinned in Task 1: `testCorruptDataLoadsEmpty`.

---

### Task 1: Test harness, `AppRoute`, `RouteStore`

**Files:**
- Create: `Tests/run.sh`, `Tests/TestMain.swift`, `Tests/AppRouteTests.swift`
- Create: `SplitEar/AppRoute.swift`

**Interfaces:**
- Produces:
  ```swift
  nonisolated struct AppRoute: Codable, Identifiable, Equatable {
      var bundleID: String
      var name: String
      var appPath: String
      var pan: Float = 0
      var volume: Float = 1
      var matchExecutable: String? = nil   // debug routes only: match by executable name
      var id: String { bundleID }
      var isNeutral: Bool                  // abs(pan) < 0.01 && volume > 0.99
  }
  nonisolated struct RouteStore {
      init(defaults: UserDefaults = .standard)
      func load() -> [AppRoute]            // [] on missing or undecodable data
      func save(_ routes: [AppRoute])      // skips routes whose matchExecutable != nil
      var splitEnabled: Bool { get nonmutating set }
  }
  ```
- Test harness: `check(_ condition: Bool, _ message: String, file: StaticString = #file, line: UInt = #line)` records failures. Each test file exposes one array, e.g. `let appRouteTests: [(String, () -> Void)] = [("testNeutral", testNeutral), …]`, and later tasks append their array to `allTests` in `TestMain.swift`. `TestMain.swift` holds `let allTests = appRouteTests + …`, runs them, prints `PASS name` / `FAIL name: message`, and exits 1 on any failure. `run.sh` takes the list of app source files to compile as a variable at the top (`SOURCES="SplitEar/AppRoute.swift ..."`), so later tasks append to it.

- [ ] **Step 1: Write `Tests/run.sh`**: `swiftc -O -o "$TMPDIR/splitear-tests" $SOURCES Tests/*.swift && "$TMPDIR/splitear-tests"`, run from the repo root with `set -euo pipefail`. Make it executable.
- [ ] **Step 2: Write the failing tests** in `Tests/AppRouteTests.swift`:
  - `testNeutral`: `AppRoute(... pan: 0, volume: 1).isNeutral == true`; `pan: 0.5` → false; `volume: 0.5` → false; `pan: 0.005` → true.
  - `testRoundTrip`: save two routes to `UserDefaults(suiteName: "splitear.tests.\(UUID())")!`, then `load()` returns them equal and in the same order.
  - `testDebugRouteNotSaved`: save `[normal, debug(matchExecutable: "afplay")]`, and `load()` returns `[normal]`.
  - `testCorruptDataLoadsEmpty`: `defaults.set(Data("nope".utf8), forKey: "routes")`, and `load() == []`.
  - `testSplitEnabledPersists`: set to true, and a new `RouteStore` on the same suite reads true.
- [ ] **Step 3: Run `Tests/run.sh`.** Expected: compile error (`AppRoute` not defined).
- [ ] **Step 4: Implement `SplitEar/AppRoute.swift`** with the interfaces above (JSONEncoder/Decoder, `try?`).
- [ ] **Step 5: Run `Tests/run.sh`.** Expected: 5 PASS, exit 0. Also run `xcodebuild -scheme SplitEar -configuration Debug build`. Expected: `BUILD SUCCEEDED`.
- [ ] **Step 6: Commit** `Add AppRoute model, RouteStore and test harness`.

### Task 2: `AppOwner`, process → owning app

**Files:**
- Create: `SplitEar/AppOwner.swift`, `Tests/AppOwnerTests.swift`
- Modify: `SplitEar/CoreAudioHelpers.swift` (`AudioProcess`, `audioProcesses()`, `executableName`)
- Modify: `Tests/run.sh` (add `SplitEar/AppOwner.swift SplitEar/CoreAudioHelpers.swift` to `SOURCES`)

**Interfaces:**
- Produces:
  ```swift
  nonisolated enum AppOwner {
      static func outermostAppPath(_ executablePath: String) -> String?   // first component ending in ".app", as a path; nil if none
      static func bundleID(appPath: String) -> String?                    // Bundle(path:)?.bundleIdentifier, cached (lock-protected dictionary)
      static func ownerBundleID(executablePath: String, fallback: String) -> String
  }
  nonisolated struct AudioProcess {   // field order = memberwise init order
      let objectID: AudioObjectID
      let pid: pid_t
      let bundleID: String
      let isRunningOutput: Bool
      let executable: String          // file name
      let executablePath: String      // full path, "" if unknown
      let ownerBundleID: String       // AppOwner.ownerBundleID(executablePath:fallback: bundleID)
  }
  ```
  Replace `CA.executableName(_:)` with `CA.executablePath(_ pid: pid_t) -> String`.

- [ ] **Step 1: Write the failing tests:**
  - `testOutermostDiaHelper`: `"/Applications/Dia.app/Contents/Frameworks/ArcCore.framework/Helpers/Browser Helper (Aperitif).app/Contents/MacOS/Browser Helper (Aperitif)"` → `"/Applications/Dia.app"`.
  - `testOutermostDiscordInAppSupport`: `"/Users/x/Library/Application Support/discord/app-0.0.427/Discord.app/Contents/Frameworks/Discord Helper.app/Contents/MacOS/Discord Helper"` → `"/Users/x/Library/Application Support/discord/app-0.0.427/Discord.app"`.
  - `testNoApp`: `"/usr/bin/afplay"` → nil; `""` → nil.
  - `testBundleIDOfRealApp`: `bundleID(appPath: "/System/Applications/Calculator.app") == "com.apple.calculator"`.
  - `testOwnerFallback`: `ownerBundleID(executablePath: "/usr/bin/afplay", fallback: "x") == "x"`; for the Calculator executable path → `"com.apple.calculator"`.
- [ ] **Step 2: Run `Tests/run.sh`.** Expected: compile error (`AppOwner` not defined).
- [ ] **Step 3: Implement `AppOwner`, and update `AudioProcess`/`audioProcesses()`** to fill `executablePath` and `ownerBundleID`. Update `Router.swift`'s debug match to use `p.executable` (still valid) so the app builds.
- [ ] **Step 4: Run `Tests/run.sh`** (all PASS) and the Debug build (`BUILD SUCCEEDED`).
- [ ] **Step 5: Commit** `Map audio processes to their owning app by bundle path`.

### Task 3: `RoutePlanner`, deciding which engines run

**Files:**
- Create: `SplitEar/RoutePlanner.swift`, `Tests/RoutePlannerTests.swift`
- Modify: `Tests/run.sh` (add the file to `SOURCES`)

**Interfaces:**
- Consumes: `AppRoute`, `AudioProcess` (Tasks 1 and 2).
- Produces:
  ```swift
  nonisolated struct EngineRequest: Equatable { let bundleID: String; let processes: [AudioObjectID] }  // processes sorted ascending
  nonisolated struct RoutePlan: Equatable {
      var start: [EngineRequest]   // (re)start these, in routes order
      var stop: [String]           // bundle IDs, sorted
      var playing: Set<String>     // routes with ≥1 matching process where isRunningOutput
  }
  nonisolated enum RoutePlanner {
      static func processes(for route: AppRoute, in processes: [AudioProcess]) -> [AudioObjectID]
      static func plan(routes: [AppRoute], processes: [AudioProcess], output: AudioObjectID,
                       running: [String: [AudioObjectID]], lastOutput: AudioObjectID, force: Bool) -> RoutePlan
  }
  ```
  Matching: `route.matchExecutable.map { $0 == p.executable } ?? (p.ownerBundleID == route.bundleID)`.
  Rules for each route:
  - Active = not neutral.
  - Active, matched set non-empty, and (`force` or `output != lastOutput` or `running[id] != matched`) → start.
  - Active with an empty matched set and `running[id] != nil` → stop.
  - Every key in `running` that isn't an active route → stop.

- [ ] **Step 1: Write the failing tests.** Use helper `proc(_ id: AudioObjectID, owner: String, playing: Bool = true, exe: String = "x")` and routes `a` (bundleID "a", pan -1) and `b` (bundleID "b", pan 1):
  - `testStartsActiveRoute`: routes [a], procs [proc(10,"a"), proc(11,"a")], running [:] → start `[EngineRequest("a",[10,11])]`, stop [].
  - `testNeutralNotTapped`: route a with pan 0, volume 1, procs for a → start [], stop [].
  - `testUnchangedSkips`: running ["a":[10]], same output, force false → start [].
  - `testAppQuitStopsEngine`: running ["a":[10]], procs [] → stop ["a"].
  - `testRelaunchRestartsWithNewIDs`: running ["a":[10]], procs [proc(20,"a")] → start a with [20].
  - `testBecomingNeutralStops`: route a neutral, running ["a":[10]] → stop ["a"].
  - `testRemovedRouteStops`: routes [b], running ["a":[10]] → stop ["a"].
  - `testOutputChangeRestartsAll`: routes [a,b], running both with the same sets, output 2 versus lastOutput 1 → start a and b.
  - `testOnlyChangedRouteRestarts`: running a [10] and b [20], procs a:[10], b:[20,21] → start only b.
  - `testPlaying`: proc(10,"a",playing:false), proc(11,"b",playing:true) → playing ["b"].
  - `testDebugRouteMatchesExecutable`: route `AppRoute(bundleID:"debug.afplay", …, pan:-1, matchExecutable:"afplay")`, proc(5, owner:"", exe:"afplay") → start with [5].
- [ ] **Step 2: Run `Tests/run.sh`.** Expected: compile error.
- [ ] **Step 3: Implement `RoutePlanner`** per the rules above.
- [ ] **Step 4: Run `Tests/run.sh`.** Expected: all PASS.
- [ ] **Step 5: Commit** `Add RoutePlanner to decide which app engines run`.

### Task 4: `Router` rewrite, routes instead of Discord/browser

**Files:**
- Modify: `SplitEar/Router.swift` (rewrite), `SplitEar/RouteEngine.swift` (`name` is the app name, no other change), `SplitEar/Info.plist` (usage string: "Routes the apps you choose to separate ears.")

**Interfaces:**
- Consumes: `AppRoute`, `RouteStore`, `RoutePlanner`, `CA.audioProcesses()`, `RouteEngine.start/stop/set/logStats`.
- Produces (used by Tasks 5 and 6):
  ```swift
  @MainActor final class Router: ObservableObject {
      @Published var enabled: Bool                 // persisted via RouteStore.splitEnabled
      @Published var routes: [AppRoute]            // UI binds $router.routes[i].pan / .volume
      @Published private(set) var playing: Set<String>
      @Published private(set) var status: String
      func add(bundleID: String, name: String, appPath: String)   // no-op if already present
      func remove(bundleID: String)
  }
  ```
  Behaviour:
  - `routes` didSet: push gains to existing engines. If the set of active (non-neutral) bundle IDs changed, or routes were added or removed, call `scheduleRefresh()`. Save through the store, debounced by 300 ms.
  - `refresh(force:)` reads `CA.defaultOutputDevice()` and `CA.audioProcesses()`, then calls `RoutePlanner.plan`. It removes stopped engines from `engines` and `running`. For each start it creates the engine if needed (`RouteEngine(name: route.name)`), applies the gains, and sets `running[id]`. The Core Audio start and stop calls go on `engineQueue`. Keep the existing generation check. If a start fails, remove that `running[id]` so the next refresh retries, and show the error in `status`.
  - Status is "Off" when disabled. When enabled it's "On · \(playingCount) of \(routes.count) apps playing", or the error text.
  - The 1-second timer calls `logStats` on `engineQueue` for every engine and recomputes `playing`.
  - `-SplitEarDebugProcess exe` appends `AppRoute(bundleID: "debug.\(exe)", name: exe, appPath: "", pan: -1, volume: 1, matchExecutable: exe)` at launch. It's never saved (the store already skips it).
  - Remove `discordPrefixes`, `browserPrefixes` and all Discord/browser properties.
  - Temporarily update `SplitEarApp.swift` to compile: show only the toggle and the status line (Task 5 builds the real rows).

- [ ] **Step 1: Rewrite `Router.swift`** as above, keeping `listen(_:)`, the debounce, `engineQueue`, `generation` and the logging style.
- [ ] **Step 2: Run `Tests/run.sh`** (still all PASS) **and the Debug build.** Expected: `BUILD SUCCEEDED`, no warnings in the changed files.
- [ ] **Step 3: Tone test.** Start `/usr/bin/log stream --info --predicate 'subsystem == "dev.splitear"'` into a file. Run `afplay -v 0.4 tone.wav &` (30 s, 440 Hz, amplitude 0.5), then `open -n <Debug app> --args -SplitEarAutoEnable YES -SplitEarDebugProcess afplay`. Expected in the log: one engine named `afplay` with `peak tapRMS≈0.14`, `outRMS L≈0.14 R=0.00000`, and no other engines started. Quit the app and stop the log stream.
- [ ] **Step 4: Commit** `Route a user-chosen list of apps instead of Discord/browser`.

### Task 5: Menu UI, rows, remove, empty state

**Files:**
- Modify: `SplitEar/SplitEarApp.swift`

**Interfaces:**
- Consumes: `Router` (Task 4). Opens a window with `openWindow(id: "add-app")` (defined in Task 6; add a placeholder `Window("Add App", id: "add-app") { Text("…") }` here so it compiles).

- [ ] **Step 1: Build the menu.** Width 300:
  - The "Split audio" toggle.
  - `ForEach($router.routes)` → `RouteRow`, which shows:
    - The icon: `NSWorkspace.shared.icon(forFile:)`, 20 pt, or the SF Symbol `app` when `appPath` is empty.
    - The name, and a ✕ button that calls `router.remove`.
    - An L–R slider (`-1...1`) and a volume slider (`0...1`) with the existing speaker symbols.
    - At `.opacity(0.45)` with the caption "not playing" when `!router.playing.contains(id)`.
  - When the list is empty, the empty-list text from Global Constraints.
  - A "＋ Add app…" button that calls `openWindow(id: "add-app")` then `NSApp.activate()`.
  - The status line, Divider, and Quit.
- [ ] **Step 2: Run the Debug build.** Expected: `BUILD SUCCEEDED`.
- [ ] **Step 3: Run the app** with `-SplitEarDebugProcess afplay` and check that the menu shows one "afplay" row greyed as "not playing" while no tone plays. Click ✕ and check that the row disappears.
- [ ] **Step 4: Commit** `Show the user's app list with pan and volume sliders`.

### Task 6: Add-app window, picker list and Applications chooser

**Files:**
- Create: `SplitEar/PickerModel.swift`, `Tests/PickerModelTests.swift`, `SplitEar/AddAppView.swift`
- Modify: `SplitEar/SplitEarApp.swift` (replace the placeholder `Window` scene), `Tests/run.sh` (add `PickerModel.swift`)

**Interfaces:**
- Consumes: `Router.add/routes/playing` (Task 4).
- Produces:
  ```swift
  nonisolated struct RunningAppInfo: Equatable { let bundleID: String; let name: String; let appPath: String }
  nonisolated struct PickerCandidate: Equatable, Identifiable {
      let app: RunningAppInfo; let isPlaying: Bool; let isSupported: Bool
      var id: String { app.bundleID }
  }
  nonisolated enum PickerModel {
      static let unsupportedBundleIDs: Set<String> = ["com.apple.Safari"]
      static func candidates(running: [RunningAppInfo], added: Set<String>, playing: Set<String>,
                             ownBundleID: String, query: String) -> [PickerCandidate]
  }
  ```
  The candidate list removes duplicate bundle IDs and leaves out apps already added and SplitEar itself. A non-empty `query` filters by case-insensitive substring of the name. The list is sorted with playing apps first, then by name (case-insensitive).

- [ ] **Step 1: Write the failing tests:**
  - `testExcludesAddedAndSelf`: running [a, b, self], added ["a"] → only b.
  - `testPlayingFirstThenName`: running [zoom, Arc, spotify], playing ["spotify"] → spotify, Arc, zoom.
  - `testQueryFilters`: query "SPO" → only spotify.
  - `testSafariUnsupported`: running [Safari (`com.apple.Safari`)] → one candidate with `isSupported == false`.
  - `testDedupes`: the same bundle ID twice → one candidate.
- [ ] **Step 2: Run `Tests/run.sh`.** Expected: compile error.
- [ ] **Step 3: Implement `PickerModel`.** Run `Tests/run.sh`: all PASS.
- [ ] **Step 4: Implement `AddAppView`** in the `Window("Add App", id: "add-app")` scene, about 320×400, which contains:
  - A search `TextField`.
  - A `List` with single selection over the candidates. It's built from `NSWorkspace.shared.runningApplications` filtered to `.regular` apps with non-nil `bundleIdentifier` and `bundleURL`.
  - Each row has the icon and name, a green "● playing" for playing apps, and "not supported yet" for unsupported apps, which are disabled.
  - A "Choose from Applications folder…" button. It opens an `NSOpenPanel` with `allowedContentTypes = [.applicationBundle]`, `directoryURL = /Applications` and single selection, then reads `Bundle(url:)?.bundleIdentifier`. If there's no ID, show "This app can't be added." If the app is unsupported, show "Safari isn't supported yet." Otherwise call `router.add` and dismiss.
  - Cancel and Add buttons. Add is disabled with no selection; it calls `router.add` and then `dismiss()`.
- [ ] **Step 5: Run the Debug build.** Expected: `BUILD SUCCEEDED`.
- [ ] **Step 6: Manual check (owner, by ear):**
  - Add two real apps, for example Dia and Spotify, from the window, and add one through "Choose from Applications folder…".
  - Pan two of them to opposite sides and listen.
  - Remove one and check that its audio returns to both ears.
  - Quit and relaunch, and check that the list, sliders and switch are restored.
  - Check that Safari appears disabled.
- [ ] **Step 7: Commit** `Add the Add-app window with running-app list and Applications chooser`.
