<img src="design/logo-mark.png" width="120" alt="">

# IngUn Explorer

โปรแกรมจัดการไฟล์สำหรับ Windows, Mac และ Android ที่เน้นความเร็ว หน้าตาสะอาด และโอนไฟล์ได้ทุกช่องทาง

A fast, clean file manager for Windows 10/11, macOS 12+ and Android 7+, built from one Flutter codebase.

[**Download the latest release**](../../releases/latest)

## Features

- GPU-drawn interface, light and dark, text size 80–160 % and bold text
- Show only one type of file, chosen from those in the folder
- Vertical tabs, workspaces, and two panes side by side (stacked on phones)
- Instant search over the names of all files on every drive and saved server while you type (`report 2026`, `*.pdf`, `size:>10mb`)
- Quick look with Space; resizable preview pane for PDF, Word, Excel, PowerPoint, OpenDocument, images, text, and whatever else the system can draw
- Pull a rectangle over files to select them, then drag them together
- Batch rename with patterns, counters, dates and regular expressions, with live preview
- Undo and redo for rename, copy, move, delete and new folders on local storage
- SMB, FTP, FTPS, and direct device-to-device transfer by IP address
- Port, SOCKS5 or HTTP proxy, and network adapter (such as a VPN) per connection
- Drag files between panes, tabs, windows and other apps, including Android split screen
- Updates itself from the releases here: shows what is new, downloads with progress, installs now or later
- 12 languages, following the system or chosen in Settings

## How bulk transfers stay light

Transfers run outside the interface. Files are found while earlier ones already copy, with at most 2,000 waiting in memory, so a million files need no more memory than a thousand. Contents stream in small pieces, small files go several at a time, Windows uses the system's own `CopyFileEx`, and a Mac or iPhone clones files within an APFS drive at once. Every file is written under a temporary name and renamed when complete; interrupted network copies continue where they stopped (except SMB, which restarts the file).

The approach was inspired by [Arke](https://github.com/Koimsurai/Arke). No Arke code is used.

## Good to know

- SMB works up to version 2.1. Servers that demand SMB 3 encryption are not reachable through a connection; on Windows, type `\\server\share` in the path bar instead, which uses Windows' own SMB.
- Local files go to the Recycle Bin (Windows), the Trash (Mac) or the app's own trash (Android), after a question. Deleting permanently is a separate command. Servers, and on Windows network drives and memory sticks, have no bin, so deleting there is always permanent.
- A permanent delete warns in detail, waits five seconds, needs a tick, and is recorded on the device only (Settings > Permanent deletion history).
- On a Mac, macOS asks before the app may read Documents, Desktop, Downloads or other drives. Seeing every folder, and putting some files back from the Trash, needs Full Disk Access in System Settings > Privacy & Security.
- IP transfer checks a pairing code but does not encrypt file contents. Use a network you trust, or a VPN.
- "VPN" means sending through a VPN that is already connected; the app does not contain a VPN service.
- Some FTPS servers wait for a TLS closing message that Dart does not send. Uploads are then confirmed by comparing file sizes, which can add a few seconds to a transfer.

## Keyboard

| Keys | Action |
| --- | --- |
| Ctrl+F | Search |
| Space | Quick look |
| Ctrl+D | Two panes |
| Tab, F5, F6 | Switch pane, copy, move to the other pane |
| Delete, Shift+Delete | Move to the trash, delete permanently (Mac: ⌘⌫, ⌥⌘⌫) |
| F2 | Rename, or batch rename |
| Ctrl+Z, Ctrl+Y | Undo, redo |
| Ctrl+T, Ctrl+W, Ctrl+Tab | New, close, next tab |
| Ctrl+L | Type a path |
| Alt+P | Preview pane |
| Ctrl+plus, Ctrl+minus | Text size |

On a Mac, use Command in place of Ctrl, and Option in place of Alt.

## Build

Needs Flutter 3.50.

```
flutter pub get
flutter build windows --release
flutter build macos --release && bash installer/mac/build.sh   # makes the .dmg and .pkg, needs pip install dmgbuild
flutter build apk --release
bash tool/ios_archive.sh 1   # on a Mac with Xcode 26
flutter test test/core_test.dart
sudo bash tool/servers/start.sh && flutter test test/network_test.dart   # Linux
```

The app is its own installer: `lib/setup` holds the screens. On Windows, Inno Setup unpacks the app and starts it with `--setup`; on a Mac, the app shows them when it is opened from the disk image. For unattended installs use `IngUn-Explorer-Setup.exe /VERYSILENT` or the `.pkg`.

The build leaves the APK unsigned; `tool/sign_apk.sh` signs it with the key in `INGUN_SIGNING_KEY`, which CI reads from the Actions secret of that name. Publishing a release on GitHub, tagged like `v1.0.0`, builds, tests and attaches the files to it.

Installed apps look for the newest release and offer it once its files and `SHA256SUMS.txt` are attached. What they show as new comes from `CHANGELOG.<language>.md` at the release's tag, or `CHANGELOG.md`, under the heading `# IngUn Explorer 1.0.0`. The version code in `pubspec.yaml` must rise with every release. A pre-release tagged like `v1.0.0-test.2` is offered only to test builds; set `testBuild` in `lib/ui/sheets.dart` to the same number.

The Android app unpacks archives with [7-Zip](https://github.com/ip7z/7zip) (LGPL, with the unRAR restriction: its code may not be used to make a RAR archiver). `tool/build_7zip.sh` builds it from source, as part of `flutter build apk`.

### iPhone and iPad

The iOS version (15 or newer) is in testing and not released. iOS shows an app only its own folder and folders the person adds from the Files app, such as iCloud Drive or a USB drive. It suspends the app soon after a switch to another one, so long transfers need it open.

To send it to TestFlight, with an account in the Apple Developer Program:

1. Register the app id `com.ingun.explorer` with the Hotspot capability, then create the app in App Store Connect.
2. In App Store Connect, under Users and Access > Integrations, make a team API key with the Admin role, which signing without a certificate file needs.
3. Add these Actions secrets: `APPLE_TEAM_ID`, `APPLE_API_KEY_ID`, `APPLE_API_ISSUER_ID`, and `APPLE_API_KEY` with the text of the `.p8` file.
4. Run the TestFlight workflow.

`third_party/smb_connect` is a lightly changed copy of [smb_connect](https://github.com/vadia/smb_connect) (Apache-2.0).
