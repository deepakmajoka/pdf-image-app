import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:offlineerp/core/database/history_db.dart';
import 'package:offlineerp/features/online_tools/presentation/ocr_translator_screen.dart';
import 'package:offlineerp/features/online_tools/presentation/office_converter_screen.dart';
import 'package:offlineerp/features/online_tools/presentation/webpage_pdf_screen.dart';
import 'package:offlineerp/features/online_tools/services/ocr_translator_service.dart';
import 'package:offlineerp/features/online_tools/services/office_converter_service.dart';
import 'package:offlineerp/features/online_tools/services/webpage_to_pdf_service.dart';
import 'package:offlineerp/features/tools/domain/tool_definition.dart';

void main() {
  test('WebpageToPdfService strips ads/navbars and builds clean reader PDF', () async {
    const sampleHtml = '''
      <html>
        <head>
          <title>Clean Tech Article</title>
          <script>console.log("tracker");</script>
          <style>.ad { display:block; }</style>
        </head>
        <body>
          <nav><a href="/">Home</a><a href="/login">Login</a></nav>
          <div class="cookie-banner">Accept cookies</div>
          <div class="advertisement">Buy now!</div>
          <article>
            <h1>Offline-First Engineering</h1>
            <p>Local-first apps protect user privacy and work reliably everywhere.</p>
            <h2>Core Principle</h2>
            <p>Store data on device first and prompt cleanly before network actions.</p>
          </article>
          <footer>Copyright 2026</footer>
        </body>
      </html>
    ''';

    final mockClient = MockClient((req) async {
      return http.Response(sampleHtml, 200);
    });

    final service = WebpageToPdfService(client: mockClient);
    final article = await service.fetchAndClean('example.com/article');

    expect(article.title, 'Offline-First Engineering');
    expect(article.markdownContent, contains('Local-first apps protect user privacy'));
    expect(article.markdownContent, isNot(contains('tracker')));
    expect(article.markdownContent, isNot(contains('Accept cookies')));
    expect(article.markdownContent, isNot(contains('Buy now!')));

    final pdfBytes = await service.buildArticlePdf(
      title: article.title,
      markdownContent: article.markdownContent,
    );
    expect(String.fromCharCodes(pdfBytes.take(5)), '%PDF-');
  });

  test('OcrTranslatorService translates via REST API and exports Unicode Hindi PDF', () async {
    final mockClient = MockClient((req) async {
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      expect(body['target'], 'hi');
      return http.Response.bytes(
        utf8.encode(
          jsonEncode({'translatedText': 'नमस्ते, यह एक परीक्षण दस्तावेज़ है।'}),
        ),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });

    final service = OcrTranslatorService(
      historyDb: HistoryDb(),
      httpClient: mockClient,
    );

    final translated = await service.translate(
      sourceText: 'Hello, this is a test document.',
      targetLangCode: 'hi',
      provider: TranslationProviderType.customRest,
      customEndpointUrl: 'https://translate.example.com/translate',
    );
    expect(translated, 'नमस्ते, यह एक परीक्षण दस्तावेज़ है।');

    final pdfBytes = await service.exportTranslationPdf(
      title: 'Hindi Translation',
      translatedText: translated,
      targetLanguageName: 'Hindi (हिन्दी)',
      originalText: 'Hello, this is a test document.',
    );
    expect(String.fromCharCodes(pdfBytes.take(5)), '%PDF-');
  });

  test('OfficeConverterService handles Gotenberg & Custom REST API conversions', () async {
    final fakePdf = Uint8List.fromList('%PDF-1.4 mock converted'.codeUnits);

    final mockClient = MockClient((req) async {
      expect(req.url.path, contains('/forms/libreoffice/convert'));
      return http.Response.bytes(
        fakePdf,
        200,
        headers: {'content-type': 'application/pdf'},
      );
    });

    final service = OfficeConverterService(
      historyDb: HistoryDb(),
      httpClient: mockClient,
    );

    final converted = await service.convertDocument(
      fileBytes: Uint8List.fromList([1, 2, 3, 4]),
      fileName: 'report.docx',
      direction: OfficeConvertDirection.officeToPdf,
      config: const OfficeConverterConfig(
        backend: OfficeConvertBackend.gotenberg,
        baseUrl: 'https://gotenberg.example.com',
      ),
    );
    expect(converted, fakePdf);
  });

  testWidgets('Phase 11 online tools call requireInternet on open when offline', (
    tester,
  ) async {
    expect(ToolCatalog.all.any((t) => t.id == 'webpage_pdf' && t.isReady), isTrue);
    expect(ToolCatalog.all.any((t) => t.id == 'ocr_translator' && t.isReady), isTrue);
    expect(ToolCatalog.all.any((t) => t.id == 'office_converter' && t.isReady), isTrue);

    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        child: MaterialApp(
          home: WebpagePdfScreen(internetChecker: () async => false),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Internet Required: Please turn on Mobile Data or Wi-Fi to use Webpage URL to Clean PDF',
      ),
      findsOneWidget,
    );

    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        child: MaterialApp(
          home: OcrTranslatorScreen(
            initialSourceText: 'Scanned sample text',
            internetChecker: () async => false,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Internet Required: Please turn on Mobile Data or Wi-Fi to use OCR Text Translator',
      ),
      findsOneWidget,
    );

    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        child: MaterialApp(
          home: OfficeConverterScreen(internetChecker: () async => false),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Internet Required: Please turn on Mobile Data or Wi-Fi to use Office Document Converter (DOCX/XLSX/PPTX)',
      ),
      findsOneWidget,
    );
  });

  testWidgets(
    'OfficeConverterScreen Backend Service dropdown renders without overflow on narrow phones',
    (tester) async {
      tester.view.physicalSize = const Size(320, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: OfficeConverterScreen(
              checkInternetOnOpen: false,
              internetChecker: () async => true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Gotenberg (Self-Hosted / Open Source)'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
