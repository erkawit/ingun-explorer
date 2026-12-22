import 'dart:io';
import 'dart:typed_data';

import 'vfs.dart';

/// A program on this device that opens files.
class AppInfo {
  const AppInfo(this.id, this.name, [this.icon]);
  AppInfo.of(Map<dynamic, dynamic> m) : this(m['id'] as String, m['name'] as String, m['icon'] as Uint8List?);

  /// What the system half finds it by: a path on Windows and Mac, a component
  /// on Android. Empty for whichever program the system itself would use.
  final String id;
  final String name;

  /// A PNG picture.
  final Uint8List? icon;
}

/// Files that run by themselves, so there is no program to choose.
const _runs = {'exe', 'com', 'scr', 'pif', 'lnk', 'msi', 'msp', 'cpl', 'appref-ms'};

bool opensInApp(Entry e, {bool? windows}) => !e.isDir && !((windows ?? Platform.isWindows) && _runs.contains(e.ext));
