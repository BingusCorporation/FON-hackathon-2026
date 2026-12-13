import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

/// Local WebSocket server the VS Code extension connects to.
/// Binds to loopback only and requires a one-time token.
class LocalBridge {
  HttpServer? _server;
  WebSocket? _client;
  String token = '';
  String? submissionId;

  final _incoming = StreamController<Map<String, dynamic>>.broadcast();
  Stream<Map<String, dynamic>> get messages => _incoming.stream;

  /// True while an authenticated extension is connected.
  final ValueNotifier<bool> connected = ValueNotifier<bool>(false);

  /// When true (default) snapshots are acked immediately. Set to false and
  /// call send({'type': 'snapshot_ack', 'n': n}) yourself after saving.
  bool autoAck = true;

  bool get isRunning => _server != null;
  bool get hasClient => _client != null;
  int? get port => _server?.port;

  Future<void> start({required String submissionId}) async {
    if (_server != null) await stop(); // allow restart without crashing
    this.submissionId = submissionId;
    token = _randomToken();
    // Port 0 = OS picks a free port. Loopback only.
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server!.listen(_onRequest);
  }

  /// Writes <folder>/.codementor/session.json so the extension can find us.
  Future<void> writeSessionFile(String folder) async {
    if (_server == null) throw StateError('Bridge not started');
    final dir = Directory('$folder/.codementor');
    await dir.create(recursive: true);
    final file = File('${dir.path}/session.json');
    final temporaryFile = File('${dir.path}/session.json.tmp');
    try {
      final output = await temporaryFile.open(mode: FileMode.write);
      try {
        output.writeStringSync(
          jsonEncode({
            'port': port,
            'token': token,
            'submissionId': submissionId,
          }),
        );
        await output.flush();
      } finally {
        await output.close();
      }

      if (!Platform.isWindows) {
        final chmod = await Process.run('chmod', ['600', temporaryFile.path]);
        if (chmod.exitCode != 0) {
          throw FileSystemException(
            'Could not restrict bridge session file permissions: '
            '${chmod.stderr}',
            temporaryFile.path,
          );
        }
      }

      await temporaryFile.rename(file.path);
    } catch (_) {
      if (await temporaryFile.exists()) {
        await temporaryFile.delete();
      }
      rethrow;
    }
  }

  Future<void> _onRequest(HttpRequest req) async {
    if (!WebSocketTransformer.isUpgradeRequest(req)) {
      req.response.statusCode = HttpStatus.badRequest;
      await req.response.close();
      return;
    }

    final WebSocket ws;
    try {
      ws = await WebSocketTransformer.upgrade(req);
    } catch (_) {
      return; // handshake failed; nothing to clean up
    }
    var authed = false;

    // Must authenticate within 5 seconds.
    final timer = Timer(const Duration(seconds: 5), () {
      if (!authed) ws.close(4001, 'auth timeout');
    });

    ws.listen(
      (raw) {
        // Ignore binary frames and malformed JSON instead of crashing.
        if (raw is! String) return;
        final Map<String, dynamic> msg;
        try {
          final decoded = jsonDecode(raw);
          if (decoded is! Map<String, dynamic>) return;
          msg = decoded;
        } catch (_) {
          return;
        }

        if (!authed) {
          if (msg['type'] == 'hello' && msg['token'] == token) {
            authed = true;
            timer.cancel();
            _client?.close(4000, 'replaced'); // one extension at a time
            _client = ws;
            connected.value = true;
            _incoming.add(msg);
            send({'type': 'hello_ack', 'submissionId': submissionId});
          } else {
            ws.close(4001, 'bad token');
          }
          return;
        }

        _incoming.add(msg);
        if (msg['type'] == 'snapshot' && autoAck) {
          send({'type': 'snapshot_ack', 'n': msg['n']});
        }
      },
      onError: (_) {},
      onDone: () {
        timer.cancel();
        if (identical(_client, ws)) {
          _client = null;
          connected.value = false;
        }
      },
      cancelOnError: true,
    );
  }

  void send(Map<String, dynamic> msg) => _client?.add(jsonEncode(msg));

  Future<void> stop() async {
    final client = _client;
    final server = _server;
    _client = null;
    _server = null;
    connected.value = false;
    await client?.close();
    await server?.close(force: true);
  }

  Future<void> dispose() async {
    await stop();
    await _incoming.close();
    connected.dispose();
  }

  static String _randomToken() {
    final r = Random.secure();
    return base64UrlEncode(List.generate(24, (_) => r.nextInt(256)));
  }
}
