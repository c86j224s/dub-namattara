import 'package:flutter/material.dart';

class AppTheme {
  static const bg = Color(0xFF0B1120);
  static const surface = Color(0xFF111827);
  static const card = Color(0xFF1E293B);
  static const border = Color(0xFF334155);
  static const accent = Color(0xFF6366F1);

  static ThemeData dark() {
    const scheme = ColorScheme.dark(
      primary: accent,
      secondary: Color(0xFF22D3EE),
      surface: surface,
      error: Color(0xFFF43F5E),
    );
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: bg,
      cardTheme: CardThemeData(
        color: card,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: border, width: 1),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surface,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: border),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      ),
      dividerColor: border,
    );
  }

  static Color clientColor(String clientType) {
    switch (clientType) {
      case 'claude-code':
        return const Color(0xFFF59E0B);
      case 'codex':
        return const Color(0xFF10B981);
      case 'grok-build':
        return const Color(0xFF38BDF8);
      case 'antigravity':
        return const Color(0xFFA855F7);
      case 'human':
        return const Color(0xFFEC4899);
      default:
        return const Color(0xFF94A3B8);
    }
  }

  static Color dagStatusColor(String status) {
    switch (status) {
      case 'ready':
        return const Color(0xFF38BDF8);
      case 'in_progress':
        return const Color(0xFFF59E0B);
      case 'blocked':
        return const Color(0xFFF43F5E);
      case 'done':
        return const Color(0xFF10B981);
      case 'cancelled':
        return const Color(0xFF64748B);
      default:
        return const Color(0xFF94A3B8);
    }
  }

  static Color knowledgeStatusColor(String status) {
    switch (status) {
      case 'active':
        return const Color(0xFF10B981);
      case 'stale':
        return const Color(0xFFF59E0B);
      case 'superseded':
        return const Color(0xFF64748B);
      default:
        return const Color(0xFF94A3B8);
    }
  }
}

class StatusBadge extends StatelessWidget {
  final String label;
  final Color color;
  const StatusBadge({super.key, required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: color),
      ),
    );
  }
}
