# Clackity ⌨️✨

[![Download Installer](https://img.shields.io/badge/Download-macOS%20Installer%20(.pkg)-00d2ff?style=for-the-badge&logo=apple&logoColor=white)](https://github.com/jojoyboy/Clackityclack/releases/latest/download/Clackity-Installer.pkg)
[![GitHub Release](https://img.shields.io/github/v/release/jojoyboy/Clackityclack?style=for-the-badge&color=blue)](https://github.com/jojoyboy/Clackityclack/releases)
[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg?style=for-the-badge)](LICENSE)

Clackity is a native macOS menu bar app that adds mechanical keyboard sounds, mouse and scroll sounds, and visual ripples when you click. It uses AppKit, AVAudioEngine, and Core Animation.

<div align="center">
  <a href="https://raw.githubusercontent.com/jojoyboy/Clackityclack/main/assets/clackity-demo.mp4">
    <img src="assets/clackity-demo-thumb.png" alt="Clackity Product Demo Showcase" width="100%" style="border-radius: 12px; box-shadow: 0 10px 30px rgba(0,0,0,0.4);" />
  </a>
  <p>
    <em>🎬 <strong><a href="https://raw.githubusercontent.com/jojoyboy/Clackityclack/main/assets/clackity-demo.mp4">Click to watch 1080p Product Showcase Demo (with audio)</a></strong> · Featuring Holy Panda, NovelKeys Cream, IBM Model M, and typewriter margin bell and carriage return.</em>
  </p>
</div>

---

## 📦 Download & Installation

Clackity requires **macOS 13 Ventura or later**. The app is built as a universal binary for Apple silicon and Intel Macs.

### Homebrew

```bash
brew install --cask jojoyboy/clackity/clackity
```

To update a Homebrew installation, run `brew upgrade --cask clackity`.

### Installer or ZIP

Download [Clackity-Installer.pkg](https://github.com/jojoyboy/Clackityclack/releases/latest/download/Clackity-Installer.pkg) or [Clackity-macOS.zip](https://github.com/jojoyboy/Clackityclack/releases/latest/download/Clackity-macOS.zip). Open the package to install, or unzip it and move Clackity to Applications. Launch Clackity and grant [Accessibility permission](#macos-accessibility-permission).

The [v1.0.6 release](https://github.com/jojoyboy/Clackityclack/releases/tag/v1.0.6) downloads are approximately 1.25 MB for the installer and 1.28 MB for the ZIP.

If macOS blocks the downloaded app or installer, see [Apple's Gatekeeper instructions](https://support.apple.com/en-us/102445).

## Features

- **Switch sounds** include bundled recordings for Holy Panda, NovelKeys Cream, and Turquoise Tealios, plus synthesized profiles such as IBM Model M and Topre 45g. The Sound Store offers additional packs with previews where available.
- **Audio controls** include tone balance, stereo panning based on key position, typing dynamics, and separate controls for keyboard, mouse, and scroll sounds.
- **Click effects** draw a customizable ripple under the cursor. Compatible Force Touch trackpads can provide haptic feedback.
- **App-specific profiles** switch sound profiles when you bring a configured app to the foreground.
- **Meeting auto-mute** mutes sounds while a recognized app such as Zoom, Teams, FaceTime, Webex, Discord, or Slack is in the foreground. It uses the active app to decide when to mute.
- **Gaming Mode** can be toggled from the menu bar or set to mute automatically when a recognized game is in the foreground.
- **Secure Input protection**, when enabled, suppresses input feedback when macOS reports that Secure Event Input is active.
- **Menu bar controls** include an optional session key count or live WPM display. Settings also offers launch at login, background update checks, and an optional Dock icon while Settings is open.

## 🚀 Building from Source

### Prerequisites
- macOS 13.0 (Ventura) or later.
- Apple Command Line Tools (`xcode-select --install`).

### Quick Build & Run
```bash
# Clone the repository
git clone https://github.com/jojoyboy/Clackityclack.git
cd Clackityclack

# Build native .app bundle
make app

# Install to /Applications
make install

# Launch Clackity
open /Applications/Clackity.app
```

---

## macOS Accessibility Permission

Because Clackity listens globally to keypresses and mouse clicks across all applications (using macOS `CGEventTap`), macOS requires Accessibility permission:

1. When you first launch Clackity, click the keycap icon in the macOS menu bar.
2. Click **"⚠️ Enable Accessibility (Click Here)"** or open Settings (`⌘,`) > **General**.
3. macOS will open **System Settings > Privacy & Security > Accessibility**.
4. Enable the toggle for **Clackity**.
5. Return to Clackity to confirm that sounds play.

Clackity processes keyboard and mouse input locally to trigger feedback and calculate typing counts. Update checks and Sound Store previews and downloads make network requests.

---

## ⌨️ Keyboard Shortcuts

- `⌘ ⇧ \` (Cmd + Shift + Backslash) — Toggle mute while Clackity is listening for keyboard input.
- `⌘ ,` (Cmd + Comma) — Open Settings from the Clackity menu.

---

## 📁 Custom Sound Packs

Use **Settings → Sound Store → Import Pack / Zip…** to import a pack folder or ZIP archive. To add your own recordings manually:
1. In Finder, open `~/Library/Application Support/Clackity/SoundPacks/`.
2. Create a folder named after your switch (e.g. `BobaU4T`).
3. Add recordings using these supported WAV filenames:
   - `down.wav` / `key.wav` (Standard key press)
   - `up.wav` (Key release)
   - `space.wav` (Spacebar)
   - `enter.wav` (Return key)
   - `backspace.wav` (Delete key)
   - `click.wav` (Mouse click)
   - `scroll.wav` (Mouse wheel)
4. Reopen Settings to view the pack. If it does not appear, relaunch Clackity.

---

## 📄 License

Distributed under the GNU General Public License v3.0 (GPLv3). See [`LICENSE`](LICENSE) for details.
