import 'package:material_ui/material_ui.dart';

import '../core/unpack.dart';
import '../core/vfs.dart';
import '../state.dart';

/// The blue of the logo's folder, and the navy of its outline.
const brandBlue = Color(0xFF0052F5), brandNavy = Color(0xFF071045);

ThemeData buildTheme(Brightness b) {
  // Anuphan has no Cyrillic, and Russian in two styles would look broken.
  final russian = app.lang == 'ru';
  final dark = b == Brightness.dark;
  final accent = dark ? const Color(0xFF7FB0FF) : brandBlue;
  final cs = ColorScheme.fromSeed(seedColor: brandBlue, brightness: b).copyWith(
    primary: accent,
    onPrimary: dark ? brandNavy : Colors.white,
    surface: dark ? const Color(0xFF101A3C) : Colors.white,
    surfaceContainerLow: dark ? const Color(0xFF0A1130) : const Color(0xFFF1F5FE),
    surfaceContainer: dark ? const Color(0xFF141F47) : const Color(0xFFF1F5FE),
    surfaceContainerHigh: dark ? const Color(0xFF182452) : Colors.white,
    surfaceContainerHighest: dark ? const Color(0xFF223066) : const Color(0xFFE0E9FA),
    onSurface: dark ? const Color(0xFFEEF3FF) : brandNavy,
    onSurfaceVariant: dark ? const Color(0xFFB3BFE6) : const Color(0xFF46507C),
    outlineVariant: dark ? const Color(0xFF26336E) : const Color(0xFFD3E1F5),
  );
  return ThemeData(
    colorScheme: cs,
    fontFamily: russian ? null : 'Anuphan',
    fontFamilyFallback: russian ? const ['Anuphan'] : null,
    brightness: b,
    scaffoldBackgroundColor: cs.surfaceContainerLow,
    splashFactory: NoSplash.splashFactory,
    dividerTheme: DividerThemeData(color: cs.outlineVariant, space: 1, thickness: 1),
    tooltipTheme: const TooltipThemeData(waitDuration: Duration(milliseconds: 500)),
    popupMenuTheme: PopupMenuThemeData(
      color: cs.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: cs.outlineVariant)),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: cs.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating, width: 420),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      filled: true,
      fillColor: cs.surfaceContainerLow,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: cs.outlineVariant)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: cs.outlineVariant)),
    ),
  );
}

const imageExt = {'png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp', 'ico', 'heic', 'heif', 'avif'};
const flutterImageExt = {'png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp', 'ico'};
const videoExt = {'mp4', 'mkv', 'mov', 'avi', 'webm', 'm4v', '3gp', 'wmv', 'ts'};
const audioExt = {'mp3', 'flac', 'wav', 'm4a', 'ogg', 'opus', 'aac', 'wma'};
const archiveExt = {'zip', '7z', 'rar', 'tar', 'gz', 'xz', 'zst', 'bz2', 'iso'};
const docExt = {'doc', 'docx', 'odt', 'rtf', 'xls', 'xlsx', 'ods', 'ppt', 'pptx', 'odp', 'csv'};
const textExt = {
  'txt', 'md', 'log', 'json', 'xml', 'yaml', 'yml', 'toml', 'ini', 'cfg', 'conf', 'csv', 'tsv', 'srt', 'html', 'htm', 'css', 'js', 'ts', 'tsx', 'jsx',
  'dart', 'py', 'java', 'kt', 'kts', 'c', 'h', 'cpp', 'hpp', 'cs', 'go', 'rs', 'rb', 'php', 'sh', 'bat', 'cmd', 'ps1', 'sql', 'gradle', 'swift',
  'lua', 'r', 'env', 'gitignore', 'properties', 'reg', 'inf', 'nfo', 'tex',
};

/// Kinds of office file, each with its own icon, so a letter, a table and slides
/// look different at a glance. Google Docs, Sheets and Slides arrive as .docx,
/// .xlsx and .pptx, so they are covered too. [docExt] stays as it was, for the preview.
const wordExt = {'doc', 'docx', 'docm', 'dot', 'dotx', 'odt', 'ott', 'rtf', 'pages', 'wps', 'hwp', 'hwpx'};
const sheetExt = {'xls', 'xlsx', 'xlsm', 'xlsb', 'xlt', 'xltx', 'ods', 'ots', 'csv', 'tsv', 'numbers', 'et'};
const slideExt = {'ppt', 'pptx', 'pptm', 'pps', 'ppsx', 'pot', 'potx', 'odp', 'otp', 'key', 'dps'};
const ebookExt = {'epub', 'mobi', 'azw', 'azw3', 'fb2', 'djvu'};
const fontExt = {'ttf', 'otf', 'woff', 'woff2', 'ttc'};

/// Text files that are code rather than words.
const codeExt = {
  'html', 'htm', 'css', 'js', 'ts', 'tsx', 'jsx', 'dart', 'py', 'java', 'kt', 'kts', 'c', 'h', 'cpp', 'hpp', 'cs', 'go', 'rs', 'rb', 'php',
  'sh', 'ps1', 'sql', 'gradle', 'swift', 'lua', 'r', 'json', 'xml', 'yaml', 'yml', 'toml',
};

/// The icon of a file, and its colour: a different shape for each kind, and
/// colours far enough apart to tell a document, a table and slides from each other
/// also at 16 pixels.
(IconData, Color) iconFor(Entry e, ColorScheme cs) {
  if (e.isDir) return (Icons.folder_rounded, const Color(0xFFE5A93C));
  final x = e.ext;
  if (imageExt.contains(x) || x == 'svg') return (Icons.image_outlined, const Color(0xFF1A97A8));
  if (videoExt.contains(x) && x != 'ts') return (Icons.movie_outlined, const Color(0xFFB45BC4));
  if (audioExt.contains(x)) return (Icons.music_note_outlined, const Color(0xFFD9577E));
  if (archiveExt.contains(x) || isArchive(e.name)) return (Icons.folder_zip_outlined, const Color(0xFFB07A3A));
  if (x == 'pdf') return (Icons.picture_as_pdf_outlined, const Color(0xFFD64545));
  if (wordExt.contains(x)) return (Icons.article_outlined, const Color(0xFF2F6FDB));
  if (sheetExt.contains(x)) return (Icons.table_chart_outlined, const Color(0xFF1E8A4C));
  if (slideExt.contains(x)) return (Icons.slideshow_outlined, const Color(0xFFE8791E));
  if (ebookExt.contains(x)) return (Icons.menu_book_outlined, const Color(0xFF8D6E4A));
  if (fontExt.contains(x)) return (Icons.font_download_outlined, cs.onSurfaceVariant);
  if (x == 'apk') return (Icons.android_outlined, const Color(0xFF4C9F50));
  if (const {'exe', 'msi', 'bat', 'cmd'}.contains(x)) return (Icons.window_outlined, const Color(0xFF7484AA));
  if (codeExt.contains(x)) return (Icons.code, const Color(0xFF7B66E3));
  if (textExt.contains(x)) return (Icons.description_outlined, cs.onSurfaceVariant);
  return (Icons.insert_drive_file_outlined, cs.onSurfaceVariant);
}
