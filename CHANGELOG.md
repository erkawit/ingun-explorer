# IngUn Explorer 1.6.0

- **IngUn Explorer for Linux:** with almost everything the other systems have, for Intel/AMD and ARM. Choose `.deb` for Debian, Ubuntu and Linux Mint, `.rpm` for Fedora and openSUSE, `.AppImage` for any other, or `.tar.gz` for a folder to unpack anywhere. It updates inside the app too. Two things differ: Line is not in the share list, and other programs keep the desktop's own window for choosing files.
- **Cloud drives:** open them from the sidebar and the start page, and pin them there with one press.
  - **Already on this computer:** the folders that Google Drive, OneDrive, Dropbox, iCloud, Box or Nextcloud keep on Windows and Mac appear by themselves, without signing in. On Linux, those of Dropbox and Nextcloud.
  - **Google Drive on every system, Android too:** sign in with your browser. Google may warn that it has not verified the app yet. The app shows "My Drive"; for a shared file, add a shortcut to it there first.
  - **Nextcloud, ownCloud, Koofr, pCloud and others with WebDAV:** choose the service under "Add cloud drive". Many want an app password, and some offer WebDAV only with a paid plan.
- **Work with IngUn Text Editor:** a switch in the settings, off at first. While it is on, text and code files open in that editor, and the menu of a folder creates new files, such as text, Markdown or Python, and opens them there. A program you chose for a file type still comes first, and files that run, web pages and tables open as before. IngUn Text Editor has to be installed; if it is not, the app shows where to get it.
- **Network scan (IP):** the window shows this device's own address at once and fills in the range by itself. In the results this device comes first, marked "This device", without buttons to send to it or connect to it.
- **Fills the screen:** the app opens as large as the screen on Windows, Mac and Linux, also when another program shows a folder in it. You can still make the window smaller.
- **Open downloads and folders with IngUn Explorer (Android):** when a browser or another app asks what should open them, IngUn Explorer is in the list. Android asks which app to use, and a switch in the settings takes it off the list.
- **New colours:** blue and navy, like the logo, in the light and the dark theme.
- **Fixed:** a transfer cancelled just after its last file arrived now counts as done, so it can be undone. On Windows, a deletion can be undone also when one record in the Recycle Bin cannot be read.

# IngUn Explorer 1.5.0

- **Find any file at once:** the search knows the names of all files on every drive, network drives included, and lists the matches while you type. A list of a million names answers in less than a tenth of a second on our test machine. The first time, the app reads all names in the background; after that it keeps up with new, renamed and deleted files by itself.
  - **Servers too:** files on your saved SMB, FTP and IP connections are found as well, once you have opened the connection. Their names stay on your device; a switch in the settings turns this off.
  - **Every match, not only the first 500:** scroll through all of them, sorted by best match, name, date or size.
  - **Buttons for the kind of file:** folders, documents, pictures, videos, music, archives and programs.
  - **More exact when you need it:** `"exact words"`, `cat|dog`, `!without`, `*.pdf`, `work\ report` for inside a folder, `size:>10mb`, `date:week`. The question mark in the search shows them.
  - Enter shows the file in its folder, Ctrl+Enter opens it, and the right-click menu copies its path.
- **Choose and save files with IngUn Explorer in other programs (Windows):** a switch in the settings brings up IngUn's own window when a program opens, attaches or saves a file or asks for a folder, with your pinned folders, a name filter, preview and file types. It is off at first and needs the installed version. "Use the Windows dialog" in the window goes back to Windows' own at any time. Older programs and ones run as administrator keep the Windows dialog.
- **Compress and extract with IngUn Compress:** the right-click menu of files and folders has a new line, "IngUn Compress". From there, compress them as ZIP, 7Z, TAR or a locked .ingun file, extract an archive, or open them in that app. IngUn Compress has to be installed; if it is not, the app shows where to get it. Several files go over at once. On Android it takes files, not folders. "Compress" still makes a ZIP right away, without another app.

# IngUn Explorer 1.4.0

- **Update inside the app:** when there is a new version, the app shows its number and what changed, downloads it with the progress in percent, and asks whether to install it now or later. After "Later" it asks each time you open it. The settings can switch the automatic check off. Until now each version had to be downloaded by hand, and this one still does.
- **Burn CDs and DVDs (Windows and Mac):** right-click files and folders, or an image (.iso, .img), and burn them. Rewritable discs can be erased first, and the result is checked. Android cannot write discs.
- **Write an image to a USB drive or memory card (Windows, Mac and Android):** the image replaces the whole drive, for example to install Linux. Only external drives are offered, none is chosen beforehand, and the app lists what would be lost, waits five seconds and needs a tick. Windows and Mac then ask for an administrator, Android for permission. Every byte is read back and compared.
- **Make a USB drive that installs Windows (Windows, Mac and Android):** choose the .iso from Microsoft and the same menu item. The app puts its files on a FAT32 drive and splits an install.wim over 4 GB, as Microsoft describes. The drive starts computers with UEFI, with Secure Boot on; old computers without UEFI are told so on the screen.
- **Unpack archives on Android, without another app:** tap a ZIP, RAR, 7z, TAR, GZ, XZ, BZ2, ZST, ISO, CAB, LZH or similar file to see what is inside, then unpack it beside itself. Passwords, archives in several parts and names in the old Thai code page work too. It can be paused, cancelled and undone, and a damaged archive leaves nothing half done. "Extract" in the menu does several at once, also on a server.
- **Filter a folder by file type:** buttons at the top right of the folder show all files, or only one type of those that are in it, with how many there are of each. On a phone and in a narrow window it is one menu.

