import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../cards/card_suit_glyph.dart';
import 'hand51_card_layout.dart';

/// Readable indices on both exposed corners, including a distinct joker.
class Hand51CardFace extends StatelessWidget {
  const Hand51CardFace({
    super.key,
    required this.rank,
    required this.suit,
    this.joker = false,
    this.compact = false,
    this.picked = false,
  });

  final String rank;
  final String suit;
  final bool joker;
  final bool compact;
  final bool picked;

  @override
  Widget build(BuildContext context) {
    final scale = math.max(1.0, MediaQuery.textScalerOf(context).scale(1));
    final ink = joker
        ? const Color(0xFF68157D)
        : suit == '♥' || suit == '♦'
            ? const Color(0xFFB01025)
            : const Color(0xFF111827);
    final badge = joker
        ? const Color(0xFFFFF6DD)
        : suit == '♥' || suit == '♦'
            ? const Color(0xFFFFEFF0)
            : const Color(0xFFEDF2F9);
    final rankText = joker ? 'J' : rank;
    final glyphSuit = joker ? '★' : suit;
    final cornerStyle = TextStyle(
      color: ink,
      fontSize: compact ? 14 : 20,
      fontWeight: FontWeight.w900,
      height: 1,
    );

    Widget cornerLabel(String label) => FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(label, maxLines: 1, style: cornerStyle),
        );
    Widget corner() => Container(
          constraints: BoxConstraints(
            maxWidth: (compact ? 30 : Hand51CardLayout.cornerWidth) * scale,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
          decoration: BoxDecoration(
            color: badge,
            borderRadius: BorderRadius.circular(5),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              cornerLabel(rankText),
              CardSuitGlyph(
                suit: glyphSuit,
                size: (compact ? 14 : 20) * scale,
                color: ink,
              ),
            ],
          ),
        );
    return AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      width: (compact ? 50 : 76) * scale,
      height: (compact ? 76 : 112) * scale,
      decoration: BoxDecoration(
        color: joker ? const Color(0xFFFFF0C2) : const Color(0xFFFFFEFA),
        borderRadius: BorderRadius.circular(compact ? 7 : 10),
        border: Border.all(
            color: picked ? const Color(0xFFFFD166) : const Color(0xFFCCC5B8),
            width: picked ? 2.4 : 1),
        boxShadow: [
          BoxShadow(
              color: picked ? const Color(0x66FFD166) : Colors.black26,
              blurRadius: picked ? 10 : 5,
              offset: const Offset(0, 3))
        ],
      ),
      child: Stack(children: [
        Center(
          child: CardSuitGlyph(
            key: const ValueKey('hand51-main-suit'),
            suit: glyphSuit,
            size: (compact ? 18 : 30) * scale,
            color: ink,
            announce: true,
          ),
        ),
        Positioned(
          top: Hand51CardLayout.cornerInset,
          left: Hand51CardLayout.cornerInset,
          child: corner(),
        ),
        Positioned(
          bottom: Hand51CardLayout.cornerInset,
          right: Hand51CardLayout.cornerInset,
          child: Transform.rotate(angle: math.pi, child: corner()),
        ),
      ]),
    );
  }
}
