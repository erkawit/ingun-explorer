import 'dart:io';
import 'dart:typed_data';

import 'local_fs.dart';
import 'vfs.dart';

/// Stands for IngUn Text Editor where a program is asked for, see AppInfo.id.
const editorId = 'ingun-text-editor';
const editorName = 'IngUn Text Editor';

/// Text that opens in IngUn Text Editor by itself while the two work together.
const _opens = {
  'txt', 'md', 'markdown', 'log', 'json', 'jsonc', 'xml', 'yaml', 'yml', 'toml', 'ini', 'cfg', 'conf', 'srt', 'css', 'scss', 'less', 'js', 'mjs', 'cjs', 'ts',
  'tsx', 'jsx', 'vue', 'svelte', 'dart', 'py', 'java', 'kt', 'kts', 'c', 'h', 'cc', 'cpp', 'hpp', 'cs', 'go', 'rs', 'rb', 'php', 'pl', 'sh', 'bash', 'zsh', 'ps1',
  'psm1', 'sql', 'gradle', 'swift', 'lua', 'r', 'env', 'gitignore', 'properties', 'nfo', 'tex',
};

/// Text that has another use when it opens: it runs, or belongs in a browser
/// or a spreadsheet. The menu offers the editor for these.
const _offers = {'html', 'htm', 'svg', 'csv', 'tsv', 'bat', 'cmd', 'vbs', 'reg', 'inf', 'command', 'desktop'};

/// Names without an extension, such as Makefile and .gitignore, are mostly text.
bool editorOpens(Entry e) => !e.isDir && (e.ext.isEmpty || _opens.contains(e.ext));
bool editorOffers(Entry e) => editorOpens(e) || !e.isDir && _offers.contains(e.ext);

/// Tells text from a video that is called .ts too, or a program without an extension.
Future<bool> looksLikeText(String path) async {
  try {
    final f = await File(longPath(path)).open();
    try {
      final Uint8List b = await f.read(4096);
      final utf16 = b.length > 1 && (b[0] == 0xFF && b[1] == 0xFE || b[0] == 0xFE && b[1] == 0xFF);
      return utf16 || !b.contains(0);
    } finally {
      await f.close();
    }
  } on FileSystemException {
    return false;
  }
}

/// What the menu for new files offers, by name and extension.
const newFileTypes = [
  ('Markdown', 'md'),
  ('HTML', 'html'),
  ('CSS', 'css'),
  ('JavaScript', 'js'),
  ('TypeScript', 'ts'),
  ('JSON', 'json'),
  ('Python', 'py'),
  ('Java', 'java'),
  ('C++', 'cpp'),
  ('C#', 'cs'),
  ('PHP', 'php'),
  ('SQL', 'sql'),
  ('Shell', 'sh'),
  ('PowerShell', 'ps1'),
  ('Windows Batch', 'bat'),
];
