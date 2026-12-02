import 'dart:math' as math;

import 'package:flutter/material.dart';

/// WCAG 2 contrast ratio. 1 is no contrast, 21 is black on white.
double wcagContrastRatio(Color foreground, Color background) {
  final lighter = math.max(_relativeLuminance(foreground), _relativeLuminance(background));
  final darker = math.min(_relativeLuminance(foreground), _relativeLuminance(background));
  return (lighter + 0.05) / (darker + 0.05);
}

double _relativeLuminance(Color color) {
  double channel(double v) =>
      v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * channel(color.r) + 0.7152 * channel(color.g) + 0.0722 * channel(color.b);
}
