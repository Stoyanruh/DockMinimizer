# DockMinimizer

A lightweight macOS menu bar utility that adds Windows-like minimize behavior to the Dock: click an already-active app's dock icon to minimize its frontmost window.

## Why

macOS doesn't minimize windows when you click the dock icon of an app that's already in focus. On Windows, clicking the taskbar button of the active window minimizes it. DockMinimizer brings that behavior to macOS.

## How It Works

- Installs a listen-only CGEvent tap to observe left mouse clicks
- When a click lands on the Dock, checks if the clicked icon matches the frontmost app
- If the app was already active, minimizes its frontmost window via the Accessibility API
- Includes a 1-second cooldown so clicking the dock icon again restores the window normally

## Requirements

- macOS 12+ (Monterey or later)
- Xcode Command Line Tools (`xcode-select --install`)
- Accessibility permission (prompted on first launch)

## Build

Single file, no Xcode project needed:

```bash
swiftc -o DockMinimizer DockMinimizer.swift -framework Cocoa -framework ApplicationServices
```

## Run

```bash
./DockMinimizer
```

On first launch, grant Accessibility permission in **System Settings > Privacy & Security > Accessibility**, then relaunch.

A "DM" indicator appears in the menu bar. Click it to quit.

## Install as Login Item

```bash
# Copy binary to a permanent location
cp DockMinimizer /usr/local/bin/DockMinimizer

# Install the LaunchAgent
cp com.stoyan.dockminimizer.plist ~/Library/LaunchAgents/

# Load it
launchctl load ~/Library/LaunchAgents/com.stoyan.dockminimizer.plist
```

To uninstall:

```bash
launchctl unload ~/Library/LaunchAgents/com.stoyan.dockminimizer.plist
rm ~/Library/LaunchAgents/com.stoyan.dockminimizer.plist
rm /usr/local/bin/DockMinimizer
```

## Test

1. Build and run (see above)
2. Grant Accessibility permission when prompted, then relaunch
3. Open any app (Finder, Safari, Terminal, etc.)
4. Click that app's dock icon while it's already the frontmost app
5. Its frontmost window should minimize to the dock
6. Click the dock icon again — the window restores normally
7. Test with multiple apps to confirm

## License

MIT
