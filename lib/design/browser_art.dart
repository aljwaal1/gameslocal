import 'dart:ui';

/// A visual-only wire value; never transmit settings or player data with it.
String browserRgb(Color color) =>
    '#${(color.toARGB32() & 0xffffff).toRadixString(16).padLeft(6, '0')}';
