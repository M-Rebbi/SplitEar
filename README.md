<p align="center">
  <img src="SplitEar/Assets.xcassets/AppIcon.appiconset/icon_256.png" width="128" alt="SplitEar app icon">
</p>

# SplitEar

A small macOS menu bar app that sends **each app's sound to the ear you choose**. Put a call in your right ear and music in your left, or give any app its own left/right balance and volume.

<p align="center">
  <img src="docs/menu-on.png" width="300" alt="SplitEar menu: Discord in the right ear, Spotify in the left">
  <img src="docs/add-app-window.png" width="300" alt="Add App window">
</p>

> **Using a Bluetooth headset in calls?** Use a different microphone, such as your Mac's built-in one. While the headset's own mic is in use, its sound is mono and can't be split. SplitEar tells you when this happens. [More details](#known-limitations)

## Features

- You choose which apps to control. Each one gets a **left ↔ right** slider and a **volume** slider.
- **Add app…** lists the apps that are open (apps playing sound are shown first). You can select several at once with ⌘-click or Shift-click, or pick any app from the Applications folder.
- An app left at the centre with full volume is **not touched at all**: its sound goes out exactly as normal.
- Your list and slider positions are saved and restored when SplitEar starts.
- One **Split audio** switch turns everything on or off.

## Requirements

- **macOS 26** or later (Apple silicon or Intel)
- Headphones, or any stereo output
- To build it yourself: **Xcode 26**

## Install

1. Download **SplitEar-x.y.z.zip** from the [latest release](https://github.com/M-Rebbi/SplitEar/releases/latest) and unzip it.
2. Move **SplitEar.app** to your **Applications** folder.
3. Open it. macOS will say it *can't verify* SplitEar. That's because SplitEar isn't notarized by Apple: notarization needs a paid Apple Developer account. Click **Done**, then:
   - Open **System Settings → Privacy & Security**.
   - Scroll down to the message about SplitEar and click **Open Anyway**, then confirm.

   You only need to do this once.
4. Click the headphones icon in the menu bar and turn on **Split audio**. When macOS asks to let SplitEar record system audio, click **Allow**. SplitEar needs this to capture and re-route other apps' sound; it doesn't record or save anything.

The release is signed with the same certificate every time, so the permission stays granted when you update to a newer version.

> If you prefer the command line: after moving it to Applications, `xattr -dr com.apple.quarantine /Applications/SplitEar.app` removes the download warning.

## Build from source

SplitEar uses Core Audio *process taps*. macOS only allows them after you grant **System Audio Recording** permission, and it ties that permission to the app's **code signature**. If the app is signed differently on each build (Xcode's "Sign to Run Locally"), macOS silently forgets the permission after every rebuild and SplitEar stops working. Settings still shows it as allowed.

To avoid this you need a signing identity that stays the same between builds. You don't need a paid Apple Developer account: a free, self-signed certificate on your own Mac works.

### 1. Create the signing certificate (one time)

1. Open **Keychain Access**.
2. Choose **Keychain Access → Certificate Assistant → Create a Certificate…**
3. Fill in:
   - **Name:** `SplitEar Local Signing` (exactly this; the Xcode project refers to it by name)
   - **Identity Type:** Self Signed Root
   - **Certificate Type:** Code Signing
4. Click **Create**.

Check that it's usable:

```sh
security find-identity -v -p codesigning
# should list: "SplitEar Local Signing"
```

The certificate only exists on your Mac and can't sign apps for anyone else. You can delete it in Keychain Access at any time.

> If you already have an Apple Development certificate, you can instead pick your team in **Target → Signing & Capabilities** and set signing to Automatic.

### 2. Build

Open `SplitEar.xcodeproj` and press **⌘R**.

The first build may show a prompt: *"codesign wants to access key 'SplitEar Local Signing'"*. Enter your Mac password and click **Always Allow**. If you miss this prompt, which can be hidden behind other windows, the build seems to hang at the signing step.

### 3. Allow audio access

The first time you turn on **Split audio**, macOS asks for permission to record system audio. Click **Allow**. You can check it later in **System Settings → Privacy & Security → Screen & System Audio Recording → System Audio Recording Only**.

## Usage

