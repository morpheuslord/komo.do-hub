import 'package:flutter/material.dart';
import 'package:xterm/xterm.dart';

import '../theme/theme.dart';
import '../theme/tokens.dart';

/// Black and white with a muted ANSI set. The ANSI colours are the shell's
/// content, so they stay, just quieter than a stock theme.
TerminalTheme terminalTheme(Palette p) {
  final selection = p.textPrimary.withValues(alpha: 0.22);
  final hit = p.tones.warning.withValues(alpha: 0.35);
  if (p.isDark) {
    return TerminalTheme(
      cursor: p.ink,
      selection: selection,
      foreground: p.textPrimary,
      background: p.background,
      black: Ramp.n700,
      red: const Color(0xFFD98080),
      green: const Color(0xFF86C095),
      yellow: const Color(0xFFD4B672),
      blue: const Color(0xFF86A6D4),
      magenta: const Color(0xFFB99ACB),
      cyan: const Color(0xFF84BEBE),
      white: Ramp.n300,
      brightBlack: Ramp.n500,
      brightRed: const Color(0xFFE8A0A0),
      brightGreen: const Color(0xFFA6D4B1),
      brightYellow: const Color(0xFFE3CB94),
      brightBlue: const Color(0xFFA6BFE3),
      brightMagenta: const Color(0xFFCDB5DA),
      brightCyan: const Color(0xFFA5D2D2),
      brightWhite: Ramp.n50,
      searchHitBackground: hit,
      searchHitBackgroundCurrent: p.tones.warning.withValues(alpha: 0.6),
      searchHitForeground: p.textPrimary,
    );
  }
  return TerminalTheme(
    cursor: p.ink,
    selection: selection,
    foreground: p.textPrimary,
    background: p.background,
    black: Ramp.n950,
    red: const Color(0xFFAA3B3B),
    green: const Color(0xFF2F7444),
    yellow: const Color(0xFF85650F),
    blue: const Color(0xFF2D5797),
    magenta: const Color(0xFF7A4994),
    cyan: const Color(0xFF266C75),
    // White on a light background would vanish, so it reads as grey.
    white: Ramp.n600,
    brightBlack: Ramp.n500,
    brightRed: const Color(0xFFC25050),
    brightGreen: const Color(0xFF3D8C55),
    brightYellow: const Color(0xFF9E7A16),
    brightBlue: const Color(0xFF3D6BB0),
    brightMagenta: const Color(0xFF905BAD),
    brightCyan: const Color(0xFF32838E),
    brightWhite: Ramp.n500,
    searchHitBackground: hit,
    searchHitBackgroundCurrent: p.tones.warning.withValues(alpha: 0.55),
    searchHitForeground: p.textPrimary,
  );
}
