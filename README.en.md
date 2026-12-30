<div align="center">
  <img src="Documentation/Images/AppIcon.png" width="88" height="88" alt="Gallery icon">
  <h1>Gallery</h1>
  <p><b>Animated mouse cursors for your Mac.</b></p>
  <p>Windows cursor imports · Click and idle animations · Hotspot and frame editing · Visual theme library</p>
  <p><a href="README.md">简体中文</a> · <b>English</b></p>
  <p>
    <a href="https://github.com/Dannincaren/Gallery/releases/latest"><img src="https://img.shields.io/github/v/release/Dannincaren/Gallery?style=flat-square&label=release" alt="Latest release"></a>
    <img src="https://img.shields.io/badge/macOS-14%2B-555?style=flat-square" alt="macOS 14 and later">
    <img src="https://img.shields.io/badge/Apple_Silicon_%26_Intel-arm64_%7C_x86__64-555?style=flat-square" alt="Separate Apple silicon and Intel downloads">
    <a href="LICENSE"><img src="https://img.shields.io/badge/license-noncommercial-76634c?style=flat-square" alt="Noncommercial license"></a>
  </p>
  <p><a href="https://github.com/Dannincaren/Gallery/releases/latest"><b>Download</b></a> · <a href="#quick-start">Quick start</a> · <a href="https://github.com/Dannincaren/Gallery/issues/new/choose">Report an issue</a></p>
</div>

