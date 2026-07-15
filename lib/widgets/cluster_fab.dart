import 'dart:math';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../services/plot_layer_api.dart';
import '../services/plot_api_prefetch.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  CLUSTER FAB
//  A labeled trigger button that expands into a half-circle of action buttons
//  when tapped. Each cluster has a name, color, icon, and child items.
// ═══════════════════════════════════════════════════════════════════════════

class ClusterFabItem {
  final IconData icon;
  final String? iconImage;   // optional asset path — overrides icon when set
  final String label;
  final Color color;
  final VoidCallback onTap;

  const ClusterFabItem({
    required this.icon,
    this.iconImage,
    required this.label,
    required this.color,
    required this.onTap,
  });
}

class ClusterFab extends StatefulWidget {
  final String clusterName;
  final IconData clusterIcon;
  final String? clusterImage;   // optional asset path overrides clusterIcon
  final Color clusterColor;
  final List<ClusterFabItem> items;
  final bool isOpen;
  final VoidCallback onToggle;
  final VoidCallback? onDoubleTap;   // cycle to next cluster (single-FAB morph)
  final VoidCallback onClose;
  final double arcStartDeg;
  final double arcEndDeg;
  final double arcRadius;
  final double sizeBox;

  final double? healthScore;   // optional score 0-100 — drives pulse/glow anim

  const ClusterFab({
    super.key,
    required this.clusterName,
    required this.clusterIcon,
    this.clusterImage,
    required this.clusterColor,
    required this.items,
    required this.isOpen,
    required this.onToggle,
    this.onDoubleTap,
    required this.onClose,
    this.arcStartDeg = 185.0,
    this.arcEndDeg   = 275.0,
    this.arcRadius   = 90.0,
    this.sizeBox     = 200.0,
    this.healthScore,
  });

  @override
  State<ClusterFab> createState() => _ClusterFabState();
}

