// Single place for release facts.
// published: false hides every download link. Set it to true once the files are on the GitHub release.
// Links name the version, because releases/latest breaks while a new release has no files yet. Change them once its files are up.
window.RELEASE = {
  published: true,
  repo: "https://github.com/erkawit/ingun-explorer",
  version: "1.4.0",
  sums: "https://github.com/erkawit/ingun-explorer/releases/download/v1.4.0/SHA256SUMS.txt",
  windows: { url: "https://github.com/erkawit/ingun-explorer/releases/download/v1.4.0/IngUn-Explorer-Setup.exe", portable: "https://github.com/erkawit/ingun-explorer/releases/download/v1.4.0/IngUn-Explorer-Portable.zip", size: "14.0 MB", requires: "Windows 10 (1809)+ 64-bit" },
  // This version's Mac files are not up yet. When they are: v1.4.0 in both links, the new size, and no "version" here.
  mac: { version: "1.3.1", url: "https://github.com/erkawit/ingun-explorer/releases/download/v1.3.1/IngUn-Explorer.dmg", pkg: "https://github.com/erkawit/ingun-explorer/releases/download/v1.3.1/IngUn-Explorer.pkg", size: "24.4 MB", requires: "macOS 12+, Apple silicon / Intel" },
  android: { url: "https://github.com/erkawit/ingun-explorer/releases/download/v1.4.0/IngUn-Explorer.apk", size: "35.3 MB", requires: "Android 7+" },
  // [Thai, English, Windows, Mac, Android]: true, false or "untested" (built, not tried on a real device).
  features: [
    ["เปิดสองแผงในหน้าต่างเดียว", "Two panes in one window", true, true, true],
    ["ค้นหาจากชื่อไฟล์", "Search by file name", true, true, true],
    ["อ่าน PDF, Word, Excel และ PowerPoint ในแผงตัวอย่าง", "Read PDF, Word, Excel and PowerPoint in the preview", true, true, true],
    ["คัดลอก วาง และยกเลิกการทำงาน", "Copy, paste and undo", true, true, true],
    ["เปลี่ยนชื่อทีละหลายไฟล์", "Batch rename", true, true, true],
    ["เชื่อมต่อ SMB, FTP และ FTPS", "SMB, FTP and FTPS connections", true, true, true],
    ["ส่งไฟล์ตรงระหว่างเครื่องด้วย IP Transfer", "Direct device-to-device IP Transfer", true, true, true],
    ["ส่งให้เครื่องใกล้เคียงด้วย CloudShare", "Send to devices nearby with CloudShare", true, true, true],
    ["สแกนหาเครื่องในเครือข่าย", "Network scan", true, true, true],
    ["ปักหมุดโฟลเดอร์ไว้ที่แถบข้าง", "Pin folders to the sidebar", true, true, true],
    ["ดูไฟล์ทีละชนิดในโฟลเดอร์", "Filter a folder by file type", true, true, true],
    ["แจ้งรุ่นใหม่และอัปเดตในแอพ", "Update inside the app", true, true, true],
    ["แตกไฟล์ ZIP, RAR และ 7z ในแอพ", "Unpack ZIP, RAR and 7z in the app", false, false, true],
    ["เขียนไฟล์ .iso ลง USB", "Write an .iso to USB", "untested", "untested", "untested"],
    ["เขียนแผ่น CD/DVD", "Burn CD and DVD", "untested", "untested", false],
    ["แชร์ไป Line, Telegram, อีเมล และแอพอื่น", "Share to Line, Telegram, email and other apps", "untested", "untested", "untested"],
    ["กำหนดพอร์ต และใช้พร็อกซี SOCKS5 หรือ HTTP", "Custom ports, SOCKS5 or HTTP proxy", true, true, true],
    ["ลากไฟล์ข้ามไปแอพอื่นหรือหน้าจอแยก", "Drag files to other apps or split screen", "untested", "untested", "untested"]
  ]
};
