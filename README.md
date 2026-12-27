<p align="center"><img src="Assets/Borderless-Preview.png" width="108" alt="DeskSnap icon"></p>

# DeskSnap

Press **⌘D** to minimize the visible windows on your current Mac desktop. Press **⌘D** again to bring them back. DeskSnap runs in the background without a Dock icon, menu bar item, or settings window.

[Download DeskSnap for Apple silicon](https://github.com/ojkwmclm/DeskSnap/releases/latest) · [MIT license](LICENSE)

## Get started

1. On macOS 14 or later, unzip the release and move **DeskSnap.app** to Applications.
2. Open DeskSnap. If the permission dialog appears, select the first button (Open System Settings). The in-app prompt is currently in Simplified Chinese.
3. Allow DeskSnap to control windows in the Accessibility section of Privacy & Security. If it is missing, use **+** to add it. DeskSnap checks every two seconds while waiting and stops polling once authorized.
4. With a few ordinary windows open, press **⌘D** twice to try it.

The release is signed locally with an ad hoc signature and has not been notarized by Apple. macOS may block launch. You can verify the archive against the checksum on the release page or build from source.

**Shortcut conflicts:** DeskSnap takes over ⌘D system-wide, including the browser bookmark and Finder duplicate shortcuts. If another utility has already registered the shortcut, DeskSnap exits. Close that utility and reopen DeskSnap.

**To quit**, find DeskSnap in Activity Monitor and click the stop button. Restore your windows first if you want them back on screen. DeskSnap does not add itself to Login Items.

## Which windows come back?

- Windows you minimized yourself before pressing ⌘D stay minimized.
- If you open another window before restoring, the next press minimizes the currently visible windows and saves that new group.
- Switching Spaces or quitting clears the saved group. You can still restore individual windows from the Dock.
- Full-screen windows, modal dialogs, and windows that do not support minimization may stay visible.

DeskSnap uses a registered hotkey and local Accessibility calls. It keeps the restore group in memory and does not require screen recording or network access. Window matching relies on the private macOS function `_AXUIElementGetWindow`, which may change in future macOS versions.

## Build and test

Install the Xcode Command Line Tools, then run the following on a Mac.

```sh
git clone https://github.com/ojkwmclm/DeskSnap.git
cd DeskSnap
bash build.sh
```

The script builds **DeskSnap.app** for the current CPU architecture, signs it locally, verifies the signature, and runs simulated hotkey and window tests. No third-party packages are required. To regenerate the icon before building, run `bash Tools/borderless.sh`.

## Credits

DeskSnap adapts [Guichuang v1.3.4](https://github.com/tsuyo-tan/guichuang/tree/3d10d8e89201e9f17160455dad5d61ecaf20880e) by tsuyo-tan, based on [DockMinimize](https://github.com/oidd/DockMinimize) by oidd. See [NOTICE](NOTICE) and [LICENSE](LICENSE).
