import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_contacts/flutter_contacts.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Parsed structured fields from a scanned visiting / business card.
class ParsedBusinessCard {
  const ParsedBusinessCard({
    required this.name,
    required this.phones,
    required this.email,
    required this.website,
    required this.company,
    required this.jobTitle,
    required this.rawText,
  });

  final String name;
  final List<String> phones;
  final String email;
  final String website;
  final String company;
  final String jobTitle;
  final String rawText;
}

/// Thrown when OS contact permissions are denied or restricted.
class ContactPermissionException implements Exception {
  ContactPermissionException(this.message, {this.isPermanent = false});

  final String message;
  final bool isPermanent;

  @override
  String toString() => message;
}

typedef BusinessCardOcrFn = Future<String> Function(File uprightFile);

/// Offline Business Card OCR parser, `.vcf` vCard builder, and Phone Contact writer.
class BusinessCardService {
  BusinessCardService({BusinessCardOcrFn? ocrFn})
    : _ocrFn = ocrFn ?? _defaultMlKitOcr;

  final BusinessCardOcrFn _ocrFn;

  static final RegExp _emailRegex = RegExp(
    r'[a-zA-Z0-9._%+\-]+@[a-zA-Z0-9.\-]+\.[a-zA-Z]{2,}',
    caseSensitive: false,
  );

  static final RegExp _urlRegex = RegExp(
    r'(?:https?:\/\/|www\.)[^\s,;<>]+|\b[a-zA-Z0-9\-]{2,}\.(?:com|in|co\.in|org|net|io|ai|edu|gov|biz|info|co|app|dev|tech)(?:\/[^\s,;<>]*)?',
    caseSensitive: false,
  );

  static final RegExp _phoneCandidateRegex = RegExp(
    r'(?:\+?\d{1,3}[\s.\-]?)?(?:\(?\d{2,5}\)?[\s.\-]?)?\d{3,5}[\s.\-]?\d{3,6}',
  );

  static const Set<String> _companyHints = <String>{
    'pvt',
    'ltd',
    'limited',
    'llp',
    'inc',
    'corp',
    'corporation',
    'solutions',
    'technologies',
    'tech',
    'systems',
    'enterprises',
    'enterprise',
    'studio',
    'studios',
    'associates',
    'consultancy',
    'consulting',
    'clinic',
    'hospital',
    'traders',
    'group',
    'foundation',
    'agencies',
    'agency',
    'labs',
    'industries',
    'services',
    'logistics',
    'holdings',
  };

  static const Set<String> _titleHints = <String>{
    'ceo',
    'cto',
    'cfo',
    'coo',
    'founder',
    'co-founder',
    'director',
    'manager',
    'lead',
    'engineer',
    'developer',
    'architect',
    'consultant',
    'advocate',
    'executive',
    'partner',
    'head',
    'officer',
    'president',
    'vice president',
    'vp',
    'specialist',
    'analyst',
    'supervisor',
    'accountant',
    'doctor',
  };

  static const Set<String> _addressHints = <String>{
    'road',
    'rd',
    'street',
    'st',
    'floor',
    'plot',
    'sector',
    'block',
    'suite',
    'building',
    'tower',
    'park',
    'nagar',
    'colony',
    'marg',
    'india',
    'delhi',
    'mumbai',
    'bengaluru',
    'bangalore',
    'pune',
    'hyderabad',
    'chennai',
    'kolkata',
    'noida',
    'gurugram',
    'pin',
  };

  /// Runs EXIF-upright normalization + offline Google ML Kit OCR, then parses fields.
  Future<ParsedBusinessCard> scanAndParseCard(File imageFile) async {
    if (!await imageFile.exists()) {
      throw ArgumentError('Selected business card image does not exist.');
    }

    final rawBytes = await imageFile.readAsBytes();
    final uprightBytes = await Isolate.run(() => _bakeUprightJpeg(rawBytes));

    final tempDir = await getTemporaryDirectory();
    final tempFile = File(
      p.join(
        tempDir.path,
        'bizcard_${DateTime.now().microsecondsSinceEpoch}.jpg',
      ),
    );
    await tempFile.writeAsBytes(uprightBytes, flush: true);

    try {
      final rawText = await _ocrFn(tempFile);
      return parseBusinessCardText(rawText);
    } finally {
      if (await tempFile.exists()) {
        await tempFile.delete();
      }
    }
  }

