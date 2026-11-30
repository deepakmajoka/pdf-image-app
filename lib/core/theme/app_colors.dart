import 'package:flutter/material.dart';

/// Professional Indigo & Slate color palette for DocForge Offline.
abstract final class AppColors {
  // Brand Indigo
  static const Color indigoPrimary = Color(0xFF4F46E5);
  static const Color indigoPrimaryDark = Color(0xFF818CF8);
  static const Color indigoContainerLight = Color(0xFFE0E7FF);
  static const Color indigoContainerDark = Color(0xFF312E81);

  // Accent Slate / Teal
  static const Color slateSecondary = Color(0xFF475569);
  static const Color slateSecondaryDark = Color(0xFF94A3B8);
  static const Color tealAccent = Color(0xFF0D9488);
  static const Color tealAccentDark = Color(0xFF2DD4BF);

  // Light Surfaces (Slate tint)
  static const Color lightBackground = Color(0xFFF8FAFC);
  static const Color lightSurface = Color(0xFFFFFFFF);
  static const Color lightSurfaceVariant = Color(0xFFF1F5F9);
  static const Color lightOutline = Color(0xFFCBD5E1);
  static const Color lightOutlineVariant = Color(0xFFE2E8F0);
  static const Color lightTextPrimary = Color(0xFF0F172A);
  static const Color lightTextSecondary = Color(0xFF475569);

  // Dark Surfaces (Deep Slate)
  static const Color darkBackground = Color(0xFF0F172A);
  static const Color darkSurface = Color(0xFF1E293B);
  static const Color darkSurfaceVariant = Color(0xFF334155);
  static const Color darkOutline = Color(0xFF475569);
  static const Color darkOutlineVariant = Color(0xFF334155);
  static const Color darkTextPrimary = Color(0xFFF8FAFC);
  static const Color darkTextSecondary = Color(0xFF94A3B8);

  // Semantic & Tool Category Colors
  static const Color success = Color(0xFF16A34A);
  static const Color warning = Color(0xFFD97706);
  static const Color error = Color(0xFFDC2626);
  static const Color pdfRed = Color(0xFFE11D48);
  static const Color imageBlue = Color(0xFF2563EB);
  static const Color scannerEmerald = Color(0xFF059669);
  static const Color securityAmber = Color(0xFFD97706);
}
