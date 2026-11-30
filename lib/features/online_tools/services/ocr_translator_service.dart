import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:translator/translator.dart';

import '../../../core/database/history_db.dart';
import '../../converters/services/doc_to_pdf_service.dart';
import 'unicode_pdf_helper.dart';

/// Supported target/source languages for OCR Text Translation.
class TranslationLanguage {
  const TranslationLanguage(this.code, this.name);

  final String code;
  final String name;

  static const TranslationLanguage autoDetect = TranslationLanguage(
    'auto',
    'Auto Detect',
  );

  static const List<TranslationLanguage> targets = <TranslationLanguage>[
    TranslationLanguage('hi', 'Hindi (हिन्दी)'),
    TranslationLanguage('en', 'English'),
    TranslationLanguage('mr', 'Marathi (मराठी)'),
    TranslationLanguage('ta', 'Tamil (தமிழ்)'),
    TranslationLanguage('te', 'Telugu (తెలుగు)'),
    TranslationLanguage('bn', 'Bengali (বাংলা)'),
    TranslationLanguage('gu', 'Gujarati (ગુજરાતી)'),
    TranslationLanguage('kn', 'Kannada (ಕನ್ನಡ)'),
    TranslationLanguage('ml', 'Malayalam (മലയാളം)'),
    TranslationLanguage('pa', 'Punjabi (ਪੰਜਾਬੀ)'),
    TranslationLanguage('ur', 'Urdu (اردو)'),
    TranslationLanguage('es', 'Spanish'),
    TranslationLanguage('fr', 'French'),
    TranslationLanguage('de', 'German'),
    TranslationLanguage('ar', 'Arabic'),
    TranslationLanguage('ja', 'Japanese'),
  ];
}

enum TranslationProviderType {
  builtIn('Built-in Translator'),
  customRest('Custom LibreTranslate / REST API');

  const TranslationProviderType(this.label);

  final String label;
}

/// Translates OCR or user-entered text online into Hindi, English & regional
/// languages and exports clean Unicode PDFs.
class OcrTranslatorService {
  OcrTranslatorService({
    required HistoryDb historyDb,
    GoogleTranslator? translator,
    http.Client? httpClient,
  }) : _historyDb = historyDb,
       _translator = translator ?? GoogleTranslator(),
       _httpClient = httpClient;

  static const String _endpointSettingKey = 'ocr_translator_endpoint';
  static const String _apiKeySettingKey = 'ocr_translator_api_key';

  final HistoryDb _historyDb;
  final GoogleTranslator _translator;
  final http.Client? _httpClient;

  /// Loads any saved custom translation REST endpoint + API key from SQLite.
  Future<({String endpoint, String apiKey})> loadCustomConfig() async {
    final endpoint = await _historyDb.getSetting(_endpointSettingKey) ?? '';
    final apiKey = await _historyDb.getSetting(_apiKeySettingKey) ?? '';
    return (endpoint: endpoint, apiKey: apiKey);
  }

  /// Saves custom translation REST endpoint + optional API key locally.
  Future<void> saveCustomConfig({
    required String endpoint,
    required String apiKey,
  }) async {
    await _historyDb.setSetting(_endpointSettingKey, endpoint.trim());
    await _historyDb.setSetting(_apiKeySettingKey, apiKey.trim());
  }

  /// Splits long text cleanly under [maxChunkChars] at line/word boundaries so
  /// long scanned documents translate reliably without hitting query limits.
  static List<String> chunkText(String text, {int maxChunkChars = 2200}) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return const <String>[];
    if (trimmed.length <= maxChunkChars) return <String>[trimmed];

