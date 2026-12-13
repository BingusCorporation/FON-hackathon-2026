import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:mentorstvo_desktop/models.dart';

class GoogleDriveService {
  GoogleDriveService()
    : _clientId = _resolveClientId(),
      _clientSecret = _resolveClientSecret();

  final String _clientId;
  final String _clientSecret;

  String? _accessToken;
  String? _refreshToken;
  DateTime? _expiresAt;

  bool get isConfigured => _clientId.isNotEmpty;

  Future<void> signIn() async {
    if (!isConfigured) {
      throw StateError(
        'Google Drive OAuth is not configured. Set GOOGLE_DRIVE_CLIENT_ID to enable file uploads.',
      );
    }
    await _ensureAccessToken();
  }

  static String _resolveClientId() {
    const defined = String.fromEnvironment('GOOGLE_DRIVE_CLIENT_ID');
    if (defined.isNotEmpty) return defined;
    return _resolveEnv('GOOGLE_DRIVE_CLIENT_ID');
  }

  static String _resolveClientSecret() {
    const defined = String.fromEnvironment('GOOGLE_DRIVE_CLIENT_SECRET');
    if (defined.isNotEmpty) return defined;
    return _resolveEnv('GOOGLE_DRIVE_CLIENT_SECRET');
  }

  static String _resolveEnv(String key) {
    final fromEnv = Platform.environment[key];
    if (fromEnv != null && fromEnv.trim().isNotEmpty) return fromEnv.trim();

    if (kDebugMode) {
      // Walk up from current working directory (handles build/runner/Debug working dirs)
      var dir = Directory.current;
      for (var i = 0; i < 6; i++) {
        final envFile = File('${dir.path}${Platform.pathSeparator}.env');
        if (envFile.existsSync()) {
          for (final rawLine in envFile.readAsLinesSync()) {
            // Strip UTF-8 BOM if Notepad/VS Code saved with BOM
            final line = rawLine.replaceFirst('\uFEFF', '').trim();
            if (line.isEmpty || line.startsWith('#')) continue;
            if (line.startsWith('$key=')) {
              return line
                  .substring('$key='.length)
                  .trim()
                  .replaceAll(RegExp(r'^["\x27]|["\x27]$'), '');
            }
          }
        }
        final parent = dir.parent;
        if (parent.path == dir.path) break;
        dir = parent;
      }
    }
    return '';
  }

  File get _tokenFile {
    final home =
        Platform.environment['HOME'] ??
        Platform.environment['USERPROFILE'] ??
        '.';
    return File('$home/.codementor_drive_token.json');
  }

  void _loadCachedTokens() {
    if (_accessToken != null) return;
    if (!_tokenFile.existsSync()) return;
    try {
      final data =
          jsonDecode(_tokenFile.readAsStringSync()) as Map<String, dynamic>;
      _accessToken = data['access_token'] as String?;
      _refreshToken = data['refresh_token'] as String?;
      final exp = data['expires_at'] as String?;
      if (exp != null) _expiresAt = DateTime.tryParse(exp);
    } catch (_) {}
  }

  void _saveCachedTokens() {
    _tokenFile.writeAsStringSync(
      jsonEncode({
        'access_token': _accessToken,
        'refresh_token': _refreshToken,
        'expires_at': _expiresAt?.toIso8601String(),
      }),
    );
    if (!Platform.isWindows) {
      Process.runSync('chmod', ['600', _tokenFile.path]);
    }
  }

  /// Opens a native OS file picker without needing extra pub packages.
  Future<File?> pickLocalFile() async {
    try {
      if (Platform.isWindows) {
        final res = await Process.run('powershell', [
          '-NoProfile',
          '-Command',
          'Add-Type -AssemblyName System.Windows.Forms; '
              '\$f = New-Object System.Windows.Forms.OpenFileDialog; '
              'if (\$f.ShowDialog() -eq "OK") { Write-Output \$f.FileName }',
        ]);
        final p = res.stdout.toString().trim();
        return p.isEmpty ? null : File(p);
      } else if (Platform.isMacOS) {
        final res = await Process.run('osascript', [
          '-e',
          'POSIX path of (choose file with prompt "Select course file or image")',
        ]);
        final p = res.stdout.toString().trim();
        return p.isEmpty ? null : File(p);
      } else {
        // Linux: try zenity, fallback to kdialog
        var res = await Process.run('zenity', ['--file-selection']);
        if (res.exitCode != 0) {
          res = await Process.run('kdialog', ['--getopenfilename', '.']);
        }
        final p = res.stdout.toString().trim();
        return p.isEmpty ? null : File(p);
      }
    } catch (_) {
      return null;
    }
  }

