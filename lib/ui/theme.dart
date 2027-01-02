import 'package:material_ui/material_ui.dart';

import '../core/habit.dart';
import '../core/threads.dart';

/// Ink on paper, with the two colours a scribe kept for marking: marigold for
/// what is going well or due, vermilion for what was missed.
ThemeData appTheme(Brightness b) {
  final dark = b == Brightness.dark;
  final c = ColorScheme.fromSeed(seedColor: const Color(0xFF17494D), brightness: b).copyWith(
    primary: dark ? const Color(0xFF8ED1CC) : const Color(0xFF17494D),
    onPrimary: dark ? const Color(0xFF06302F) : Colors.white,
    primaryContainer: dark ? const Color(0xFF1F4A49) : const Color(0xFFD6EAE6),
    onPrimaryContainer: dark ? const Color(0xFFD6F2EE) : const Color(0xFF0B3336),
    tertiary: dark ? const Color(0xFFF2BC57) : const Color(0xFF9A5B00),
    tertiaryContainer: dark ? const Color(0xFF4A3510) : const Color(0xFFFBE7C2),
    onTertiaryContainer: dark ? const Color(0xFFFBE3B4) : const Color(0xFF4A2D00),
    error: dark ? const Color(0xFFFFA08F) : const Color(0xFFB23423),
    surface: dark ? const Color(0xFF101615) : const Color(0xFFF4F6F4),
    surfaceContainerLowest: dark ? const Color(0xFF1A2221) : Colors.white, // cards
    surfaceContainerLow: dark ? const Color(0xFF161D1C) : const Color(0xFFEDF1EE),
    surfaceContainer: dark ? const Color(0xFF1D2625) : const Color(0xFFE8EDEA),
    surfaceContainerHigh: dark ? const Color(0xFF253030) : const Color(0xFFE0E7E4),
    outlineVariant: dark ? const Color(0xFF33403E) : const Color(0xFFD5DDD9),
  );
  final base = ThemeData(colorScheme: c, useMaterial3: true, fontFamilyFallback: const ['Noto Sans Gujarati', 'Noto Sans Devanagari', 'Nirmala UI']);
  RoundedRectangleBorder round(double r) => RoundedRectangleBorder(borderRadius: BorderRadius.circular(r));
  return base.copyWith(
    scaffoldBackgroundColor: c.surface,
    textTheme: base.textTheme.copyWith(
      headlineSmall: base.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.4),
      titleLarge: base.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.2),
      titleMedium: base.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
      bodyLarge: base.textTheme.bodyLarge?.copyWith(height: 1.45),
      bodyMedium: base.textTheme.bodyMedium?.copyWith(height: 1.4),
    ),
    appBarTheme: AppBarThemeData(backgroundColor: c.surface, scrolledUnderElevation: 0, centerTitle: false),
    cardTheme: CardThemeData(color: c.surfaceContainerLowest, elevation: 0, margin: EdgeInsets.zero, shape: round(16)),
    navigationBarTheme: NavigationBarThemeData(backgroundColor: c.surfaceContainerLow, indicatorColor: c.primaryContainer, height: 68),
    navigationRailTheme: NavigationRailThemeData(backgroundColor: c.surfaceContainerLow, indicatorColor: c.primaryContainer),
    bottomSheetTheme: BottomSheetThemeData(backgroundColor: c.surface, showDragHandle: true),
    chipTheme: ChipThemeData(shape: const StadiumBorder(), side: BorderSide(color: c.outlineVariant)),
    snackBarTheme: SnackBarThemeData(behavior: SnackBarBehavior.floating, shape: round(12)),
    dividerTheme: DividerThemeData(color: c.outlineVariant, space: 1),
    listTileTheme: ListTileThemeData(shape: round(12)),
  );
}

/// Icons a category can have, by the name kept in `thread_kinds.json`.
const categoryIcons = <String, IconData>{
  'label': Icons.label_outline,
  'place': Icons.place_outlined,
  'book': Icons.menu_book_outlined,
  'idea': Icons.lightbulb_outline,
  'group': Icons.groups_outlined,
  'work': Icons.work_outline,
  'home': Icons.home_outlined,
  'school': Icons.school_outlined,
  'temple': Icons.temple_hindu_outlined,
  'health': Icons.favorite_border,
  'money': Icons.currency_rupee,
  'food': Icons.restaurant,
  'music': Icons.music_note_outlined,
  'film': Icons.movie_outlined,
  'travel': Icons.flight_outlined,
  'nature': Icons.park_outlined,
  'tool': Icons.build_outlined,
  'star': Icons.star_border,
};

IconData threadIcon(ThreadKind k) {
  if (k == ThreadKind.project) return Icons.folder_outlined;
  if (k == ThreadKind.person) return Icons.person_outline;
  if (k == ThreadKind.event) return Icons.event_outlined;
  return categoryIcons[categoryOf(k)?.icon] ?? Icons.label_outline;
}

String threadWord(ThreadKind k) => categoryOf(k)?.label ?? '${k.name.characters.first.toUpperCase()}${k.name.characters.skip(1)}';

/// "project, person or event", and the user's own.
String threadWords() {
  final w = [for (final k in ThreadKind.values) k.own ? threadWord(k) : k.name];
  return '${w.take(w.length - 1).join(', ')} or ${w.last}';
}

/// Background and foreground of a thread's badge.
(Color, Color) threadColors(ThreadKind k, ColorScheme c) {
  if (k == ThreadKind.project) return (c.primaryContainer, c.onPrimaryContainer);
  if (k == ThreadKind.person) return (c.tertiaryContainer, c.onTertiaryContainer);
  if (k == ThreadKind.event) return (c.secondaryContainer, c.onSecondaryContainer);
  return (c.surfaceContainerHigh, c.onSurface);
}

const stickyIcon = Icons.sticky_note_2_outlined;

/// Paper and ink of a sticky note, by the colour's name.
(Color, Color) stickyLook(String colour, Brightness b) {
  final (light, dark) = switch (colour) {
    'green' => (0xFFD3EBC9, 0xFF2F4A2B),
    'blue' => (0xFFCDE4F5, 0xFF24445B),
    'pink' => (0xFFF9D3DA, 0xFF5B2E3A),
    'purple' => (0xFFE2D8F5, 0xFF43355F),
    'orange' => (0xFFFBD9B9, 0xFF5B3A1E),
    _ => (0xFFFBEBA6, 0xFF544715),
  };
  return b == Brightness.dark ? (Color(dark), const Color(0xFFF3F1EA)) : (Color(light), const Color(0xFF23261F));
}

/// Fill and mark for one day of a habit. Never colour alone: each state also
/// has its own mark.
(Color, Color, IconData?) dayLook(DayState s, ColorScheme c) => switch (s) {
      DayState.done => (c.primary, c.onPrimary, Icons.check),
      DayState.partial => (c.tertiaryContainer, c.onTertiaryContainer, Icons.more_horiz),
      DayState.missed => (c.surfaceContainerLow, c.onSurfaceVariant, Icons.close),
      DayState.open => (c.surfaceContainerHigh, c.onSurfaceVariant, null),
      DayState.off || DayState.future => (Colors.transparent, c.outline, null),
    };
