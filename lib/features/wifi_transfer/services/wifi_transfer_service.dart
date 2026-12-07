import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show VoidCallback;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:network_info_plus/network_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shelf_router/shelf_router.dart';

import '../../../core/database/history_db.dart';
import '../../../core/services/file_save_service.dart';
import '../../../core/utils/formatters.dart';

/// Direction of an individual local Wi-Fi transfer event.
enum WifiTransferDirection { downloadToPc, uploadFromPc }

/// Audit item displayed in the live transfer log inside the Flutter UI.
class WifiTransferEvent {
  const WifiTransferEvent({
    required this.direction,
    required this.fileName,
    required this.sizeBytes,
    required this.timestamp,
  });

  final WifiTransferDirection direction;
  final String fileName;
  final int sizeBytes;
  final DateTime timestamp;
}

/// Embedded local HTTP server for 100% offline Wi-Fi / Hotspot file sharing
/// between the user's phone and any PC / tablet browser on the same LAN.
class WifiTransferService {
  WifiTransferService({
    required HistoryDb historyDb,
    required FileSaveService fileSaveService,
    NetworkInfo? networkInfo,
    VoidCallback? onHistoryMutated,
  }) : _historyDb = historyDb,
       _fileSaveService = fileSaveService,
       _networkInfo = networkInfo ?? NetworkInfo(),
       _onHistoryMutated = onHistoryMutated;

  static const int defaultPort = 8080;
  static const List<int> fallbackPorts = <int>[8081, 8082, 8083, 8090, 0];
  static const Set<String> allowedUploadExtensions = <String>{
    'pdf',
    'jpg',
    'jpeg',
    'png',
    'webp',
  };
  static const int maxUploadBytes = 100 * 1024 * 1024; // 100 MB per file

  final HistoryDb _historyDb;
  final FileSaveService _fileSaveService;
  final NetworkInfo _networkInfo;
  final VoidCallback? _onHistoryMutated;

  final StreamController<WifiTransferEvent> _eventsController =
      StreamController<WifiTransferEvent>.broadcast();

  HttpServer? _server;
  String? _activeIp;
  int? _activePort;

  bool get isRunning => _server != null;
  String? get activeIp => _activeIp;
  int? get activePort => _activePort;
  String? get serverUrl =>
      (_server != null && _activeIp != null && _activePort != null)
      ? 'http://$_activeIp:$_activePort'
      : null;

  Stream<WifiTransferEvent> get events => _eventsController.stream;

  /// Detects the best local IPv4 address for Wi-Fi or mobile hotspot clients.
  Future<String> detectLocalIp() async {
    try {
      final wifiIp = await _networkInfo.getWifiIP();
      if (wifiIp != null && _isUsableLanIp(wifiIp)) {
        return wifiIp;
      }
    } catch (_) {
      // Fall back to dart:io NetworkInterface enumeration (also works for hotspots).
    }

    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      String? bestNonPrivate;
      String? fallbackPrivate;

      for (final iface in interfaces) {
        final name = iface.name.toLowerCase();
        final isLikelyWifiOrHotspot =
            name.contains('wlan') ||
            name.contains('en') ||
            name.contains('ap') ||
            name.contains('wifi') ||
            name.contains('eth');
        for (final addr in iface.addresses) {
          final ip = addr.address;
          if (!_isUsableLanIp(ip)) continue;
          if (ip.startsWith('192.168.') && isLikelyWifiOrHotspot) {
            return ip;
          }
          if (_isPrivateIpv4(ip)) {
            fallbackPrivate ??= ip;
            if (isLikelyWifiOrHotspot) {
              return ip;
            }
          } else {
            bestNonPrivate ??= ip;
          }
        }
      }
      if (fallbackPrivate != null) return fallbackPrivate;
      if (bestNonPrivate != null) return bestNonPrivate;
    } catch (_) {
      // Ignore interface enumeration errors and fall back to loopback.
    }

