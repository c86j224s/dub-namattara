import 'dart:math' as math;
import 'package:flutter/material.dart';

class AppLayout {
  static const double mobileBreakpoint = 760;
  static const double compactBreakpoint = 960;

  static bool isMobile(BuildContext context) => MediaQuery.sizeOf(context).width < mobileBreakpoint;

  static bool isCompact(BuildContext context) => MediaQuery.sizeOf(context).width < compactBreakpoint;

  static double dialogWidth(BuildContext context, double maxWidth) =>
      math.min(maxWidth, math.max(260.0, MediaQuery.sizeOf(context).width - 40.0));
}

class AppTheme {
  // Obsidian & Celestial Gold palette
  static const bg = Color(0xFF07090F);
  static const surface = Color(0xFF0D111A);
  static const surfaceElevated = Color(0xFF111726);
  static const card = Color(0xFF131A29);
  static const cardHover = Color(0xFF1A2338);
  static const border = Color(0xFF1F2A40);
  static const borderBright = Color(0xFF334466);

  static const gold = Color(0xFFE8B84B);
  static const accent = Color(0xFF7C6CF6);
  static const cyan = Color(0xFF22D3EE);
  static const emerald = Color(0xFF10B981);
  static const amber = Color(0xFFF59E0B);
  static const rose = Color(0xFFF43F5E);

  static const monoStyle = TextStyle(
    fontFamily: 'JetBrains Mono',
    fontFamilyFallback: ['SF Mono', 'Menlo', 'monospace'],
  );

  static ThemeData dark() {
    const scheme = ColorScheme.dark(
      primary: accent,
      secondary: gold,
      tertiary: cyan,
      surface: surface,
      error: rose,
    );
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: bg,
      fontFamily: 'Space Grotesk',
      fontFamilyFallback: const ['Noto Sans KR', 'Apple SD Gothic Neo', 'sans-serif'],
      cardTheme: CardThemeData(
        color: card,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: border, width: 1),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: surfaceElevated,
        elevation: 24,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: borderBright, width: 1),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: const Color(0xFF1B2438),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: borderBright),
        ),
        textStyle: const TextStyle(fontSize: 12, color: Colors.white),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          side: const BorderSide(color: borderBright),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return accent.withValues(alpha: 0.22);
            }
            return surface;
          }),
          side: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return const BorderSide(color: accent);
            }
            return const BorderSide(color: border);
          }),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: const Color(0xFF0A0E17),
        labelStyle: const TextStyle(fontSize: 13, color: Colors.white60),
        hintStyle: const TextStyle(fontSize: 13, color: Colors.white38),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: accent, width: 1.5),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
      ),
      dividerTheme: const DividerThemeData(color: border, thickness: 1, space: 1),
      dividerColor: border,
    );
  }

  static Color clientColor(String clientType) {
    switch (clientType) {
      case 'claude-code':
        return amber;
      case 'codex':
        return emerald;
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

  static Color roleColor(String slug) {
    final s = slug.toLowerCase();
    switch (s) {
      case 'human':
        return const Color(0xFFEC4899);
      case 'chief':
      case 'architect':
      case 'lead':
      case 'planner':
        return gold;
      case 'backend':
      case 'api':
      case 'server':
        return emerald;
      case 'frontend':
      case 'ui':
      case 'web':
        return cyan;
      case 'qa':
      case 'test':
      case 'reviewer':
        return const Color(0xFFA855F7);
      case 'all':
        return const Color(0xFF38BDF8);
      default:
        const palette = [accent, cyan, emerald, gold, amber, Color(0xFFA855F7)];
        if (s.isEmpty) return const Color(0xFF94A3B8);
        var hash = 0;
        for (final c in s.codeUnits) {
          hash = (hash * 31 + c) & 0x7fffffff;
        }
        return palette[hash % palette.length];
    }
  }

  static Color dagStatusColor(String status) {
    switch (status) {
      case 'ready':
        return const Color(0xFF38BDF8);
      case 'in_progress':
        return amber;
      case 'blocked':
        return rose;
      case 'done':
        return emerald;
      case 'cancelled':
        return const Color(0xFF64748B);
      default:
        return const Color(0xFF94A3B8);
    }
  }

  static Color knowledgeStatusColor(String status) {
    switch (status) {
      case 'active':
        return emerald;
      case 'stale':
        return amber;
      case 'superseded':
        return const Color(0xFF64748B);
      default:
        return const Color(0xFF94A3B8);
    }
  }

  static String relativeTime(DateTime dt) {
    final diff = DateTime.now().difference(dt.toLocal());
    if (diff.inSeconds < 45) return 'just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    final l = dt.toLocal();
    final mm = l.month.toString().padLeft(2, '0');
    final dd = l.day.toString().padLeft(2, '0');
    final hh = l.hour.toString().padLeft(2, '0');
    final min = l.minute.toString().padLeft(2, '0');
    return '$mm-$dd $hh:$min';
  }
}

class StatusBadge extends StatelessWidget {
  final String label;
  final Color color;
  final bool dot;
  final IconData? icon;

  const StatusBadge({
    super.key,
    required this.label,
    required this.color,
    this.dot = false,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.48)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 11, color: color),
            const SizedBox(width: 4),
          ] else if (dot) ...[
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 5),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.25,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class TabletEmblem extends StatelessWidget {
  final double size;
  const TabletEmblem({super.key, this.size = 32});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.28),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            AppTheme.gold.withValues(alpha: 0.26),
            AppTheme.accent.withValues(alpha: 0.24),
          ],
        ),
        border: Border.all(color: AppTheme.gold.withValues(alpha: 0.65), width: 1.2),
        boxShadow: [
          BoxShadow(
            color: AppTheme.gold.withValues(alpha: 0.16),
            blurRadius: 12,
            spreadRadius: 0,
          ),
        ],
      ),
      child: CustomPaint(
        painter: _TabletGlyphPainter(),
      ),
    );
  }
}

