import 'package:flutter/material.dart';
import 'core.dart';
import 'widgets.dart';

// ---------------------------------------------------------------------
// Skeleton loading: grey placeholder shapes with a soft shimmer, shown
// while data is loading (instead of a spinner).
// ---------------------------------------------------------------------

const _base = Color(0xFFE5E7EB);
const _highlight = Color(0xFFF6F7F9);

class _Slide extends GradientTransform {
  final double dx;
  const _Slide(this.dx);
  @override
  Matrix4? transform(Rect bounds, {TextDirection? textDirection}) => Matrix4.translationValues(dx, 0, 0);
}

/// Wraps a skeleton layout and sweeps a light band across all its [SkeletonBox]es at once.
class Shimmer extends StatefulWidget {
  final Widget child;
  const Shimmer({super.key, required this.child});
  @override
  State<Shimmer> createState() => _ShimmerState();
}

class _ShimmerState extends State<Shimmer> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: AnimatedBuilder(
          animation: _c,
          child: widget.child,
          builder: (_, child) => ShaderMask(
            blendMode: BlendMode.srcATop,
            shaderCallback: (r) => LinearGradient(
              colors: const [_base, _highlight, _base],
              stops: const [0.35, 0.5, 0.65],
              transform: _Slide((_c.value * 3 - 1) * r.width),
            ).createShader(r),
            child: child,
          ),
        ),
      );
}

/// One grey placeholder shape.
class SkeletonBox extends StatelessWidget {
  final double? width, height;
  final double radius;
  final bool circle;
  const SkeletonBox({super.key, this.width, this.height, this.radius = 8, this.circle = false});
  @override
  Widget build(BuildContext context) => Container(
        width: width,
        height: height,
        decoration: BoxDecoration(color: _base, shape: circle ? BoxShape.circle : BoxShape.rectangle, borderRadius: circle ? null : BorderRadius.circular(radius)),
      );
}

Widget _lines(List<double> widths, {double h = 12, double gap = 8}) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < widths.length; i++) ...[
          if (i > 0) SizedBox(height: gap),
          SkeletonBox(width: widths[i], height: h, radius: 6),
        ],
      ],
    );

Widget _cardShell(Widget child, {EdgeInsets margin = const EdgeInsets.fromLTRB(16, 6, 16, 6)}) =>
    Container(margin: margin, decoration: cardDeco(14), clipBehavior: Clip.antiAlias, child: child);

/// Product grid placeholder (same cell size as the real grid).
class ProductGridSkeleton extends StatelessWidget {
  final int count;
  final bool shrink; // true when placed inside another scroll view
  const ProductGridSkeleton({super.key, this.count = 6, this.shrink = false});
  @override
  Widget build(BuildContext context) => Shimmer(
        child: LayoutBuilder(
          builder: (_, k) => GridView.builder(
            shrinkWrap: shrink,
            physics: const NeverScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            gridDelegate: productGridDelegate(k.maxWidth - 32),
            itemCount: count,
            itemBuilder: (_, __) => Container(
              decoration: cardDeco(14),
              clipBehavior: Clip.antiAlias,
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Expanded(child: SkeletonBox(radius: 0)),
                Padding(
                  padding: const EdgeInsets.all(10),
                  child: SizedBox(height: 64, child: _lines(const [110, 70, 90], h: 11, gap: 7)),
                ),
              ]),
            ),
          ),
        ),
      );
}

/// Placeholder for lists of cards (orders, products, users).
class CardListSkeleton extends StatelessWidget {
  final int count;
  const CardListSkeleton({super.key, this.count = 4});
  @override
  Widget build(BuildContext context) => Shimmer(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.only(top: 8),
              children: [
                // filter chips row
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Row(children: const [
                    SkeletonBox(width: 64, height: 36, radius: 18),
                    SizedBox(width: 8),
                    SkeletonBox(width: 96, height: 36, radius: 18),
                    SizedBox(width: 8),
                    SkeletonBox(width: 88, height: 36, radius: 18),
                  ]),
                ),
                for (var i = 0; i < count; i++)
                  _cardShell(Column(children: [
                    Padding(
                      padding: const EdgeInsets.all(14),
                      child: Row(children: [
                        const SkeletonBox(width: 42, height: 42, radius: 12),
                        const SizedBox(width: 12),
                        Expanded(child: _lines(const [130, 90], h: 12)),
                        const SkeletonBox(width: 76, height: 26, radius: 13),
                      ]),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                      child: Row(children: [
                        const SkeletonBox(width: 64, height: 64, radius: 10),
                        const SizedBox(width: 12),
                        Expanded(child: _lines(const [170, 100], h: 12)),
                      ]),
                    ),
                    const Padding(
                      padding: EdgeInsets.fromLTRB(14, 0, 14, 14),
                      child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                        SkeletonBox(width: 90, height: 12, radius: 6),
                        SkeletonBox(width: 80, height: 14, radius: 6),
                      ]),
                    ),
                  ])),
              ],
            ),
          ),
        ),
      );
}

