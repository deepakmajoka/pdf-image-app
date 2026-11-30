import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';

/// Supported offline QR code content builders.
enum QrTemplateType {
  textUrl('Text / URL'),
  wifi('Wi-Fi'),
  vCard('Contact vCard'),
  upi('UPI Payment');

  const QrTemplateType(this.label);

  final String label;
}

/// Generates offline QR code PNG images with a solid white quiet zone.
class QrGeneratorService {
  /// Builds an official UPI deep-link URI: `upi://pay?pa=...&pn=...&am=...&cu=INR`.
  static String buildUpiPaymentUri({
    required String upiId,
    required String payeeName,
    String? amount,
    String? note,
  }) {
    final pa = upiId.trim();
    if (pa.isEmpty) return '';
    final params = <String, String>{
      'pa': pa,
      if (payeeName.trim().isNotEmpty) 'pn': payeeName.trim(),
      if (amount != null && amount.trim().isNotEmpty) 'am': amount.trim(),
      if (note != null && note.trim().isNotEmpty) 'tn': note.trim(),
      'cu': 'INR',
    };
    return Uri(scheme: 'upi', host: 'pay', queryParameters: params).toString();
  }

  /// Builds a standard offline Wi-Fi QR payload (`WIFI:T:...;S:...;P:...;;`).
  static String buildWifiPayload({
    required String ssid,
    String password = '',
    String security = 'WPA',
    bool hidden = false,
  }) {
    final trimmedSsid = ssid.trim();
    if (trimmedSsid.isEmpty) return '';
    final escapedSsid = trimmedSsid.replaceAll(';', r'\;').replaceAll(':', r'\:');
    final escapedPwd = password.replaceAll(';', r'\;').replaceAll(':', r'\:');
    final type = security.trim().isEmpty ? 'WPA' : security.trim();
    final passPart = type == 'nopass' ? '' : 'P:$escapedPwd;';
    final hiddenPart = hidden ? 'H:true;' : '';
    return 'WIFI:T:$type;S:$escapedSsid;$passPart$hiddenPart;';
  }

  /// Builds a standard Contact vCard 3.0 payload.
  static String buildVCardPayload({
    required String fullName,
    required String phone,
    String email = '',
    String org = '',
  }) {
    final name = fullName.trim();
    final tel = phone.trim();
    if (name.isEmpty && tel.isEmpty) return '';
    final lines = <String>[
      'BEGIN:VCARD',
      'VERSION:3.0',
      if (name.isNotEmpty) 'FN:$name',
      if (tel.isNotEmpty) 'TEL:$tel',
      if (email.trim().isNotEmpty) 'EMAIL:${email.trim()}',
      if (org.trim().isNotEmpty) 'ORG:${org.trim()}',
      'END:VCARD',
    ];
    return lines.join('\n');
  }

  /// Renders [data] into a crisp white-background PNG image of [sizePx] × [sizePx].
  Future<Uint8List> generateQrPngBytes({
    required String data,
    int sizePx = 1024,
    Color foregroundColor = const Color(0xFF0F172A),
    int errorCorrectionLevel = QrErrorCorrectLevel.M,
  }) async {
    if (data.trim().isEmpty) {
      throw ArgumentError('QR content cannot be empty.');
    }

    final totalSize = sizePx.toDouble();
    final padding = (totalSize * 0.08).roundToDouble();
    final qrDrawSize = totalSize - padding * 2;

    final painter = QrPainter(
      data: data,
      version: QrVersions.auto,
      errorCorrectionLevel: errorCorrectionLevel,
      gapless: true,
      eyeStyle: QrEyeStyle(
        eyeShape: QrEyeShape.square,
        color: foregroundColor,
      ),
      dataModuleStyle: QrDataModuleStyle(
        dataModuleShape: QrDataModuleShape.square,
        color: foregroundColor,
      ),
    );

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final bgPaint = Paint()..color = Colors.white;
    canvas.drawRect(Rect.fromLTWH(0, 0, totalSize, totalSize), bgPaint);

    canvas.save();
    canvas.translate(padding, padding);
    painter.paint(canvas, Size(qrDrawSize, qrDrawSize));
    canvas.restore();

    final picture = recorder.endRecording();
    final uiImage = await picture.toImage(sizePx, sizePx);
    try {
      final byteData = await uiImage.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) {
        throw StateError('Failed to encode QR code as PNG.');
      }
      return byteData.buffer.asUint8List();
    } finally {
      uiImage.dispose();
    }
  }
}

final qrGeneratorServiceProvider = Provider<QrGeneratorService>((ref) {
  return QrGeneratorService();
});