    return InternetAddress.loopbackIPv4.address;
  }

  /// Starts the embedded Shelf HTTP server on [preferredPort] or fallback ports.
  Future<({String url, String ip, int port})> start({
    int preferredPort = defaultPort,
    InternetAddress? bindAddress,
    String? overrideHostIp,
  }) async {
    await stop();

    final hostIp = overrideHostIp ?? await detectLocalIp();
    final handler = const Pipeline()
        .addMiddleware(_corsHeadersMiddleware())
        .addHandler(_buildRouter().call);

    final candidates = <int>[
      preferredPort,
      for (final p in fallbackPorts)
        if (p != preferredPort) p,
    ];

    HttpServer? boundServer;
    Object? lastError;

    for (final candidatePort in candidates) {
      try {
        boundServer = await shelf_io.serve(
          handler,
          bindAddress ?? InternetAddress.anyIPv4,
          candidatePort,
        );
        break;
      } on SocketException catch (e) {
        lastError = e;
      }
    }

    if (boundServer == null) {
      throw StateError(
        'Could not bind local Wi-Fi transfer server ($lastError).',
      );
    }

    _server = boundServer;
    _activeIp = hostIp;
    _activePort = boundServer.port;

    final url = 'http://$_activeIp:${boundServer.port}';
    return (url: url, ip: _activeIp!, port: boundServer.port);
  }

  /// Stops the embedded HTTP server cleanly and releases the bound socket.
  Future<void> stop() async {
    final srv = _server;
    _server = null;
    _activePort = null;
    if (srv != null) {
      await srv.close(force: true);
    }
  }

  Future<void> dispose() async {
    await stop();
    await _eventsController.close();
  }

  Router _buildRouter() {
    final router = Router();

    router.get('/', (Request req) async {
      final url = serverUrl ?? 'http://localhost:${_activePort ?? defaultPort}';
      return Response.ok(
        _buildWebDashboardHtml(serverUrl: url),
        headers: const <String, String>{
          'content-type': 'text/html; charset=utf-8',
          'cache-control': 'no-store',
        },
      );
    });

    router.get('/api/files', (Request req) async {
      final records = await _historyDb.getAllRecords();
      final items = <Map<String, Object?>>[];
      for (final r in records) {
        if (r.id == null) continue;
        final file = File(r.filePath);
        if (!await file.exists()) continue;
        items.add(<String, Object?>{
          'id': r.id,
          'title': r.title,
          'fileType': r.fileType.toLowerCase(),
          'sizeBytes': r.sizeBytes,
          'sizeLabel': AppFormatters.formatBytes(r.sizeBytes),
          'toolName': r.toolName,
          'createdAt': r.createdAt.toIso8601String(),
          'createdLabel': AppFormatters.formatTimestamp(r.createdAt),
          'viewUrl': '/files/${r.id}',
          'downloadUrl': '/files/${r.id}?download=1',
        });
      }
      return Response.ok(
        jsonEncode(<String, Object?>{'files': items, 'count': items.length}),
        headers: const <String, String>{
          'content-type': 'application/json; charset=utf-8',
          'cache-control': 'no-store',
        },
      );
    });

    router.get('/files/<id>', (Request req, String idRaw) async {
      final id = int.tryParse(idRaw);
      if (id == null) {
        return Response(400, body: 'Invalid file id.');
      }

      final record = await _findRecordById(id);
      if (record == null) {
        return Response.notFound('File record not found.');
      }

      final file = File(record.filePath);
      if (!await file.exists()) {
        return Response.notFound('File missing from local storage.');
      }

      final download = req.url.queryParameters['download'] == '1';
      final ext = record.fileType.toLowerCase().replaceAll('.', '');
      final safeName = '${AppFormatters.sanitizeFileName(record.title)}.$ext';
      final bytes = await file.readAsBytes();

      _emitEvent(
        WifiTransferEvent(
          direction: WifiTransferDirection.downloadToPc,
          fileName: safeName,
          sizeBytes: bytes.length,
          timestamp: DateTime.now(),
        ),
      );

      return Response.ok(
        bytes,
        headers: <String, String>{
          'content-type': _mimeTypeForExt(ext),
          'content-length': '${bytes.length}',
          'content-disposition': download
              ? 'attachment; filename="$safeName"'
              : 'inline; filename="$safeName"',
          'cache-control': 'no-store',
        },
      );
    });

    router.post('/api/upload', (Request req) async {
      try {
        final uploaded = await _extractUploadPayload(req);
        if (uploaded == null || uploaded.bytes.isEmpty) {
          return Response(
            400,
            body: jsonEncode(const {'ok': false, 'error': 'Empty upload.'}),
            headers: const {'content-type': 'application/json'},
          );
        }

        if (uploaded.bytes.length > maxUploadBytes) {
          return Response(
            413,
            body: jsonEncode(const {
              'ok': false,
              'error': 'File exceeds 100 MB safety limit.',
            }),
            headers: const {'content-type': 'application/json'},
          );
        }

        final rawExt = p
            .extension(uploaded.fileName)
            .toLowerCase()
            .replaceAll('.', '');
        final ext = allowedUploadExtensions.contains(rawExt)
            ? rawExt
            : _sniffExtension(uploaded.bytes);
        if (ext == null || !allowedUploadExtensions.contains(ext)) {
          return Response(
            415,
            body: jsonEncode(const {
              'ok': false,
              'error': 'Only PDF, JPG, PNG, and WebP files are allowed.',
            }),
            headers: const {'content-type': 'application/json'},
          );
        }

        final baseTitle = p.basenameWithoutExtension(uploaded.fileName).trim();
        final safeTitle = baseTitle.isEmpty
            ? 'PC_Upload_${DateTime.now().millisecondsSinceEpoch}'
            : baseTitle;

        final saved = await _fileSaveService.saveBytes(
          bytes: uploaded.bytes,
          title: safeTitle,
          extension: ext,
          toolName: 'Wi-Fi File Transfer',
          subFolder: 'WifiUploads',
        );
        _onHistoryMutated?.call();

        _emitEvent(
          WifiTransferEvent(
            direction: WifiTransferDirection.uploadFromPc,
            fileName: '$safeTitle.$ext',
            sizeBytes: uploaded.bytes.length,
            timestamp: DateTime.now(),
          ),
        );

        return Response.ok(
          jsonEncode(<String, Object?>{
            'ok': true,
            'file': <String, Object?>{
              'id': saved.id,
              'title': saved.title,
              'fileType': saved.fileType,
              'sizeBytes': saved.sizeBytes,
            },
          }),
          headers: const {'content-type': 'application/json'},
        );
      } catch (e) {
        return Response.internalServerError(
          body: jsonEncode({'ok': false, 'error': 'Upload failed: $e'}),
          headers: const {'content-type': 'application/json'},
        );
      }
    });

    return router;
  }

  Future<HistoryRecord?> _findRecordById(int id) async {
    final all = await _historyDb.getAllRecords();
    for (final r in all) {
      if (r.id == id) return r;
    }
    return null;
  }

  void _emitEvent(WifiTransferEvent event) {
    if (!_eventsController.isClosed) {
      _eventsController.add(event);
    }
  }

  Future<({String fileName, Uint8List bytes})?> _extractUploadPayload(
    Request req,
  ) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in req.read()) {
      builder.add(chunk);
      if (builder.length > maxUploadBytes + 1024 * 1024) {
        break;
      }
    }
    final raw = builder.takeBytes();
    if (raw.isEmpty) return null;

    final contentType = req.headers['content-type'] ?? '';
    if (contentType.toLowerCase().contains('multipart/form-data')) {
      final parsed = _parseSimpleMultipart(raw, contentType);
      if (parsed != null) return parsed;
    }

    final queryName = req.url.queryParameters['filename'];
    final headerName = req.headers['x-filename'];
    final chosenName = (queryName?.trim().isNotEmpty == true)
        ? Uri.decodeComponent(queryName!.trim())
        : ((headerName?.trim().isNotEmpty == true)
              ? Uri.decodeComponent(headerName!.trim())
              : 'uploaded_${DateTime.now().millisecondsSinceEpoch}.pdf');
    return (fileName: chosenName, bytes: raw);
  }

  /// Minimal RFC 2046 multipart/form-data file extractor requiring no external package.
  ({String fileName, Uint8List bytes})? _parseSimpleMultipart(
    Uint8List body,
    String contentType,
  ) {
    final match = RegExp(r'boundary=([^;\s]+)').firstMatch(contentType);
    if (match == null) return null;
    final boundary = match.group(1)!.replaceAll('"', '');
    final boundaryBytes = utf8.encode('--$boundary');

    var start = _indexOfBytes(body, boundaryBytes, 0);
    while (start != -1) {
      var headerStart = start + boundaryBytes.length;
      if (headerStart + 1 < body.length &&
          body[headerStart] == 13 &&
          body[headerStart + 1] == 10) {
        headerStart += 2;
      } else if (headerStart + 1 < body.length &&
          body[headerStart] == 45 &&
          body[headerStart + 1] == 45) {
        break; // final closing boundary "--"
      }

      final headerEnd = _indexOfBytes(body, const [13, 10, 13, 10], headerStart);
      if (headerEnd == -1) break;

      final headersStr = utf8.decode(
        body.sublist(headerStart, headerEnd),
        allowMalformed: true,
      );
      final dataStart = headerEnd + 4;
      final nextBoundary = _indexOfBytes(body, boundaryBytes, dataStart);
      if (nextBoundary == -1) break;

      var dataEnd = nextBoundary;
      if (dataEnd >= 2 && body[dataEnd - 2] == 13 && body[dataEnd - 1] == 10) {
        dataEnd -= 2;
      }

      final fileMatch = RegExp(r'filename="([^"]+)"').firstMatch(headersStr);
      if (fileMatch != null && dataEnd > dataStart) {
        return (
          fileName: p.basename(fileMatch.group(1)!),
          bytes: Uint8List.sublistView(body, dataStart, dataEnd),
        );
      }

      start = nextBoundary;
    }
    return null;
  }

  int _indexOfBytes(Uint8List haystack, List<int> needle, int offset) {
    if (needle.isEmpty || haystack.length - offset < needle.length) return -1;
    for (var i = offset; i <= haystack.length - needle.length; i++) {
      var matched = true;
      for (var j = 0; j < needle.length; j++) {
        if (haystack[i + j] != needle[j]) {
          matched = false;
          break;
        }
      }
      if (matched) return i;
    }
    return -1;
  }

  String? _sniffExtension(Uint8List bytes) {
    if (bytes.length >= 4 &&
        bytes[0] == 0x25 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x44 &&
        bytes[3] == 0x46) {
      return 'pdf';
    }
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return 'png';
    }
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return 'jpg';
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46) {
      return 'webp';
    }
    return null;
  }

  String _mimeTypeForExt(String ext) {
    return switch (ext.toLowerCase()) {
      'pdf' => 'application/pdf',
      'jpg' || 'jpeg' => 'image/jpeg',
      'png' => 'image/png',
      'webp' => 'image/webp',
      'txt' || 'md' || 'csv' => 'text/plain; charset=utf-8',
      'zip' => 'application/zip',
      _ => 'application/octet-stream',
    };
  }

  bool _isUsableLanIp(String ip) {
    return ip.isNotEmpty &&
        !ip.startsWith('127.') &&
        ip != '0.0.0.0' &&
        ip.contains('.');
  }

  bool _isPrivateIpv4(String ip) {
    if (ip.startsWith('192.168.') || ip.startsWith('10.')) return true;
    final parts = ip.split('.');
    if (parts.length == 4 && parts[0] == '172') {
      final second = int.tryParse(parts[1]) ?? -1;
      return second >= 16 && second <= 31;
    }
    return false;
  }

  Middleware _corsHeadersMiddleware() {
    return (Handler innerHandler) {
      return (Request req) async {
        if (req.method == 'OPTIONS') {
          return Response.ok(
            '',
            headers: const {
              'access-control-allow-origin': '*',
              'access-control-allow-methods': 'GET, POST, OPTIONS',
              'access-control-allow-headers': 'content-type, x-filename',
            },
          );
        }
        final res = await innerHandler(req);
        return res.change(
          headers: const {'access-control-allow-origin': '*'},
        );
      };
    };
  }

  /// Self-contained responsive Indigo/Slate browser UI served offline over LAN.
  static String _buildWebDashboardHtml({required String serverUrl}) {
    final safeUrl = const HtmlEscape().convert(serverUrl);
    return '''<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <title>PDF Scanner • Offline Wi-Fi Transfer</title>
  <style>
    :root {
      --bg: #f8fafc;
      --card: #ffffff;
      --text: #0f172a;
      --muted: #475569;
      --border: #e2e8f0;
      --primary: #4f46e5;
      --primary-soft: #eef2ff;
      --teal: #0d9488;
      --ok: #16a34a;
    }
    * { box-sizing: border-box; }
    body {
      margin: 0;
      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
      background: var(--bg);
      color: var(--text);
      line-height: 1.5;
    }
    .wrap {
      max-width: 960px;
      margin: 0 auto;
      padding: 20px 16px 48px;
    }
    .hero {
      background: linear-gradient(135deg, #4f46e5, #312e81);
      color: #fff;
      padding: 22px 24px;
      border-radius: 18px;
      display: flex;
      flex-wrap: wrap;
      justify-content: space-between;
      align-items: center;
      gap: 12px;
      margin-bottom: 18px;
      box-shadow: 0 10px 25px rgba(79, 70, 229, 0.22);
    }
    .hero h1 { margin: 0 0 4px; font-size: 20px; }
    .hero p { margin: 0; font-size: 13px; opacity: 0.9; }
    .pill {
      background: rgba(255,255,255,0.16);
      padding: 6px 12px;
      border-radius: 999px;
      font-size: 12px;
      font-weight: 600;
      font-family: ui-monospace, monospace;
    }
    .card {
      background: var(--card);
      border: 1px solid var(--border);
      border-radius: 16px;
      padding: 18px;
      margin-bottom: 16px;
      box-shadow: 0 2px 8px rgba(15, 23, 42, 0.04);
    }
    .dropzone {
      border: 2px dashed #a5b4fc;
      background: var(--primary-soft);
      border-radius: 14px;
      padding: 22px 16px;
      text-align: center;
      cursor: pointer;
      transition: 0.15s ease;
    }
    .dropzone.drag { border-color: var(--primary); background: #e0e7ff; }
    .btn {
      display: inline-flex;
      align-items: center;
      gap: 6px;
      border: 1px solid var(--border);
      background: #fff;
      color: var(--text);
      padding: 8px 14px;
      border-radius: 10px;
      font-size: 13px;
      font-weight: 600;
      cursor: pointer;
      text-decoration: none;
    }
    .btn-primary {
      background: var(--primary);
      border-color: var(--primary);
      color: #fff;
    }
    .toolbar {
      display: flex;
      flex-wrap: wrap;
      gap: 10px;
      justify-content: space-between;
      align-items: center;
      margin-bottom: 14px;
    }
    .tabs { display: flex; flex-wrap: wrap; gap: 6px; }
    .tab {
      border: 1px solid var(--border);
      background: #fff;
      color: var(--muted);
      padding: 6px 12px;
      border-radius: 999px;
      font-size: 12px;
      font-weight: 600;
      cursor: pointer;
    }
    .tab.active {
      background: var(--primary);
      border-color: var(--primary);
      color: #fff;
    }
    input[type="search"] {
      padding: 8px 12px;
      border: 1px solid var(--border);
      border-radius: 10px;
      font-size: 13px;
      min-width: 210px;
    }
    .file-list { display: grid; gap: 10px; }
    .file-item {
      border: 1px solid var(--border);
      border-radius: 12px;
      padding: 12px 14px;
      display: flex;
      flex-wrap: wrap;
      align-items: center;
      justify-content: space-between;
      gap: 10px;
    }
    .badge {
      display: inline-block;
      padding: 3px 8px;
      border-radius: 8px;
      font-size: 11px;
      font-weight: 700;
      text-transform: uppercase;
      background: #f1f5f9;
      color: var(--muted);
      margin-right: 8px;
    }
    .meta { font-size: 12px; color: var(--muted); margin-top: 2px; }
    .actions { display: flex; gap: 8px; }
    .status { font-size: 13px; margin-top: 10px; color: var(--muted); }
    .empty { text-align: center; padding: 28px 12px; color: var(--muted); }
  </style>
</head>
<body>
  <div class="wrap">
    <div class="hero">
      <div>
        <h1>PDF Scanner • Offline Wi-Fi Transfer</h1>
        <p>100% local LAN/hotspot transfer — zero cloud servers, nothing leaves your Wi-Fi.</p>
      </div>
      <div class="pill">$safeUrl</div>
    </div>

    <div class="card">
      <div id="dropzone" class="dropzone">
        <strong>Send PDFs or Images from PC → Phone</strong>
        <p style="margin:6px 0 12px;font-size:13px;color:var(--muted);">
          Drag & drop files here or click to browse (.pdf, .jpg, .png, .webp)
        </p>
        <input id="fileInput" type="file" multiple accept=".pdf,.jpg,.jpeg,.png,.webp,image/*,application/pdf" style="display:none;" />
        <button id="chooseBtn" type="button" class="btn btn-primary">Choose Files to Upload</button>
        <div id="uploadStatus" class="status"></div>
      </div>
    </div>

    <div class="card">
      <div class="toolbar">
        <div class="tabs">
          <button class="tab active" data-filter="all">All</button>
          <button class="tab" data-filter="pdf">PDFs</button>
          <button class="tab" data-filter="image">Images</button>
          <button class="tab" data-filter="other">Other</button>
        </div>
        <div style="display:flex;gap:8px;align-items:center;">
          <input id="searchBox" type="search" placeholder="Search saved files..." />
          <button id="refreshBtn" type="button" class="btn">Refresh</button>
        </div>
      </div>
      <div id="fileList" class="file-list">
        <div class="empty">Loading saved documents...</div>
      </div>
    </div>
  </div>

  <script>
    let allFiles = [];
    let currentFilter = 'all';

    async function loadFiles() {
      const res = await fetch('/api/files');
      const data = await res.json();
      allFiles = data.files || [];
      renderFiles();
    }

    function fileCategory(ext) {
      if (ext === 'pdf') return 'pdf';
      if (['jpg', 'jpeg', 'png', 'webp'].includes(ext)) return 'image';
      return 'other';
    }

    function escapeHtml(str) {
      return String(str).replace(/[&<>"']/g, c => ({
        '&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'
      }[c]));
    }

    function renderFiles() {
      const q = document.getElementById('searchBox').value.trim().toLowerCase();
      const filtered = allFiles.filter(f => {
        const cat = fileCategory(f.fileType);
        if (currentFilter !== 'all' && cat !== currentFilter) return false;
        if (q && !f.title.toLowerCase().includes(q) && !f.toolName.toLowerCase().includes(q)) return false;
        return true;
      });
      const container = document.getElementById('fileList');
      if (!filtered.length) {
        container.innerHTML = '<div class="empty">No matching files found on phone storage.</div>';
        return;
      }
      container.innerHTML = filtered.map(f => `
        <div class="file-item">
          <div>
            <div>
              <span class="badge">\${escapeHtml(f.fileType)}</span>
              <strong>\${escapeHtml(f.title)}</strong>
            </div>
            <div class="meta">\${escapeHtml(f.sizeLabel)} • \${escapeHtml(f.toolName)} • \${escapeHtml(f.createdLabel)}</div>
          </div>
          <div class="actions">
            <a class="btn" href="\${f.viewUrl}" target="_blank" rel="noopener">View</a>
            <a class="btn btn-primary" href="\${f.downloadUrl}">Download</a>
          </div>
        </div>
      `).join('');
    }

    async function uploadFiles(files) {
      const status = document.getElementById('uploadStatus');
      if (!files || !files.length) return;
      let okCount = 0;
      for (let i = 0; i < files.length; i++) {
        const file = files[i];
        status.textContent = `Uploading \${i + 1} of \${files.length}: \${file.name}...`;
        const res = await fetch('/api/upload?filename=' + encodeURIComponent(file.name), {
          method: 'POST',
          headers: { 'X-Filename': encodeURIComponent(file.name) },
          body: file
        });
        if (res.ok) okCount++;
      }
      status.textContent = `Uploaded \${okCount} of \${files.length} file(s) to phone PDF Scanner History.`;
      await loadFiles();
    }

    document.getElementById('chooseBtn').addEventListener('click', (e) => {
      e.stopPropagation();
      document.getElementById('fileInput').click();
    });
    const dz = document.getElementById('dropzone');
    dz.addEventListener('click', () => document.getElementById('fileInput').click());
    dz.addEventListener('dragover', (e) => { e.preventDefault(); dz.classList.add('drag'); });
    dz.addEventListener('dragleave', () => dz.classList.remove('drag'));
    dz.addEventListener('drop', (e) => {
      e.preventDefault();
      dz.classList.remove('drag');
      uploadFiles(e.dataTransfer.files);
    });
    document.getElementById('fileInput').addEventListener('change', (e) => uploadFiles(e.target.files));
    document.getElementById('searchBox').addEventListener('input', renderFiles);
    document.getElementById('refreshBtn').addEventListener('click', loadFiles);
    document.querySelectorAll('.tab').forEach(btn => {
      btn.addEventListener('click', () => {
        document.querySelectorAll('.tab').forEach(t => t.classList.remove('active'));
        btn.classList.add('active');
        currentFilter = btn.dataset.filter;
        renderFiles();
      });
    });

    loadFiles();
  </script>
</body>
</html>''';
  }
}

final wifiTransferServiceProvider = Provider.autoDispose<WifiTransferService>((
  ref,
) {
  final db = ref.watch(historyDbProvider);
  final saver = ref.watch(fileSaveServiceProvider);
  final service = WifiTransferService(historyDb: db, fileSaveService: saver);
  ref.onDispose(() {
    service.dispose();
  });
  return service;
});
