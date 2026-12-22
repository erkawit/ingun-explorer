import 'dart:io';

import 'package:mailer/mailer.dart';
import 'package:mailer/smtp_server.dart';
import 'package:path/path.dart' as p;

import '../local_fs.dart';
import '../vfs.dart';
import 'accounts.dart';

final _address = RegExp(r'^[^\s@<>,;"]+@[^\s@<>,;"]+$');

bool validAddress(String s) => _address.hasMatch(s.trim());

/// "a@x.com; b@y.com" as a list; null when any of them is not an address.
List<String>? parseAddresses(String s) {
  final l = [for (final a in s.split(RegExp(r'[,;\s]+'))) if (a.isNotEmpty) a];
  return l.isEmpty || !l.every(validAddress) ? null : l;
}

SmtpServer _server(MailAccount a) => SmtpServer(a.host,
    port: a.port,
    ssl: a.security == MailSecurity.tls,
    // Only what the person chose: a server that drops encryption is refused.
    allowInsecure: a.security == MailSecurity.none,
    ignoreBadCertificate: a.allowBadCert,
    username: a.user.isEmpty ? null : a.user,
    password: a.user.isEmpty ? null : a.password);

Never _explain(Object e) {
  if (e is SmtpClientAuthenticationException) throw MailSignInError();
  if (e is SmtpMessageValidationException) throw VfsException(e.problems.map((x) => x.msg).join(', '));
  if (e is MailerException) {
    // The library quotes its own command first; the server's answer follows.
    final i = e.message.indexOf('< ');
    // Some servers refuse the address before they ask for the password.
    if (RegExp(r'^< 53[045] ', multiLine: true).hasMatch(e.message)) throw MailSignInError();
    throw VfsException(i < 0 ? e.message : e.message.substring(i + 2));
  }
  if (e is HandshakeException) throw VfsException('The server\'s certificate was not accepted');
  throw VfsException(describeError(e));
}

class MailSignInError implements Exception {}

/// Signs in and out again, to find mistakes before they are saved.
Future<void> checkMail(MailAccount a) async {
  try {
    await checkCredentials(_server(a), timeout: const Duration(seconds: 20));
  } catch (e) {
    _explain(e);
  }
}

Future<void> sendMail(MailAccount a, {required List<String> to, required String subject, required String text, required List<String> paths}) async {
  final m = Message()
    ..from = Address(a.address, a.name.isEmpty ? null : a.name)
    ..recipients = to
    ..subject = subject
    ..text = text
    ..attachments = [for (final f in paths) FileAttachment(File(longPath(f)), fileName: p.basename(f))];
  try {
    await send(m, _server(a), timeout: const Duration(minutes: 2));
  } catch (e) {
    _explain(e);
  }
}
