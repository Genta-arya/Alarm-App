import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../config/midnight_theme.dart';

/// Shows a bottom sheet on phones (`width < 680`) and a wide centered floating
/// Midnight Indigo modal dialog on tablets/desktops (`width >= 680`).
Future<T?> showAdaptiveModalSheet<T>({
  required BuildContext context,
  required Widget Function(BuildContext context, bool isTablet) builder,
  double tabletMaxWidth = 860,
  double tabletMaxHeightFactor = 0.86,
  String barrierLabel = 'Tutup Modal',
}) {
  final size = MediaQuery.sizeOf(context);
  final isTablet = size.width >= 680;

  if (!isTablet) {
    return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => builder(ctx, false),
    );
  }

  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: barrierLabel,
    barrierColor: Colors.black.withOpacity(0.72),
    transitionDuration: const Duration(milliseconds: 240),
    pageBuilder: (ctx, _, __) {
      final ctxSize = MediaQuery.sizeOf(ctx);
      final bottomInset = MediaQuery.viewInsetsOf(ctx).bottom;
      return SafeArea(
        child: Center(
          child: Padding(
            padding: EdgeInsets.fromLTRB(28, 24, 28, bottomInset + 24),
            child: Material(
              color: Colors.transparent,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: math.min(ctxSize.width * 0.88, tabletMaxWidth),
                  maxHeight:
                      math.max(320, ctxSize.height * tabletMaxHeightFactor - bottomInset * 0.4),
                ),
                child: builder(ctx, true),
              ),
            ),
          ),
        ),
      );
    },
    transitionBuilder: (_, anim, __, child) {
      final curved = CurvedAnimation(
        parent: anim,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(
        opacity: anim,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.94, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
  );
}

/// Shared adaptive surface container for phone bottom sheets and tablet centered modals.
class AdaptiveModalSurface extends StatelessWidget {
  final bool isTablet;
  final Color accentColor;
  final Widget child;
  final EdgeInsetsGeometry? padding;
  final double? height;

  const AdaptiveModalSurface({
    super.key,
    required this.isTablet,
    required this.accentColor,
    required this.child,
    this.padding,
    this.height,
  });

  @override
  Widget build(BuildContext context) {
    if (isTablet) {
      return Container(
        height: height,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color.lerp(Midnight.surface, accentColor, 0.08)!,
              Midnight.surface,
              Midnight.background,
            ],
          ),
          borderRadius: BorderRadius.circular(28),
          border: Border.all(
            color: accentColor.withOpacity(0.35),
            width: 1.2,
          ),
          boxShadow: [
            BoxShadow(
              color: accentColor.withOpacity(0.16),
              blurRadius: 36,
              offset: const Offset(0, 14),
            ),
            BoxShadow(
              color: Colors.black.withOpacity(0.58),
              blurRadius: 28,
              offset: const Offset(0, 12),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(27),
          child: Padding(
            padding: padding ?? EdgeInsets.zero,
            child: child,
          ),
        ),
      );
    }

    return Container(
      height: height,
      padding: padding,
      decoration: BoxDecoration(
        color: Midnight.background,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        border: Border(
          top: BorderSide(
            color: accentColor.withOpacity(0.36),
            width: 1.2,
          ),
        ),
      ),
      child: child,
    );
  }
}

/// Drag handle shown only in mobile bottom-sheet mode.
class AdaptiveModalDragHandle extends StatelessWidget {
  final bool isTablet;

  const AdaptiveModalDragHandle({super.key, required this.isTablet});

  @override
  Widget build(BuildContext context) {
    if (isTablet) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Center(
        child: Container(
          width: 42,
          height: 4,
          decoration: BoxDecoration(
            color: Colors.white24,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
      ),
    );
  }
}
