import '../state.dart';

/// Text of the filter by file type, in the current language; see [tr].
String ty(String key) => typeStrings[app.lang]?[key] ?? typeStrings['en']![key] ?? key;

const typeStrings = <String, Map<String, String>>{
  'en': {
    'all': "All",
    'none': "No extension",
    'filter': "Filter by file type",
    'more': "More types",
  },
  'th': {
    'all': "ทั้งหมด",
    'none': "ไม่มีนามสกุล",
    'filter': "กรองตามประเภทไฟล์",
    'more': "ประเภทอื่น",
  },
  'zh': {
    'all': "全部",
    'none': "无扩展名",
    'filter': "按文件类型筛选",
    'more': "更多类型",
  },
  'ja': {
    'all': "すべて",
    'none': "拡張子なし",
    'filter': "ファイルの種類で絞り込む",
    'more': "その他の種類",
  },
  'ko': {
    'all': "전체",
    'none': "확장자 없음",
    'filter': "파일 형식으로 필터링",
    'more': "다른 형식",
  },
  'vi': {
    'all': "Tất cả",
    'none': "Không có phần mở rộng",
    'filter': "Lọc theo loại tệp",
    'more': "Loại khác",
  },
  'id': {
    'all': "Semua",
    'none': "Tanpa ekstensi",
    'filter': "Filter menurut jenis file",
    'more': "Jenis lain",
  },
  'de': {
    'all': "Alle",
    'none': "Ohne Endung",
    'filter': "Nach Dateityp filtern",
    'more': "Weitere Typen",
  },
  'fr': {
    'all': "Tout",
    'none': "Sans extension",
    'filter': "Filtrer par type de fichier",
    'more': "Autres types",
  },
  'es': {
    'all': "Todo",
    'none': "Sin extensión",
    'filter': "Filtrar por tipo de archivo",
    'more': "Más tipos",
  },
  'pt': {
    'all': "Tudo",
    'none': "Sem extensão",
    'filter': "Filtrar por tipo de arquivo",
    'more': "Mais tipos",
  },
  'ru': {
    'all': "Все",
    'none': "Без расширения",
    'filter': "Фильтр по типу файлов",
    'more': "Другие типы",
  },
};
