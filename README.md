<div align="center">
  <img src="Assets/AppIcon.png" alt="GlobeTap icon" width="128">
  <h1>GlobeTap</h1>
  <p><strong>Tap Globe. Change language. Keep typing.</strong></p>
  <p>A native macOS menu bar utility that replaces the disruptive center-screen<br> language picker with an immediate Fn / Globe input-source switch.</p>
  <p>
    <a href="https://github.com/copcaress/GlobeTap/releases/latest/download/GlobeTap.zip"><strong>Download GlobeTap</strong></a>
    · <a href="#setup">Setup guide</a>
    · <a href="README.ru.md">Русский</a>
  </p>
  <p>
    <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-111827?style=flat-square&logo=apple">
    <img alt="Universal binary" src="https://img.shields.io/badge/Universal-arm64%20%2B%20x86__64-475569?style=flat-square">
    <a href="LICENSE"><img alt="MIT license" src="https://img.shields.io/badge/License-MIT-0f766e?style=flat-square"></a>
  </p>
</div>

Pressing the Globe (🌐 / Fn) key can bring up a large language selector that interrupts your typing. GlobeTap handles a standalone tap at the keyboard HID level and selects the next enabled input source. You can still choose whether macOS displays the little language label by the text cursor.

<p align="center"><img src="docs/menu.png" alt="GlobeTap menu with independent popup, inline indicator, and launch at login settings" width="340"></p>

## Features

- **Switch without popup** — press and release Fn/Globe to cycle through your enabled keyboard input sources.
- **Optional inline indicator** — control the small language label near the text cursor separately.
- **Tap detection** — short standalone taps activate the switch. Combined Fn shortcuts and long holds are ignored.
- **Start at login** — optional, with your switching preference remembered.
- **Reversible** — pausing GlobeTap or quitting normally restores the previous action assigned to the Globe key.
- Native Swift, English/Russian interface, no external dependencies, no telemetry.

## Installation