  /// Uploads a local [file] to the professor's Google Drive, makes it viewable
  /// by anyone with the link, and returns a lightweight [DriveAttachment].
  Future<DriveAttachment> uploadFile(File file) async {
    if (!isConfigured) {
      throw Exception(
        'Google Drive OAuth is not configured. Use "Paste Drive Link" or configure GOOGLE_DRIVE_CLIENT_ID.',
      );
    }

    final token = await _ensureAccessToken();
    final bytes = await file.readAsBytes();
    final fileName = file.uri.pathSegments.isNotEmpty
        ? file.uri.pathSegments.last
        : 'upload.bin';
    final mimeType = _guessMimeType(fileName);

    final boundary = 'codementor_${Random().nextInt(1 << 30)}';
    final metadataJson = jsonEncode({
      'name': fileName,
      'description': 'Uploaded via CodeMentor',
    });

    final bodyBytes = BytesBuilder()
      ..add(utf8.encode('--$boundary\r\n'))
      ..add(
        utf8.encode('Content-Type: application/json; charset=UTF-8\r\n\r\n'),
      )
      ..add(utf8.encode('$metadataJson\r\n'))
      ..add(utf8.encode('--$boundary\r\n'))
      ..add(utf8.encode('Content-Type: $mimeType\r\n\r\n'))
      ..add(bytes)
      ..add(utf8.encode('\r\n--$boundary--\r\n'));

    final uploadUri = Uri.parse(
      'https://www.googleapis.com/upload/drive/v3/files'
      '?uploadType=multipart&fields=id,name,mimeType,size,webViewLink',
    );

    final client = HttpClient();
    try {
      final req = await client.postUrl(uploadUri);
      req.headers.set('Authorization', 'Bearer $token');
      req.headers.set('Content-Type', 'multipart/related; boundary=$boundary');
      req.add(bodyBytes.toBytes());

      final res = await req.close();
      final resBody = await res.transform(utf8.decoder).join();
      if (res.statusCode != 200) {
        throw Exception(
          'Google Drive upload failed (${res.statusCode}): $resBody',
        );
      }

      final created = jsonDecode(resBody) as Map<String, dynamic>;
      final fileId = created['id'] as String;

      // Grant link-sharing read access so students can open it seamlessly
      await _shareAnyoneReader(client, token, fileId);

      final webViewLink =
          (created['webViewLink'] as String?) ??
          'https://drive.google.com/file/d/$fileId/view';

      return DriveAttachment(
        name: (created['name'] as String?) ?? fileName,
        url: webViewLink,
        driveFileId: fileId,
        mimeType: (created['mimeType'] as String?) ?? mimeType,
        sizeBytes: bytes.length,
      );
    } finally {
      client.close();
    }
  }

  /// Creates a [DriveAttachment] from an existing Google Drive / web URL
  /// without uploading any binary data.
  DriveAttachment fromSharedLink({required String title, required String url}) {
    final trimmedUrl = url.trim();
    final idMatch = RegExp(
      r'/d/([a-zA-Z0-9_-]+)|[?&]id=([a-zA-Z0-9_-]+)',
    ).firstMatch(trimmedUrl);
    final fileId = idMatch?.group(1) ?? idMatch?.group(2);
    final cleanTitle = title.trim().isEmpty
        ? 'Shared Drive Resource'
        : title.trim();

    return DriveAttachment(
      name: cleanTitle,
      url: trimmedUrl,
      driveFileId: fileId,
      mimeType: _guessMimeType(cleanTitle),
    );
  }

  Future<void> _shareAnyoneReader(
    HttpClient client,
    String token,
    String fileId,
  ) async {
    final permUri = Uri.parse(
      'https://www.googleapis.com/drive/v3/files/$fileId/permissions',
    );
    final req = await client.postUrl(permUri);
    req.headers.set('Authorization', 'Bearer $token');
    req.headers.contentType = ContentType.json;
    req.write(jsonEncode({'role': 'reader', 'type': 'anyone'}));
    final res = await req.close();
    await res.drain<void>();
  }

  Future<String> _ensureAccessToken() async {
    _loadCachedTokens();
    if (_accessToken != null &&
        _expiresAt != null &&
        DateTime.now().isBefore(
          _expiresAt!.subtract(const Duration(minutes: 2)),
        )) {
      return _accessToken!;
    }

    if (_refreshToken != null && _refreshToken!.isNotEmpty) {
      try {
        return await _refreshAccessToken();
      } catch (_) {
        // Fall through to full interactive OAuth
      }
    }

    return _runInteractiveOAuth();
  }