    final chunks = <String>[];
    var start = 0;
    while (start < trimmed.length) {
      var end = math.min(start + maxChunkChars, trimmed.length);
      if (end < trimmed.length) {
        final nl = trimmed.lastIndexOf('\n', end);
        final sp = trimmed.lastIndexOf(' ', end);
        if (nl > start + maxChunkChars ~/ 2) {
          end = nl + 1;
        } else if (sp > start + maxChunkChars ~/ 2) {
          end = sp + 1;
        }
      }
      chunks.add(trimmed.substring(start, end).trim());
      start = end;
    }
    return chunks.where((c) => c.isNotEmpty).toList();
  }

  /// Translates [sourceText] into [targetLangCode] via built-in `translator`
  /// package or custom LibreTranslate-compatible JSON REST endpoint.
  Future<String> translate({
    required String sourceText,
    required String targetLangCode,
    String sourceLangCode = 'auto',
    TranslationProviderType provider = TranslationProviderType.builtIn,
    String? customEndpointUrl,
    String? apiKey,
    void Function(int currentChunk, int totalChunks)? onProgress,
  }) async {
    final chunks = chunkText(sourceText);
    if (chunks.isEmpty) {
      throw ArgumentError('Enter or scan text before translating.');
    }

    if (provider == TranslationProviderType.customRest) {
      final urlText = customEndpointUrl?.trim() ?? '';
      if (urlText.isEmpty) {
        throw ArgumentError('Enter a custom translation REST endpoint URL.');
      }
      return _translateViaCustomRest(
        chunks: chunks,
        sourceLang: sourceLangCode,
        targetLang: targetLangCode,
        endpointUrl: urlText,
        apiKey: apiKey?.trim(),
        onProgress: onProgress,
      );
    }

    final out = StringBuffer();
    for (var i = 0; i < chunks.length; i++) {
      onProgress?.call(i + 1, chunks.length);
      final translated = await _translator.translate(
        chunks[i],
        from: sourceLangCode,
        to: targetLangCode,
      );
      if (out.isNotEmpty) out.writeln();
      out.write(translated.text);
    }
    return out.toString().trim();
  }

  Future<String> _translateViaCustomRest({
    required List<String> chunks,
    required String sourceLang,
    required String targetLang,
    required String endpointUrl,
    String? apiKey,
    void Function(int currentChunk, int totalChunks)? onProgress,
  }) async {
    final uri = Uri.tryParse(endpointUrl);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      throw FormatException('Invalid REST endpoint URL: "$endpointUrl"');
    }

    final client = _httpClient ?? http.Client();
    final ownsClient = _httpClient == null;
    try {
      final out = StringBuffer();
      for (var i = 0; i < chunks.length; i++) {
        onProgress?.call(i + 1, chunks.length);
        final payload = <String, Object?>{
          'q': chunks[i],
          'source': sourceLang,
          'target': targetLang,
          'format': 'text',
          if (apiKey != null && apiKey.isNotEmpty) 'api_key': apiKey,
        };
        final headers = <String, String>{
          'Content-Type': 'application/json',
          if (apiKey != null && apiKey.isNotEmpty)
            'Authorization': 'Bearer $apiKey',
        };
        final resp = await client
            .post(uri, headers: headers, body: jsonEncode(payload))
            .timeout(const Duration(seconds: 25));
        final respBody = utf8.decode(resp.bodyBytes, allowMalformed: true);
        if (resp.statusCode < 200 || resp.statusCode >= 300) {
          throw Exception('Translation API HTTP ${resp.statusCode}: $respBody');
        }
        final decoded = jsonDecode(respBody);
        final translatedText = decoded is Map
            ? (decoded['translatedText'] ??
                  decoded['translation'] ??
                  decoded['text'])
                ?.toString()
            : null;
        if (translatedText == null || translatedText.trim().isEmpty) {
          throw const FormatException(
            'Translation API response missing "translatedText" field.',
          );
        }
        if (out.isNotEmpty) out.writeln();
        out.write(translatedText.trim());
      }
      return out.toString().trim();
    } finally {
      if (ownsClient) client.close();
    }
  }

  /// Exports translated text (with optional original text) to a readable PDF.
  Future<Uint8List> exportTranslationPdf({
    required String title,
    required String translatedText,
    required String targetLanguageName,
    String? originalText,
  }) {
    final body = StringBuffer()
      ..writeln('Language: $targetLanguageName')
      ..writeln()
      ..writeln(translatedText.trim());

    if (originalText != null && originalText.trim().isNotEmpty) {
      body
        ..writeln()
        ..writeln('--- Original OCR Text ---')
        ..writeln(originalText.trim());
    }

    return UnicodePdfHelper.buildReadablePdf(
      title: title,
      content: body.toString(),
      latinFormat: DocInputFormat.txt,
    );
  }
}

final ocrTranslatorServiceProvider = Provider<OcrTranslatorService>((ref) {
  return OcrTranslatorService(historyDb: ref.watch(historyDbProvider));
});
