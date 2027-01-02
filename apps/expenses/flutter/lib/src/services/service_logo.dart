import 'package:flutter/material.dart';

import 'service_catalog.dart';
import 'service_icon.dart';

class ServiceLogo extends StatelessWidget {
  const ServiceLogo({
    super.key,
    required this.service,
    this.size = 44,
    this.padding = 8,
    this.borderRadius,
  });

  final ServiceItem service;
  final double size;
  final double padding;
  final BorderRadius? borderRadius;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final radius = borderRadius ?? BorderRadius.circular(size * 0.32);
    final svg = service.iconAsset.toLowerCase().endsWith('.svg');
    final background = svg
        ? Color.alphaBlend(
            service.brandColor.withValues(alpha: 0.12),
            scheme.surfaceContainerLowest,
          )
        : service.brandColor;
    final foreground = background.computeLuminance() > 0.52
        ? Colors.black
        : Colors.white;
    final fallback = Center(
      child: Text(
        _initials(service.name),
        textAlign: TextAlign.center,
        style: TextStyle(
          color: foreground,
          fontWeight: FontWeight.w800,
          fontSize: size * 0.28,
          height: 1,
        ),
      ),
    );
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: background, borderRadius: radius),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: EdgeInsets.all(svg ? padding * 0.85 : padding),
        child: ServiceIconGraphic(
          iconAsset: service.iconAsset,
          fallback: fallback,
        ),
      ),
    );
  }

  static String _initials(String name) {
    final words = name
        .trim()
        .split(RegExp(r'[\s+]+'))
        .where((word) => word.isNotEmpty)
        .toList(growable: false);
    if (words.isEmpty) return '?';
    if (words.length == 1) return words.first.substring(0, 1).toUpperCase();
    return '${words.first.substring(0, 1)}${words[1].substring(0, 1)}'
        .toUpperCase();
  }
}
