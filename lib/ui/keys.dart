import 'dart:io';

import 'package:flutter/services.dart';

/// The key that starts shortcuts: Command on a Mac, Ctrl elsewhere.
bool get commandDown => Platform.isMacOS ? HardwareKeyboard.instance.isMetaPressed : HardwareKeyboard.instance.isControlPressed;

/// Writes 'Ctrl+Shift+N' the way this system's own menus do.
String keysText(String s) => Platform.isMacOS
    ? s
        .replaceAll(RegExp(r'^Shift\+Del$'), '⌥⌘⌫')
        .replaceAll('Ctrl+', '⌘')
        .replaceAll('Shift+', '⇧')
        .replaceAll('Alt+', '⌥')
        .replaceAll(RegExp(r'^Del$'), '⌘⌫')
    : s;
