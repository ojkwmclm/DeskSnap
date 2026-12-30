<p align="center"><img src="Assets/Borderless-Preview.png" width="108" alt="DeskSnap icon"></p>

# DeskSnap

Press **⌘D** to minimize the visible windows on your current Mac desktop. Press **⌘D** again to bring them back. DeskSnap runs in the background without a Dock icon, menu bar item, or settings window.

[Download DeskSnap for Apple silicon](https://github.com/ojkwmclm/DeskSnap/releases/latest)

## License

The current source tree is licensed under the [GNU General Public License, version 3 only](LICENSE) (`GPL-3.0-only`). See [NOTICE](NOTICE) for the modification history and [third-party notices](THIRD-PARTY-NOTICES.txt) for the original DockMinimize MIT terms.

The published [v1.0.4 release](https://github.com/ojkwmclm/DeskSnap/tree/v1.0.4) and earlier releases retain their original license terms. The [v1.0.5 release](https://github.com/ojkwmclm/DeskSnap/releases/tag/v1.0.5) includes the matching source archive and SHA-256 checksums.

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
- If you open another window before restoring, the next press restores the saved group and leaves the new window alone.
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

## DeskSnap 1.0.5

Version 1.0.5 updates licensing and packaging. Window handling is unchanged from 1.0.4. After updating, macOS may ask you to allow DeskSnap in Accessibility again.

For faster animations, try **System Settings → Desktop & Dock → Minimize windows using → Scale effect**. This setting applies to all apps. DeskSnap leaves it unchanged.

Builds go into a fresh directory under `.build/candidates` after the simulated checks pass. The build script verifies the signed archive again after extraction. It never replaces an installed app. This local build is ad hoc signed and has no Apple notarization.

The desktop is the Window Server's set of on-screen, normal-layer windows across the currently visible displays. Covered windows can participate. Browser tabs are not separate windows. DeskSnap skips hidden apps, floating panels, dialogs, full-screen windows and windows without a writable minimize attribute. It does not hide entire applications. A change of Space or connected displays, sleep or a session change invalidates the current batch. A request already sent to another app cannot be recalled.

The first press records eligible windows and the original focused window separately. A restore skips windows already visible. If you restore everything manually before the second press, that press ends the batch. Where an application delivers AX notifications, manually reopening and minimizing a window releases it from the batch. Apps without reliable notifications may not expose this sequence. New windows are left alone during restore. Focus correction is cancelled on newer input. Repeated key-down events during a hold count once. Pairs of queued toggles can cancel while a previous operation finishes.

A successful AX request alone does not confirm a state change. The worker checks each write, then revisits uncertain results together. It schedules follow-up checks for up to three seconds after the initial minimize pass and four seconds after restore. A timed-out write is never blindly repeated. A window whose preflight failed before any write can be rechecked once. An unavailable application can delay these checks. After partial failure, use the Dock for any remaining windows. See Console under subsystem `local.desksnap.agent` for counts. Optional local debug logging with `DESKSNAP_DIAGNOSTICS=1` uses process-local tokens and AX result codes. No title, path or keystroke content is logged.

The minimum deployment target is macOS 14. The current test host is Apple silicon on macOS 27.3.1. Other OS versions and physical display changes remain unverified. For local AppKit checks use `LOCAL_WINDOWS=1 bash build.sh`. With Accessibility permission, `bash Tests/Integration/run.sh 5,3 3` runs three cycles on private fixture processes and leaves existing desktop applications alone. See [test notes](Tests/Integration/README.md).
