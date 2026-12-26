import 'package:flutter/material.dart';

/// A profile has the same hue wherever it appears, across restarts and themes.
Color agentProfileColor(BuildContext context, String profile) {
  final name = profile.trim().toLowerCase();
  var hash = 0;
  for (final unit in name.codeUnits) {
    hash = (hash * 31 + unit) & 0x7fffffff;
  }
  final hue = switch (name) {
    'personal' => 275.0,
    'coding' => 215.0,
    'research' => 31.0,
    _ => (hash % 360).toDouble(),
  };
  final dark = Theme.of(context).brightness == Brightness.dark;
  return HSLColor.fromAHSL(1, hue, 0.64, dark ? 0.72 : 0.38).toColor();
}