1. Click the **headphones icon** in the menu bar.

   On a MacBook with a notch, icons that don't fit are hidden behind the notch. If you don't see it, remove a few other menu bar icons (hold ⌘ and drag them out), and check **System Settings → Menu Bar**.
2. Click **＋ Add app…** and choose one or more apps.
3. Move each app's slider towards **L** or **R** and turn on **Split audio**.
4. To return an app to normal, drag its slider back to the middle (it snaps to the centre), or remove it with **✕**.

An app that isn't playing anything right now is shown dimmed ("not playing"). It's routed automatically as soon as it starts playing.

## Known limitations

- **Bluetooth headset microphone: both ears.** If your Bluetooth headphones are also your microphone (for example in a Discord or Zoom call), macOS switches them to *headset mode*, which is **mono**: both ears get the same sound and no app can split it. SplitEar shows a warning when this happens. If the headset is your Mac's default microphone and your Mac has a built-in one, a button switches the default to the built-in mic. If the call app is set to the headset mic specifically, choose another mic in that app's settings.
- **Safari isn't supported** (it's shown greyed out). Safari's sound is played by a shared macOS WebKit process, not by Safari itself, so SplitEar can't tell it apart from other apps. Other apps that use WebKit for sound, such as Mail or apps built on web views, may not work for the same reason. Tested with Dia and Discord. Other Chromium-based browsers (Chrome, Brave, Edge, Arc), Firefox and Electron apps play sound from helpers inside their own bundle and should work the same way. Reports are welcome.
- **Apps inside another app's bundle** (such as Simulator, which lives inside Xcode) are treated as the outer app.
- When an app starts or stops an audio helper process, its routing is rebuilt, which can cause a very short gap in that app's sound.

## How it works

For each app you've moved away from the centre:

1. SplitEar finds the app's audio processes, including helpers (browsers and Electron apps play sound from helper processes inside their app bundle).
2. It creates a **Core Audio process tap** on those processes with `mutedWhenTapped`, so the app's normal output is silenced.
3. It creates a private **aggregate device**: your current output device plus the tap as input.
4. A render callback mixes the tapped sound to mono and writes it to the left and right channels with the gains from your sliders.

The engines are rebuilt when an app's processes change or the output device changes (for example, headphones are connected).

Source layout (`SplitEar/`):

| File | What it does |
|------|--------------|
| `RouteEngine.swift` | One tap + aggregate device + render callback per app |
| `Router.swift` | Keeps the right engines running; owns the app list |
| `RoutePlanner.swift` | Pure logic: which engines to start or stop |
| `HeadsetWarning.swift` | Pure logic: what to show when a headset's mic makes it mono |
| `AppOwner.swift` | Maps a process to the app that owns it (by bundle path) |
| `AppRoute.swift` | The saved list (`UserDefaults`) |
| `PickerModel.swift`, `AddAppView.swift` | The Add app window |
| `SplitEarApp.swift` | Menu bar UI |
| `CoreAudioHelpers.swift`, `Log.swift` | Core Audio helpers, logging |

## Development

**Tests.** The pure logic is tested without an Xcode test target:

```sh
Tests/run.sh
```

**Logs.** SplitEar logs to the unified log, subsystem `dev.splitear`:

```sh
/usr/bin/log stream --info --predicate 'subsystem == "dev.splitear"'
```

In zsh, use the full path `/usr/bin/log`, because zsh has its own `log` command.

**Testing without real apps.** These launch arguments enable splitting at launch and add a temporary route that sends any process named `afplay` to the left ear:

```sh
open SplitEar.app --args -SplitEarAutoEnable YES -SplitEarDebugProcess afplay
afplay some-sound.aiff
```

The log then shows the tapped level and the level of each output channel once per second.

## Similar apps

If you mainly need per-app volume, output switching or EQ, have a look at these free, open-source apps:

- [FineTune](https://github.com/ronitsingh10/FineTune): per-app volume, multi-device output, audio routing and a 10-band EQ
- [SonicFlow](https://github.com/altuzar/sonicflow): per-app volume
- [Fader](https://github.com/pantafive/fader): per-app volume and one-click output switching

SplitEar focuses on per-app left/right balance.

## License

MIT. See [LICENSE](LICENSE).
