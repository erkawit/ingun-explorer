import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

import '../local_fs.dart';
import '../vfs.dart';
import 'zip_writer.dart';

/// Someone or some group a bot may write to.
class TelegramChat {
  TelegramChat(this.id, this.name);
  int id;
  final String name;
  Map<String, Object?> toJson() => {'id': id, 'name': name};
  static TelegramChat fromJson(Map<String, dynamic> j) => TelegramChat(j['id'] as int, j['name'] as String);
}

/// Telegram's official Bot API (https://core.telegram.org/bots/api).
class TelegramApi {
  TelegramApi(this.token, {this.base = 'https://api.telegram.org'});
  final String token, base;

  /// What the public Bot API takes per file.
  static const maxFile = 50 * 1000 * 1000;
  static final tokenShape = RegExp(r'^\d{5,}:[A-Za-z0-9_-]{30,}$');

  Uri _url(String method) => Uri.parse('$base/bot$token/$method');

  /// Errors from the HTTP client quote the address, and the token is part of it.
  Future<T> _quiet<T>(Future<T> Function() f) async {
    try {
      return await f();
    } on SocketException catch (e) {
      throw VfsException(e.osError?.message ?? 'Telegram cannot be reached');
    } on TimeoutException {
      throw VfsException('Telegram did not answer in time');
    } on IOException {
      throw VfsException('The connection to Telegram broke off');
    } on FormatException {
      throw VfsException('Telegram cannot be reached');
    }
  }

  Future<dynamic> _read(HttpClientResponse r) async {
    final j = jsonDecode(await utf8.decodeStream(r)) as Map<String, dynamic>;
    if (j['ok'] == true) return j['result'];
    throw TelegramError(j['error_code'] as int? ?? r.statusCode, j['description'] as String? ?? '', (j['parameters'] as Map?)?.cast<String, dynamic>() ?? const {});
  }

  Future<dynamic> call(String method, [Map<String, Object?> args = const {}, Duration timeout = const Duration(seconds: 20)]) => _quiet(() async {
        final c = HttpClient()..connectionTimeout = const Duration(seconds: 15);
        try {
          final q = await c.postUrl(_url(method));
          q.headers.contentType = ContentType.json;
          q.add(utf8.encode(jsonEncode(args)));
          return await _read(await q.close().timeout(timeout)).timeout(timeout);
        } finally {
          c.close(force: true);
        }
      });

  /// The bot's user name; fails when the token is wrong.
  Future<String> me() async => (await call('getMe') as Map)['username'] as String;

  static String newCode() {
    final r = Random.secure();
    return List.generate(16, (_) => 'abcdefghijkmnpqrstuvwxyz23456789'[r.nextInt(32)]).join();
  }

  /// Waits until someone opens the bot through a link that carries [code].
  /// Nobody else who writes to the bot is let in.
  Future<TelegramChat> waitForStart(String code, CancelToken cancel) async {
    var offset = 0;
    while (true) {
      cancel.check();
      final List<dynamic> ups;
      try {
        ups = await call('getUpdates', {'offset': offset, 'timeout': 5, 'allowed_updates': ['message']}) as List;
      } on TelegramError catch (e) {
        if (e.code != 429) rethrow;
        await Future<void>.delayed(Duration(seconds: e.retryAfter));
        continue;
      }
      for (final u in ups.cast<Map<String, dynamic>>()) {
        offset = max(offset, (u['update_id'] as int) + 1);
        final m = u['message'] as Map<String, dynamic>?;
        final text = m?['text'] as String? ?? '';
        if (!text.startsWith('/start') || !text.endsWith(' $code')) continue;
        final chat = m!['chat'] as Map<String, dynamic>;
        // Marks the message as read, so it is not found again next time.
        await call('getUpdates', {'offset': offset, 'timeout': 0});
        return TelegramChat(chat['id'] as int,
            chat['title'] as String? ?? [chat['first_name'], chat['last_name']].whereType<String>().join(' '));
      }
    }
  }

  /// Sends one file as it is, straight from the disk.
  Future<void> sendFile(TelegramChat chat, String path, {String caption = '', void Function(int sent)? progress, CancelToken? cancel}) async {
    for (var tries = 0;; tries++) {
      try {
        return await _send(chat, path, caption, progress, cancel);
      } on TelegramError catch (e) {
        final moved = e.parameters['migrate_to_chat_id'] as int?;
        if (tries > 4 || (e.code != 429 && moved == null)) rethrow;
        if (moved != null) {
          // The group grew into a supergroup and has a new number.
          chat.id = moved;
        } else {
          await Future<void>.delayed(Duration(seconds: e.retryAfter));
        }
        cancel?.check();
      }
    }
  }

  Future<void> _send(TelegramChat chat, String path, String caption, void Function(int)? progress, CancelToken? cancel) => _quiet(() async {
        final file = File(longPath(path));
        final size = await file.length();
        final mark = 'ingun${newCode()}';
        // Quotes and line breaks would end the header early.
        final name = p.basename(path).replaceAll('"', "'").replaceAll(RegExp(r'[\r\n]'), ' ');
        String field(String k, String v) => '--$mark\r\nContent-Disposition: form-data; name="$k"\r\n\r\n$v\r\n';
        final head = utf8.encode('${field('chat_id', '${chat.id}')}${caption.isEmpty ? '' : field('caption', caption)}'
            '${field('disable_content_type_detection', 'true')}'
            '--$mark\r\nContent-Disposition: form-data; name="document"; filename="$name"\r\nContent-Type: application/octet-stream\r\n\r\n');
        final tail = utf8.encode('\r\n--$mark--\r\n');
        final c = HttpClient()..connectionTimeout = const Duration(seconds: 15);
        cancel?.onCancel(() => c.close(force: true));
        try {
          final q = await c.postUrl(_url('sendDocument'));
          q.headers.set('content-type', 'multipart/form-data; boundary=$mark');
          q.contentLength = head.length + size + tail.length;
          q.add(head);
          var sent = 0;
          await q.addStream(file.openRead(0, size).map((b) {
            progress?.call(sent += b.length);
            return b;
          }));
          q.add(tail);
          await _read(await q.close().timeout(const Duration(minutes: 5)));
        } catch (_) {
          cancel?.check();
          rethrow;
        } finally {
          c.close(force: true);
        }
      });
}

class TelegramError implements Exception {
  TelegramError(this.code, this.description, this.parameters);
  final int code;
  final String description;
  final Map<String, dynamic> parameters;
  int get retryAfter => min(parameters['retry_after'] as int? ?? 3, 60);
  @override
  String toString() => 'Telegram: $description';
}
