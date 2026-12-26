import '../state.dart';

/// Text of the menu for IngUn Compress, in the current language; see [tr].
String tc(String key) => compressStrings[app.lang]?[key] ?? compressStrings['en']![key] ?? key;

const compressStrings = <String, Map<String, String>>{
  'en': {
    'compress': "Compress…",
    'extract': "Extract…",
    'open': "Open in IngUn Compress",
    'tooMany': "Too many files for one go. Put them in one folder and choose that.",
  },
  'th': {
    'compress': "บีบอัดไฟล์…",
    'extract': "แตกไฟล์…",
    'open': "เปิดใน IngUn Compress",
    'tooMany': "เลือกไฟล์มากเกินไปสำหรับครั้งเดียว ให้รวมไว้ในโฟลเดอร์เดียวแล้วเลือกโฟลเดอร์นั้น",
  },
  'zh': {
    'compress': "压缩…",
    'extract': "解压…",
    'open': "在 IngUn Compress 中打开",
    'tooMany': "一次选择的文件太多。请将它们放入一个文件夹，再选择该文件夹。",
  },
  'ja': {
    'compress': "圧縮…",
    'extract': "解凍…",
    'open': "IngUn Compress で開く",
    'tooMany': "一度に渡せるファイル数を超えています。1 つのフォルダーにまとめて、そのフォルダーを選んでください。",
  },
  'ko': {
    'compress': "압축…",
    'extract': "압축 풀기…",
    'open': "IngUn Compress에서 열기",
    'tooMany': "한 번에 보내기에는 파일이 너무 많습니다. 한 폴더에 모은 뒤 그 폴더를 선택하세요.",
  },
  'vi': {
    'compress': "Nén…",
    'extract': "Giải nén…",
    'open': "Mở trong IngUn Compress",
    'tooMany': "Quá nhiều tệp cho một lần. Hãy đặt chúng vào một thư mục rồi chọn thư mục đó.",
  },
  'id': {
    'compress': "Kompres…",
    'extract': "Ekstrak…",
    'open': "Buka di IngUn Compress",
    'tooMany': "Terlalu banyak file untuk sekali kirim. Masukkan ke satu folder, lalu pilih folder itu.",
  },
  'de': {
    'compress': "Packen…",
    'extract': "Entpacken…",
    'open': "In IngUn Compress öffnen",
    'tooMany': "Zu viele Dateien auf einmal. Lege sie in einen Ordner und wähle diesen.",
  },
  'fr': {
    'compress': "Compresser…",
    'extract': "Extraire…",
    'open': "Ouvrir dans IngUn Compress",
    'tooMany': "Trop de fichiers à la fois. Placez-les dans un dossier et choisissez ce dossier.",
  },
  'es': {
    'compress': "Comprimir…",
    'extract': "Extraer…",
    'open': "Abrir en IngUn Compress",
    'tooMany': "Demasiados archivos a la vez. Ponlos en una carpeta y elige esa carpeta.",
  },
  'pt': {
    'compress': "Compactar…",
    'extract': "Extrair…",
    'open': "Abrir no IngUn Compress",
    'tooMany': "Arquivos demais de uma vez. Coloque-os em uma pasta e escolha essa pasta.",
  },
  'ru': {
    'compress': "Сжать…",
    'extract': "Распаковать…",
    'open': "Открыть в IngUn Compress",
    'tooMany': "Слишком много файлов за один раз. Поместите их в одну папку и выберите её.",
  },
};