  /// Pure RegEx & heuristic extractor converting raw card text into structured fields.
  static ParsedBusinessCard parseBusinessCardText(String rawText) {
    final lines = rawText
        .split(RegExp(r'[\r\n]+'))
        .map((l) => l.replaceAll(RegExp(r'\s+'), ' ').trim())
        .where((l) => l.isNotEmpty)
        .toList(growable: false);

    // 1. Email
    String email = '';
    for (final line in lines) {
      final m = _emailRegex.firstMatch(line);
      if (m != null) {
        email = m.group(0)!.trim();
        break;
      }
    }

    // 2. Website (skip substrings matching the extracted email domain)
    String website = '';
    for (final line in lines) {
      for (final m in _urlRegex.allMatches(line)) {
        final candidate = m.group(0)!.trim();
        final start = m.start;
        final isPartOfEmail =
            (start > 0 && line[start - 1] == '@') ||
            (email.isNotEmpty &&
                line.toLowerCase().contains(email.toLowerCase()) &&
                email.toLowerCase().endsWith(candidate.toLowerCase()));
        if (isPartOfEmail) continue;
        website = candidate.startsWith(RegExp(r'https?:\/\/', caseSensitive: false))
            ? candidate
            : 'https://$candidate';
        break;
      }
      if (website.isNotEmpty) break;
    }

    // 3. Phone Numbers (deduplicated, 7..15 digits, ignoring standalone PIN/year)
    final phones = <String>[];
    final seenDigits = <String>{};
    for (final line in lines) {
      // Remove email/website portions before phone matching so digits inside domains aren't captured
      var cleanedLine = line;
      if (email.isNotEmpty) cleanedLine = cleanedLine.replaceAll(email, ' ');
      if (website.isNotEmpty) {
        cleanedLine = cleanedLine.replaceAll(
          website.replaceFirst(RegExp(r'^https?:\/\/'), ''),
          ' ',
        );
      }

      for (final m in _phoneCandidateRegex.allMatches(cleanedLine)) {
        final rawMatch = m.group(0)!.trim();
        final digitsOnly = rawMatch.replaceAll(RegExp(r'\D'), '');
        if (digitsOnly.length < 8 || digitsOnly.length > 15) continue;
        // Skip PIN code + street numbers unless clearly phone length (>=10 or starts with +/0)
        if (digitsOnly.length == 8 && !rawMatch.contains('-') && !rawMatch.contains(' ')) {
          continue;
        }
        final canonical = digitsOnly.length >= 10
            ? digitsOnly.substring(digitsOnly.length - 10)
            : digitsOnly;
        if (seenDigits.add(canonical)) {
          phones.add(rawMatch);
        }
      }
    }

    // Classify remaining descriptive lines into company, jobTitle, name
    String company = '';
    String jobTitle = '';
    String name = '';

    final nonContactLines = <String>[];
    for (final line in lines) {
      final hasEmail = _emailRegex.hasMatch(line);
      final lower = line.toLowerCase();
      final tokens = lower
          .replaceAll(RegExp(r'[^a-z0-9\s\-]'), ' ')
          .split(RegExp(r'\s+'))
          .where((t) => t.isNotEmpty)
          .toList();

      final hasPhoneDigits =
          _phoneCandidateRegex
              .allMatches(line)
              .any((m) => m.group(0)!.replaceAll(RegExp(r'\D'), '').length >= 8);
      final isUrlLine =
          website.isNotEmpty &&
          lower.contains(
            website.replaceFirst(RegExp(r'^https?:\/\/'), '').toLowerCase(),
          ) &&
          tokens.length <= 2;

      if (hasEmail || hasPhoneDigits || isUrlLine) {
        // Still allow catching inline company prefix if line starts with company + phone? Usually separate lines on business cards.
        continue;
      }

      if (company.isEmpty &&
          tokens.any((t) => _companyHints.contains(t))) {
        company = line;
        continue;
      }

      if (jobTitle.isEmpty &&
          (tokens.any((t) => _titleHints.contains(t)) ||
              lower.contains('vice president'))) {
        jobTitle = line;
        continue;
      }

      final looksLikeAddress =
          tokens.any((t) => _addressHints.contains(t)) ||
          RegExp(r'\b\d{5,6}\b').hasMatch(line) ||
          line.contains(',') && tokens.length >= 5;
      if (looksLikeAddress) continue;

      nonContactLines.add(line);
    }

    // Choose Person Name from clean candidate lines (prefer 2..4 alphabetic words)
    for (final candidate in nonContactLines) {
      final alphaWords = candidate
          .replaceAll(RegExp(r'^(?:Mr\.?|Ms\.?|Mrs\.?|Dr\.?|Er\.?)\s+', caseSensitive: false), '')
          .split(RegExp(r'\s+'))
          .where((w) => RegExp(r"^[A-Za-z.'\-]{2,}$").hasMatch(w))
          .toList();
      if (alphaWords.length >= 2 && alphaWords.length <= 4 && !RegExp(r'\d').hasMatch(candidate)) {
        name = candidate;
        break;
      }
    }
    if (name.isEmpty && nonContactLines.isNotEmpty) {
      name = nonContactLines.first;
    }

    // If company wasn't explicitly suffixed, pick next prominent non-name line (e.g. ALL CAPS header)
    if (company.isEmpty) {
      for (final candidate in nonContactLines) {
        if (candidate == name) continue;
        company = candidate;
        break;
      }
    }

    return ParsedBusinessCard(
      name: name,
      phones: phones,
      email: email,
      website: website,
      company: company,
      jobTitle: jobTitle,
      rawText: rawText,
    );
  }