/// Placeholder for the admin dashboard.
class DashboardSkeleton extends StatelessWidget {
  const DashboardSkeleton({super.key});
  @override
  Widget build(BuildContext context) => Shimmer(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: ListView(
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.all(16),
              children: [
                Wrap(spacing: 12, runSpacing: 12, children: [
                  for (var i = 0; i < 4; i++)
                    Container(
                      width: 160,
                      padding: const EdgeInsets.all(14),
                      decoration: cardDeco(14),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: const [
                        SkeletonBox(width: 34, height: 34, radius: 10),
                        SizedBox(height: 14),
                        SkeletonBox(width: 70, height: 11, radius: 6),
                        SizedBox(height: 8),
                        SkeletonBox(width: 100, height: 18, radius: 6),
                      ]),
                    ),
                ]),
                const SizedBox(height: 16),
                for (var i = 0; i < 2; i++)
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(16),
                    decoration: cardDeco(14),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const SkeletonBox(width: 120, height: 14, radius: 6),
                      const SizedBox(height: 16),
                      for (var r = 0; r < 3; r++) ...[
                        if (r > 0) const SizedBox(height: 14),
                        Row(children: [
                          const SkeletonBox(width: 40, height: 40, radius: 10),
                          const SizedBox(width: 12),
                          Expanded(child: _lines(const [150, 90], h: 11, gap: 7)),
                        ]),
                      ],
                    ]),
                  ),
              ],
            ),
          ),
        ),
      );
}

/// Placeholder for order detail pages.
class DetailSkeleton extends StatelessWidget {
  const DetailSkeleton({super.key});
  @override
  Widget build(BuildContext context) => Shimmer(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.only(top: 8),
              children: [
                _cardShell(const Padding(
                  padding: EdgeInsets.all(16),
                  child: Row(children: [
                    SkeletonBox(width: 40, height: 40, radius: 12),
                    SizedBox(width: 14),
                    Expanded(child: _Pair(160, 110)),
                  ]),
                )),
                for (var i = 0; i < 3; i++)
                  _cardShell(Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const SkeletonBox(width: 110, height: 14, radius: 6),
                      const SizedBox(height: 16),
                      _lines(const [260, 200, 230], h: 12, gap: 10),
                    ]),
                  )),
              ],
            ),
          ),
        ),
      );
}

class _Pair extends StatelessWidget {
  final double a, b;
  const _Pair(this.a, this.b);
  @override
  Widget build(BuildContext context) => _lines([a, b], h: 12);
}

/// Placeholder for the account page.
class AccountSkeleton extends StatelessWidget {
  const AccountSkeleton({super.key});
  @override
  Widget build(BuildContext context) => Shimmer(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.only(top: 16),
              children: [
                const Center(child: SkeletonBox(width: 88, height: 88, circle: true)),
                const SizedBox(height: 16),
                const Center(child: SkeletonBox(width: 150, height: 16, radius: 6)),
                const SizedBox(height: 8),
                const Center(child: SkeletonBox(width: 190, height: 12, radius: 6)),
                const SizedBox(height: 20),
                _cardShell(Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(children: [
                    for (var i = 0; i < 4; i++) ...[
                      if (i > 0) const SizedBox(height: 16),
                      Row(children: const [
                        SkeletonBox(width: 22, height: 22, radius: 6),
                        SizedBox(width: 14),
                        Expanded(child: SkeletonBox(height: 12, radius: 6)),
                      ]),
                    ],
                  ]),
                )),
              ],
            ),
          ),
        ),
      );
}