Gallery is a macOS cursor customization and editing app built on [Mousecape](https://github.com/alexzielenski/Mousecape). It brings normal and idle loops, press/hold/release animations, Windows cursor imports, and visual editing into one app. The interface supports **English and Simplified Chinese, following macOS language preferences automatically**, with a Settings option for English, 简体中文, or Follow System. Reopen the app after changing the language.

<a id="quick-start"></a>
## Quick start

1. **Install on macOS 14 or later.** Open [Releases](https://github.com/Dannincaren/Gallery/releases/latest). Choose `Gallery-macOS-arm64.zip` for Apple silicon or `Gallery-macOS-x86_64.zip` for Intel. Unzip it and move `Gallery.app` to Applications.

   **Upgrading from 1.1.x or earlier?** Open the release page and choose a ZIP manually. Stop the active theme and quit Gallery before replacing the app. From 1.2.0 onward, Settings selects the matching download.

2. **Import:** Click **＋** at the top right to choose a file or folder, or drop one into the window. The complete import guide opens the first time; reopen it with **ⓘ** beside the title. For packages containing multiple sets or variants, choose what to keep and preview materials on demand.
3. **Apply:** Click a card to select it, then **▶** to start. Click the selected or active card again to edit it. Click **⏸** to stop and restore your cursors. Menu bar controls remain available after closing the window.

Click the theme name at the top of the role sidebar for overall size, **Pixel art**, and custom mapping. Pixel art keeps edges crisp. The choice is saved per theme and follows theme switching automatically. Covers and role thumbnails update when the change has been saved.

The built-in demo is drawn by this project and needs no external artwork. Only the active theme is locked for material editing; stop it to edit. Other themes remain editable.

## Features

| | What you can do |
| --- | --- |
| Animation | Normal and idle loops, press, hold, and release. Hold assets loop until mouse-up; each role can override its idle delay |
| Visual editing | Pick or enter hotspots; adjust dimensions and frame timing; duplicate, replace, append, move, or delete the current frame; preview animations |
| Custom mapping | Group 46 macOS cursors by material. Each group shares size, hotspot and animation settings. Search, undo, redo and restore imported pairings. |
| Size and appearance | Independent theme-wide and per-role size, with 25%–300% controls additionally constrained by actual image-size bounds; optional antialiasing and soft shadows, with a per-theme pixel-art override for smoothing |
| Theme gallery | Static covers, custom cover frames, search, drag reordering, rename, export, and move whole themes to Trash |
| Role mixing | Choose Add Another Variant to add material from a file or another theme. Switch back to earlier variants at any time. Unpaired cursors keep their system appearance. |
| Everyday controls | Launch at login, apply the last used theme on launch, hide the Dock icon while active, shake to enlarge, and pause interactions in selected apps; quit and check for updates from Settings |

Roles include normal, help, link, working in background, busy, precision/text selection, move, and directional resize. Windows-only roles remain editable assets. macOS and the foreground app determine which roles are actually displayed.

## Import support

**Gallery reads assets without running Windows EXEs, DLLs, or INF commands.** Wallpapers, app icons, and unrelated programs are skipped; original files stay unchanged.

| Input | Supported content |
| --- | --- |
| `.gallery` / `.cape` | Complete Gallery themes and variants; Mousecape normal-state cursors |
| `.cur` / `.ani` | Individual static or animated cursors; ANI sequence, timing, and hotspots |
| Folder / `.inf` | CUR/ANI assets with their installation configuration; independently configured sets can be imported separately |
| `.zip` | Common compression, ZIP64, Unicode and common legacy Chinese filenames; extracts only requested content |
| `.exe` | Supported .NET resources, .NET single-file bundles, Inno Setup, and ZIP self-extractors |
| Within the editor | Append frames or create a variant or role using PNG sequences, GIF, CUR, or ANI |

Outer ZIP/EXE packages can be up to **2 GB**. Individual cursors are limited to 40 MB, ordinary expanded sets to 80 MB, with separate bounds on counts and image dimensions. Select variants before importing; each set becomes a separate theme. Other packers, encrypted archives, download launchers, or damaged files may need manual extraction to a CUR/ANI folder first. See [format compatibility](Documentation/COMPATIBILITY.md) for exact limits.

## Permissions, privacy, and recovery

- **Input Monitoring** enables read-only mouse event listening. Gallery does not record keys, intercept clicks, or require Accessibility permission. Without it, fallback mouse events and counters are used; responsiveness can differ across apps.
- **Themes stay on your Mac.** The app does not upload imported cursor assets or require an online theme service.
- **Updates connect only on request.** Gallery checks GitHub without sending theme assets or account credentials. Settings selects the build for your Mac and shows progress and cancellation controls. If no verifiable package matches, use the release page.
- **Back up before applying; restore when stopping.** Stop or quit normally to restore your previous cursors. After a crash or force quit, reopen Gallery and use recovery. Avoid running another automatic cursor-replacement app at the same time.
- **Compatibility has limits:** Gallery uses private macOS cursor interfaces. Some application-drawn cursors and system security screens may remain native, and macOS updates can affect compatibility.

Current releases are ad-hoc signed and **not Developer ID notarized**. macOS may require approval in Privacy & Security. Obtain the app from this repository's Releases; there is no need to disable system security protections.

## Frequently asked questions

<details>
<summary>Why is a cursor static, or why does one role not animate?</summary>

Check that the theme is active, an animated material is selected, and the corresponding animation contains frames. Single-frame materials do not have a normal loop. The foreground app chooses cursor roles; Gallery does not read page contents to infer links. App-drawn or unknown cursors may temporarily remain native. Input Monitoring can improve cross-app mouse event delivery.

</details>

<details>
<summary>Why is a theme locked, or its preview button unavailable?</summary>

Pause the active theme to adjust theme and role sizes, edit artwork, or play its editor preview. Other themes remain editable. Previews pause when hidden, inactive, or covered by settings to reduce resource use.

</details>

<details>
<summary>Why do appearance changes take a moment to reach thumbnails?</summary>

Changing pixel art, smoothing, or shadows regenerates affected covers and role thumbnails in the background and updates them when saving finishes, without modifying the source artwork. An older library can take a moment to rebuild. Stop the active theme before changing its appearance, then apply it again.

</details>

<details>
<summary>How do I restore my original cursors?</summary>

Choose Stop & Restore in the toolbar or menu bar, or quit normally. After a force quit, reopen the app and use recovery. Stop any other cursor-replacement software first. Signing out and back in resets session resources if normal recovery is unavailable. Native Wait animations exceeding the interface’s 24-frame limit restore through equal-cycle sampling, with the full original backed up separately; restoration is not frame-for-frame lossless. System files on disk remain unchanged.

</details>

## Performance

The priority is **click response → CPU/energy → size**. macOS owns cursor position and compositing. Short normal loops use native playback; other animations reuse bounded resource caches. Static gallery cards do not refresh continuously, and material previews run only on demand.

Version 1.1.0 reuses prepared frames, prepares upcoming images in the background, and coalesces shake updates within a frame. Clicks and role changes still render immediately. One-shot strict animation deadlines improve scheduling under Game Mode; static and non-frame checks retain relaxed delivery. A completed Space switch counts as movement and restarts the idle delay; Mission Control keeps the normal pose while open. See [performance and energy notes](Documentation/ENERGY-OPTIMIZATION.md).

## Build and test

Requires **Xcode 26.2+ or its Command Line Tools**, targeting macOS 14. The import helper downloads and verifies pinned dependencies on its first build. The installed app has no Homebrew runtime dependency.

```sh
git clone https://github.com/Dannincaren/Gallery.git
cd Gallery
bash Scripts/check.sh
bash Scripts/localization-check.sh
bash Scripts/update-check.sh
bash Scripts/import-preview-check.sh
bash Scripts/build-release.sh
```

Find both ZIP files and `SHA256SUMS.txt` in `dist`. Each app and its local debug symbols are under `dist/arm64` or `dist/x86_64`. Run `bash Scripts/build.sh` for a host-only build. Default core and language checks leave system cursors unchanged.

Convert a supported Windows cursor package without opening the editor:

```sh
./dist/$(uname -m)/Gallery.app/Contents/MacOS/Gallery --convert-windows /path/to/cursors.exe /path/to/theme.gallery
```

[Report bugs or request features](https://github.com/Dannincaren/Gallery/issues/new/choose) in English or Chinese, or contribute a change. Include app/macOS versions and reproducible steps; omit private information and artwork you cannot redistribute. See [contributing](CONTRIBUTING.md), [testing](Documentation/TESTING.md), and the [1.2.0 release notes](Documentation/RELEASE-1.2.0.md). Use the [private reporting channel](SECURITY.md) for security issues; see the [security review](Documentation/SECURITY-1.1.0.md) for hardening scope.

## License and credits

Gallery retains Mousecape's **noncommercial license**. Public source availability does not make this an unrestricted open-source project; Gallery is not MIT/OSI-licensed. Follow [LICENSE](LICENSE) when using or distributing it. Fonts, import components, and other dependencies retain their individual licenses; see [third-party notices](THIRD_PARTY_NOTICES.md).

User-imported cursor themes and Windows installers are not distributed with the project. Obtain material legally; importing it does not grant redistribution rights. Thanks to the authors of Mousecape and the included dependencies.