class _ClusterFabState extends State<ClusterFab>
    with TickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double> _expandAnim;
  late Animation<double> _fadeAnim;
  late Animation<double> _rotateAnim;
  // Health-score-driven glow pulse
  late AnimationController _glowCtrl;
  late Animation<double>   _glowAnim;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 160),
    );
    _expandAnim = CurvedAnimation(parent: _ctrl, curve: Curves.easeOutBack);
    _fadeAnim = CurvedAnimation(parent: _ctrl, curve: Curves.easeOut);
    _rotateAnim = Tween<double>(begin: 0.0, end: 0.5).animate(
      CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut),
    );
    // Health glow — speed/amplitude depends on score tier
    final hs = widget.healthScore;
    final glowMs = hs == null ? 0 :
        hs >= 80 ? 2000 :
        hs >= 60 ? 1400 :
        hs >= 40 ? 800  : 400;
    _glowCtrl = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: glowMs > 0 ? glowMs : 1000),
    );
    _glowAnim = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _glowCtrl, curve: Curves.easeInOut),
    );
    if (hs != null) _glowCtrl.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(ClusterFab old) {
    super.didUpdateWidget(old);
    if (widget.isOpen && !old.isOpen) {
      _ctrl.forward();
    } else if (!widget.isOpen && old.isOpen) {
      _ctrl.reverse();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _glowCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // n items spread from 180° to 270° (left-facing half-arc on right side)
    final n = widget.items.length;

    return SizedBox(
      width: widget.sizeBox,
      height: widget.sizeBox,
      child: Stack(
        alignment: Alignment.bottomRight,
        children: [
          // ── Expanded child items ──────────────────────────────
          ...List.generate(n, (i) {
            final startAngle = widget.arcStartDeg * (pi / 180.0);
            final endAngle   = widget.arcEndDeg   * (pi / 180.0);
            final angle = n == 1
                ? (startAngle + endAngle) / 2
                : startAngle + (endAngle - startAngle) * i / (n - 1);

            final radius = widget.arcRadius;
            final dx = cos(angle) * radius;
            final dy = sin(angle) * radius;

            final item = widget.items[i];

            return AnimatedBuilder(
              animation: _expandAnim,
              builder: (_, child) {
                final t = _expandAnim.value;
                return Positioned(
                  right: 10 - dx * t,
                  bottom: 10 - dy * t,
                  child: Opacity(
                    opacity: (_fadeAnim.value).clamp(0.0, 1.0),
                    child: child,
                  ),
                );
              },
              child: _ClusterChild(item: item, onClose: widget.onClose),
            );
          }),

          // ── Trigger button (always on top) ───────────────────
          Positioned(
            right: 0,
            bottom: 0,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.onToggle,
                  onDoubleTap: widget.onDoubleTap,
                  child: AnimatedBuilder(
                    animation: Listenable.merge([_ctrl, _glowCtrl]),
                    builder: (_, __) {
                      // Health score color & glow intensity
                      final hs = widget.healthScore;
                      Color glowColor = widget.clusterColor;
                      double glowBlur = widget.isOpen ? 18 : 14;
                      double glowSpread = widget.isOpen ? 2 : 3;
                      if (hs != null && !widget.isOpen) {
                        glowColor = hs >= 80
                            ? const Color(0xFF00E676)
                            : hs >= 60
                                ? const Color(0xFF8BC34A)
                                : hs >= 40
                                    ? const Color(0xFFFFB300)
                                    : const Color(0xFFFF5252);
                        final pulse = _glowAnim.value;
                        glowBlur   = 14 + pulse * 22;
                        glowSpread = pulse * (hs < 60 ? 5 : 3);
                      }
                      // Always show a steady glow ring (even without a health
                      // score) so every cluster in the morphing FAB glows.
                      final showRing = !widget.isOpen;
                      // GIF removed — emotion is conveyed by the glow ring color/pulse only.
                      // The cluster image / icon is always shown (no GIF overlay).

                      return SizedBox(
                        width: 74,
                        height: 74,
                        child: Stack(
                          alignment: Alignment.bottomCenter,
                          clipBehavior: Clip.none,
                          children: [
                            // ── Outer glow ring (health colour) ────────
                            if (showRing)
                              Positioned(
                                bottom: 0,
                                child: Container(
                                  width: 66,
                                  height: 66,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    boxShadow: [
                                      BoxShadow(
                                        color: glowColor.withOpacity(
                                            hs != null
                                                ? 0.25 + _glowAnim.value * 0.40
                                                : 0.45),
                                        blurRadius: glowBlur,
                                        spreadRadius: glowSpread,
                                      ),
                                    ],
                                  ),
                                ),
                              ),

                            // ── Main circle button ──────────────────────
                            Positioned(
                              bottom: 0,
                              child: ClipOval(
                                child: Container(
                                  width: 54,
                                  height: 54,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    gradient: widget.clusterImage == null
                                        ? LinearGradient(
                                            colors: [
                                              widget.clusterColor,
                                              widget.clusterColor.withBlue(
                                                  (widget.clusterColor.blue * 0.65).round()),
                                            ],
                                            begin: Alignment.topLeft,
                                            end: Alignment.bottomRight,
                                          )
                                        : null,
                                    boxShadow: [
                                      BoxShadow(
                                        color: glowColor
                                            .withOpacity(widget.isOpen ? 0.55 : 0.35),
                                        blurRadius: glowBlur,
                                        spreadRadius: glowSpread,
                                        offset: const Offset(0, 4),
                                      ),
                                    ],
                                    border: showRing
                                        ? Border.all(
                                            color: hs != null
                                                ? glowColor.withOpacity(
                                                    0.45 + _glowAnim.value * 0.50)
                                                : glowColor.withOpacity(0.9),
                                            width: 2.5)
                                        : (widget.clusterImage != null
                                            ? null
                                            : Border.all(
                                                color: Colors.white.withOpacity(
                                                    widget.isOpen ? 0.55 : 0.25),
                                                width: 1.5)),
                                  ),
                                  child: widget.isOpen
                                    ? const Icon(Icons.close_rounded,
                                        color: Colors.white, size: 22)
                                    : Transform.rotate(
                                        angle: _rotateAnim.value * 2 * pi,
                                        child: widget.clusterImage != null
                                          ? Image.asset(widget.clusterImage!,
                                              width: 54, height: 54,
                                              fit: BoxFit.cover,
                                              alignment: Alignment.center)
                                          : Icon(widget.clusterIcon,
                                              color: Colors.white, size: 22),
                                      ),
                                ),   // closes Container
                              ),     // closes ClipOval
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 2),
                _ClusterLabel(
                  text: widget.clusterName,
                  color: () {
                    final hs = widget.healthScore;
                    if (hs == null || widget.isOpen) return widget.clusterColor;
                    if (hs >= 80) return const Color(0xFF00E676);
                    if (hs >= 60) return const Color(0xFF8BC34A);
                    if (hs >= 40) return const Color(0xFFFFB300);
                    return const Color(0xFFFF5252);
                  }(),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ClusterChild extends StatelessWidget {
  final ClusterFabItem item;
  final VoidCallback onClose;

  const _ClusterChild({required this.item, required this.onClose});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        onClose();
        item.onTap();
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ClipOval(
            child: Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                // Always show color bg — visible through any transparent image areas
                gradient: LinearGradient(
                  colors: [
                    item.color,
                    item.color.withOpacity(0.82),
                  ],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                boxShadow: [
                  BoxShadow(
                    color: item.color.withOpacity(0.45),
                    blurRadius: 12,
                    offset: const Offset(0, 3),
                  ),
                ],
                border: Border.all(
                  color: Colors.white.withOpacity(0.35),
                  width: 1.5,
                ),
              ),
              child: item.iconImage != null
                  ? Image.asset(
                      item.iconImage!,
                      width: 48,
                      height: 48,
                      fit: BoxFit.cover,
                    )
                  : Icon(item.icon, color: Colors.white, size: 22),
            ),
          ),
          const SizedBox(height: 3),
          Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
            decoration: BoxDecoration(
              color: Colors.black.withOpacity(0.55),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              item.label,
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w900,
                color: Colors.white,
                letterSpacing: 0.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ClusterLabel extends StatelessWidget {
  final String text;
  final Color color;

  const _ClusterLabel({required this.text, required this.color});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 6, sigmaY: 6),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: color.withOpacity(0.22),
            borderRadius: BorderRadius.circular(8),
            border:
                Border.all(color: color.withOpacity(0.40), width: 0.8),
          ),
          child: Text(
            text,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w900,
              color: Colors.white.withOpacity(0.90),
              letterSpacing: 0.8,
            ),
          ),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
//  MAP LAYER CLUSTER BUTTON  (toggle chip style)
// ═══════════════════════════════════════════════════════════════════════════

class MapLayerItem {
  final String label;
  final String emoji;
  final Color color;
  bool active;

  MapLayerItem({
    required this.label,
    required this.emoji,
    required this.color,
    this.active = false,
  });
}

typedef PlotAnalysisLayerCallback = void Function(
  String layerLabel,
  bool active,
  PlotLayerResponse? response,
);

class MapLayersCluster extends StatefulWidget {
  final bool isOpen;
  final VoidCallback onToggle;
  final VoidCallback? onDoubleTap;   // cycle to next cluster (single-FAB morph)
  /// Must match `plot_name` on analysis APIs — use `FieldModel.plotNameForAnalysis`
  /// (from GET plots after login, not the display name only).
  final String plotName;
  /// `end_date` for Soil / Pest APIs (`yyyy-MM-dd`). Defaults to today in parent if omitted.
  final String analysisEndDate;
  final PlotAnalysisLayerCallback onAnalysisLayer;
  final double sizeBox;

  const MapLayersCluster({
    super.key,
    required this.isOpen,
    required this.onToggle,
    this.onDoubleTap,
    required this.plotName,
    required this.analysisEndDate,
    required this.onAnalysisLayer,
    this.sizeBox = 210,
  });

  @override
  State<MapLayersCluster> createState() => _MapLayersClusterState();
}

class _MapLayersClusterState extends State<MapLayersCluster>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double> _expandAnim;
  late Animation<double> _fadeAnim;
  late Animation<double> _rotateAnim;

  String? _loadingLabel;

  final List<MapLayerItem> _layers = [
    MapLayerItem(label: 'GROWTH', emoji: '🌱', color: const Color(0xFF43A047)),
    MapLayerItem(label: 'WATER', emoji: '💧', color: const Color(0xFF0288D1)),
    MapLayerItem(label: 'SOIL', emoji: '🟫', color: const Color(0xFF8D6E63)),
    MapLayerItem(label: 'PESTS', emoji: '🐛', color: const Color(0xFFE53935)),
  ];

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 160));
    _expandAnim = CurvedAnimation(parent: _ctrl, curve: Curves.easeOutBack);
    _fadeAnim   = CurvedAnimation(parent: _ctrl, curve: Curves.easeOut);
    _rotateAnim = Tween<double>(begin: 0.0, end: 0.5)
        .animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut));

    final plot = widget.plotName.trim();
    // Prefetch is started once from main/dashboard — avoid duplicate GEE calls here.
  }

  @override
  void didUpdateWidget(MapLayersCluster old) {
    super.didUpdateWidget(old);
    if (widget.isOpen && !old.isOpen) {
      _ctrl.forward();
    } else if (!widget.isOpen && old.isOpen) {
      _ctrl.reverse();
      // Do not turn off GEE layers when the cluster collapses — user exits by
      // tapping the same layer button again (keeps pan/zoom analysis mode).
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _onLayerTap(BuildContext context, MapLayerItem layer) async {
    final plot = widget.plotName.trim();
    if (plot.isEmpty) {
      _toast(context, 'Plot name missing — set a plot name matching the server.');
      return;
    }

    if (layer.active) {
      final label = layer.label;
      setState(() => layer.active = false);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onAnalysisLayer(label, false, null);
      });
      // Close the cluster — user must tap FARM STATUS again to reopen
      // the layer picker before changing or re-toggling a layer.
      widget.onToggle();
      return;
    }

    setState(() => _loadingLabel = layer.label);
    try {
      final PlotLayerResponse res;
      switch (layer.label) {
        case 'GROWTH':
          res = await PlotLayerApi.fetchGrowth(plot);
          break;
        case 'WATER':
          res = await PlotLayerApi.fetchWater(plot);
          break;
        case 'SOIL':
          res = await PlotLayerApi.fetchSoil(plot, widget.analysisEndDate);
          break;
        case 'PESTS':
          res = await PlotLayerApi.fetchPest(plot, widget.analysisEndDate);
          break;
        default:
          throw const PlotLayerApiException('Unknown layer');
      }

      final url = res.normalizedTileUrl;
      if (url == null || url.isEmpty) {
        throw const PlotLayerApiException('No tile_url in API response');
      }

      if (!mounted || widget.plotName.trim() != plot) return;
      final label = layer.label;
      setState(() {
        // ── Auto-deactivate all other layers ──────────────────────
        // Only one layer can be active at a time — clear the rest
        // so the UI shows a single selected state.
        for (final l in _layers) {
          l.active = l.label == label;
        }
        _loadingLabel = null;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onAnalysisLayer(label, true, res);
      });
      // Close the cluster — user must tap FARM STATUS again to reopen
      // the layer picker before changing or switching off this layer.
      widget.onToggle();
    } catch (e) {
      if (mounted) {
        setState(() => _loadingLabel = null);
        _toast(context, e.toString().replaceFirst('Exception: ', ''));
      }
    }
  }

  void _toast(BuildContext context, String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg, style: const TextStyle(fontWeight: FontWeight.w600)),
      backgroundColor: Colors.red.shade700,
      behavior: SnackBarBehavior.floating,
    ));
  }

  @override
  Widget build(BuildContext context) {
    const clusterColor = Color(0xFF2E7D32); // same green as AI HELP and FARM BOARD
    final n = _layers.length;
    final box = widget.sizeBox;
    final radius = box * 0.48;

    return SizedBox(
      width: box,
      height: box,
      child: Stack(
        alignment: Alignment.bottomRight,
        children: [
          ...List.generate(n, (i) {
            const startAngle = 172.0 * (pi / 180.0);  // widened slightly so GROWTH clears WATER's label
            const endAngle   = 272.0 * (pi / 180.0);
            final angle = startAngle +
                (endAngle - startAngle) * i / (n - 1);
            final dx = cos(angle) * radius;
            final dy = sin(angle) * radius;
            final layer = _layers[i];

            return AnimatedBuilder(
              animation: _expandAnim,
              builder: (_, child) {
                final t = _expandAnim.value;
                return Positioned(
                  right: 10 - dx * t,
                  bottom: 10 - dy * t,
                  child: Opacity(
                    opacity: _fadeAnim.value.clamp(0.0, 1.0),
                    child: child,
                  ),
                );
              },
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _loadingLabel != null
                    ? null
                    : () => _onLayerTap(context, layer),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          colors: layer.active
                              ? [layer.color, layer.color.withOpacity(0.70)]
                              : [
                                  Colors.black.withOpacity(0.55),
                                  Colors.black.withOpacity(0.35)
                                ],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: layer.active
                                ? layer.color.withOpacity(0.50)
                                : Colors.black.withOpacity(0.25),
                            blurRadius: layer.active ? 12 : 6,
                            offset: const Offset(0, 3),
                          ),
                        ],
                        border: Border.all(
                          color: layer.active
                              ? layer.color.withOpacity(0.80)
                              : Colors.white.withOpacity(0.20),
                          width: layer.active ? 2.0 : 1.2,
                        ),
                      ),
                      child: Center(
                        child: _loadingLabel == layer.label
                            ? const SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.2,
                                  color: Colors.white,
                                ),
                              )
                            : Text(layer.emoji,
                                style: const TextStyle(fontSize: 18)),
                      ),
                    ),
                    const SizedBox(height: 3),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 4, vertical: 2),
                      constraints: const BoxConstraints(minWidth: 44),
                      decoration: BoxDecoration(
                        color: layer.active
                            ? layer.color.withOpacity(0.80)
                            : Colors.black.withOpacity(0.55),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        layer.label,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w900,
                          color: Colors.white,
                          letterSpacing: 0.3,
                        ),
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.visible,
                        softWrap: false,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }),

          // ── Trigger ──────────────────────────────────────────
          Positioned(
            right: 0,
            bottom: 0,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.onToggle,
                  onDoubleTap: widget.onDoubleTap,
                  child: AnimatedBuilder(
                    animation: _ctrl,
                    builder: (_, __) => widget.isOpen
                        // ── Close: show × without rotation ───────────
                        ? Container(
                            width: 54, height: 54,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: Colors.black.withOpacity(0.55),
                              border: Border.all(
                                  color: Colors.white.withOpacity(0.4),
                                  width: 1.5),
                            ),
                            child: const Icon(Icons.close_rounded,
                                color: Colors.white, size: 22),
                          )
                        // ── Closed: farm status image — same glow as Farm Board ──
                        : Container(
                            width: 54, height: 54,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: const Color(0xFF2E7D32),
                                width: 2.5,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: const Color(0xFF2E7D32).withOpacity(0.55),
                                  blurRadius: 14,
                                  spreadRadius: 3,
                                ),
                                BoxShadow(
                                  color: const Color(0xFF2E7D32).withOpacity(0.25),
                                  blurRadius: 28,
                                  spreadRadius: 6,
                                ),
                              ],
                            ),
                            child: ClipOval(
                              child: Transform.rotate(
                                angle: _rotateAnim.value * 2 * pi,
                                child: Image.asset(
                                  'assets/images/farmstatus.png',
                                  width: 54, height: 54,
                                  fit: BoxFit.cover),
                              ),
                            ),
                          ),
                  ),
                ),
                const SizedBox(height: 4),
                const _ClusterLabel(
                  text: 'FARM STATUS',
                  color: clusterColor,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
