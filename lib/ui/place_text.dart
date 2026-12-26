import '../state.dart';

/// Text about folders outside the app on iPhone and iPad, in the current
/// language; see [tr].
String tf(String key, [List<String> args = const []]) {
  var s = placeStrings[app.lang]?[key] ?? placeStrings['en']![key] ?? key;
  for (var i = 0; i < args.length; i++) {
    s = s.replaceAll('{$i}', args[i]);
  }
  return s;
}

const placeStrings = <String, Map<String, String>>{
  'en': {
    'add': "Add a folder",
    'help': "From iCloud Drive, a USB drive or another app",
    'forget': "Remove from the list",
    'forgotten': "{0} is off the list. Its files stay where they are.",
  },
  'th': {
    'add': "เพิ่มโฟลเดอร์",
    'help': "จาก iCloud Drive, ไดรฟ์ USB หรือแอพอื่น",
    'forget': "เอาออกจากรายการ",
    'forgotten': "เอา {0} ออกจากรายการแล้ว ไฟล์ยังอยู่ที่เดิม",
  },
  'zh': {
    'add': "添加文件夹",
    'help': "来自 iCloud 云盘、U 盘或其他应用",
    'forget': "从列表中移除",
    'forgotten': "已将“{0}”移出列表，文件仍在原处。",
  },
  'ja': {
    'add': "フォルダを追加",
    'help': "iCloud Drive、USB ドライブ、ほかのアプリから",
    'forget': "リストから外す",
    'forgotten': "{0} をリストから外しました。ファイルは元の場所に残っています。",
  },
  'ko': {
    'add': "폴더 추가",
    'help': "iCloud Drive, USB 드라이브 또는 다른 앱에서",
    'forget': "목록에서 제거",
    'forgotten': "{0}을(를) 목록에서 제거했습니다. 파일은 그대로 있습니다.",
  },
  'vi': {
    'add': "Thêm thư mục",
    'help': "Từ iCloud Drive, ổ USB hoặc ứng dụng khác",
    'forget': "Xóa khỏi danh sách",
    'forgotten': "Đã xóa {0} khỏi danh sách. Các tệp vẫn ở nguyên chỗ cũ.",
  },
  'id': {
    'add': "Tambah folder",
    'help': "Dari iCloud Drive, drive USB, atau aplikasi lain",
    'forget': "Hapus dari daftar",
    'forgotten': "{0} dihapus dari daftar. File-nya tetap di tempatnya.",
  },
  'de': {
    'add': "Ordner hinzufügen",
    'help': "Aus iCloud Drive, von einem USB-Laufwerk oder aus einer anderen App",
    'forget': "Aus der Liste entfernen",
    'forgotten': "{0} steht nicht mehr in der Liste. Die Dateien bleiben, wo sie sind.",
  },
  'fr': {
    'add': "Ajouter un dossier",
    'help': "Depuis iCloud Drive, une clé USB ou une autre app",
    'forget': "Retirer de la liste",
    'forgotten': "{0} n'est plus dans la liste. Ses fichiers restent à leur place.",
  },
  'es': {
    'add': "Añadir una carpeta",
    'help': "De iCloud Drive, una unidad USB u otra app",
    'forget': "Quitar de la lista",
    'forgotten': "{0} ya no está en la lista. Sus archivos siguen en su sitio.",
  },
  'pt': {
    'add': "Adicionar uma pasta",
    'help': "Do iCloud Drive, de uma unidade USB ou de outro app",
    'forget': "Remover da lista",
    'forgotten': "{0} saiu da lista. Os arquivos continuam onde estão.",
  },
  'ru': {
    'add': "Добавить папку",
    'help': "Из iCloud Drive, с USB-накопителя или из другого приложения",
    'forget': "Убрать из списка",
    'forgotten': "Папка {0} убрана из списка. Файлы остались на месте.",
  },
};
