# SplitEar: route any app to either ear (design)

Date: 2026-12-15 · Status: approved 2026-12-15 (Safari deferred)

## Intent

SplitEar currently handles two hard-coded groups: Discord (right ear) and browsers (left ear). Before it is published as open source, it should work for **any app the user chooses**. Not everyone uses Discord, and people will use it for different things: a call in one ear and music in the other, a tutorial in one ear and a game in the other, and so on.

The owner wants it **simple**. A small, understandable menu beats a full mixer.

## Goals

- The user builds their own list of apps. Each app in the list has a **left ↔ right slider** and a **volume slider**.
- **Add app…** opens a small window listing the apps that are open now, with apps currently playing sound at the top. A search field filters the list, and a **"Choose from Applications folder…"** button opens the standard macOS file picker for apps that aren't running. (Mockup option B, chosen by the owner.)
- Each app in the list has a **remove (✕)** button.
- The list starts **empty**. No default apps (owner's decision).
- The list and every slider value are **saved** and restored on the next launch.
- The **Split audio** master switch stays: off means nothing is tapped.
- An app in the list that isn't playing is shown **greyed out ("not playing")**. When it starts playing, it is routed automatically.

## Non-goals (this version)

- Automatically listing every app that plays sound.
- Presets (such as "call right / media left"), launch at login, a separate mute button (volume 0 does the job), a warning when the output turns mono (Bluetooth headset mode), and bundle-ID taps. Any of these can come later.
- Safari and other WebKit apps (see Constraints).

## Anti-goals

- Changing the audio of any app that **isn't in the list**, or that is in the list but left at **centre and 100 % volume**. That app must not be tapped at all, so its audio path stays untouched.
- Extra settings screens or options beyond what's listed above.

## Constraints

- macOS 26 or later (the current deployment target). Core Audio process taps, no sandbox, self-signed "SplitEar Local Signing" identity (see the TCC note in the README later).
- **Owner detection works by file path.** An app's audio often comes from a helper process (Dia's `Browser Helper (Aperitif)`, `Discord Helper`), and the helper's bundle ID can differ from the app's (`company.thebrowser.browser.helper` versus `company.thebrowser.dia`). Every helper lives **inside** its app bundle, so the owning app is the **outermost `*.app` in the process's executable path**.
- **Safari and WebKit apps:** their audio is played by the shared WebKit GPU process in `/System/Library/Frameworks/WebKit.framework/…`, which isn't inside Safari.app. Path-based owner detection can't attribute it, so Safari isn't supported in this version. Document this in the README.
- With the Bluetooth headset's mic in use, the output is mono and splitting is impossible. Document this in the README; there's no code for it.

## Approaches considered

1. **Track processes (chosen).** Group running audio processes by owning app (by path). Each non-neutral app gets one `RouteEngine` (tap plus private aggregate device). When an app's process set or the output device changes, rebuild that one app's engine. This is proven on this Mac (Dia, Discord, afplay). Cost: a gap of about 30 ms in that app's audio on each rebuild.
2. **Bundle-ID taps (macOS 26 `CATapDescription.bundleIDs`).** Fewer rebuilds, but the API is new and undocumented, and helper IDs still have to be discovered. Rejected for now; this can replace approach 1 later without UI changes.
3. **One global tap that excludes some processes.** Only allows two groups, so it can't give each app its own slider. Rejected.

## Design

### Data

```swift
struct AppRoute: Codable, Identifiable {
    var bundleID: String      // id; of the outermost .app
    var name: String          // display name at the time of adding
    var appPath: String       // for the icon (NSWorkspace.icon(forFile:)) and owner matching fallback
    var pan: Float = 0        // -1 left … +1 right
    var volume: Float = 1     // 0 … 1
    var isNeutral: Bool { abs(pan) < 0.01 && volume > 0.99 }
}
```

Saved as JSON in `UserDefaults` (key `routes`), written whenever the list or a slider changes (debounced). The order is the order of adding.

### Process → app

`CA.audioProcesses()` already returns the PID, bundle ID and executable name. Add `ownerBundleID`: take the full executable path (`proc_pidpath`), find the **first** path component that ends in `.app` (the outermost one), read that bundle's `CFBundleIdentifier` (cache by path), and fall back to the process's own bundle ID. A process belongs to a route when `ownerBundleID == route.bundleID`.

### Router

- `routes: [AppRoute]` (published), `engines: [String: RouteEngine]` keyed by bundle ID, plus the last process set per bundle ID and the last output device.
- `refresh(force:)`, triggered by the process list or default output changing (400 ms debounce, as now), by the master toggle, and by route add, remove, or a change to or from neutral:
  - For each route that isn't neutral: compute its process IDs. If they changed, or the output changed, or there's no engine yet, (re)start that one engine. If the set is empty, stop it.
  - Stop and drop engines for routes that were removed or became neutral.
  - All Core Audio work runs on the existing serial `engineQueue`, with results posted back to the main actor, using the generation counter (keep the current pattern).
- Moving a slider: update the gains live (`engine.set(pan:volume:)`). If the route crosses neutral in either direction, schedule a refresh.
- Per-route UI state: `isPlaying` is true when any of its processes reports `isRunningOutput`. It's refreshed in the same pass and on the existing 1-second timer.

### UI

- **Menu (`MenuBarExtra`, window style):** master toggle, then one row per route (icon, name, ✕, L–R slider, volume slider; greyed with "not playing" when not playing), then **＋ Add app…**, a status line, and Quit. When the list is empty: "No apps yet. Add an app to send it to one ear."
- **Add app window:** a small SwiftUI `Window` scene opened from the menu (activate the app so it comes to the front). It contains:
  - A search field.
  - Open apps: `NSWorkspace.shared.runningApplications` with `.regular` activation policy, excluding SplitEar and apps already added. Apps that are playing sound are marked and sorted first.
  - A single selection with **Add** and **Cancel** buttons.
  - **Choose from Applications folder…**: an `NSOpenPanel` limited to `.applicationBundle`, starting in `/Applications`.
  - A newly added route starts at pan 0, volume 1 (neutral, not tapped until the user moves a slider).

### Debug and logging

Keep the `dev.splitear` logging and `-SplitEarAutoEnable`. Replace `-SplitEarDebugProcess <exe>` with a temporary, unsaved route that matches processes by executable name and is panned fully left, so the afplay tone test still works without real apps.

## Testing

- Build Debug and Release, with no new warnings.
- Tone test: auto-enable plus the debug route. The log shows the tap RMS is above 0 and the output is on the left only.
- Manual: add two real apps (Dia and Discord or Spotify), pan them to opposite sides, and check by ear. Remove one and check that its audio returns to normal. Quit, relaunch, and check that the list and sliders are restored. Leave one app neutral and check in the log that no engine is started for it.

## Calls made while writing (not discussed, easy to change)

- **The master switch is remembered** across launches, so splitting resumes after a restart without opening the menu.
- **Safari is listed but disabled** in the Add window, with the note "not supported yet", so nobody adds it and then wonders why nothing happens.
- An app picked in the file picker that has no bundle ID is ignored, with a short message.
- An app can't be added twice (already-added apps are hidden in the picker).
- Routes are matched by **bundle ID**, not by path, so Discord launched from `~/Library/Application Support/discord/…` still matches a Discord added from `/Applications`.

## Left to the builder

The exact SwiftUI layout and styling, the debounce interval for saving, the bundle-ID cache details, and how to bring the Add window to the front from a menu bar app.