# IngUn Explorer 1.3.1

- **Install apps from their APK files on Android:** opening an APK did nothing. Now Android's installer appears. The first time, Android asks you to allow installs from IngUn Explorer.

# IngUn Explorer 1.3.0

- **CloudShare:** send files straight to devices around you. Drag them onto a device in the sidebar, or choose "Send with CloudShare", and the other side accepts. No pairing, no address, no shared network needed.
  - Devices find each other with Bluetooth, and over the network when they share one.
  - Files travel over Wi-Fi, encrypted. Without a common network, an Android phone or a Windows PC opens a temporary one for the transfer; two Macs link directly.
  - A PC without Bluetooth types eight digits from an Android phone and joins the phone's own Wi-Fi. No router needed.
  - Both devices need IngUn Explorer open with CloudShare on.
- **Open with the right program:** the right-click menu starts with the program that opens the file, by name. "Open with another program" picks a different one, once or for every file of that type. The choice stays inside IngUn Explorer.
- **Network scan:** a table of the devices on your network with name, IP, MAC address, maker, ping and services. Open their shared files from there, or send them files with CloudShare, which appears only on devices that can take them. Give devices names of your own, which only you see. Android does not let apps read MAC addresses.
- **Find the drives of a server:** when you add an SMB, FTP or IP connection, "Find drives on this server" lists what it shares, with a lock on what your sign-in may not open. Press one to connect straight to it.
- **Open folders with IngUn Explorer:** a switch in the settings makes it the app that opens folders. It is off at first, and switching it off or uninstalling brings back what was there before. On Windows it needs the installed version. On a Mac it takes over "Show in Finder"; macOS keeps double-clicked folders for Finder.
- **Eject and disconnect:** a button beside USB sticks, external disks, memory cards and discs removes them safely, and one beside network drives and open SMB, FTP and IP connections disconnects them. Saved connections stay in the list. If something still uses a drive, the app says so. Android ejects drives only in its own settings, so the button opens them. Drives also appear and disappear in the app by themselves.
- **Delete, or delete permanently:** both are in the menu, and both ask first. A permanent delete lists what will go, waits five seconds and needs a tick; Enter does not confirm it. Each one is recorded on this device only, under "Permanent deletion history" in the settings.
- **Folders stay up to date:** a file that another program makes just while the folder is being read no longer stays out of the list.
- **Pin folders to the sidebar:** drag a folder onto the sidebar, from the app or from another program, and it stays there. Drag pins to reorder them; the pin on the right removes one. On a phone, drag the folder to the left edge and the sidebar opens. Folders on saved servers can be pinned too.
- **Lighter:** the list of file names for the search is brought up to date slowly in the background, and programs that write many files no longer keep the app busy. The Android download is half the size.

# IngUn Explorer 1.2.0

- **Share from the preview or the right-click menu:** Line, Telegram, email, any other app, copy, and compress to ZIP, for one file or many. Folders and files on a server work too.
- **Saved accounts:** Telegram chats through your own bot, Gmail with an app password, and work mail over SMTP. Sign-ins are encrypted by the system and stay on the device.
- **IP Transfer is encrypted:** each device first proves that it knows the code. Both devices need version 1.2.0 or newer.
- **IP Transfer shares for download only** unless you switch that off.
- **NAS and Windows shares:** connections with a name and password are signed, so nobody on the network can change files on the way. SMB 1 servers need "Allow old, less safe servers" in the connection's settings.
- **Files from other devices** are marked, so Windows and macOS check them before they open. The settings can switch this off.
- **Drives without a Recycle Bin:** Windows destroys files deleted from network drives and memory sticks. IngUn Explorer now asks before it deletes there.
- **Sidebar:** new tabs and connections show up at once, also in a wide window.
- **Android:** the app no longer closes when a transfer ends just as its notification appears.

# IngUn Explorer 1.1.0

- **Read documents in the preview:** PDF, Word, Excel, PowerPoint, OpenDocument, RTF and CSV files, without opening another app. PDF pages can be zoomed.
- **Resize the preview:** drag the line beside it; double-click the line to go back.
- **Select with the mouse:** pull a rectangle over files on Windows and Mac, then drag them all from anywhere on the selection. Ctrl, Command or Shift adds to it.
- **Security:** fixes from our own security test. Everyone should update.
- **IP Transfer:** pairing codes now have 16 characters. Type them with or without the spaces.
- **Mac:** the disk image explains what to do if macOS blocks the app.

# IngUn Explorer 1.0.1

- New installers in the app's own style for Windows and Mac: an animated introduction, options, progress and a finish screen, in 12 languages, light and dark.
- The Mac download is now a disk image, `IngUn-Explorer.dmg`. Open it and double-click the icon. `IngUn-Explorer.pkg` stays for managed Macs and scripts.
- A loopless Thai typeface, Anuphan, throughout the app.
- Transfer speed no longer jumps after short bursts.

# IngUn Explorer 1.0.0

First release for Windows 10/11 (64-bit), macOS 12 or newer, and Android 7 or newer.

- **Windows:** `IngUn-Explorer-Setup.exe`, or `IngUn-Explorer-Portable.zip` to run without installing.
- **Mac (Apple silicon and Intel):** `IngUn-Explorer.pkg`
- **Android:** `IngUn-Explorer.apk`

The Windows files are not code-signed yet, so SmartScreen may warn the first time. The Mac package is not notarized by Apple yet: macOS blocks it the first time, so open System Settings > Privacy & Security, scroll down and choose Open Anyway. `SHA256SUMS.txt` lists the checksums.