  Future<String> _refreshAccessToken() async {
    final client = HttpClient();
    try {
      final req = await client.postUrl(
        Uri.parse('https://oauth2.googleapis.com/token'),
      );
      req.headers.contentType = ContentType(
        'application',
        'x-www-form-urlencoded',
      );
      req.write(
        Uri(
          queryParameters: {
            'client_id': _clientId,
            if (_clientSecret.isNotEmpty) 'client_secret': _clientSecret,
            'refresh_token': _refreshToken!,
            'grant_type': 'refresh_token',
          },
        ).query,
      );

      final res = await req.close();
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode != 200) {
        throw Exception('Token refresh failed');
      }
      final json = jsonDecode(body) as Map<String, dynamic>;
      _accessToken = json['access_token'] as String;
      final expiresIn = (json['expires_in'] as num?)?.toInt() ?? 3600;
      _expiresAt = DateTime.now().add(Duration(seconds: expiresIn));
      _saveCachedTokens();
      return _accessToken!;
    } finally {
      client.close();
    }
  }

  Future<String> _runInteractiveOAuth() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final redirectUri = 'http://127.0.0.1:${server.port}';
    final state = base64UrlEncode(
      List.generate(16, (_) => Random.secure().nextInt(256)),
    );

    final authUrl = Uri.https('accounts.google.com', '/o/oauth2/v2/auth', {
      'client_id': _clientId,
      'redirect_uri': redirectUri,
      'response_type': 'code',
      'scope': 'https://www.googleapis.com/auth/drive.file',
      'access_type': 'offline',
      'prompt': 'consent',
      'state': state,
    });

    await _openBrowser(authUrl.toString());

    try {
      final req = await server.first.timeout(const Duration(minutes: 2));
      final code = req.uri.queryParameters['code'];
      final returnedState = req.uri.queryParameters['state'];

      req.response
        ..statusCode = 200
        ..headers.contentType = ContentType.html
        ..write(
          '<html><body style="font-family:sans-serif;padding:40px">'
          '<h2>Google Drive connected!</h2>'
          '<p>You can close this tab and return to CodeMentor.</p>'
          '</body></html>',
        );
      await req.response.close();

      if (code == null || returnedState != state) {
        throw Exception('Google Drive authorization cancelled or invalid.');
      }

      final client = HttpClient();
      try {
        final tokenReq = await client.postUrl(
          Uri.parse('https://oauth2.googleapis.com/token'),
        );
        tokenReq.headers.contentType = ContentType(
          'application',
          'x-www-form-urlencoded',
        );
        tokenReq.write(
          Uri(
            queryParameters: {
              'code': code,
              'client_id': _clientId,
              if (_clientSecret.isNotEmpty) 'client_secret': _clientSecret,
              'redirect_uri': redirectUri,
              'grant_type': 'authorization_code',
            },
          ).query,
        );

        final res = await tokenReq.close();
        final body = await res.transform(utf8.decoder).join();
        if (res.statusCode != 200) {
          throw Exception('OAuth token exchange failed: $body');
        }

        final json = jsonDecode(body) as Map<String, dynamic>;
        _accessToken = json['access_token'] as String;
        _refreshToken = (json['refresh_token'] as String?) ?? _refreshToken;
        final expiresIn = (json['expires_in'] as num?)?.toInt() ?? 3600;
        _expiresAt = DateTime.now().add(Duration(seconds: expiresIn));
        _saveCachedTokens();
        return _accessToken!;
      } finally {
        client.close();
      }
    } finally {
      await server.close(force: true);
    }
  }

  Future<void> _openBrowser(String url) async {
    if (Platform.isWindows) {
      await Process.start('cmd', ['/c', 'start', '', url]);
    } else if (Platform.isMacOS) {
      await Process.start('open', [url]);
    } else {
      await Process.start('xdg-open', [url]);
    }
  }

  String _guessMimeType(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.pdf')) return 'application/pdf';
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.gif')) return 'image/gif';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.zip')) return 'application/zip';
    if (lower.endsWith('.md')) return 'text/markdown';
    if (lower.endsWith('.py') ||
        lower.endsWith('.dart') ||
        lower.endsWith('.js') ||
        lower.endsWith('.ts') ||
        lower.endsWith('.cpp') ||
        lower.endsWith('.java') ||
        lower.endsWith('.txt')) {
      return 'text/plain';
    }
    return 'application/octet-stream';
  }
}
