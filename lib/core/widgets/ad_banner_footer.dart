import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

/// Reusable, non-intrusive bottom banner ad footer with graceful offline fallback.
///
/// Uses Google Mobile Ads official Test Banner Ad Unit IDs (`android` and `ios`),
/// wraps loaded banners in `SafeArea(top: false)` so it sits above system bars,
/// and collapses to `SizedBox.shrink()` when offline or when ad loading fails.
class AdBannerFooter extends StatefulWidget {
  const AdBannerFooter({
    super.key,
    this.adUnitIdOverride,
    this.debugLoadedSize,
    this.debugAdChild,
  });

  /// Official Google AdMob Android Test Banner ID.
  static const String androidTestBannerAdUnitId =
      'ca-app-pub-3940256099942544/6300978111';

  /// Official Google AdMob iOS Test Banner ID.
  static const String iosTestBannerAdUnitId =
      'ca-app-pub-3940256099942544/2934735716';

  final String? adUnitIdOverride;

  @visibleForTesting
  final Size? debugLoadedSize;

  @visibleForTesting
  final Widget? debugAdChild;

  /// Resolves the platform-specific banner ad unit ID cleanly.
  static String? resolveTestAdUnitId({
    String? override,
    bool? isAndroid,
    bool? isIos,
    bool? isWeb,
  }) {
    if (override != null && override.isNotEmpty) return override;
    final web = isWeb ?? kIsWeb;
    if (web) return null;
    final android = isAndroid ?? Platform.isAndroid;
    if (android) return androidTestBannerAdUnitId;
    final ios = isIos ?? Platform.isIOS;
    if (ios) return iosTestBannerAdUnitId;
    return null;
  }

  @override
  State<AdBannerFooter> createState() => _AdBannerFooterState();
}

class _AdBannerFooterState extends State<AdBannerFooter> {
  BannerAd? _bannerAd;
  bool _isLoaded = false;

  @override
  void initState() {
    super.initState();
    if (widget.debugLoadedSize == null) {
      _loadBanner();
    }
  }

  void _loadBanner() {
    final unitId = AdBannerFooter.resolveTestAdUnitId(
      override: widget.adUnitIdOverride,
    );
    if (unitId == null) return;

    try {
      final banner = BannerAd(
        adUnitId: unitId,
        request: const AdRequest(),
        size: AdSize.banner,
        listener: BannerAdListener(
          onAdLoaded: (ad) {
            if (!mounted) {
              ad.dispose();
              return;
            }
            setState(() {
              _bannerAd = ad as BannerAd;
              _isLoaded = true;
            });
          },
          onAdFailedToLoad: (ad, error) {
            ad.dispose();
            if (!mounted) return;
            setState(() {
              _bannerAd = null;
              _isLoaded = false;
            });
          },
        ),
      );
      banner.load();
    } on MissingPluginException {
      // Safe no-op in headless/test environments without native AdMob channel.
    } catch (_) {
      // Never block offline workflows on ad load errors.
    }
  }

  @override
  void dispose() {
    _bannerAd?.dispose();
    super.dispose();
  }

  Widget _buildBannerFrame(
    BuildContext context, {
    required double width,
    required double height,
    required Widget child,
  }) {
    final bannerWidth = width > 0 ? width : 320.0;
    final bannerHeight = height > 0 ? height : 50.0;

    return SafeArea(
      top: false,
      child: Container(
        width: double.infinity,
        height: bannerHeight,
        alignment: Alignment.center,
        color: Theme.of(context).scaffoldBackgroundColor,
        child: SizedBox(
          width: bannerWidth,
          height: bannerHeight,
          child: child,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final debugSize = widget.debugLoadedSize;
    if (debugSize != null) {
      return _buildBannerFrame(
        context,
        width: debugSize.width,
        height: debugSize.height,
        child: widget.debugAdChild ?? const SizedBox.shrink(),
      );
    }

    final ad = _bannerAd;
    if (!_isLoaded || ad == null) {
      return const SizedBox.shrink();
    }

    return _buildBannerFrame(
      context,
      width: ad.size.width.toDouble(),
      height: ad.size.height.toDouble(),
      child: AdWidget(ad: ad),
    );
  }
}