1. Download the [latest GlobeTap ZIP](https://github.com/copcaress/GlobeTap/releases/latest/download/GlobeTap.zip).
2. Extract **GlobeTap.app** and move it to Applications.
3. Launch it. A globe icon appears in the menu bar.

This release is ad-hoc signed locally and is not notarized by Apple. If macOS blocks the first launch, check its origin and follow [Apple's instructions for opening a trusted non-notarized app](https://support.apple.com/en-us/102445), or build it yourself from source.

Have at least two enabled input sources in **System Settings → Keyboard → Text Input**. Stop other Fn-switching utilities before enabling GlobeTap.

## Setup

### 1. Enable silent switching

Click the globe icon in the menu bar, then **Switch without popup**. The first time, macOS requires **Input Monitoring**. The checkmark may appear as a dash while the app waits for permission.

<p align="center"><img src="docs/menu.png" alt="GlobeTap menu showing the switching option" width="340"></p>

### 2. Grant Input Monitoring

GlobeTap explains how to open the relevant settings. Select **Open Settings**, or click **Input Monitoring Settings…** in the menu.

<p align="center"><img src="docs/permission.png" alt="GlobeTap's Input Monitoring setup instructions" width="430"></p>

1. In **System Settings**, go to **Privacy & Security → Input Monitoring**.
2. Enable the switch next to **GlobeTap**.
3. If it is missing, click **+**, press **Cmd + Shift + G**, and paste the path to the app (for example, /Applications/GlobeTap.app). Select the app and turn its permission on.
4. If macOS asks you to quit and reopen, choose that option. Otherwise quit GlobeTap from its menu and open it again.

See Apple's [Input Monitoring permissions guide](https://support.apple.com/guide/mac-help/mchl4cedafb6/mac) for details.

### 3. Check that GlobeTap is active

Open the globe menu. Its status should read **GlobeTap is active**. The **Switch without popup** item should be checked.

GlobeTap temporarily sets **Keyboard → Press Globe key to → Do Nothing** itself. You do not need to configure that setting manually.

Tap Fn/Globe while editing text to switch input sources. The large center-screen selector should no longer appear.

### 4. Choose the small language indicator and login behavior

- Turn **Show inline language indicator** on for the small label (such as EN or RU) beside the text cursor. Turn it off for a completely quiet switch.
- Turn **Launch at Login** on to automatically start GlobeTap when you sign in. The enabled switching preference will be reapplied.

<p align="center"><img src="docs/indicator.png" alt="Small macOS input-source indicator near the insertion point" width="430"></p>

The inline label is controlled by a separate macOS preference. GlobeTap refreshes the cursor UI service, but a text application can cache the old setting. **Quit and reopen the affected text application** if its label does not change immediately.

## Troubleshooting

<details>
<summary><strong>GlobeTap is missing from Input Monitoring</strong></summary>

Use the menu item **Input Monitoring Settings…** and add GlobeTap.app with the + button. Make sure you add the actual app bundle from Applications. Then enable the permission and reopen GlobeTap.

</details>

<details>
<summary><strong>The permission is already on, but the menu is still waiting</strong></summary>

A new unsigned/ad-hoc build may have a different code signature. Remove the old GlobeTap entry in Input Monitoring, add the current GlobeTap.app again, enable it, and restart the app.

If the stale entry persists, you can reset just GlobeTap's permission in Terminal:

~~~sh
tccutil reset ListenEvent io.github.copcaress.globetap
~~~

Then explicitly grant Input Monitoring in System Settings again.

</details>

<details>
<summary><strong>Fn changes the language twice or the large popup returns</strong></summary>

Disable other language-switching utilities and verify that GlobeTap reports Active. If macOS's Press Globe key to setting has been changed back to its native action while GlobeTap is running, re-enable silent switching in GlobeTap. Restore your original Globe configuration before switching to another utility.

</details>

<details>
<summary><strong>The small language label does not appear</strong></summary>

Confirm **Show inline language indicator** is checked, then quit and reopen the app where you type. Test in a newly opened TextEdit document first. Because the label is drawn by macOS, support and timing depend on the input application.

</details>

<details>
<summary><strong>Fn stopped switching after GlobeTap was force-quit</strong></summary>

Reopen GlobeTap or go to **System Settings → Keyboard → Press Globe key to** and restore the original action (usually Change Input Source). A normal quit, pause, or login session shutdown restores the previous action automatically.

</details>

<details>
<summary><strong>My external keyboard does not work</strong></summary>

GlobeTap listens for the Apple KeyboardFn HID element (usage page 0xFF, usage 0x03). Some external keyboards expose their Fn key differently. A compatible Apple keyboard is required. If a keyboard does not provide Fn events, pause GlobeTap to restore the previous system action and use your usual switching method.

</details>

## Privacy and implementation

macOS grants Input Monitoring at the application level. GlobeTap subscribes to the Apple Fn HID element only, via IOKit HID. It checks modifier state and time since other events to distinguish a standalone tap; it does not subscribe to text-producing keys or record what you type. Input sources are selected locally using the Text Input Source API.

The app uses dynamically resolved HIToolbox functions to set and restore the system Globe key action. These functions are private and may change with macOS updates. If they cannot be resolved, the app reports the version as unsupported.

For the inline label, GlobeTap writes the macOS user preference TSMLanguageIndicatorEnabled and refreshes the per-user CursorUIViewService. The app uses no administrator privileges, accessibility permission, cloud account, or network service.

## Build from source

~~~sh
git clone https://github.com/copcaress/GlobeTap.git
cd GlobeTap
./build.sh
open dist/GlobeTap.app
~~~

Requires macOS 14+ and Xcode Command Line Tools. The build creates a locally signed Universal app and a ZIP in dist/. Read the [single Swift source file](Sources/main.swift) to review exactly how the app handles input and preferences.

## Compatibility

- Target: macOS 14 and later.
- Universal build: Apple silicon (arm64) and Intel (x86_64).
- Input: an Apple keyboard that exposes the Fn / Globe HID element.
- The underlying switching approach was verified on an Apple silicon Mac with the internal keyboard on macOS Tahoe 26.4.1. Other macOS versions and external keyboards have not been independently tested.

## Uninstall

Uncheck **Switch without popup**, turn off **Launch at Login** if enabled, quit GlobeTap, remove its Input Monitoring permission in System Settings, and delete the app. You can choose your preferred inline label setting before uninstalling.

## Related projects

[MacAwake](https://github.com/copcaress/MacAwake) is an independent menu bar utility for timed macOS sleep overrides.

The implementation was informed by the HID observation method documented by [betterswitch](https://github.com/hamet/betterswitch) and immediate Globe-action updates discussed in [globe-switcher-macos](https://github.com/vldks/globe-switcher-macos). GlobeTap's code is independently implemented.

## License

[MIT](LICENSE) © 2026 copcaress