  /// Constructs a `flutter_contacts` [Contact] model from edited fields.
  Contact buildContact({
    required String fullName,
    required List<String> phones,
    String email = '',
    String website = '',
    String company = '',
    String jobTitle = '',
  }) {
    final trimmedName = fullName.trim();
    final nameParts = trimmedName
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .toList();
    final first = nameParts.isNotEmpty ? nameParts.first : company.trim();
    final middle = nameParts.length > 2
        ? nameParts.sublist(1, nameParts.length - 1).join(' ')
        : null;
    final last = nameParts.length > 1 ? nameParts.last : null;

    final phoneProps = <Phone>[];
    for (var i = 0; i < phones.length; i++) {
      final numStr = phones[i].trim();
      if (numStr.isEmpty) continue;
      phoneProps.add(
        Phone(
          number: numStr,
          label: Label(i == 0 ? PhoneLabel.mobile : PhoneLabel.work),
        ),
      );
    }

    return Contact(
      name: Name(first: first, middle: middle, last: last),
      phones: phoneProps,
      emails: email.trim().isEmpty
          ? const <Email>[]
          : <Email>[
              Email(
                address: email.trim(),
                label: const Label(EmailLabel.work),
              ),
            ],
      websites: website.trim().isEmpty
          ? const <Website>[]
          : <Website>[
              Website(
                url: website.trim(),
                label: const Label(WebsiteLabel.work),
              ),
            ],
      organizations: (company.trim().isEmpty && jobTitle.trim().isEmpty)
          ? const <Organization>[]
          : <Organization>[
              Organization(
                name: company.trim().isEmpty ? null : company.trim(),
                jobTitle: jobTitle.trim().isEmpty ? null : jobTitle.trim(),
              ),
            ],
    );
  }

  /// Saves the contact directly into the phone's OS address book via `FlutterContacts.create`.
  Future<String> saveToPhoneContacts(Contact contact) async {
    final status = await FlutterContacts.permissions.request(
      PermissionType.readWrite,
    );
    if (status == PermissionStatus.permanentlyDenied ||
        status == PermissionStatus.restricted) {
      throw ContactPermissionException(
        'Contacts permission is permanently denied. Open App Settings to allow Contacts access.',
        isPermanent: true,
      );
    }
    if (status != PermissionStatus.granted && status != PermissionStatus.limited) {
      throw ContactPermissionException(
        'Contacts permission is required to save this visiting card.',
      );
    }

    return FlutterContacts.create(contact);
  }

  /// Exports a standards-compliant RFC 2426 `.vcf` vCard string for local saving/sharing.
  String exportVCardString(Contact contact) {
    return FlutterContacts.vCard.export(contact, version: VCardVersion.v3);
  }

  static Future<String> _defaultMlKitOcr(File uprightFile) async {
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final input = InputImage.fromFilePath(uprightFile.path);
      final recognized = await recognizer.processImage(input);
      return recognized.text;
    } finally {
      await recognizer.close();
    }
  }
}

Uint8List _bakeUprightJpeg(Uint8List rawBytes) {
  final decoded = img.decodeImage(rawBytes);
  if (decoded == null) {
    throw StateError('Unable to decode business card image.');
  }
  var oriented = img.bakeOrientation(decoded);
  final maxSide = math.max(oriented.width, oriented.height);
  if (maxSide > 2200) {
    final scale = 2200 / maxSide;
    oriented = img.copyResize(
      oriented,
      width: math.max(1, (oriented.width * scale).round()),
      height: math.max(1, (oriented.height * scale).round()),
      interpolation: img.Interpolation.linear,
    );
  }
  return Uint8List.fromList(img.encodeJpg(oriented, quality: 92));
}

final businessCardServiceProvider = Provider<BusinessCardService>((ref) {
  return BusinessCardService();
});
