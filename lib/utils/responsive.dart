import 'package:flutter/material.dart';

/// Central responsive helpers for phones → tablets.
///
/// Design baseline is a 390 × 844 logical phone (iPhone 13-ish). All scaling
/// is relative to that, then clamped so tablets don't blow content up and tiny
/// phones don't crush it.
///
/// Usage (opt-in, nothing breaks if unused):
///   context.wp(16)   // width-proportional size
///   context.hp(12)   // height-proportional size
///   context.sp(14)   // scalable font size (clamped)
///   context.isTablet // bool
class Responsive {
  Responsive._();

  static const double baseWidth = 390;
  static const double baseHeight = 844;

  /// Tablets are usually ≥ 600 logical px on the shortest side.
  static const double tabletBreakpoint = 600;

  /// Max content width we let a single column grow to on very wide screens,
  /// so phone-style layouts stay centered and readable on tablets/desktop.
  static const double maxContentWidth = 720;

  static bool isTablet(BuildContext c) =>
      MediaQuery.sizeOf(c).shortestSide >= tabletBreakpoint;

  static bool isPhone(BuildContext c) => !isTablet(c);

  /// Width-proportional value, gently clamped so it never runs away on tablets.
  static double wp(BuildContext c, double px) {
    final w = MediaQuery.sizeOf(c).width;
    final factor = (w / baseWidth).clamp(0.85, 1.30);
    return px * factor;
  }

  /// Height-proportional value, clamped similarly.
  static double hp(BuildContext c, double px) {
    final h = MediaQuery.sizeOf(c).height;
    final factor = (h / baseHeight).clamp(0.85, 1.30);
    return px * factor;
  }

  /// Scalable font size. Scales modestly with width and is hard-clamped so
  /// huge tablets / tiny phones never produce unreadable or overflowing text.
  static double sp(BuildContext c, double px) {
    final w = MediaQuery.sizeOf(c).width;
    final factor = (w / baseWidth).clamp(0.90, 1.20);
    return px * factor;
  }

  /// A safe horizontal page padding that grows a little on tablets.
  static double pagePadding(BuildContext c) => isTablet(c) ? 24 : 16;
}

extension ResponsiveContext on BuildContext {
  bool get isTablet => Responsive.isTablet(this);
  bool get isPhone => Responsive.isPhone(this);
  double wp(double px) => Responsive.wp(this, px);
  double hp(double px) => Responsive.hp(this, px);
  double sp(double px) => Responsive.sp(this, px);
  double get pagePad => Responsive.pagePadding(this);
}

/// Wraps a child so that on wide screens (tablets/desktop) the content is
/// centered and capped at [maxWidth] instead of stretching edge-to-edge.
/// Use to wrap page bodies; on phones it is a no-op.
class MaxWidthBox extends StatelessWidget {
  final Widget child;
  final double maxWidth;
  final AlignmentGeometry alignment;
  const MaxWidthBox({
    super.key,
    required this.child,
    this.maxWidth = Responsive.maxContentWidth,
    this.alignment = Alignment.topCenter,
  });

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: alignment,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: child,
      ),
    );
  }
}
