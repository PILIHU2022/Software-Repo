import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// Renders either a bundled PNG or SVG service icon asset with a safe fallback.
///
/// WorldVectorLogo vendor icons ship as SVG (`assets/services/vendor/*.svg`),
/// while the original Tilla catalogue uses PNG (`assets/services/icons/*.png`).
class ServiceIconGraphic extends StatelessWidget {
  const ServiceIconGraphic({
    super.key,
    required this.iconAsset,
    required this.fallback,
    this.fit = BoxFit.contain,
  });

  final String iconAsset;
  final Widget fallback;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    if (iconAsset.isEmpty) return fallback;
    if (iconAsset.toLowerCase().endsWith('.svg')) {
      return SvgPicture.asset(
        iconAsset,
        fit: fit,
        placeholderBuilder: (_) => fallback,
        errorBuilder: (_, __, ___) => fallback,
      );
    }
    return Image.asset(
      iconAsset,
      fit: fit,
      filterQuality: FilterQuality.medium,
      errorBuilder: (_, __, ___) => fallback,
    );
  }
}
