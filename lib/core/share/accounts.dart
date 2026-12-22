import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../native.dart';
import 'telegram.dart';

enum MailSecurity { startTls, tls, none }

class MailAccount {
  MailAccount({required this.address, this.name = '', required this.host, required this.port, required this.security, required this.user, required this.password, this.allowBadCert = false});
  final String address, name, host, user, password;
  final int port;
  final MailSecurity security;
  final bool allowBadCert;

  bool get isGmail => host == 'smtp.gmail.com';

  /// Gmail wants its app password; the blanks it is shown with do not count.
  factory MailAccount.gmail(String address, String password) => MailAccount(
      address: address, host: 'smtp.gmail.com', port: 465, security: MailSecurity.tls, user: address, password: password.replaceAll(RegExp(r'\s'), ''));

  Map<String, Object?> toJson() =>
      {'address': address, 'name': name, 'host': host, 'port': port, 'security': security.name, 'user': user, 'allowBadCert': allowBadCert};
  static MailAccount fromJson(Map<String, dynamic> j, String password) => MailAccount(
      address: j['address'] as String, name: j['name'] as String, host: j['host'] as String, port: j['port'] as int,
      security: MailSecurity.values.byName(j['security'] as String), user: j['user'] as String, password: password, allowBadCert: j['allowBadCert'] as bool);
}

class TelegramBot {
  TelegramBot(this.token, this.name, [List<TelegramChat>? chats]) : chats = chats ?? [];
  final String token, name;
  final List<TelegramChat> chats;
}

/// The accounts files are sent with, kept apart from the other settings.
/// Passwords and tokens are written only encrypted by the system.
class ShareAccounts extends ChangeNotifier {
  ShareAccounts(this._file);
  final File _file;
  final mail = <MailAccount>[];
  final bots = <TelegramBot>[];

  /// Addresses written to lately, newest first.
  final recent = <String>[];

  /// False when the system refused to encrypt, so nothing secret was saved.
  bool kept = true;
  Future<void>? _loading;

  static ShareAccounts? _only;
  static ShareAccounts of(String dataDir) => _only ??= ShareAccounts(File(p.join(dataDir, 'share.json')));

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    if (!_file.existsSync()) return;
    try {
      final j = jsonDecode(await _file.readAsString()) as Map<String, dynamic>;
      recent.addAll((j['recent'] as List).cast<String>());
      for (final m in (j['mail'] as List).cast<Map<String, dynamic>>()) {
        mail.add(MailAccount.fromJson(m, await Native.unprotect(m['secret'] as String)));
      }
      for (final b in (j['bots'] as List).cast<Map<String, dynamic>>()) {
        final token = await Native.unprotect(b['secret'] as String);
        if (token.isEmpty) continue;
        bots.add(TelegramBot(token, b['name'] as String, [for (final c in (b['chats'] as List).cast<Map<String, dynamic>>()) TelegramChat.fromJson(c)]));
      }
    } catch (e) {
      debugPrint('share accounts partly unreadable: ${e.runtimeType}');
    }
    notifyListeners();
  }

  Future<void> _saving = Future.value();
  Future<void> save() {
    notifyListeners();
    return _saving = _saving.then((_) => _save());
  }

  Future<void> _save() async {
    kept = true;
    Future<String> secret(String s) async {
      final x = await Native.protect(s);
      if (x.isEmpty && s.isNotEmpty) kept = false;
      return x;
    }

    final j = {
      'recent': recent,
      'mail': [for (final m in mail) {...m.toJson(), 'secret': await secret(m.password)}],
      'bots': [for (final b in bots) {'name': b.name, 'secret': await secret(b.token), 'chats': [for (final c in b.chats) c.toJson()]}],
    };
    try {
      final t = File('${_file.path}.tmp');
      await t.writeAsString(jsonEncode(j), flush: true);
      await t.rename(_file.path);
    } on FileSystemException catch (e) {
      debugPrint('share accounts: $e');
    }
  }

  Future<void> addMail(MailAccount a) {
    mail
      ..removeWhere((x) => x.address == a.address)
      ..insert(0, a);
    return save();
  }

  Future<void> addChat(String token, String botName, TelegramChat chat) {
    var b = bots.where((b) => b.token == token).firstOrNull;
    if (b == null) {
      // A new token for the same bot replaces the revoked one.
      final old = bots.where((b) => b.name == botName).firstOrNull;
      b = TelegramBot(token, botName, old?.chats);
      bots
        ..remove(old)
        ..add(b);
    }
    b.chats
      ..removeWhere((c) => c.id == chat.id)
      ..add(chat);
    return save();
  }

  Future<void> removeChat(TelegramBot b, TelegramChat c) {
    b.chats.remove(c);
    if (b.chats.isEmpty) bots.remove(b);
    return save();
  }

  Future<void> removeMail(MailAccount a) {
    mail.remove(a);
    return save();
  }

  Future<void> wrote(List<String> to) {
    recent
      ..removeWhere(to.contains)
      ..insertAll(0, to);
    if (recent.length > 12) recent.removeRange(12, recent.length);
    return save();
  }
}
