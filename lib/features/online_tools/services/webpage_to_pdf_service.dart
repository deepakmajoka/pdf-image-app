import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:http/http.dart' as http;

import 'unicode_pdf_helper.dart';

/// Cleaned reader-mode webpage article extracted via `html` parser.
class WebpageArticle {
  const WebpageArticle({
    required this.title,
    required this.sourceUrl,
    required this.markdownContent,
    required this.wordCount,
  });

  final String title;
  final String sourceUrl;
  final String markdownContent;
  final int wordCount;
}

/// Fetches live webpages (`http`), strips ads/navbars (`html`), and builds PDFs.
class WebpageToPdfService {
  WebpageToPdfService({http.Client? client}) : _client = client;

  final http.Client? _client;

  static const Set<String> _noiseTags = <String>{
    'script',
    'style',
    'noscript',
    'svg',
    'nav',
    'header',
    'footer',
    'aside',
    'iframe',
    'form',
    'button',
    'input',
    'select',
    'textarea',
    'figure',
  };

  /// Normalizes a user-pasted URL into an `http`/`https` [Uri].
  static Uri parseUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('Enter a webpage URL first.');
    }
    final withScheme = trimmed.startsWith('http://') ||
            trimmed.startsWith('https://')
        ? trimmed
        : 'https://$trimmed';
    final uri = Uri.tryParse(withScheme);
    if (uri == null || !uri.hasAuthority || uri.host.isEmpty) {
      throw FormatException('Invalid URL: "$trimmed"');
    }
    return uri;
  }

  /// Fetches [rawUrl] over HTTP and extracts clean reader-mode text.
  Future<WebpageArticle> fetchAndClean(String rawUrl) async {
    final uri = parseUrl(rawUrl);
    final client = _client ?? http.Client();
    final ownsClient = _client == null;

    try {
      final response = await client
          .get(
            uri,
            headers: const <String, String>{
              'User-Agent': 'PDFScannerOffline/1.0 ReaderMode',
              'Accept': 'text/html,application/xhtml+xml,*/*;q=0.8',
            },
          )
          .timeout(const Duration(seconds: 20));

      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception(
          'Server returned HTTP ${response.statusCode} while fetching page.',
        );
      }

      final htmlBody = utf8.decode(response.bodyBytes, allowMalformed: true);
      return extractReaderContent(htmlBody, sourceUrl: uri.toString());
    } finally {
      if (ownsClient) client.close();
    }
  }

  /// Strips ads, navbars, cookie banners, and extracts clean reader Markdown.
  WebpageArticle extractReaderContent(
    String rawHtml, {
    required String sourceUrl,
  }) {
    final doc = html_parser.parse(rawHtml);

    // Extract page title before cleaning headers.
    final titleElement =
        doc.querySelector('h1') ?? doc.querySelector('title');
    final pageTitle =
        _collapseWhitespace(titleElement?.text ?? '')
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
    final effectiveTitle = pageTitle.isEmpty ? 'Web Article' : pageTitle;

    // Remove noise tags and obvious ad/cookie/sidebar containers.
    for (final tag in _noiseTags) {
      doc.querySelectorAll(tag).forEach((el) => el.remove());
    }
    doc
        .querySelectorAll(
          '[role="navigation"], [role="banner"], [aria-hidden="true"]',
        )
        .forEach((el) => el.remove());

    for (final el in doc.querySelectorAll('*')) {
      final cls = (el.attributes['class'] ?? '').toLowerCase();
      final id = (el.attributes['id'] ?? '').toLowerCase();
      if (_looksLikeNoise(cls) || _looksLikeNoise(id)) {
        el.remove();
      }
    }

    final root =
        doc.querySelector('article') ??
        doc.querySelector('main') ??
        doc.querySelector('[role="main"]') ??
        doc.body;

    final buffer = StringBuffer();
    buffer.writeln('# $effectiveTitle');
    buffer.writeln();
    buffer.writeln('Source: $sourceUrl');
    buffer.writeln();
    buffer.writeln('---');
    buffer.writeln();

    final seenBlocks = <String>{};
    if (root != null) {
      final blocks = root.querySelectorAll(
        'h1, h2, h3, h4, p, li, blockquote, pre',
      );
      if (blocks.isNotEmpty) {
        for (final node in blocks) {
          final text = _collapseWhitespace(node.text);
          if (text.length < 3) continue;
          if (!seenBlocks.add(text)) continue;
          _appendFormattedBlock(buffer, node, text);
        }
      } else {
        final fallback = _collapseWhitespace(root.text);
        if (fallback.isNotEmpty) {
          buffer.writeln(fallback);
        }
      }
    }

    final markdown = buffer.toString().trim();
    final words = markdown
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .length;

    if (words < 5) {
      throw const FormatException(
        'Could not find readable article content on this page.',
      );
    }

    return WebpageArticle(
      title: effectiveTitle,
      sourceUrl: sourceUrl,
      markdownContent: markdown,
      wordCount: words,
    );
  }

  /// Renders a cleaned [WebpageArticle] (or edited reader text) into a multi-page PDF.
  Future<Uint8List> buildArticlePdf({
    required String title,
    required String markdownContent,
  }) {
    return UnicodePdfHelper.buildReadablePdf(
      title: '',
      content: markdownContent,
    );
  }

  static void _appendFormattedBlock(
    StringBuffer buffer,
    dom.Element node,
    String text,
  ) {
    final tag = node.localName?.toLowerCase() ?? 'p';
    switch (tag) {
      case 'h1':
        buffer.writeln('# $text\n');
      case 'h2':
        buffer.writeln('## $text\n');
      case 'h3':
      case 'h4':
        buffer.writeln('### $text\n');
      case 'li':
        buffer.writeln('- $text');
      case 'blockquote':
        buffer.writeln('> $text\n');
      default:
        buffer.writeln('$text\n');
    }
  }

  static bool _looksLikeNoise(String token) {
    if (token.isEmpty) return false;
    return token.contains('advert') ||
        token.contains('ad-slot') ||
        token.contains('adsense') ||
        token.contains('cookie') ||
        token.contains('consent') ||
        token.contains('navbar') ||
        token.contains('sidebar') ||
        token.contains('promo') ||
        token.contains('newsletter') ||
        token.contains('social-share');
  }

  static String _collapseWhitespace(String input) {
    return input.replaceAll(RegExp(r'\s+'), ' ').trim();
  }
}

final webpageToPdfServiceProvider = Provider<WebpageToPdfService>((ref) {
  return WebpageToPdfService();
});
