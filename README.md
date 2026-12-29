<img src="design/logo-mark.png" width="120" alt="">

# IngUn Explorer

โปรแกรมจัดการไฟล์สำหรับ Windows, Mac, Linux และ Android ที่เน้นความเร็ว หน้าตาสะอาด และโอนไฟล์ได้ทุกช่องทาง

A fast, clean file manager for Windows 10/11, macOS 12+, Linux and Android 7+, built from one Flutter codebase.

[**Download the latest release**](../../releases/latest)

For Linux there are four kinds of files, each for Intel/AMD (`x86_64`) and ARM (`aarch64`). They run on distributions since 2020 that have GTK 3, as every common desktop does:

| File | For |
| --- | --- |
| `.deb` | Debian, Ubuntu, Linux Mint, Pop!_OS and others with apt |
| `.rpm` | Fedora, openSUSE, RHEL and relatives |
| `.AppImage` | Any other, such as Arch: allow it to run, then open it. Nothing is installed |
| `.tar.gz` | A folder to unpack anywhere |

## Features

- GPU-drawn interface, light and dark, text size 80–160 % and bold text
- Show only one type of file, chosen from those in the folder
- Vertical tabs, workspaces, and two panes side by side (stacked on phones)
- Instant search over the names of all files on every drive and saved server while you type (`report 2026`, `*.pdf`, `size:>10mb`)
- Quick look with Space; resizable preview pane for PDF, Word, Excel, PowerPoint, OpenDocument, images, text, and whatever else the system can draw
- Pull a rectangle over files to select them, then drag them together
- Batch rename with patterns, counters, dates and regular expressions, with live preview
- Undo and redo for rename, copy, move, delete and new folders on local storage
- Cloud drives: finds the folders of Google Drive, OneDrive, Dropbox, iCloud, Box and Nextcloud on the computer, and connects to Nextcloud, ownCloud, Koofr, pCloud, Yandex Disk and others over WebDAV; one press pins them
- SMB, FTP, FTPS, and direct device-to-device transfer by IP address
- Port, SOCKS5 or HTTP proxy, and network adapter (such as a VPN) per connection
- Drag files between panes, tabs, windows and other apps, including Android split screen
- Updates itself from the releases here: shows what is new, downloads with progress, installs now or later
- 12 languages, following the system or chosen in Settings

## How bulk transfers stay light

Transfers run outside the interface. Files are found while earlier ones already copy, with at most 2,000 waiting in memory, so a million files need no more memory than a thousand. Contents stream in small pieces, small files go several at a time, Windows uses the system's own `CopyFileEx`, a Mac clones files within an APFS drive at once, and Linux does so on Btrfs and XFS. Every file is written under a temporary name and renamed when complete; interrupted network copies continue where they stopped (except SMB, which restarts the file).

The approach was inspired by [Arke](https://github.com/Koimsurai/Arke). No Arke code is used.

## Good to know

- Google Drive, OneDrive and Dropbox ask for the sign-in in the browser; the app keeps only the key they give it, encrypted. What others shared with you shows in Google Drive once a shortcut to it is in "My Drive". The search does not cover these three. Deleted files go to the service's own trash.
- SMB works up to version 2.1. Servers that demand SMB 3 encryption are not reachable through a connection; on Windows, type `\\server\share` in the path bar instead, which uses Windows' own SMB.
- Local files go to the Recycle Bin (Windows), the Trash (Mac and Linux) or the app's own trash (Android), after a question. Deleting permanently is a separate command. Servers, and on Windows network drives and memory sticks, have no bin, so deleting there is always permanent.
- A permanent delete warns in detail, waits five seconds, needs a tick, and is recorded on the device only (Settings > Permanent deletion history).
- On a Mac, macOS asks before the app may read Documents, Desktop, Downloads or other drives. Seeing every folder, and putting some files back from the Trash, needs Full Disk Access in System Settings > Privacy & Security.
- On Linux, some features use programs that most desktops already have: UDisks2 to eject drives and write images, poppler (`pdftoppm`) for PDF previews, a keyring such as GNOME Keyring or KWallet to keep passwords, BlueZ and NetworkManager to find devices without a shared network. Burning discs needs `xorriso`. The window in which other programs choose files stays the desktop's own.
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
bash installer/linux/in_container.sh   # makes the four files for Linux, needs Docker
flutter build apk --release
flutter test test/core_test.dart
sudo bash tool/servers/start.sh && flutter test test/network_test.dart   # Linux
```

The app is its own installer: `lib/setup` holds the screens. On Windows, Inno Setup unpacks the app and starts it with `--setup`; on a Mac, the app shows them when it is opened from the disk image. For unattended installs use `IngUn-Explorer-Setup.exe /VERYSILENT` or the `.pkg`.

The build leaves the APK unsigned; `tool/sign_apk.sh` signs it with the key in `INGUN_SIGNING_KEY`, which CI reads from the Actions secret of that name. Publishing a release on GitHub, tagged like `v1.0.0`, builds, tests and attaches the files to it.

Signing in to Google Drive, OneDrive and Dropbox needs the app registered with each. CI reads `GOOGLE_CLIENT_ID`, `GOOGLE_CLIENT_SECRET`, `MICROSOFT_CLIENT_ID` and `DROPBOX_APP_KEY` from the Actions secrets and passes them on in `clouds.json` (`tool/ci/clouds.sh`); without them the buttons stay away. The addresses to register for the way back are `http://localhost` (Microsoft, public client) and `http://localhost:47821/` (Dropbox); Google needs a client of the kind "Desktop app".

Installed apps look for the newest release and offer it once its files and `SHA256SUMS.txt` are attached. What they show as new comes from `CHANGELOG.<language>.md` at the release's tag, or `CHANGELOG.md`, under the heading `# IngUn Explorer 1.0.0`. The version code in `pubspec.yaml` must rise with every release. A pre-release tagged like `v1.0.0-test.2` is offered only to test builds; set `testBuild` in `lib/ui/sheets.dart` to the same number.

The Android and Linux apps unpack archives with [7-Zip](https://github.com/ip7z/7zip) (LGPL, with the unRAR restriction: its code may not be used to make a RAR archiver). `tool/build_7zip.sh` builds it from source, as part of `flutter build apk` and `installer/linux/build.sh`.

`third_party/smb_connect` is a lightly changed copy of [smb_connect](https://github.com/vadia/smb_connect) (Apache-2.0).
