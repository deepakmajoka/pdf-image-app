import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../../core/database/history_db.dart';

/// Supported conversion directions for complex Office documents.
enum OfficeConvertDirection {
  officeToPdf(
    label: 'Office (DOCX/XLSX/PPTX) → PDF',
    allowedExtensions: <String>['docx', 'xlsx', 'pptx', 'doc', 'xls', 'ppt'],
    outputExtension: 'pdf',
  ),
  pdfToDocx(
    label: 'PDF → Word (.docx)',
    allowedExtensions: <String>['pdf'],
    outputExtension: 'docx',
  );

  const OfficeConvertDirection({
    required this.label,
    required this.allowedExtensions,
    required this.outputExtension,
  });

  final String label;
  final List<String> allowedExtensions;
  final String outputExtension;
}

/// Configurable online backend preset for Office <-> PDF conversions.
enum OfficeConvertBackend {
  gotenberg(
    'Gotenberg (Self-Hosted / Open Source)',
    defaultUrl: 'https://your-gotenberg-host.example.com',
  ),
  customRest(
    'Custom REST Conversion API',
    defaultUrl: 'https://api.example.com/convert',
  ),
  cloudConvert(
    'CloudConvert / Custom Bearer Proxy',
    defaultUrl: 'https://api.cloudconvert.com/v2/jobs',
  );

  const OfficeConvertBackend(this.label, {required this.defaultUrl});

  final String label;
  final String defaultUrl;
}

/// Persisted settings for the Online Universal Document Converter.
class OfficeConverterConfig {
  const OfficeConverterConfig({
    this.backend = OfficeConvertBackend.gotenberg,
    this.baseUrl = '',
    this.apiKey = '',
  });

  final OfficeConvertBackend backend;
  final String baseUrl;
  final String apiKey;
}

/// Online Office (`DOCX`/`XLSX`/`PPTX` <-> `PDF`) converter using a configurable
/// REST endpoint (Gotenberg / CloudConvert / custom backend).
class OfficeConverterService {
  OfficeConverterService({
    required HistoryDb historyDb,
    http.Client? httpClient,
  }) : _historyDb = historyDb,
       _httpClient = httpClient;

  static const String _backendKey = 'office_conv_backend';
  static const String _baseUrlKey = 'office_conv_url';
  static const String _apiKeyKey = 'office_conv_api_key';

  final HistoryDb _historyDb;
  final http.Client? _httpClient;

  Future<OfficeConverterConfig> loadConfig() async {
    final backendName = await _historyDb.getSetting(_backendKey);
    final baseUrl = await _historyDb.getSetting(_baseUrlKey) ?? '';
    final apiKey = await _historyDb.getSetting(_apiKeyKey) ?? '';
    final backend = OfficeConvertBackend.values.firstWhere(
      (b) => b.name == backendName,
      orElse: () => OfficeConvertBackend.gotenberg,
    );
    return OfficeConverterConfig(
      backend: backend,
      baseUrl: baseUrl,
      apiKey: apiKey,
    );
  }

  Future<void> saveConfig(OfficeConverterConfig config) async {
    await _historyDb.setSetting(_backendKey, config.backend.name);
    await _historyDb.setSetting(_baseUrlKey, config.baseUrl.trim());
    await _historyDb.setSetting(_apiKeyKey, config.apiKey.trim());
  }

  /// Resolves the final conversion endpoint [Uri] from [config] and [direction].
  static Uri buildEndpointUri(
    OfficeConverterConfig config,
    OfficeConvertDirection direction,
  ) {
    final raw = config.baseUrl.trim();
    if (raw.isEmpty) {
      throw const FormatException(
        'Configure your conversion API URL first (e.g., Gotenberg or custom backend URL).',
      );
    }
    final normalized = raw.startsWith('http://') || raw.startsWith('https://')
        ? raw
        : 'https://$raw';
    final base = Uri.parse(normalized);

    if (config.backend == OfficeConvertBackend.gotenberg) {
      if (direction == OfficeConvertDirection.pdfToDocx) {
        throw UnsupportedError(
          'Gotenberg only converts Office → PDF. Choose "Custom REST Conversion API" or a CloudConvert proxy for PDF → DOCX.',
        );
      }
      final cleanPath = base.path.endsWith('/')
          ? base.path.substring(0, base.path.length - 1)
          : base.path;
      final path = cleanPath.endsWith('/forms/libreoffice/convert')
          ? cleanPath
          : '$cleanPath/forms/libreoffice/convert';
      return base.replace(path: path);
    }

    return base;
  }

  /// Uploads [fileBytes] to the configured online REST backend and returns the
  /// converted `.pdf` or `.docx` file bytes.
  Future<Uint8List> convertDocument({
    required Uint8List fileBytes,
    required String fileName,
    required OfficeConvertDirection direction,
    required OfficeConverterConfig config,
  }) async {
    if (fileBytes.isEmpty) {
      throw ArgumentError('Selected file is empty.');
    }

    final uri = buildEndpointUri(config, direction);
    if (config.backend == OfficeConvertBackend.cloudConvert &&
        config.apiKey.trim().isEmpty) {
      throw ArgumentError('API key is required for CloudConvert.');
    }

    final client = _httpClient ?? http.Client();
    final ownsClient = _httpClient == null;

    try {
      final request = http.MultipartRequest('POST', uri);
      if (config.apiKey.trim().isNotEmpty) {
        request.headers['Authorization'] = 'Bearer ${config.apiKey.trim()}';
        request.headers['X-API-Key'] = config.apiKey.trim();
      }
      request.fields['targetFormat'] = direction.outputExtension;
      request.files.add(
        http.MultipartFile.fromBytes(
          config.backend == OfficeConvertBackend.gotenberg ? 'files' : 'file',
          fileBytes,
          filename: fileName,
        ),
      );

      final streamed = await client
          .send(request)
          .timeout(const Duration(seconds: 60));
      final response = await http.Response.fromStream(streamed);

      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception(
          'Conversion server error (${response.statusCode}): ${response.body}',
        );
      }

      // If backend returns JSON with `downloadUrl` / `url` or base64 `data`, handle cleanly.
      final contentType = (response.headers['content-type'] ?? '').toLowerCase();
      if (contentType.contains('application/json')) {
        final parsed = jsonDecode(response.body);
        if (parsed is Map) {
          final base64Str = parsed['base64'] ?? parsed['data'];
          if (base64Str is String && base64Str.isNotEmpty) {
            return Uint8List.fromList(base64Decode(base64Str));
          }
          final dlUrl = parsed['downloadUrl'] ?? parsed['url'];
          if (dlUrl is String && dlUrl.isNotEmpty) {
            final dlResp = await client
                .get(Uri.parse(dlUrl))
                .timeout(const Duration(seconds: 60));
            if (dlResp.statusCode >= 200 && dlResp.statusCode < 300) {
              return dlResp.bodyBytes;
            }
          }
        }
        throw const FormatException(
          'Conversion API returned JSON without converted file bytes or downloadUrl.',
        );
      }

      if (response.bodyBytes.isEmpty) {
        throw const FormatException('Conversion server returned an empty file.');
      }

      return response.bodyBytes;
    } finally {
      if (ownsClient) client.close();
    }
  }
}

final officeConverterServiceProvider = Provider<OfficeConverterService>((ref) {
  return OfficeConverterService(historyDb: ref.watch(historyDbProvider));
});
