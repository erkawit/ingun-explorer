// The words of the user guide. [[Ctrl+F]] draws a key (Mac keys are worked out), {{Copy}} a button in the app.
// data-p limits a part to some devices. Write only about features that are in the published version.
{
const G = (id, th, en) => ({ id, th, en });
const K = (th, en, ...k) => ({ th, en, k }), Q = (...a) => ({ ...K(...a), quiz: true });
window.MANUAL = {
GROUPS: [G("start", "เริ่มต้น", "Getting started"), G("daily", "ใช้ทุกวัน", "Every day"), G("send", "ส่งและแชร์ไฟล์", "Send and share"), G("help", "ปรับแต่งและช่วยเหลือ", "Settings and help")],

// [left %, top %, Thai name, English name, Thai text, English text]
TOUR: {
  windows: [
    [4, 8, "พื้นที่ทำงานและแท็บ", "Workspace and tabs", "โฟลเดอร์ที่เปิดอยู่ สลับไปมาได้ในคลิกเดียว", "The folders you have open, one click apart"],
    [11, 45, "ตำแหน่ง", "Places", "ทางลัดไปเดสก์ท็อป เอกสาร ดาวน์โหลด และไดรฟ์", "Shortcuts to Desktop, Documents, Downloads and drives"],
    [11, 71, "การเชื่อมต่อ", "Connections", "NAS, เซิร์ฟเวอร์ และโอนผ่าน IP", "NAS, servers and IP Transfer"],
    [27.5, 3, "เลิกทำและทำซ้ำ", "Undo and redo", "พลาดเมื่อไรกดลูกศรย้อน", "Slipped? Press the back arrow"],
    [57, 3, "ค้นหา", "Search", "หาไฟล์จากชื่อ กด [[Ctrl+F]]", "Find files by name with [[Ctrl+F]]"],
    [83.500, 3, "มุมมอง", "Views", "สองแผง มุมมองตาราง และแผงตัวอย่าง", "Two panes, grid view and the preview pane"],
    [95, 8.500, "การโอนไฟล์", "Transfers", "ดูว่างานที่ส่งอยู่ไปถึงไหนแล้ว", "See how far your copies have got"],
    [37, 60, "แผงไฟล์", "File panes", "แผงที่มีกรอบสีคือแผงที่กำลังใช้", "The pane with a coloured frame is the active one"]],
  android: [
    [5, 6.500, "เมนูข้าง", "Side menu", "แท็บ ตำแหน่ง การเชื่อมต่อ และการตั้งค่า", "Tabs, places, connections and settings"],
    [66, 6.500, "ค้นหา", "Search", "หาไฟล์จากชื่อ", "Find files by name"],
    [76, 6.500, "สองแผง", "Two panes", "เปิดสองโฟลเดอร์บนล่าง", "Two folders, one above the other"],
    [85.500, 6.500, "การโอนไฟล์", "Transfers", "ดูงานที่กำลังส่ง", "See running copies"],
    [95, 6.500, "เพิ่มเติม", "More", "โฟลเดอร์ใหม่ เลิกทำ เรียงลำดับ และโอนผ่าน IP", "New folder, undo, sorting and IP Transfer"],
    [50, 11.200, "เส้นทาง", "Path", "แตะชื่อโฟลเดอร์เพื่อย้อนขึ้นไป", "Tap a folder name to go back up"],
    [90, 20, "เมนูของไฟล์", "File menu", "ทุกคำสั่งของไฟล์นั้นอยู่ที่นี่", "Everything you can do with that file"],
    [40, 97.500, "แถบคำสั่ง", "Action bar", "โผล่มาเมื่อเลือกไฟล์: คัดลอก ตัด แชร์ เปลี่ยนชื่อ ดูด่วน ลบ", "Appears when files are selected: copy, cut, share, rename, quick look, delete"]]
},

KEYS: [
  { th: "จัดการไฟล์", en: "Files", rows: [K("คัดลอก ตัด วาง", "Copy, cut, paste", "Ctrl+C", "Ctrl+X", "Ctrl+V"), Q("คัดลอกไปอีกแผง", "copy to the other pane", "F5"), Q("ย้ายไปอีกแผง", "move to the other pane", "F6"), Q("เปลี่ยนชื่อ", "rename", "F2"), K("สร้างโฟลเดอร์ใหม่", "New folder", "Ctrl+Shift+N"), K("ลบ", "Delete", "Del"), Q("เลิกทำ", "undo", "Ctrl+Z"), Q("ทำซ้ำสิ่งที่เลิกทำ", "redo", "Ctrl+Y"), K("เลือกทั้งหมด", "Select all", "Ctrl+A")] },
  { th: "ไปมาและค้นหา", en: "Getting around", rows: [Q("ค้นหาไฟล์", "search for a file", "Ctrl+F"), Q("เปิดหรือปิดสองแผง", "open or close two panes", "Ctrl+D"), K("สลับแผง", "Switch pane", "Tab"), K("ขึ้นหนึ่งระดับ", "Up one folder", "Backspace", "Alt+↑"), K("พิมพ์เส้นทางเอง", "Type a path", "Ctrl+L"), Q("เปิดแท็บใหม่", "open a new tab", "Ctrl+T"), K("ปิดแท็บ", "Close the tab", "Ctrl+W"), K("แท็บถัดไป", "Next tab", "Ctrl+Tab"), K("หน้าต่างใหม่", "New window", "Ctrl+N"), K("รีเฟรช", "Refresh", "Ctrl+R")] },
  { th: "การแสดงผล", en: "Display", rows: [Q("ดูด่วน", "take a quick look", "Space"), Q("เปิดแผงตัวอย่าง", "open the preview pane", "Alt+P"), K("ตัวอักษรใหญ่ขึ้น เล็กลง กลับเป็นปกติ", "Bigger, smaller, normal text", "Ctrl++", "Ctrl+-", "Ctrl+0"), K("แสดงไฟล์ที่ซ่อน", "Show hidden files", "Ctrl+H")] }
],

PAGES: [
{ id: "start", g: "start", mood: "happy",
th: { t: "หน้าแรก", h: "สวัสดี มาจัดไฟล์กับน้อง IngUn กัน", s: "อ่านทีละบทสั้นๆ แล้วลองเล่นในหน้านี้ได้เลย ไม่กระทบไฟล์จริงของคุณ", b: `
<p>เลือกอุปกรณ์ของคุณไว้ก่อน ขั้นตอน ภาพ และปุ่มลัดทุกบทจะเปลี่ยนตามให้</p>
<h2>อยากทำอะไร</h2><div data-cards="install two-panes search rename server ip"></div>
<h2>สามอย่างแรกที่ควรลอง</h2><ol class="steps">
<li data-p="windows mac">กด [[Ctrl+D]] เพื่อเปิดสองโฟลเดอร์ข้างกัน</li><li data-p="android">แตะปุ่ม {{สองแผง}} ด้านบน เพื่อเปิดสองโฟลเดอร์พร้อมกัน</li>
<li data-p="windows mac">ลากไฟล์จากฝั่งหนึ่งไปอีกฝั่ง</li><li data-p="android">แตะค้างที่ไฟล์แล้วลากไปอีกแผง</li>
<li data-p="windows mac">กด [[Ctrl+Z]] เพื่อย้อนกลับ ไฟล์จะกลับมาที่เดิม</li><li data-p="android">แตะ ⋮ มุมขวาบน แล้วเลือก {{เลิกทำ}} ไฟล์จะกลับมาที่เดิม</li></ol>
<div class="tip"><b>น้อง IngUn กระซิบ</b>อ่านถึงท้ายบทแล้วจะได้เครื่องหมายถูกในสารบัญ ลองเก็บให้ครบทุกบทนะ</div>` },
en: { t: "Welcome", h: "Hello! Let’s tidy some files together", s: "Short pages you can read one at a time, with things to try right here. Your real files are never touched.", b: `
<p>Choose your device first. The steps, pictures and shortcuts on every page follow it.</p>
<h2>What would you like to do?</h2><div data-cards="install two-panes search rename server ip"></div>
<h2>Three things to try first</h2><ol class="steps">
<li data-p="windows mac">Press [[Ctrl+D]] to open two folders side by side.</li><li data-p="android">Tap {{Two panes}} at the top to open two folders at once.</li>
<li data-p="windows mac">Drag a file from one side to the other.</li><li data-p="android">Press and hold a file, then drag it to the other pane.</li>
<li data-p="windows mac">Press [[Ctrl+Z]] to undo. The file goes back where it was.</li><li data-p="android">Tap ⋮ at the top right and choose {{Undo}}. The file goes back where it was.</li></ol>
<div class="tip"><b>A tip from the IngUn cat</b>Reach the end of a page and it gets a tick in the contents. Can you collect them all?</div>` } },

{ id: "install", g: "start", mood: "open",
th: { t: "ติดตั้งแอพ", s: "ใช้ฟรี ไม่ต้องสมัครสมาชิก", b: `
<h2>ดาวน์โหลดและติดตั้ง</h2>
<div data-p="windows"><ol class="steps"><li>ไปที่ <a href="/#download">หน้าดาวน์โหลด</a> แล้วเลือกไฟล์ของ Windows</li><li>เปิดไฟล์ที่ดาวน์โหลดมา ถ้า Windows SmartScreen เตือนว่าไม่รู้จักผู้เผยแพร่ ให้ตรวจว่าไฟล์มาจากเว็บของเรา แล้วเลือก {{More info}} และ {{Run anyway}}</li><li>ทำตามหน้าจอติดตั้งจนเสร็จ แล้วเปิดแอพได้เลย</li></ol><p>ต้องใช้ Windows 10 (1809) ขึ้นไป แบบ 64 บิต ถ้าไม่อยากติดตั้ง ให้โหลดรุ่นพกพา (.zip) แตกไฟล์แล้วเปิดใช้ได้ทันที</p><figure class="pic"><div class="fr"><img src="img/manual/install-windows.webp" width="1200" height="756" loading="lazy" alt="หน้าจอติดตั้ง IngUn Explorer บน Windows"></div><figcaption>หน้าจอติดตั้งตั้งแต่รุ่น 1.0.1</figcaption></figure></div>
<div data-p="mac"><ol class="steps"><li>ไปที่ <a href="/#download">หน้าดาวน์โหลด</a> แล้วเลือกไฟล์ของ Mac</li><li>เปิดไฟล์ที่ได้ ถ้าเป็น .dmg ให้ดับเบิลคลิกไอคอนน้อง IngUn ถ้าเป็น .pkg ให้ทำตามขั้นตอนบนหน้าจอ</li><li>ถ้า macOS ไม่ยอมเปิด ไปที่ {{System Settings}} แล้วเลือก {{Privacy &amp; Security}} เลื่อนลงมากด {{Open Anyway}} เพราะแอพยังไม่ผ่านการรับรองจาก Apple ขั้นตอนนี้เขียนไว้ในหน้าต่าง .dmg ด้วย</li></ol><p>ต้องใช้ macOS 12 ขึ้นไป ใช้ได้ทั้งชิป Apple และ Intel</p><figure class="pic" style="max-width:600px"><div class="fr"><img src="img/manual/install-mac.webp" width="600" height="480" loading="lazy" alt="ไอคอน IngUn Explorer ในไฟล์ dmg พร้อมคำว่าดับเบิลคลิกเพื่อติดตั้ง"></div><figcaption>หน้าต่างของไฟล์ .dmg รุ่น 1.1.0</figcaption></figure></div>
<div data-p="android"><ol class="steps"><li>เปิด <a href="/#download">หน้าดาวน์โหลด</a> บนมือถือ แล้วแตะ {{ดาวน์โหลดสำหรับ Android}}</li><li>แตะไฟล์ที่โหลดเสร็จ ถ้าเครื่องถาม ให้อนุญาตเบราว์เซอร์ติดตั้งแอพ ติดตั้งเสร็จแล้วปิดสิทธิ์นี้ได้</li><li>เปิดแอพ แตะ {{อนุญาตการเข้าถึง}} แล้วเปิดสิทธิ์จัดการไฟล์ทั้งหมด</li></ol><p>ต้องใช้ Android 7 ขึ้นไป แอพต้องใช้สิทธิ์นี้เพื่อแสดงและย้ายไฟล์ในเครื่อง</p></div>
<h2>อัปเดตเป็นรุ่นใหม่</h2><p>ดาวน์โหลดรุ่นใหม่จากหน้าเดิม แล้วติดตั้งทับได้เลย ดูรุ่นที่ใช้อยู่ได้ที่ {{การตั้งค่า}} บรรทัดล่างสุด</p>` },
en: { t: "Install the app", s: "Free, with no account needed", b: `
<h2>Download and install</h2>
<div data-p="windows"><ol class="steps"><li>Go to the <a href="/#download">download page</a> and choose the Windows file.</li><li>Open it. If Windows SmartScreen says the publisher is unknown, check that the file came from our site, then choose {{More info}} and {{Run anyway}}.</li><li>Follow the installer to the end, then open the app.</li></ol><p>Needs 64-bit Windows 10 (1809) or newer. To skip installing, get the portable .zip, unpack it and run the app.</p><figure class="pic"><div class="fr"><img src="img/manual/install-windows.webp" width="1200" height="756" loading="lazy" alt="The IngUn Explorer installer on Windows, in Thai"></div><figcaption>The installer from version 1.0.1</figcaption></figure></div>
<div data-p="mac"><ol class="steps"><li>Go to the <a href="/#download">download page</a> and choose the Mac file.</li><li>Open it. For a .dmg, double-click the IngUn icon. For a .pkg, follow the steps on screen.</li><li>If macOS blocks it, open {{System Settings}}, choose {{Privacy &amp; Security}}, scroll down and press {{Open Anyway}}. Apple has not notarized the app yet. The .dmg window shows these steps too.</li></ol><p>Needs macOS 12 or newer, on Apple silicon or Intel.</p><figure class="pic" style="max-width:600px"><div class="fr"><img src="img/manual/install-mac.webp" width="600" height="480" loading="lazy" alt="The IngUn Explorer icon inside the dmg, with the words double-click to install"></div><figcaption>The .dmg window in version 1.1.0</figcaption></figure></div>
<div data-p="android"><ol class="steps"><li>Open the <a href="/#download">download page</a> on your phone and tap {{Download for Android}}.</li><li>Tap the finished download. If asked, allow your browser to install apps. You can turn that off again afterwards.</li><li>Open the app, tap {{Allow access}} and turn on access to all files.</li></ol><p>Needs Android 7 or newer. The app uses this access to show and move the files on your device.</p></div>
<h2>Update to a new version</h2><p>Download the new version from the same page and install it over the old one. Your current version is on the last line of {{Settings}}.</p>` } },

{ id: "screen", g: "start", mood: "look",
th: { t: "ทัวร์หน้าจอ", s: "รู้จักปุ่มสำคัญในหนึ่งนาที", b: `
<h2>อะไรอยู่ตรงไหน</h2><div data-demo="tour"></div>
<h2>เมนูของไฟล์</h2><p data-p="windows mac">คลิกขวาที่ไฟล์จะเห็นทุกคำสั่งที่ใช้กับไฟล์นั้นได้ พร้อมปุ่มลัดด้านขวา คลิกขวาที่พื้นที่ว่างเพื่อสร้างโฟลเดอร์ใหม่หรือวางไฟล์</p><p data-p="android">บนมือถือใช้ปุ่ม ⋮ ท้ายชื่อไฟล์แทนการคลิกขวา ทุกคำสั่งของไฟล์นั้นอยู่ในนั้น</p>` },
en: { t: "Tour of the screen", s: "The buttons that matter, in a minute", b: `
<h2>What is where</h2><div data-demo="tour"></div>
<h2>The menu on every file</h2><p data-p="windows mac">Right-click a file to see everything you can do with it, with the shortcut on the right. Right-click an empty area to make a folder or paste.</p><p data-p="android">On a phone, use the ⋮ button beside each file. Everything you can do with that file is in there.</p>` } },

{ id: "browse", g: "daily", mood: "open",
th: { t: "เปิดโฟลเดอร์และแท็บ", s: "ไปให้ถึงไฟล์ และเก็บที่ที่ใช้บ่อยไว้ใกล้มือ", b: `
<h2>เข้าและออกจากโฟลเดอร์</h2><ul><li data-p="windows mac">ดับเบิลคลิกเพื่อเปิดโฟลเดอร์หรือไฟล์</li><li data-p="android">แตะหนึ่งครั้งเพื่อเปิดโฟลเดอร์หรือไฟล์</li><li>กดลูกศรชี้ขึ้นเพื่อออกไปโฟลเดอร์ก่อนหน้า หรือกดชื่อโฟลเดอร์ในเส้นทางด้านบน</li><li data-p="windows mac">กด [[Ctrl+L]] แล้วพิมพ์หรือวางเส้นทางเองได้</li><li data-p="windows mac">พิมพ์ตัวอักษรแรกๆ ของชื่อ แอพจะกระโดดไปที่ไฟล์นั้น</li></ul>
<h2>แท็บ</h2><p>แท็บเรียงเป็นแนวตั้ง<span data-p="windows mac">ทางซ้าย</span><span data-p="android">ในเมนูข้าง</span> กด + ข้างคำว่า {{แท็บ}} เพื่อเพิ่ม กด × เพื่อปิด และลากเพื่อเรียงลำดับใหม่<span data-p="windows mac"> คลิกโฟลเดอร์ด้วยปุ่มกลางของเมาส์เพื่อเปิดในแท็บใหม่</span></p>
<h2>พื้นที่ทำงาน</h2><p>พื้นที่ทำงานคือชุดของแท็บ เช่น ชุด “งาน” กับชุด “รูปครอบครัว” กดชื่อบนสุดของแถบข้างเพื่อสลับหรือสร้างใหม่</p>
<h2>มุมมองและการเรียง</h2><ul><li data-p="windows mac">กดปุ่ม {{มุมมองตาราง}} เพื่อดูเป็นภาพย่อ</li><li data-p="windows mac">คลิกหัวคอลัมน์เพื่อเรียงตามชื่อ ขนาด หรือวันที่ คลิกซ้ำเพื่อกลับลำดับ</li><li data-p="android">แตะ ⋮ มุมขวาบน แล้วเลือก {{มุมมองตาราง}} เพื่อดูเป็นภาพย่อ หรือเลือก {{เรียงตาม}} แบบที่ต้องการ</li><li>เปิด {{แสดงไฟล์ที่ซ่อน}} ได้จากเมนู ⋮</li></ul>
<h2>เปิดสองหน้าต่าง</h2><p data-p="windows mac">กด [[Ctrl+N]] เพื่อเปิดอีกหน้าต่าง</p><p data-p="android">แตะ ⋮ แล้วเลือก {{เปิดหน้าต่างที่สอง}} บนเครื่องที่รองรับการแบ่งหน้าจอ จะเปิดเคียงกันได้</p>` },
en: { t: "Folders and tabs", s: "Get to your files, and keep favourite places close", b: `
<h2>Going in and out of folders</h2><ul><li data-p="windows mac">Double-click to open a folder or file.</li><li data-p="android">Tap once to open a folder or file.</li><li>Press the up arrow to go up a folder, or press any folder name in the path at the top.</li><li data-p="windows mac">Press [[Ctrl+L]] to type or paste a path.</li><li data-p="windows mac">Type the first letters of a name to jump to it.</li></ul>
<h2>Tabs</h2><p>Tabs run down the <span data-p="windows mac">left side</span><span data-p="android">side menu</span>. Press + beside {{Tabs}} to add one, × to close one, and drag to reorder.<span data-p="windows mac"> Click a folder with the middle mouse button to open it in a new tab.</span></p>
<h2>Workspaces</h2><p>A workspace is a set of tabs, such as one for work and one for family photos. Press the name at the top of the sidebar to switch or make a new one.</p>
<h2>Views and sorting</h2><ul><li data-p="windows mac">Press {{Grid view}} to see thumbnails.</li><li data-p="windows mac">Click a column heading to sort by name, size or date. Click again to reverse it.</li><li data-p="android">Tap ⋮ at the top right for {{Grid view}}, or to choose a {{Sort by}} order.</li><li>Turn on {{Show hidden files}} from the ⋮ menu.</li></ul>
<h2>A second window</h2><p data-p="windows mac">Press [[Ctrl+N]] to open another window.</p><p data-p="android">Tap ⋮ and choose {{Open second window}}. Devices with split screen can show both side by side.</p>` } },

{ id: "files", g: "daily", mood: "wink",
th: { t: "เลือก คัดลอก ย้าย ลบ", s: "เรื่องพื้นฐาน พร้อมทางถอยเมื่อพลาด", b: `
<h2>เลือกหลายไฟล์</h2><ul data-p="windows mac"><li>กด [[Ctrl]] ค้างแล้วคลิกทีละไฟล์</li><li>คลิกไฟล์แรก กด [[Shift]] ค้าง แล้วคลิกไฟล์สุดท้าย เพื่อเลือกทั้งช่วง</li><li>กดเมาส์ค้างตรงที่ว่างแล้วลากเป็นกรอบ ไฟล์ที่กรอบแตะจะถูกเลือก กด [[Ctrl]] หรือ [[Shift]] ค้างไว้ด้วยเพื่อเลือกเพิ่มจากเดิม</li><li>[[Ctrl+A]] เลือกทั้งหมด และ [[Esc]] ยกเลิกการเลือก</li></ul><ul data-p="android"><li>แตะค้างที่ไฟล์แรก แล้วแตะไฟล์อื่นเพิ่ม</li><li>ปุ่ม {{เลือกทั้งหมด}} อยู่ในแถบด้านล่าง กด × เพื่อยกเลิกการเลือก</li></ul>
<h2>คัดลอกและย้าย</h2><p data-p="windows mac">กด [[Ctrl+C]] เพื่อคัดลอก หรือ [[Ctrl+X]] เพื่อย้าย แล้วไปที่ปลายทางและกด [[Ctrl+V]]</p><p data-p="windows mac">หรือใช้เมาส์ลาก ไฟล์ที่เลือกไว้ลากจากตรงไหนของแถวก็ได้ และไปด้วยกันทั้งชุด ส่วนไฟล์ที่ยังไม่ได้เลือกให้ลากที่ไอคอนหรือชื่อ</p><p data-p="android">กดปุ่มคัดลอกหรือตัดในแถบด้านล่าง ไปที่ปลายทาง แล้วแตะ {{วาง}}</p>
<p>ถ้าปลายทางมีชื่อซ้ำ แอพจะถามก่อนว่าให้ {{ข้าม}} {{แทนที่}} หรือ {{เก็บไว้ทั้งคู่}}</p>
<h2>ลบและกู้คืน</h2><p data-p="windows">กด [[Del]] ไฟล์จะไปอยู่ในถังรีไซเคิลของ Windows กด [[Shift+Del]] คือลบถาวร</p><p data-p="windows">แฟลชไดรฟ์และไดรฟ์เครือข่ายไม่มีถังรีไซเคิล ไฟล์ที่ลบจากที่นั่นจะหายถาวร แอพจึงถามก่อนลบ</p><p data-p="mac">กด [[Del]] ไฟล์จะไปอยู่ในถังขยะของ Mac</p><p data-p="android">แตะรูปถังขยะในแถบด้านล่าง ไฟล์จะไปอยู่ใน {{ถังขยะ}} ของแอพ เปิดได้จากเมนูข้าง แล้วกดปุ่มกู้คืน พื้นที่จะว่างขึ้นเมื่อล้างถังขยะ</p>
<div class="warn"><b>ลบบน NAS หรือเซิร์ฟเวอร์คือลบถาวร</b>ที่นั่นไม่มีถังขยะให้กู้ แอพจะถามยืนยันก่อนทุกครั้ง</div>
<h2>พลาดแล้ว เลิกทำได้</h2><p><span data-p="windows mac">กด [[Ctrl+Z]] เพื่อย้อน และ [[Ctrl+Y]] เพื่อทำซ้ำ</span><span data-p="android">แตะ ⋮ มุมขวาบน แล้วเลือก {{เลิกทำ}} หรือ {{ทำซ้ำ}}</span> ย้อนได้ถึง 100 ขั้น จนกว่าจะปิดแอพ</p><ul><li>ในเครื่อง: เลิกทำได้ทั้งคัดลอก ย้าย ลบลงถังขยะ เปลี่ยนชื่อ และสร้างโฟลเดอร์</li><li>บนเซิร์ฟเวอร์: เลิกทำได้เฉพาะเปลี่ยนชื่อและสร้างโฟลเดอร์</li></ul>` },
en: { t: "Select, copy, move, delete", s: "The basics, with a way back if you slip", b: `
<h2>Select several files</h2><ul data-p="windows mac"><li>Hold [[Ctrl]] and click files one by one.</li><li>Click the first file, hold [[Shift]] and click the last to take everything between.</li><li>Press on an empty place and pull a rectangle. Every file it touches is selected. Hold [[Ctrl]] or [[Shift]] to add to what you already have.</li><li>[[Ctrl+A]] selects all, [[Esc]] clears the selection.</li></ul><ul data-p="android"><li>Press and hold the first file, then tap more.</li><li>{{Select all}} is in the bar at the bottom. Press × to clear the selection.</li></ul>
<h2>Copy and move</h2><p data-p="windows mac">Press [[Ctrl+C]] to copy or [[Ctrl+X]] to move, go to the destination and press [[Ctrl+V]].</p><p data-p="windows mac">Or drag with the mouse. Selected files move together from anywhere on their rows. Drag a file that is not selected by its icon or name.</p><p data-p="android">Press copy or cut in the bottom bar, go to the destination and tap {{Paste}}.</p>
<p>If a name already exists there, the app asks whether to {{Skip}}, {{Replace}} or {{Keep both}}.</p>
<h2>Delete and restore</h2><p data-p="windows">[[Del]] sends files to the Windows Recycle Bin. [[Shift+Del]] deletes for good.</p><p data-p="windows">Memory sticks and network drives have no Recycle Bin, so files deleted there are gone for good. The app asks first.</p><p data-p="mac">[[Del]] sends files to the Mac’s Trash.</p><p data-p="android">Tap the bin in the bottom bar. Files go to the app’s own {{Trash}}, which you open from the side menu to restore them. Space is freed when you empty it.</p>
<div class="warn"><b>Deleting on a NAS or server is permanent</b>There is no bin to restore from. The app always asks first.</div>
<h2>Undo</h2><p><span data-p="windows mac">Press [[Ctrl+Z]] to undo and [[Ctrl+Y]] to redo.</span><span data-p="android">Tap ⋮ at the top right and choose {{Undo}} or {{Redo}}.</span> You can go back 100 steps, until you close the app.</p><ul><li>On your device: copy, move, delete to the bin, rename and new folder can all be undone.</li><li>On a server: only rename and new folder can be undone.</li></ul>` } },

{ id: "two-panes", g: "daily", mood: "happy",
th: { t: "ใช้สองแผง", s: "เห็นต้นทางกับปลายทางพร้อมกัน ย้ายไฟล์ไม่หลง", b: `
<div data-demo="panes"></div>
<h2>เปิดสองแผงในแอพ</h2><p data-p="windows mac">กด [[Ctrl+D]] หรือปุ่ม {{สองแผง}} ด้านบน ลากเส้นแบ่งตรงกลางเพื่อปรับขนาด ดับเบิลคลิกเส้นเพื่อแบ่งครึ่งเท่ากัน</p><p data-p="android">แตะปุ่ม {{สองแผง}} ด้านบน แผงจะซ้อนบนล่าง ลากเส้นแบ่งตรงกลางเพื่อปรับขนาด</p>
<figure class="pic" data-shot="1-two-panes" data-alt="สองโฟลเดอร์เปิดพร้อมกัน แผงที่มีกรอบสีคือแผงที่กำลังใช้"></figure>
<h2>ส่งไฟล์ไปอีกแผง</h2><ul data-p="windows mac"><li>[[F5]] คัดลอก และ [[F6]] ย้าย ไฟล์ที่เลือกไว้</li><li>หรือลากไปวาง ถ้าอยู่ไดรฟ์เดียวกันแอพจะย้าย ถ้าคนละไดรฟ์หรือเป็นเซิร์ฟเวอร์จะคัดลอก</li><li data-p="windows">กด [[Ctrl]] ค้างขณะลากเพื่อคัดลอกเสมอ หรือ [[Shift]] เพื่อย้ายเสมอ</li><li data-p="mac">กด [[⌥]] ค้างขณะลากเพื่อคัดลอกเสมอ หรือ [[⌘]] เพื่อย้ายเสมอ</li><li data-p="mac">ถ้า F5 หรือ F6 ไม่ทำงาน ให้กด [[fn]] ค้างด้วย</li></ul><ul data-p="android"><li>แตะค้างที่ไฟล์แล้วลากไปอีกแผง จากนั้นเลือก {{คัดลอกมาที่นี่}} หรือ {{ย้ายมาที่นี่}}</li><li>หรือแตะ ⋮ ท้ายไฟล์ แล้วเลือก {{คัดลอกไปอีกแผง}} หรือ {{ย้ายไปอีกแผง}}</li></ul>
<div class="tip"><b>น้อง IngUn กระซิบ</b>วางบนโฟลเดอร์ในรายการ ไฟล์จะเข้าไปในโฟลเดอร์นั้นเลย ไม่ต้องเปิดก่อน</div>` },
en: { t: "Use two panes", s: "See where files come from and where they go", b: `
<div data-demo="panes"></div>
<h2>Open two panes in the app</h2><p data-p="windows mac">Press [[Ctrl+D]] or the {{Two panes}} button at the top. Drag the line in the middle to resize, or double-click it for equal halves.</p><p data-p="android">Tap {{Two panes}} at the top. The panes sit one above the other, and you can drag the line between them.</p>
<figure class="pic" data-shot="1-two-panes" data-alt="Two folders open at once. The active pane has a coloured frame"></figure>
<h2>Send files to the other pane</h2><ul data-p="windows mac"><li>[[F5]] copies and [[F6]] moves the selected files.</li><li>Or drag them. On the same drive the app moves them; to another drive or a server it copies.</li><li data-p="windows">Hold [[Ctrl]] while dragging to always copy, or [[Shift]] to always move.</li><li data-p="mac">Hold [[⌥]] while dragging to always copy, or [[⌘]] to always move.</li><li data-p="mac">If F5 or F6 does nothing, hold [[fn]] as well.</li></ul><ul data-p="android"><li>Press and hold a file, drag it to the other pane, then choose {{Copy here}} or {{Move here}}.</li><li>Or tap ⋮ beside the file and choose {{Copy to other pane}} or {{Move to other pane}}.</li></ul>
<div class="tip"><b>A tip from the IngUn cat</b>Drop files on a folder in the list and they go straight in. No need to open it first.</div>` } },

{ id: "search", g: "daily", mood: "look",
th: { t: "ค้นหาไฟล์", s: "จำชื่อได้แค่บางคำก็หาเจอ", b: `
<div data-demo="search"></div>
<h2>วิธีค้นหา</h2><p><span data-p="windows mac">กด [[Ctrl+F]] แล้วพิมพ์ ใช้ลูกศรขึ้นลงเลือก แล้วกด [[Enter]]</span><span data-p="android">แตะรูปแว่นขยายแล้วพิมพ์ จากนั้นแตะผลลัพธ์</span> แอพจะพาไปที่โฟลเดอร์ของไฟล์นั้น</p>
<ul><li>พิมพ์หลายคำ เว้นวรรค เช่น <code>รายงาน 2026</code> จะได้ไฟล์ที่มีครบทุกคำ</li><li><code>*.pdf</code> คือไฟล์ PDF ทั้งหมด</li><li><code>?</code> แทนตัวอักษรหนึ่งตัว เช่น <code>IMG_204?.jpg</code></li><li>เลือก {{ทุกที่}} เพื่อค้นทั้งเครื่อง หรือ {{โฟลเดอร์นี้}} เพื่อค้นเฉพาะที่เปิดอยู่</li></ul>
<div class="warn"><b>ค้นจากชื่อไฟล์ในเครื่องเท่านั้น</b>ยังไม่ค้นข้อความข้างในไฟล์ และไม่ค้นไฟล์บน NAS หรือเซิร์ฟเวอร์</div>
<p>ถ้าเห็นคำว่า “กำลังทำดัชนี” แปลว่าแอพกำลังจดชื่อไฟล์ครั้งแรก ผลลัพธ์จะเพิ่มขึ้นเรื่อยๆ</p>` },
en: { t: "Search", s: "Half a name is enough", b: `
<div data-demo="search"></div>
<h2>How to search</h2><p><span data-p="windows mac">Press [[Ctrl+F]] and type. Pick with the up and down arrows, then press [[Enter]].</span><span data-p="android">Tap the magnifying glass, type, then tap a result.</span> The app takes you to that file’s folder.</p>
<ul><li>Type several words, such as <code>report 2026</code>, to find names with all of them.</li><li><code>*.pdf</code> finds every PDF.</li><li><code>?</code> stands for one character, as in <code>IMG_204?.jpg</code>.</li><li>Choose {{Everywhere}} for the whole device or {{This folder}} for where you are.</li></ul>
<div class="warn"><b>It searches file names on this device only</b>Not the text inside files, and not files on a NAS or server.</div>
<p>“Indexing” means the app is noting down file names for the first time. More results will keep appearing.</p>` } },

{ id: "preview", g: "daily", mood: "look",
th: { t: "ดูตัวอย่างไฟล์", s: "แอบดูข้างในโดยไม่ต้องเปิดแอพอื่น", b: `
<h2>ดูด่วน</h2><p data-p="windows mac">เลือกไฟล์แล้วกด [[Space]] กดลูกศรเพื่อดูไฟล์ถัดไป กด [[Space]] อีกครั้งเพื่อปิด ใช้ล้อเมาส์ซูมภาพได้</p><p data-p="android">แตะค้างเพื่อเลือกไฟล์ แล้วแตะรูปดวงตาในแถบด้านล่าง ใช้สองนิ้วซูมภาพได้</p>
<figure class="pic" data-shot="3-preview" data-alt="ดูภาพในแอพได้ทันทีหลังเลือกไฟล์"></figure>
<div data-p="windows mac"><h2>แผงตัวอย่าง</h2><p>กด [[Alt+P]] เพื่อเปิดแผงด้านขวาค้างไว้ คลิกไฟล์ไหนก็เห็นไฟล์นั้น ลากเส้นข้างแผงเพื่อปรับความกว้าง ดับเบิลคลิกเส้นเพื่อกลับเป็นขนาดเดิม ถ้าหน้าต่างแคบเกินไปแผงจะซ่อนเอง ขยายหน้าต่างแล้วจะกลับมา</p></div>
<h2>อ่านเอกสาร</h2><p>อ่าน PDF และเอกสารสำนักงานได้เลย ไม่ต้องมี Office ในเครื่อง</p><figure class="pic" style="max-width:608px"><div class="fr"><img src="img/manual/preview-pdf.webp" width="608" height="564" loading="lazy" alt="ไฟล์ PDF เปิดในแผงตัวอย่าง มีปุ่มซูมและเลขหน้าด้านล่าง"></div><figcaption>PDF: เลื่อนดูทีละหน้า กด + หรือ − เพื่อซูม</figcaption></figure><figure class="pic" style="max-width:608px"><div class="fr"><img src="img/manual/preview-excel.webp" width="608" height="240" loading="lazy" alt="ไฟล์ Excel เปิดในแผงตัวอย่างเป็นตาราง มีปุ่มเลือกแผ่นงานด้านบน"></div><figcaption>Excel: กดชื่อแผ่นงานด้านบนเพื่อสลับ</figcaption></figure><div class="tip"><b>มีไว้อ่าน ไม่ได้มีไว้แก้</b>หน้าตาอาจต่างจากโปรแกรมต้นฉบับเล็กน้อย ถ้าจะแก้ไขให้เปิดไฟล์ตามปกติ</div>
<h2>ดูอะไรได้บ้าง</h2><ul><li>รูปภาพ เช่น JPG, PNG, GIF, WebP</li><li>PDF</li><li>Word (.docx), Excel (.xlsx) และ PowerPoint (.pptx)</li><li>OpenDocument (.odt, .ods, .odp), RTF และ CSV</li><li>Word รุ่นเก่า (.doc) จะเห็นเฉพาะข้อความ</li><li>ไฟล์ข้อความ</li><li>โฟลเดอร์ในเครื่อง จะบอกจำนวนไฟล์และขนาดรวม</li><li>ชนิดอื่น จะเห็นเป็นภาพย่อถ้าระบบของเครื่องมีให้</li></ul>` },
en: { t: "Preview files", s: "Peek inside without another app", b: `
<h2>Quick look</h2><p data-p="windows mac">Select a file and press [[Space]]. Arrow keys move to the next file, and [[Space]] closes it. Zoom pictures with the mouse wheel.</p><p data-p="android">Press and hold to select a file, then tap the eye in the bottom bar. Pinch to zoom pictures.</p>
<figure class="pic" data-shot="3-preview" data-alt="See a picture as soon as you select it"></figure>
<div data-p="windows mac"><h2>The preview pane</h2><p>Press [[Alt+P]] to keep a pane open on the right that shows whatever you click. Drag the line beside it to resize it, or double-click the line to go back to the usual size. It hides when the window is too narrow, and returns when you widen it.</p></div>
<h2>Read documents</h2><p>Read PDFs and office documents right here, with no office program installed.</p><figure class="pic" style="max-width:608px"><div class="fr"><img src="img/manual/preview-pdf.webp" width="608" height="564" loading="lazy" alt="A PDF open in the preview pane, with zoom buttons and the page number below"></div><figcaption>PDF: scroll through the pages, and zoom with + and −</figcaption></figure><figure class="pic" style="max-width:608px"><div class="fr"><img src="img/manual/preview-excel.webp" width="608" height="240" loading="lazy" alt="An Excel file shown as a table in the preview pane, with a button for each sheet above"></div><figcaption>Excel: press a sheet’s name at the top to switch</figcaption></figure><div class="tip"><b>For reading, not editing</b>Pages may look a little different from the original program. To make changes, open the file as usual.</div>
<h2>What you can see</h2><ul><li>Pictures such as JPG, PNG, GIF and WebP</li><li>PDF</li><li>Word (.docx), Excel (.xlsx) and PowerPoint (.pptx)</li><li>OpenDocument (.odt, .ods, .odp), RTF and CSV</li><li>Older Word files (.doc), as text only</li><li>Text files</li><li>Folders on your device, with their number of files and total size</li><li>Other types show a thumbnail when your system provides one</li></ul>` } },

{ id: "rename", g: "daily", mood: "wink",
th: { t: "เปลี่ยนชื่อหลายไฟล์", s: "จาก IMG_2041 เป็นชื่อที่อ่านรู้เรื่อง ทั้งชุดในครั้งเดียว", b: `
<div data-demo="rename"></div>
<h2>ทำในแอพ</h2><ol class="steps"><li>เลือกไฟล์ตั้งแต่สองไฟล์ขึ้นไป</li><li data-p="windows mac">กด [[F2]]</li><li data-p="android">แตะรูปดินสอในแถบด้านล่าง</li><li>ใส่ {{รูปแบบ}} ชื่อใหม่ ดูชื่อเก่ากับชื่อใหม่ที่แสดงคู่กัน</li><li>พอใจแล้วกด {{เปลี่ยนชื่อ}}</li></ol>
<figure class="pic" data-shot="4-batch-rename" data-alt="ชื่อเก่าอยู่ซ้าย ชื่อใหม่อยู่ขวา ยังไม่มีอะไรเปลี่ยนจนกว่าจะกดยืนยัน"></figure>
<h2>คำพิเศษในรูปแบบ</h2><div class="wide"><table><tr><th>พิมพ์</th><th>ได้</th></tr><tr><td><code>{name}</code> ชื่อเดิม</td><td>IMG_2041</td></tr><tr><td><code>{n}</code> เลขลำดับ</td><td>1, 2, 3</td></tr><tr><td><code>{nnn}</code> เลขลำดับสามหลัก</td><td>001, 002, 003</td></tr><tr><td><code>{date}</code> วันที่แก้ไขไฟล์</td><td>2026-12-05</td></tr></table></div>
<p>นามสกุลไฟล์ เช่น .jpg จะอยู่เหมือนเดิมเสมอ</p>
<h2>ค้นหาแล้วแทนที่</h2><p>อยากแก้แค่บางคำในชื่อ ใส่คำเดิมในช่อง {{ค้นหา}} และคำใหม่ในช่อง {{แทนที่ด้วย}} ส่วนปุ่ม aa กับ AA เปลี่ยนอักษรอังกฤษเป็นตัวเล็กหรือตัวใหญ่ทั้งหมด</p>
<div class="tip"><b>เปลี่ยนผิดไม่เป็นไร</b><span data-p="windows mac">กด [[Ctrl+Z]] ครั้งเดียว ชื่อเดิมกลับมาทั้งชุด</span><span data-p="android">แตะ ⋮ แล้วเลือก {{เลิกทำ}} ครั้งเดียว ชื่อเดิมกลับมาทั้งชุด</span></div>` },
en: { t: "Batch rename", s: "Turn IMG_2041 into names you can read, all at once", b: `
<div data-demo="rename"></div>
<h2>In the app</h2><ol class="steps"><li>Select two or more files.</li><li data-p="windows mac">Press [[F2]].</li><li data-p="android">Tap the pencil in the bottom bar.</li><li>Fill in a {{Pattern}} and compare the old and new names side by side.</li><li>When they look right, press {{Rename}}.</li></ol>
<figure class="pic" data-shot="4-batch-rename" data-alt="Old names on the left, new ones on the right. Nothing changes until you confirm"></figure>
<h2>Special words in the pattern</h2><div class="wide"><table><tr><th>Type</th><th>Get</th></tr><tr><td><code>{name}</code> the old name</td><td>IMG_2041</td></tr><tr><td><code>{n}</code> a number</td><td>1, 2, 3</td></tr><tr><td><code>{nnn}</code> a three-digit number</td><td>001, 002, 003</td></tr><tr><td><code>{date}</code> the file’s modified date</td><td>2026-12-05</td></tr></table></div>
<p>The extension, such as .jpg, always stays the same.</p>
<h2>Find and replace</h2><p>To change only part of the names, put the old word in {{Find}} and the new one in {{Replace with}}. The aa and AA buttons make everything lower or upper case.</p>
<div class="tip"><b>Not what you wanted?</b><span data-p="windows mac">Press [[Ctrl+Z]] once and all the old names return.</span><span data-p="android">Tap ⋮ and choose {{Undo}} once, and all the old names return.</span></div>` } },

{ id: "server", g: "send", mood: "open",
th: { t: "ต่อ NAS และเซิร์ฟเวอร์", s: "ตั้งค่าครั้งเดียว แล้วใช้เหมือนโฟลเดอร์ในเครื่อง", b: `
<h2>เพิ่มการเชื่อมต่อ</h2><ol class="steps"><li><span data-p="android">เปิดเมนูข้าง แล้ว</span>กด + ข้างคำว่า {{การเชื่อมต่อ}}</li><li>เลือกชนิด: {{SMB}} สำหรับ NAS และโฟลเดอร์แชร์ของ Windows หรือ {{FTP}} สำหรับเซิร์ฟเวอร์ FTP และ FTPS</li><li>ใส่ที่อยู่ เช่น <code>192.168.1.10</code> ชื่อผู้ใช้ และรหัสผ่าน</li><li>กด {{เชื่อมต่อ}} ถ้าผ่านแล้วจะเปิดให้ทันที และเก็บไว้ในแถบข้าง</li></ol>
<figure class="pic" data-shot="5-server" data-alt="ไฟล์ในเครื่องอยู่แผงหนึ่ง NAS อยู่อีกแผงหนึ่ง"></figure>
<p>รหัสผ่านถูกเก็บแบบเข้ารหัสในอุปกรณ์ของคุณ แก้ไขหรือนำการเชื่อมต่อออกได้จากปุ่ม ⋯ ข้างชื่อ</p>
<h2>ตัวเลือกเพิ่มเติม</h2><ul><li>{{พอร์ต}} เปลี่ยนได้ถ้าเซิร์ฟเวอร์ไม่ได้ใช้ค่าปกติ</li><li>{{การเข้ารหัส}} ของ FTP เลือก TLS เพื่อใช้ FTPS</li><li>{{อนุญาตเซิร์ฟเวอร์รุ่นเก่าที่ปลอดภัยน้อยกว่า (SMB 1, ไม่มีลายเซ็น)}} ติ๊กเฉพาะเมื่อ NAS เก่ามากจนต่อแบบปกติไม่ได้ และใช้ในเครือข่ายที่ไว้ใจได้เท่านั้น</li><li>{{พร็อกซี}} แบบ SOCKS5 หรือ HTTP ตั้งแยกแต่ละแห่งได้</li><li>{{อะแดปเตอร์เครือข่าย / VPN}} เลือกให้วิ่งผ่าน VPN ที่ต่อไว้แล้ว ตัวแอพไม่มีบริการ VPN ในตัว</li></ul>
<div class="warn"><b>NAS ที่บังคับ SMB 3 จะต่อไม่ได้</b>แอพรองรับถึง SMB 2.1 <span data-p="windows">บน Windows ให้พิมพ์ <code>\\\\ชื่อเครื่อง\\โฟลเดอร์</code> ในช่องเส้นทางแทน</span><span data-p="mac android">ให้ปรับ NAS ให้ยอมรับ SMB 2 หรือใช้ FTPS แทน</span></div>` },
en: { t: "NAS and servers", s: "Set it up once, then use it like a folder", b: `
<h2>Add a connection</h2><ol class="steps"><li><span data-p="android">Open the side menu and press</span><span data-p="windows mac">Press</span> + beside {{Connections}}.</li><li>Pick a type: {{SMB}} for a NAS or a Windows shared folder, {{FTP}} for FTP and FTPS servers.</li><li>Enter the address, such as <code>192.168.1.10</code>, your user name and password.</li><li>Press {{Connect}}. If it works, the server opens and stays in the sidebar.</li></ol>
<figure class="pic" data-shot="5-server" data-alt="Your files in one pane, the NAS in the other"></figure>
<p>Passwords are stored encrypted on your device. Edit or remove a connection with the ⋯ button beside its name.</p>
<h2>More options</h2><ul><li>{{Port}}, if the server does not use the usual one</li><li>{{Encryption}} for FTP: choose TLS to use FTPS</li><li>{{Allow old, less safe servers (SMB 1, no signatures)}}: tick this only for a very old NAS that will not connect otherwise, and only on a network you trust</li><li>{{Proxy}}: SOCKS5 or HTTP, set per connection</li><li>{{Network adapter / VPN}}: go through a VPN you are already connected to. The app has no VPN service of its own</li></ul>
<div class="warn"><b>A NAS that insists on SMB 3 will not connect</b>The app supports up to SMB 2.1. <span data-p="windows">On Windows, type <code>\\\\server\\share</code> in the path bar instead.</span><span data-p="mac android">Let the NAS accept SMB 2, or use FTPS.</span></div>` } },

{ id: "ip", g: "send", mood: "happy",
th: { t: "ส่งตรงด้วยโอนผ่าน IP", s: "ส่งจากคอมไปมือถือ หรือกลับกัน ในเครือข่ายเดียวกัน", b: `
<h2>เครื่องที่มีไฟล์</h2><ol class="steps"><li><span data-p="android">เปิดเมนูข้าง แล้วแตะ</span><span data-p="windows mac">กด</span> {{โอนผ่าน IP}}</li><li>เลือกโฟลเดอร์ที่จะแชร์ ปกติอีกเครื่องจะดาวน์โหลดได้อย่างเดียว ถ้าอยากให้ส่งไฟล์กลับมาหรือแก้ไฟล์ได้ ให้ปิด {{ให้ดาวน์โหลดอย่างเดียว}}</li><li>กด {{เริ่มแชร์}} จะเห็นรหัสจับคู่ 16 ตัว แบ่งเป็นกลุ่มละ 4 และที่อยู่</li></ol>
<h2>เครื่องที่จะรับ</h2><ol class="steps"><li>เปิดหน้า {{โอนผ่าน IP}} เหมือนกัน แล้วเลือกเครื่องแรกจาก {{อุปกรณ์ใกล้เคียง}}</li><li>ใส่รหัสจับคู่ จะเว้นวรรคหรือไม่ก็ได้ แล้วกด {{เชื่อมต่อ}}</li><li>โฟลเดอร์ที่แชร์จะเปิดขึ้นมา คัดลอกไฟล์ได้เหมือนโฟลเดอร์ปกติ</li></ol>
<p>ถ้าไม่เห็นเครื่องในรายการ กด {{เชื่อมต่อ}} แล้วพิมพ์ที่อยู่กับพอร์ตเอง</p><p>ส่งเสร็จแล้วกด {{หยุดแชร์}} ที่เครื่องแรก</p>
<div class="warn"><b>ทั้งสองเครื่องต้องใช้รุ่น 1.2.0 ขึ้นไป</b>ไฟล์ถูกเข้ารหัสระหว่างส่ง ถ้าเครื่องใดเป็นรุ่นเก่ากว่านี้จะต่อกันไม่ได้ ให้อัปเดตก่อน และบอกรหัสจับคู่เฉพาะคนที่คุณไว้ใจ</div>` },
en: { t: "IP Transfer", s: "Computer to phone or back, on the same network", b: `
<h2>On the device with the files</h2><ol class="steps"><li><span data-p="android">Open the side menu and tap</span><span data-p="windows mac">Press</span> {{IP Transfer}}.</li><li>Choose the folder to share. The other device can only download, unless you turn off {{Download only}} to let it add and change files.</li><li>Press {{Start sharing}} to see an address and a 16-character pairing code, in groups of four.</li></ol>
<h2>On the device receiving them</h2><ol class="steps"><li>Open {{IP Transfer}} there too, and choose the first device under {{Nearby devices}}.</li><li>Enter the pairing code, with or without the spaces, and press {{Connect}}.</li><li>The shared folder opens. Copy files as in any folder.</li></ol>
<p>If the device is not listed, press {{Connect}} and type its address and port.</p><p>When you are done, press {{Stop sharing}} on the first device.</p>
<div class="warn"><b>Both devices need version 1.2.0 or newer</b>Files are encrypted on the way. An older version on either device will not connect, so update it first. Give the pairing code only to people you trust.</div>` } },

{ id: "share", g: "send", mood: "wink",
th: { t: "แชร์ไป Line, Telegram และอีเมล", s: "เลือกไฟล์ กดปุ่มเดียว แล้วส่งให้เพื่อนได้เลย", b: `
<h2>ปุ่มแชร์อยู่ตรงไหน</h2><ul data-p="windows mac"><li>ใต้ภาพในแผงตัวอย่าง และใต้หน้าต่างดูด่วน</li><li>ในเมนูคลิกขวาของไฟล์</li></ul><ul data-p="android"><li>แตะค้างเพื่อเลือกไฟล์ แล้วแตะปุ่ม {{แชร์}} ในแถบด้านล่าง</li><li>หรือแตะ ⋮ ท้ายชื่อไฟล์</li></ul>

<figure class="pic" data-p="windows mac" style="max-width:496px"><div class="fr"><img src="img/manual/share-windows.webp" width="496" height="604" loading="lazy" alt="แผงตัวอย่างที่มีปุ่มแชร์หกปุ่มอยู่ด้านล่าง"></div><figcaption>ปุ่มแชร์อยู่ใต้ข้อมูลไฟล์</figcaption></figure><figure class="pic ph" data-p="android"><div class="fr"><img src="img/manual/share-android.webp" width="1080" height="1110" loading="lazy" alt="ปุ่มแชร์หกปุ่มที่ด้านล่างของจอมือถือ"></div><figcaption>แตะแชร์แล้วเลือกปลายทาง</figcaption></figure>
<h2>แต่ละปุ่มทำอะไร</h2><ul><li>{{Line}} เปิดแอพ Line พร้อมไฟล์</li><li>{{Telegram}} ส่งด้วยแอพ Telegram หรือส่งตรงถึงแชทที่บันทึกไว้</li><li>{{อีเมล}} แนบไฟล์ไปกับอีเมล</li><li>{{แอพอื่น}} เปิดหน้าต่างแชร์ของเครื่อง</li><li>{{คัดลอก}} คัดลอกไฟล์ไว้ไปวางที่อื่น</li><li>{{บีบอัด}} รวมเป็นไฟล์ ZIP วางไว้ข้างไฟล์เดิม</li></ul>
<p>เลือกหลายไฟล์พร้อมกันได้ โฟลเดอร์จะถูกบีบอัดเป็น ZIP ให้ก่อนส่ง ส่วนไฟล์บนเซิร์ฟเวอร์แอพจะดึงมาให้ก่อน</p>
<h2>ส่งไป Line</h2><ol class="steps"><li>กด {{Line}} แอพ Line จะเปิดขึ้นมา</li><li data-p="windows mac">เลือกแชท แล้วกด [[Ctrl+V]] เพื่อวางไฟล์</li><li data-p="android">เลือกแชทที่จะส่ง</li></ol><p>ไฟล์ส่งจากบัญชี Line ของคุณเอง</p>
<h2>ส่งไป Telegram</h2><p>วิธีง่ายที่สุดคือกด {{Telegram}} แล้วเลือก {{แอพ Telegram}} จากนั้นเลือกแชท<span data-p="windows mac"> ถ้าแอพบอกให้วาง ให้กด [[Ctrl+V]]</span></p>
<p>ถ้าส่งถึงคนเดิมบ่อยๆ บันทึกแชทไว้ได้ ครั้งต่อไปกด {{ส่ง}} ครั้งเดียวจบ โดยส่งผ่านบอทของคุณเอง ตั้งค่าครั้งแรกแบบนี้</p>
<ol class="steps"><li>กด {{เชื่อมต่อแชท}} แล้วกด {{BotFather}}</li><li>ส่งคำว่า <code>/newbot</code> ให้ BotFather แล้วตอบคำถามจนได้โทเค็น</li><li>นำโทเค็นมาวางในแอพ แล้วกด {{เชื่อมต่อ}}</li><li>กด {{เปิดบอท}} แล้วกด Start ด้วยบัญชีที่จะรับไฟล์ ถ้าเป็นเพื่อน ให้ส่งลิงก์จาก {{คัดลอกลิงก์}} ไปให้กด ถ้าเป็นกลุ่ม ใช้ {{เพิ่มในกลุ่ม}}</li></ol>
<div class="warn"><b>โทเค็นเหมือนกุญแจ อย่าให้ใคร</b>Telegram และคนที่มีโทเค็นเปิดอ่านไฟล์ที่ส่งผ่านบอทได้ เอกสารลับจึงไม่ควรส่งทางนี้ และส่งได้ไฟล์ละไม่เกิน 50 MB</div>
<h2>ส่งทางอีเมล</h2><p data-p="windows">ถ้าใช้ Outlook หรือแอพเมลอื่นอยู่แล้ว เลือก {{แอพเมลในเครื่องนี้}} ในช่อง {{จาก}} แล้วกด {{เปิดแอพเมล}} หน้าต่างแชร์ของ Windows จะขึ้นมาให้เลือกแอพเมล</p><p data-p="mac android">ถ้าใช้ Outlook, Gmail หรือแอพเมลอื่นอยู่แล้ว เลือก {{แอพเมลในเครื่องนี้}} ในช่อง {{จาก}} แล้วกด {{เปิดแอพเมล}} ไฟล์จะแนบไปให้</p>
<p>หรือกด {{เพิ่มบัญชีอีเมล}} เพื่อส่งจากแอพนี้ได้เลย</p><ul><li><b>Gmail</b> ใช้รหัสผ่านปกติไม่ได้ ให้เปิดการยืนยันแบบ 2 ขั้นตอนในบัญชี Google แล้วกด {{สร้างรหัสผ่านสำหรับแอป}} และนำรหัสนั้นมาวาง ส่งได้ครั้งละไม่เกิน 25 MB</li><li><b>เมลองค์กร</b> เลือก {{องค์กร / อื่นๆ}} แล้วใส่เซิร์ฟเวอร์ขาออก (SMTP) ถ้าไม่รู้ ถามฝ่ายไอทีได้</li><li><b>Outlook</b> ไม่ให้แอพอื่นเข้าสู่ระบบด้วยรหัสผ่าน ให้ส่งผ่านแอพเมลในเครื่องแทน</li></ul>
<h2>บัญชีที่บันทึกไว้</h2><p>โทเค็นและรหัสผ่านถูกเข้ารหัสด้วยระบบของเครื่อง และเก็บอยู่ในอุปกรณ์นี้ ดูหรือลบได้ที่ {{การตั้งค่า}} หัวข้อ {{บัญชีสำหรับแชร์}}</p>` },
en: { t: "Share to Line, Telegram and email", s: "Pick a file, press one button, send it to a friend", b: `
<h2>Where the buttons are</h2><ul data-p="windows mac"><li>Under the picture in the preview pane, and at the bottom of quick look</li><li>In the menu when you right-click a file</li></ul><ul data-p="android"><li>Press and hold to select a file, then tap {{Share}} in the bottom bar.</li><li>Or tap ⋮ beside the file.</li></ul>

<figure class="pic" data-p="windows mac" style="max-width:496px"><div class="fr"><img src="img/manual/share-windows.webp" width="496" height="604" loading="lazy" alt="The preview pane with six sharing buttons at the bottom"></div><figcaption>The sharing buttons sit below the file’s details</figcaption></figure><figure class="pic ph" data-p="android"><div class="fr"><img src="img/manual/share-android.webp" width="1080" height="1110" loading="lazy" alt="Six sharing buttons at the bottom of a phone screen, in Thai"></div><figcaption>Tap Share, then choose where to send</figcaption></figure>
<h2>What each button does</h2><ul><li>{{Line}} opens the Line app with your files</li><li>{{Telegram}} sends with the Telegram app, or straight to a saved chat</li><li>{{Email}} attaches the files to an email</li><li>{{Other apps}} opens your device’s own share window</li><li>{{Copy}} copies the files, to paste elsewhere</li><li>{{Compress}} makes a ZIP next to the original files</li></ul>
<p>You can share several files at once. Folders are packed into a ZIP first, and files on a server are fetched first.</p>
<h2>Send to Line</h2><ol class="steps"><li>Press {{Line}}. The Line app opens.</li><li data-p="windows mac">Choose a chat and press [[Ctrl+V]] to paste the files.</li><li data-p="android">Choose the chat to send to.</li></ol><p>The files are sent from your own Line account.</p>
<h2>Send to Telegram</h2><p>The easiest way: press {{Telegram}}, choose {{Telegram app}}, then pick a chat.<span data-p="windows mac"> If the app asks you to paste, press [[Ctrl+V]].</span></p>
<p>If you often send to the same person, save the chat. After that, one press of {{Send}} is enough. The files go through a bot of your own, which you set up once:</p>
<ol class="steps"><li>Press {{Connect a chat}}, then {{BotFather}}.</li><li>Send <code>/newbot</code> to BotFather and answer its questions until it gives you a token.</li><li>Paste the token into the app and press {{Connect}}.</li><li>Press {{Open the bot}}, then Start, with the account that should receive the files. For a friend, send them the link from {{Copy link}}. For a group, use {{Add to a group}}.</li></ol>
<div class="warn"><b>A token is a key, so keep it to yourself</b>Telegram, and anyone who has the token, can read files sent through the bot. Do not send confidential documents this way. The limit is 50 MB per file.</div>
<h2>Send by email</h2><p data-p="windows">Already using Outlook or another mail app? Choose {{Mail app on this device}} under {{From}} and press {{Open mail app}}. The Windows share window opens, where you pick your mail app.</p><p data-p="mac android">Already using Outlook, Gmail or another mail app? Choose {{Mail app on this device}} under {{From}} and press {{Open mail app}}. The files are attached for you.</p>
<p>Or press {{Add an email account}} to send straight from this app.</p><ul><li><b>Gmail</b> does not take your usual password. Turn on 2-Step Verification in your Google account, press {{Create an app password}} and paste that password in. The limit is 25 MB per email.</li><li><b>Work mail</b>: choose {{Work / other}} and enter the outgoing server (SMTP). Your IT team can tell you what it is.</li><li><b>Outlook</b> does not let other apps sign in with a password. Send through the mail app on your device instead.</li></ul>
<h2>Saved accounts</h2><p>Tokens and passwords are encrypted by your system and kept on this device. See or remove them in {{Settings}}, under {{Sharing accounts}}.</p>` } },

{ id: "transfers", g: "send", mood: "sleep",
th: { t: "ดูงานที่กำลังโอน", s: "ส่งไฟล์เยอะแค่ไหนก็ทำอย่างอื่นรอได้", b: `
<h2>ดูความคืบหน้า</h2><p>แถบด้านล่างบอกว่าไปถึงไหนแล้ว กดที่แถบ หรือปุ่มลูกศรขึ้นลงด้านบน เพื่อดูทุกงานพร้อมความเร็วและเวลาที่เหลือ</p>
<figure class="pic" data-shot="6-transfer" data-alt="หยุดชั่วคราว ทำต่อ หรือยกเลิกแต่ละงานได้"></figure>
<ul><li>ทำงานพร้อมกันได้สองงาน ที่เหลือจะรอคิวให้เอง</li><li>{{หยุดชั่วคราว}} แล้ว {{ทำต่อ}} เมื่อไรก็ได้ ตราบที่ยังเปิดแอพอยู่</li><li>{{ล้างรายการที่เสร็จ}} แค่เก็บรายการให้โล่ง ไฟล์ไม่หายไปไหน</li></ul>
<h2>ถ้าเน็ตหลุดกลางทาง</h2><p>FTP และโอนผ่าน IP จะส่งต่อจากจุดเดิม ส่วน SMB จะเริ่มไฟล์ที่ค้างอยู่ใหม่ ไฟล์ที่ยังส่งไม่ครบใช้ชื่อชั่วคราว จึงไม่ปนกับไฟล์ที่สมบูรณ์แล้ว</p>` },
en: { t: "Follow your transfers", s: "Send as much as you like and carry on working", b: `
<h2>See the progress</h2><p>The bar at the bottom shows how far along you are. Press it, or the up-and-down arrows at the top, to see every job with its speed and time left.</p>
<figure class="pic" data-shot="6-transfer" data-alt="Pause, resume or cancel each job"></figure>
<ul><li>Two jobs run at once. The rest wait their turn.</li><li>{{Pause}} and {{Resume}} whenever you like while the app is open.</li><li>{{Clear finished}} only tidies the list. Your files stay where they are.</li></ul>
<h2>If the connection drops</h2><p>FTP and IP Transfer carry on where they stopped. SMB starts the unfinished file again. Unfinished files use a temporary name, so they never mix with complete ones.</p>` } },

{ id: "settings", g: "help", mood: "wink",
th: { t: "ปรับให้ถนัดตา", s: "โทนสี ตัวอักษร ภาษา และความปลอดภัย", b: `
<h2>เปิดการตั้งค่า</h2><p><span data-p="windows">กด {{การตั้งค่า}} ล่างสุดของแถบข้าง</span><span data-p="mac">กด {{การตั้งค่า}} ล่างสุดของแถบข้าง หรือกด [[⌘,]]</span><span data-p="android">เปิดเมนูข้าง แล้วแตะ {{การตั้งค่า}} ล่างสุด</span></p>
<figure class="pic" data-shot="7-settings" data-alt="ทุกอย่างเปลี่ยนทันทีที่กด ไม่ต้องบันทึก"></figure>
<ul><li>{{ธีม}} สว่าง มืด หรือตามระบบของเครื่อง</li><li>{{ขนาดตัวอักษร}} ตั้งแต่ 80 ถึง 160 เปอร์เซ็นต์</li><li>{{ตัวหนา}} สำหรับคนที่อยากอ่านชัดขึ้น</li><li>{{ภาษา}} มี 12 ภาษา หรือให้ตามภาษาของเครื่อง</li><li data-p="windows mac">{{ให้ระบบตรวจไฟล์จากเครื่องอื่นก่อนเปิด}} เปิดไว้ตั้งแต่แรก <span data-p="windows">Windows</span><span data-p="mac">macOS</span> จะตรวจไฟล์ที่มาจากเซิร์ฟเวอร์หรืออุปกรณ์อื่น และอาจถามก่อนเปิด แนะนำให้เปิดไว้</li><li>{{บัญชีสำหรับแชร์}} เพิ่มหรือลบแชท Telegram และบัญชีอีเมลที่ใช้ <a href="#share">แชร์ไฟล์</a></li></ul>
<div class="tip" data-p="windows mac"><b>น้อง IngUn กระซิบ</b>กด [[Ctrl++]] หรือ [[Ctrl+-]] เพื่อปรับขนาดตัวอักษรได้ทันที กด [[Ctrl+0]] เพื่อกลับเป็นปกติ</div>` },
en: { t: "Make it yours", s: "Colours, text, language and safety", b: `
<h2>Open the settings</h2><p><span data-p="windows">Press {{Settings}} at the bottom of the sidebar.</span><span data-p="mac">Press {{Settings}} at the bottom of the sidebar, or [[⌘,]].</span><span data-p="android">Open the side menu and tap {{Settings}} at the bottom.</span></p>
<figure class="pic" data-shot="7-settings" data-alt="Changes apply at once, with nothing to save"></figure>
<ul><li>{{Theme}}: light, dark or the same as your system</li><li>{{Text size}}: from 80 to 160 percent</li><li>{{Bold text}}, for easier reading</li><li>{{Language}}: 12 to choose from, or follow your device</li><li data-p="windows mac">{{Have the system check files from other devices before opening them}}: on from the start. <span data-p="windows">Windows</span><span data-p="mac">macOS</span> checks files that came from a server or another device, and may ask before opening them. Best left on</li><li>{{Sharing accounts}}: add or remove the Telegram chats and email accounts used to <a href="#share">share files</a></li></ul>
<div class="tip" data-p="windows mac"><b>A tip from the IngUn cat</b>[[Ctrl++]] and [[Ctrl+-]] change the text size at once, and [[Ctrl+0]] puts it back.</div>` } },

{ id: "keys", g: "help", mood: "happy",
th: { t: "ปุ่มลัด", s: "จำแค่สามปุ่มที่ใช้บ่อยก่อนก็พอ", b: `
<div data-p="windows mac"><div data-demo="quiz"></div></div><h2 data-p="windows mac">ปุ่มทั้งหมด</h2><div data-keys data-p="windows mac"></div>
<div class="tip" data-p="android"><b>บทนี้สำหรับคอมพิวเตอร์</b>บนมือถือใช้ปุ่มบนหน้าจอแทน เลือก Windows หรือ Mac ด้านบนถ้าอยากดูปุ่มลัด</div>` },
en: { t: "Keyboard shortcuts", s: "Start with the three you would use most", b: `
<div data-p="windows mac"><div data-demo="quiz"></div></div><h2 data-p="windows mac">All shortcuts</h2><div data-keys data-p="windows mac"></div>
<div class="tip" data-p="android"><b>This page is for computers</b>On a phone, use the buttons on screen. Choose Windows or Mac above to see the shortcuts.</div>` } },

{ id: "help", g: "help", mood: "wow",
th: { t: "ถามบ่อยและแก้ปัญหา", s: "ติดตรงไหน ลองดูตรงนี้ก่อน", b: `
<h2>ไฟล์และโฟลเดอร์</h2>
<details data-p="android"><summary>เปิดแอพแล้วไม่เห็นไฟล์</summary><div><p>แอพยังไม่ได้รับสิทธิ์ แตะ {{อนุญาตการเข้าถึง}} แล้วเปิดสิทธิ์จัดการไฟล์ทั้งหมดในหน้าตั้งค่าของเครื่อง</p></div></details>
<details data-p="mac"><summary>เปิดบางโฟลเดอร์ไม่ได้</summary><div><p>macOS จะถามก่อนให้แอพอ่านเดสก์ท็อป เอกสาร ดาวน์โหลด หรือไดรฟ์อื่น ถ้าเคยกดไม่อนุญาต ไปที่ {{System Settings}} เลือก {{Privacy &amp; Security}} แล้วเปิด {{Full Disk Access}} ให้ IngUn Explorer</p></div></details>
<details><summary>ลบไฟล์ผิด</summary><div><p><span data-p="windows mac">กด [[Ctrl+Z]]</span><span data-p="android">แตะ ⋮ แล้วเลือก {{เลิกทำ}}</span> ถ้าปิดแอพไปแล้ว ให้กู้จาก<span data-p="windows">ถังรีไซเคิลของ Windows</span><span data-p="mac">ถังขยะของ Mac</span><span data-p="android"> {{ถังขยะ}} ในเมนูข้าง</span> แต่ไฟล์ที่ลบบนเซิร์ฟเวอร์หรือสั่งลบถาวรจะกู้ไม่ได้</p></div></details>
<details><summary>ค้นหาไม่เจอ ทั้งที่มีไฟล์</summary><div><p>ดูว่าเลือก {{ทุกที่}} อยู่หรือไม่ และรอให้คำว่า “กำลังทำดัชนี” หายไป ไฟล์บนเซิร์ฟเวอร์จะไม่อยู่ในผลค้นหา</p></div></details>
<h2>การเชื่อมต่อ</h2>
<details><summary>ต่อ NAS ไม่ได้</summary><div><ul><li>ตรวจว่าอยู่เครือข่ายเดียวกัน และที่อยู่ถูกต้อง</li><li>ลองชื่อผู้ใช้กับรหัสผ่านเดียวกันจากเครื่องอื่น</li><li>ถ้า NAS เก่ามาก ลองติ๊กช่องอนุญาตเซิร์ฟเวอร์รุ่นเก่า ในหน้าแก้ไขการเชื่อมต่อ</li><li>ถ้า NAS บังคับ SMB 3 แอพจะต่อไม่ได้ อ่านทางออกใน <a href="#server">ต่อ NAS และเซิร์ฟเวอร์</a></li></ul></div></details>
<details><summary>โอนผ่าน IP แล้วไม่เห็นหรือต่ออีกเครื่องไม่ได้</summary><div><ul><li>เปิดแอพและกดเริ่มแชร์ค้างไว้ที่เครื่องแรก</li><li>อัปเดตแอพเป็นรุ่น 1.2.0 ขึ้นไปทั้งสองเครื่อง</li><li>ให้ทั้งสองเครื่องอยู่ Wi-Fi เดียวกัน Wi-Fi สำหรับแขกมักกันไม่ให้เครื่องเห็นกัน</li><li>ถ้าไฟร์วอลล์ถาม ให้อนุญาตบนเครือข่ายส่วนตัว</li><li>ยังไม่เจอ ให้พิมพ์ที่อยู่กับพอร์ตเอง</li></ul></div></details>
<details><summary>แชร์ไป Line หรือ Telegram ไม่ได้</summary><div><ul><li>ต้องติดตั้งแอพนั้นและเข้าสู่ระบบในเครื่องนี้ก่อน</li><li data-p="windows mac">ถ้าแอพเปิดขึ้นมาเฉยๆ แปลว่าไฟล์ถูกคัดลอกไว้แล้ว เลือกแชทแล้วกด [[Ctrl+V]]</li><li>ส่งผ่านบอทได้ไฟล์ละไม่เกิน 50 MB ไฟล์ใหญ่กว่านั้นให้เลือก {{แอพ Telegram}}</li></ul></div></details>
<details><summary>เพิ่มบัญชี Gmail แล้วรหัสผ่านไม่ผ่าน</summary><div><p>Gmail ไม่รับรหัสผ่านปกติจากแอพอื่น ต้องใช้รหัสผ่านสำหรับแอป อ่านวิธีใน <a href="#share">แชร์ไป Line, Telegram และอีเมล</a></p></div></details>
<details><summary>FTPS ค้างตอนจบนิดหน่อย</summary><div><p>เซิร์ฟเวอร์บางตัวรอข้อความปิดท้าย แอพจึงเทียบขนาดไฟล์ให้แน่ใจก่อน อาจใช้เวลาเพิ่มไม่กี่วินาที</p></div></details>
<h2>ยังแก้ไม่ได้</h2><p>แจ้งปัญหาได้ที่ <a href="https://github.com/erkawit/ingun-explorer/issues">GitHub</a> บอกรุ่นของแอพ อุปกรณ์ที่ใช้ และสิ่งที่ทำก่อนเกิดปัญหา อย่าใส่รหัสผ่านหรือข้อมูลส่วนตัว เพราะทุกคนอ่านได้</p>` },
en: { t: "Questions and fixes", s: "Stuck? Look here first", b: `
<h2>Files and folders</h2>
<details data-p="android"><summary>I see no files in the app</summary><div><p>The app does not have access yet. Tap {{Allow access}} and turn on access to all files in your phone’s settings.</p></div></details>
<details data-p="mac"><summary>Some folders will not open</summary><div><p>macOS asks before the app may read Desktop, Documents, Downloads or other drives. If you said no, open {{System Settings}}, choose {{Privacy &amp; Security}} and turn on {{Full Disk Access}} for IngUn Explorer.</p></div></details>
<details><summary>I deleted the wrong file</summary><div><p><span data-p="windows mac">Press [[Ctrl+Z]].</span><span data-p="android">Tap ⋮ and choose {{Undo}}.</span> If you have closed the app since, restore it from <span data-p="windows">the Windows Recycle Bin</span><span data-p="mac">the Mac’s Trash</span><span data-p="android">{{Trash}} in the side menu</span>. Files deleted on a server, or deleted permanently, cannot be restored.</p></div></details>
<details><summary>Search misses a file I know is there</summary><div><p>Check that {{Everywhere}} is selected, and wait for “Indexing” to finish. Files on servers are not searched.</p></div></details>
<h2>Connections</h2>
<details><summary>My NAS will not connect</summary><div><ul><li>Check that you are on the same network and the address is right.</li><li>Try the same user name and password from another device.</li><li>For a very old NAS, edit the connection and try the box that allows old servers.</li><li>If the NAS insists on SMB 3, see <a href="#server">NAS and servers</a> for a way round it.</li></ul></div></details>
<details><summary>IP Transfer does not show or reach the other device</summary><div><ul><li>Keep the app open and sharing on the first device.</li><li>Update the app to 1.2.0 or newer on both.</li><li>Put both on the same Wi-Fi. Guest networks often hide devices from each other.</li><li>If a firewall asks, allow private networks.</li><li>Still nothing? Type the address and port yourself.</li></ul></div></details>
<details><summary>I cannot share to Line or Telegram</summary><div><ul><li>The app has to be installed and signed in on this device.</li><li data-p="windows mac">If the app simply opens, your files are already copied. Choose a chat and press [[Ctrl+V]].</li><li>A bot can send up to 50 MB per file. For larger ones choose {{Telegram app}}.</li></ul></div></details>
<details><summary>Gmail refuses my password</summary><div><p>Gmail does not take your usual password from other apps. It needs an app password: see <a href="#share">Share to Line, Telegram and email</a>.</p></div></details>
<details><summary>FTPS pauses at the end</summary><div><p>Some servers wait for a closing message, so the app compares file sizes to be sure. It can add a few seconds.</p></div></details>
<h2>Still stuck?</h2><p>Report it on <a href="https://github.com/erkawit/ingun-explorer/issues">GitHub</a> with your app version, your device and what you did just before. Leave out passwords and personal details, because anyone can read it.</p>` } }
]};
window.MANUAL.TOUR.mac = window.MANUAL.TOUR.windows;
}