class _TabletGlyphPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final r = size.width * 0.28;

    final diamond = Path()
      ..moveTo(cx, cy - r)
      ..lineTo(cx + r, cy)
      ..lineTo(cx, cy + r)
      ..lineTo(cx - r, cy)
      ..close();

    final stroke = Paint()
      ..color = AppTheme.gold
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;

    final fill = Paint()
      ..color = AppTheme.gold.withValues(alpha: 0.18)
      ..style = PaintingStyle.fill;

    canvas.drawPath(diamond, fill);
    canvas.drawPath(diamond, stroke);

    final core = Paint()..color = Colors.white;
    canvas.drawCircle(Offset(cx, cy), size.width * 0.065, core);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class PulsingDot extends StatefulWidget {
  final Color color;
  final double size;
  final bool animate;

  const PulsingDot({
    super.key,
    required this.color,
    this.size = 8,
    this.animate = true,
  });

  @override
  State<PulsingDot> createState() => _PulsingDotState();
}

class _PulsingDotState extends State<PulsingDot> with SingleTickerProviderStateMixin {
  AnimationController? _ctrl;

  @override
  void initState() {
    super.initState();
    if (widget.animate) {
      _ctrl = AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 1600),
      )..repeat(reverse: true);
    }
  }

  @override
  void didUpdateWidget(covariant PulsingDot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.animate && _ctrl == null) {
      _ctrl = AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 1600),
      )..repeat(reverse: true);
    } else if (!widget.animate && _ctrl != null) {
      _ctrl!.dispose();
      _ctrl = null;
    }
  }

  @override
  void dispose() {
    _ctrl?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dot = Container(
      width: widget.size,
      height: widget.size,
      decoration: BoxDecoration(
        color: widget.color,
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: widget.color.withValues(alpha: 0.55),
            blurRadius: widget.size * 0.9,
          ),
        ],
      ),
    );
    if (!widget.animate || _ctrl == null) return dot;
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _ctrl!,
        builder: (_, child) {
          final scale = 0.88 + 0.24 * _ctrl!.value;
          return Transform.scale(scale: scale, child: child);
        },
        child: dot,
      ),
    );
  }
}

class HoverCard extends StatefulWidget {
  final Widget child;
  final Color? accentColor;
  final bool highlighted;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;
  final double borderRadius;

  const HoverCard({
    super.key,
    required this.child,
    this.accentColor,
    this.highlighted = false,
    this.onTap,
    this.padding = const EdgeInsets.all(14),
    this.borderRadius = 14,
  });

  @override
  State<HoverCard> createState() => _HoverCardState();
}

class _HoverCardState extends State<HoverCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final accent = widget.accentColor ?? AppTheme.accent;
    final activeBorder = widget.highlighted
        ? accent.withValues(alpha: 0.78)
        : (_hovered ? accent.withValues(alpha: 0.55) : AppTheme.border);

    final content = AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
      padding: widget.padding,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(widget.borderRadius),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: widget.highlighted
              ? [
                  accent.withValues(alpha: 0.14),
                  AppTheme.surfaceElevated,
                ]
              : [
                  _hovered ? AppTheme.cardHover : const Color(0xFF151D2F),
                  AppTheme.surfaceElevated,
                ],
        ),
        border: Border.all(
          color: activeBorder,
          width: widget.highlighted ? 1.5 : 1,
        ),
        boxShadow: [
          if (_hovered || widget.highlighted)
            BoxShadow(
              color: accent.withValues(alpha: widget.highlighted ? 0.14 : 0.08),
              blurRadius: 18,
              offset: const Offset(0, 6),
            ),
        ],
      ),
      child: widget.child,
    );

    return MouseRegion(
      cursor: widget.onTap != null ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: widget.onTap != null
          ? GestureDetector(onTap: widget.onTap, child: content)
          : content,
    );
  }
}

