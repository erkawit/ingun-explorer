import 'package:material_ui/material_ui.dart';

import '../core/unpack.dart';
import '../core/vfs.dart';
import '../state.dart';

ThemeData buildTheme(Brightness b) {
  // Anuphan has no Cyrillic, and Russian in two styles would look broken.
  final russian = app.lang == 'ru';
  final dark = b == Brightness.dark;
  final accent = dark ? const Color(0xFF5EEAD4) : const Color(0xFF0F766E);
  final cs = ColorScheme.fromSeed(seedColor: const Color(0xFF0F766E), brightness: b).copyWith(
    primary: accent,
    onPrimary: dark ? const Color(0xFF042F2B) : Colors.white,
    surface: dark ? const Color(0xFF151A19) : Colors.white,
    surfaceContainerLow: dark ? const Color(0xFF0F1312) : const Color(0xFFF3F6F5),
    surfaceContainer: dark ? const Color(0xFF1B2120) : const Color(0xFFF3F6F5),
    surfaceContainerHigh: dark ? const Color(0xFF222928) : Colors.white,
    surfaceContainerHighest: dark ? const Color(0xFF2B3332) : const Color(0xFFE7ECEB),
    onSurface: dark ? const Color(0xFFE6ECEA) : const Color(0xFF17201E),
    onSurfaceVariant: dark ? const Color(0xFFA0ACA9) : const Color(0xFF566360),
    outlineVariant: dark ? const Color(0xFF29312F) : const Color(0xFFDDE4E2),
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

(IconData, Color) iconFor(Entry e, ColorScheme cs) {
  if (e.isDir) return (Icons.folder_rounded, const Color(0xFFE5A93C));
  final x = e.ext;
  if (imageExt.contains(x) || x == 'svg') return (Icons.image_outlined, const Color(0xFF3B9E6E));
  if (videoExt.contains(x) && x != 'ts') return (Icons.movie_outlined, const Color(0xFFB45BC4));
  if (audioExt.contains(x)) return (Icons.music_note_outlined, const Color(0xFFD9577E));
  if (archiveExt.contains(x) || isArchive(e.name)) return (Icons.folder_zip_outlined, const Color(0xFFB07A3A));
  if (x == 'pdf') return (Icons.picture_as_pdf_outlined, const Color(0xFFD64545));
  if (docExt.contains(x)) return (Icons.article_outlined, const Color(0xFF3F7FD1));
  if (x == 'apk') return (Icons.android_outlined, const Color(0xFF4C9F50));
  if (const {'exe', 'msi', 'bat', 'cmd'}.contains(x)) return (Icons.window_outlined, const Color(0xFF3F7FD1));
  if (textExt.contains(x)) return (Icons.description_outlined, cs.onSurfaceVariant);
  return (Icons.insert_drive_file_outlined, cs.onSurfaceVariant);
}
