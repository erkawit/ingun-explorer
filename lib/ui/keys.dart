import 'dart:io';

import 'package:flutter/services.dart';

/// Macs, and iPads with a keyboard.
final bool appleKeys = Platform.isMacOS || Platform.isIOS;

/// The key that starts shortcuts: Command on Apple's systems, Ctrl elsewhere.
bool get commandDown => appleKeys ? HardwareKeyboard.instance.isMetaPressed : HardwareKeyboard.instance.isControlPressed;

/// Writes 'Ctrl+Shift+N' the way this system's own menus do.
String keysText(String s) => appleKeys
    ? s
        .replaceAll(RegExp(r'^Shift\+Del$'), '⌥⌘⌫')
        .replaceAll('Ctrl+', '⌘')
        .replaceAll('Shift+', '⇧')
        .replaceAll('Alt+', '⌥')
        .replaceAll(RegExp(r'^Del$'), '⌘⌫')
    : s;