class DotGridBackground extends StatelessWidget {
  final Widget child;
  final Color? dotColor;
  final double spacing;

  const DotGridBackground({
    super.key,
    required this.child,
    this.dotColor,
    this.spacing = 24,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.passthrough,
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _DotGridPainter(
                  color: dotColor ?? Colors.white.withValues(alpha: 0.045),
                  spacing: spacing,
                ),
              ),
            ),
          ),
        ),
        child,
      ],
    );
  }
}

class _DotGridPainter extends CustomPainter {
  final Color color;
  final double spacing;

  const _DotGridPainter({required this.color, required this.spacing});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    for (double x = spacing / 2; x < size.width; x += spacing) {
      for (double y = spacing / 2; y < size.height; y += spacing) {
        canvas.drawCircle(Offset(x, y), 1.0, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DotGridPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.spacing != spacing;
}

class ViewHeader extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final List<Widget> metrics;
  final List<Widget> actions;

  const ViewHeader({
    super.key,
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    this.metrics = const [],
    this.actions = const [],
  });

  @override
  Widget build(BuildContext context) {
    final mobile = AppLayout.isMobile(context);
    return Container(
      width: double.infinity,
      padding: mobile ? const EdgeInsets.fromLTRB(14, 10, 14, 10) : const EdgeInsets.fromLTRB(20, 14, 20, 14),
      decoration: const BoxDecoration(
        color: AppTheme.surface,
        border: Border(bottom: BorderSide(color: AppTheme.border)),
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: mobile ? 10 : 16,
        runSpacing: mobile ? 8 : 10,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: mobile ? 32 : 38,
                height: mobile ? 32 : 38,
                decoration: BoxDecoration(
                  color: iconColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(mobile ? 9 : 11),
                  border: Border.all(color: iconColor.withValues(alpha: 0.4)),
                ),
                child: Icon(icon, size: mobile ? 16 : 19, color: iconColor),
              ),
              SizedBox(width: mobile ? 10 : 12),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: mobile ? 6 : 10,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            fontSize: mobile ? 15.5 : 18,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.2,
                          ),
                        ),
                        ...metrics,
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: mobile ? 2 : 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: mobile ? 11.5 : 12, color: Colors.white54),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (actions.isNotEmpty)
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: actions,
            ),
        ],
      ),
    );
  }
}

class MetricPill extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  final bool pulse;

  const MetricPill({
    super.key,
    required this.label,
    required this.value,
    required this.color,
    this.pulse = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (pulse) ...[
            PulsingDot(color: color, size: 6, animate: pulse),
            const SizedBox(width: 5),
          ],
          Text(
            value,
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: color),
          ),
          const SizedBox(width: 4),
          Text(
            label,
            style: const TextStyle(fontSize: 10.5, color: Colors.white60),
          ),
        ],
      ),
    );
  }
}

class RoleAvatar extends StatelessWidget {
  final String slug;
  final bool isHuman;
  final double size;

  const RoleAvatar({
    super.key,
    required this.slug,
    this.isHuman = false,
    this.size = 30,
  });

  @override
  Widget build(BuildContext context) {
    final effectiveHuman = isHuman || slug.toLowerCase() == 'human';
    final color = AppTheme.roleColor(slug);
    final initial = slug.isNotEmpty ? slug.substring(0, 1).toUpperCase() : '?';

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(math.max(6.0, size * 0.3)),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            color.withValues(alpha: 0.28),
            color.withValues(alpha: 0.1),
          ],
        ),
        border: Border.all(color: color.withValues(alpha: 0.55), width: 1.1),
      ),
      alignment: Alignment.center,
      child: effectiveHuman
          ? Icon(Icons.person, size: size * 0.56, color: color)
          : Text(
              initial,
              style: TextStyle(
                fontSize: size * 0.44,
                fontWeight: FontWeight.w800,
                color: color,
              ),
            ),
    );
  }
}

class EmptyStatePanel extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final Widget? action;

  const EmptyStatePanel({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.action,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 60,
              height: 60,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: AppTheme.gold.withValues(alpha: 0.1),
                border: Border.all(color: AppTheme.gold.withValues(alpha: 0.35)),
                boxShadow: [
                  BoxShadow(
                    color: AppTheme.gold.withValues(alpha: 0.1),
                    blurRadius: 24,
                  ),
                ],
              ),
              child: Icon(icon, size: 28, color: AppTheme.gold),
            ),
            const SizedBox(height: 14),
            Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13, color: Colors.white54),
            ),
            if (action != null) ...[
              const SizedBox(height: 18),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}
