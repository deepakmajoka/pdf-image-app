/// Indian Govt Exam & Official Document photo/signature size presets.
class GovtExamPreset {
  const GovtExamPreset({
    required this.id,
    required this.title,
    required this.shortLabel,
    required this.category,
    required this.physicalSizeLabel,
    required this.ratioX,
    required this.ratioY,
    required this.recommendedWidthPx,
    required this.recommendedHeightPx,
    required this.minKb,
    required this.maxKb,
    required this.defaultTargetKb,
    required this.notes,
  });

  final String id;
  final String title;
  final String shortLabel;
  final String category;
  final String physicalSizeLabel;
  final double ratioX;
  final double ratioY;
  final int recommendedWidthPx;
  final int recommendedHeightPx;
  final int minKb;
  final int maxKb;
  final int defaultTargetKb;
  final String notes;

  String get sizeRangeLabel => '$minKb–$maxKb KB';
  String get dimensionsLabel => '$recommendedWidthPx×$recommendedHeightPx px';

  static const GovtExamPreset sscUpscPhoto = GovtExamPreset(
    id: 'ssc_upsc_photo',
    title: 'SSC / UPSC / IBPS Photo',
    shortLabel: 'SSC/UPSC Photo',
    category: 'Photo',
    physicalSizeLabel: '3.5 × 4.5 cm',
    ratioX: 3.5,
    ratioY: 4.5,
    recommendedWidthPx: 413,
    recommendedHeightPx: 531,
    minKb: 20,
    maxKb: 50,
    defaultTargetKb: 44,
    notes: 'Light/white background, face centered, JPG format 20–50 KB.',
  );

  static const GovtExamPreset sscUpscSignature = GovtExamPreset(
    id: 'ssc_upsc_signature',
    title: 'SSC / UPSC / IBPS Signature',
    shortLabel: 'Exam Signature',
    category: 'Signature',
    physicalSizeLabel: '6.0 × 2.0 cm (3:1)',
    ratioX: 3.0,
    ratioY: 1.0,
    recommendedWidthPx: 472,
    recommendedHeightPx: 189,
    minKb: 10,
    maxKb: 20,
    defaultTargetKb: 18,
    notes: 'Black/blue ink on plain white paper, JPG format 10–20 KB.',
  );

  static const GovtExamPreset panPhoto = GovtExamPreset(
    id: 'pan_photo',
    title: 'PAN Card Photo',
    shortLabel: 'PAN Photo',
    category: 'Photo',
    physicalSizeLabel: '2.5 × 3.5 cm',
    ratioX: 2.5,
    ratioY: 3.5,
    recommendedWidthPx: 295,
    recommendedHeightPx: 413,
    minKb: 20,
    maxKb: 50,
    defaultTargetKb: 42,
    notes: 'Color photo at 200–300 DPI equivalent, JPG format 20–50 KB.',
  );

  static const GovtExamPreset panSignature = GovtExamPreset(
    id: 'pan_signature',
    title: 'PAN Card Signature',
    shortLabel: 'PAN Signature',
    category: 'Signature',
    physicalSizeLabel: '4.5 × 2.0 cm',
    ratioX: 4.5,
    ratioY: 2.0,
    recommendedWidthPx: 531,
    recommendedHeightPx: 236,
    minKb: 10,
    maxKb: 50,
    defaultTargetKb: 35,
    notes: 'Clear signature across horizontal frame, JPG format 10–50 KB.',
  );

  static const GovtExamPreset postcard4x6 = GovtExamPreset(
    id: 'postcard_4x6',
    title: 'Postcard Photo (4×6 inch)',
    shortLabel: 'Postcard 4×6',
    category: 'Postcard',
    physicalSizeLabel: '4.0 × 6.0 inch',
    ratioX: 4.0,
    ratioY: 6.0,
    recommendedWidthPx: 1200,
    recommendedHeightPx: 1800,
    minKb: 50,
    maxKb: 300,
    defaultTargetKb: 220,
    notes: 'Required for NEET / NTA postcard uploads, JPG format 50–300 KB.',
  );

  static const List<GovtExamPreset> all = <GovtExamPreset>[
    sscUpscPhoto,
    sscUpscSignature,
    panPhoto,
    panSignature,
    postcard4x6,
  ];
}

/// Supported passport copy counts per printable A4 portrait sheet.
enum PassportCopyCount {
  six(6, columns: 3, rows: 2),
  eight(8, columns: 4, rows: 2),
  twelve(12, columns: 4, rows: 3),
  twenty(20, columns: 4, rows: 5);

  const PassportCopyCount(
    this.count, {
    required this.columns,
    required this.rows,
  });

  final int count;
  final int columns;
  final int rows;

  String get label => '$count Copies';
}
