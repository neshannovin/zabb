import 'dart:math';
import 'dart:ui' as ui;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/services.dart';
import '../core/store.dart';
import '../core/voice.dart';
import '../classes/share_to_class.dart';
import '../ui/common.dart';
import 'cosmos_data.dart';
import 'cosmos_render.dart';
import 'cosmos_ui.dart';
import 'galaxy_sections.dart';

// =====================================================================
//  Shavix 5 – «کهکشان شاوکس»: the app as a living star map
//   Every section (vocabulary, cinema, accent doctor, grammar, TPRS,
//   role-play, classes …) is a real planet, moon, star, nebula, galaxy
//   or black hole (galaxy_sections.dart). One realistic scene, lit by
//   the Sun in the middle, drawn with the existing renderer
//   (CosmoPaint: textured 3-D globes, atmospheres, rings, star glow,
//   nebulae, accretion disk).
//   • drag to fly, pinch / mouse wheel / ± to zoom, tap a world to fly
//     to it (the flight is short and a tap skips it)
//   • a progress ring around every world shows how far you are there
//   • card: open the section, or read the real astronomy (BodyPage)
//   • strip at the bottom: jump between the worlds; ← → keys on Windows
//   • used as the home tab («نمای کهکشانی») and as a full page
//  Speed: one CustomPainter repainting from a ticker clock (no widget
//  rebuilds per frame), off-screen worlds are culled, the clock runs at
//  ~30 fps while nothing moves, and the theme backdrop is frozen while
//  the map covers it.
// =====================================================================

const _ink = Color(0xFFF1F0FF);
const _soft = Color(0xFFB9B8D8);

class _Snap {
  final double p;
  final String label;
  const _Snap(this.p, this.label);
}

/// Full-screen page version.
class GalaxyMapPage extends StatelessWidget with FullWidthPage {
  final String? focus;
  const GalaxyMapPage({super.key, this.focus});
  @override
  Widget build(BuildContext context) => Scaffold(backgroundColor: Colors.black, body: GalaxyMapView(focus: focus));
}

class GalaxyMapView extends StatefulWidget {
  /// true = shown as the home tab (leaves room for the navigation bar).
  final bool embedded;
  final String? focus;
  const GalaxyMapView({super.key, this.embedded = false, this.focus});
  @override
  State<GalaxyMapView> createState() => _GalaxyMapViewState();
}

class _GalaxyMapViewState extends State<GalaxyMapView> with TickerProviderStateMixin {
  late final Ticker _ticker;
  late final AnimationController fly = AnimationController(vsync: this, duration: const Duration(milliseconds: 420));
  final clock = ValueNotifier<double>(0);
  final watch = Stopwatch()..start();
  final stars = Sky.make(420, 77);
  final hits = <String, (Offset, double)>{};
  final labels = <String, (TextPainter, TextPainter)>{};
  final strip = ScrollController();
  final focusNode = FocusNode(debugLabel: 'galaxy');

  Offset cam = Offset.zero;
  double zoom = 0.4;
  Offset vel = Offset.zero;
  String? selected;
  Map<String, _Snap> snaps = {};
  double overall = 0;
  Size size = Size.zero;
  bool fitted = false, dragging = false, holding = false;
  int _lastMs = 0, _lastPaint = 0;
  double _baseZoom = 1;
  Offset _fromCam = Offset.zero, _toCam = Offset.zero;
  double _fromZoom = 1, _toZoom = 1;

  static const _minZoom = 0.16, _maxZoom = 2.4;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick)..start();
    fly.addListener(_flyStep);
    Store.tick.addListener(_onStoreTick);
    Cosmos.changed.addListener(_kick);
    CosmoTex.ready.addListener(_kick);
    _refreshSnaps(rebuild: false);
    CosmoTex.prewarm(GalaxySections.all.map((s) => s.body));
  }

  bool _snapsDirty = false, _snapQueued = false;

  /// Progress changed somewhere: refresh after the frame (never during a
  /// build) and only while the map is visible.
  void _onStoreTick() {
    _snapsDirty = true;
    if (!holding || _snapQueued) return;
    _snapQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _snapQueued = false;
      if (mounted && _snapsDirty) _refreshSnaps();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // the theme backdrop is invisible behind the map → freeze it
    final on = TickerMode.of(context);
    if (on && !holding) {
      holding = true;
      Space.holdOn();
      if (_snapsDirty) _refreshSnaps(rebuild: false);
    } else if (!on && holding) {
      holding = false;
      Space.holdOff();
    }
  }

  @override
  void dispose() {
    if (holding) Space.holdOff();
    Store.tick.removeListener(_onStoreTick);
    Cosmos.changed.removeListener(_kick);
    CosmoTex.ready.removeListener(_kick);
    _ticker.dispose();
    fly.dispose();
    clock.dispose();
    strip.dispose();
    focusNode.dispose();
    for (final l in labels.values) {
      l.$1.dispose();
      l.$2.dispose();
    }
    super.dispose();
  }

  // ------------------------------------------------------------ data
  void _refreshSnaps({bool rebuild = true}) {
    _snapsDirty = false;
    final m = <String, _Snap>{};
    var sum = 0.0;
    for (final s in GalaxySections.all) {
      var p = 0.0;
      var l = '';
      try {
        p = s.progress().clamp(0.0, 1.0);
        l = s.label();
      } catch (_) {}
      sum += p;
      m[s.id] = _Snap(p, l);
    }
    snaps = m;
    overall = sum / GalaxySections.all.length;
    _buildLabels();
    if (rebuild && mounted) setState(() {});
    _kick();
  }

  void _buildLabels() {
    for (final s in GalaxySections.all) {
      final old = labels[s.id];
      old?.$1.dispose();
      old?.$2.dispose();
      final pct = ((snaps[s.id]?.p ?? 0) * 100).round();
      final name = TextPainter(
        text: TextSpan(
          text: s.fa,
          style: const TextStyle(fontFamily: 'AppFont', color: _ink, fontSize: 13, fontWeight: FontWeight.w900, shadows: [Shadow(color: Colors.black, blurRadius: 6)]),
        ),
        textDirection: TextDirection.rtl,
      )..layout();
      final sub = TextPainter(
        text: TextSpan(
          text: '${s.body.en}  •  ${Cosmos.faNum(pct)}٪',
          style: TextStyle(fontFamily: 'AppFont', color: s.body.accent.withAlpha(235), fontSize: 10.5, fontWeight: FontWeight.w700, shadows: const [Shadow(color: Colors.black, blurRadius: 5)]),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      labels[s.id] = (name, sub);
    }
  }

  // ------------------------------------------------------------ clock / physics
  bool get _animate => Space.animate.value;

  void _kick() => clock.value = clock.value + 1e-6;

  void _tick(Duration _) {
    final ms = watch.elapsedMilliseconds;
    final dt = ((ms - _lastMs) / 1000.0).clamp(0.0, 0.05);
    _lastMs = ms;
    var moving = fly.isAnimating || dragging;
    if (!dragging && vel.distance > 3) {
      cam += vel * dt;
      vel = vel * pow(0.03, dt).toDouble();
      _clampCam();
      moving = true;
    } else if (!dragging) {
      vel = Offset.zero;
    }
    if (!moving) {
      if (!_animate) return;
      if (ms - _lastPaint < 33) return; // ~30 fps while idle
    }
    _lastPaint = ms;
    clock.value = ms / 1000.0;
  }

  double get t => _animate ? watch.elapsedMilliseconds / 1000.0 : 14.0;

  void _clampCam() {
    cam = Offset(cam.dx.clamp(-2300.0, 2300.0), cam.dy.clamp(-1700.0, 1700.0));
  }

  // ------------------------------------------------------------ projection
  /// zoom felt by an object with [k] parallax (far things change less)
  double zFor(double k) => k >= 1 ? zoom : pow(zoom, 0.55 + 0.45 * k).toDouble();

  Offset project(Offset world, double k) {
    final c = size.center(Offset.zero);
    return c + (world - cam * k) * zFor(k);
  }

  // ------------------------------------------------------------ fitting / flying
  void _fit(Size s) {
    size = s;
    if (fitted) return;
    fitted = true;
    zoom = (min(s.width / 3300, s.height / 2300)).clamp(_minZoom, 0.6);
    cam = Offset.zero;
    final f = widget.focus;
    if (f != null) WidgetsBinding.instance.addPostFrameCallback((_) => _select(f));
  }

  void _select(String id, {bool flyTo = true}) {
    final s = GalaxySections.byId(id);
    if (s == null) return;
    HapticFeedback.selectionClick();
    setState(() => selected = id);
    if (flyTo) _flyTo(s);
    _scrollStripTo(id);
    Cosmos.markVisited(s.bodyId);
  }

  void _flyTo(GalaxySection s) {
    final m = min(size.width, size.height);
    if (m <= 0) return;
    final k = s.parallax;
    final e = k >= 1 ? 1.0 : 0.55 + 0.45 * k;
    final factor = s.body.look.rings ? 2.6 : (s.body.isSphere ? 1.5 : (s.body.kind == BodyKind.star ? 1.6 : 1.0));
    final desired = m * (s.body.isSphere ? 0.15 : 0.22) / factor;
    final z = pow(desired / s.radius, 1 / e).toDouble().clamp(_minZoom, _maxZoom);
    // keep the card from covering the world: aim a little above it
    final lift = Offset(0, size.height * 0.12) / pow(z, e).toDouble();
    _fromCam = cam;
    _fromZoom = zoom;
    _toCam = (s.pos + lift) / k;
    _toZoom = z;
    vel = Offset.zero;
    fly.forward(from: 0);
  }

  void _flyStep() {
    final q = Curves.easeInOutCubic.transform(fly.value);
    cam = Offset.lerp(_fromCam, _toCam, q)!;
    zoom = ui.lerpDouble(_fromZoom, _toZoom, q)!;
  }

  void _skipFlight() {
    if (fly.isAnimating) fly.value = 1;
  }

  void _zoomAt(Offset focal, double f) {
    _skipFlight();
    final before = (focal - size.center(Offset.zero)) / zoom + cam;
    zoom = (zoom * f).clamp(_minZoom, _maxZoom);
    final after = (focal - size.center(Offset.zero)) / zoom + cam;
    cam += before - after;
    _clampCam();
    _kick();
  }

  void _step(int d) {
    final list = GalaxySections.all;
    var i = list.indexWhere((s) => s.id == selected);
    i = i < 0 ? (d > 0 ? 0 : list.length - 1) : (i + d) % list.length;
    if (i < 0) i += list.length;
    _select(list[i].id);
  }

  void _scrollStripTo(String id) {
    final i = GalaxySections.all.indexWhere((s) => s.id == id);
    if (i < 0 || !strip.hasClients) return;
    final target = (i * 132.0 - 120).clamp(0.0, strip.position.maxScrollExtent);
    strip.animateTo(target, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
  }

  Future<void> _open(GalaxySection s) async {
    HapticFeedback.lightImpact();
    await push(context, s.page());
    _refreshSnaps();
  }

  // ------------------------------------------------------------ input
  void _onTapUp(TapUpDetails d) {
    if (fly.isAnimating) {
      _skipFlight();
      return;
    }
    String? best;
    var bd = 1e9;
    hits.forEach((id, v) {
      final dist = (v.$1 - d.localPosition).distance - v.$2;
      if (dist < bd) {
        bd = dist;
        best = id;
      }
    });
    if (best != null && bd < 22) {
      final id = best!;
      if (id == selected) {
        final s = GalaxySections.byId(id);
        if (s != null) _open(s);
      } else {
        _select(id);
      }
    } else if (selected != null) {
      setState(() => selected = null);
    }
  }

  // ------------------------------------------------------------ build
  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final bottomPad = widget.embedded ? (mq.size.width >= 900 ? 16.0 : 96.0) : 12.0;
    final sel = selected == null ? null : GalaxySections.byId(selected!);
    return Directionality(
      textDirection: TextDirection.rtl,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _step(1),
          const SingleActivator(LogicalKeyboardKey.arrowRight): () => _step(-1),
          const SingleActivator(LogicalKeyboardKey.enter): () {
            if (sel != null) _open(sel);
          },
          const SingleActivator(LogicalKeyboardKey.equal): () => _zoomAt(size.center(Offset.zero), 1.2),
          const SingleActivator(LogicalKeyboardKey.minus): () => _zoomAt(size.center(Offset.zero), 1 / 1.2),
        },
        child: Focus(
          focusNode: focusNode,
          autofocus: !widget.embedded,
          child: ColoredBox(
            color: const Color(0xFF010208),
            child: Stack(children: [
              Positioned.fill(
                child: LayoutBuilder(builder: (context, cons) {
                  _fit(cons.biggest);
                  return Listener(
                    onPointerSignal: (e) {
                      if (e is PointerScrollEvent) _zoomAt(e.localPosition, e.scrollDelta.dy > 0 ? 1 / 1.12 : 1.12);
                    },
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapUp: _onTapUp,
                      onScaleStart: (d) {
                        _skipFlight();
                        dragging = true;
                        vel = Offset.zero;
                        _baseZoom = zoom;
                      },
                      onScaleUpdate: (d) {
                        if (d.pointerCount > 1) {
                          final before = (d.localFocalPoint - size.center(Offset.zero)) / zoom + cam;
                          zoom = (_baseZoom * d.scale).clamp(_minZoom, _maxZoom);
                          final after = (d.localFocalPoint - size.center(Offset.zero)) / zoom + cam;
                          cam += before - after;
                        }
                        cam -= d.focalPointDelta / zoom;
                        _clampCam();
                        _kick();
                      },
                      onScaleEnd: (d) {
                        dragging = false;
                        final v = d.velocity.pixelsPerSecond;
                        vel = v.distance > 60 ? -v / zoom : Offset.zero;
                      },
                      child: RepaintBoundary(
                        child: CustomPaint(painter: _MapPainter(this), isComplex: true, willChange: true, size: Size.infinite),
                      ),
                    ),
                  );
                }),
              ),
              // ---------------- top bar
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
                    child: Row(children: [
                      if (!widget.embedded)
                        _RoundBtn(icon: Icons.arrow_forward_rounded, tip: 'بازگشت', onTap: () => Navigator.of(context).maybePop()),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                          const Text('کهکشان شاوکس', style: TextStyle(color: _ink, fontSize: 19, fontWeight: FontWeight.w900, shadows: [Shadow(color: Colors.black, blurRadius: 8)])),
                          Text('پیشرفت کل: ${Cosmos.faNum((overall * 100).round())}٪ • روی هر جهان بزن',
                              style: const TextStyle(color: _soft, fontSize: 11.5, shadows: [Shadow(color: Colors.black, blurRadius: 6)])),
                        ]),
                      ),
                      _RoundBtn(icon: Icons.travel_explore_rounded, tip: 'اطلس اجرام آسمانی (Atlas)', onTap: () => Navigator.of(context).push(warpRoute(const CosmosExplorer()))),
                      const SizedBox(width: 6),
                      _ViewToggle(onSimple: () {
                        Store.setHomeView('simple');
                        if (!widget.embedded) Navigator.of(context).maybePop();
                      }),
                    ]),
                  ),
                ),
              ),
              // ---------------- zoom buttons
              Positioned(
                left: 10,
                top: mq.padding.top + 70,
                child: Column(children: [
                  _RoundBtn(icon: Icons.add_rounded, tip: 'بزرگ‌نمایی', onTap: () => _zoomAt(size.center(Offset.zero), 1.25)),
                  const SizedBox(height: 6),
                  _RoundBtn(icon: Icons.remove_rounded, tip: 'کوچک‌نمایی', onTap: () => _zoomAt(size.center(Offset.zero), 1 / 1.25)),
                  const SizedBox(height: 6),
                  _RoundBtn(
                    icon: Icons.center_focus_strong_rounded,
                    tip: 'نمای کل',
                    onTap: () {
                      _fromCam = cam;
                      _fromZoom = zoom;
                      _toCam = Offset.zero;
                      _toZoom = (min(size.width / 3300, size.height / 2300)).clamp(_minZoom, 0.6);
                      setState(() => selected = null);
                      fly.forward(from: 0);
                    },
                  ),
                ]),
              ),
              // ---------------- bottom: card + strip
              Positioned(
                left: 0,
                right: 0,
                bottom: bottomPad,
                child: SafeArea(
                  top: false,
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 160),
                      child: sel == null ? const SizedBox(key: ValueKey('none'), height: 0) : _card(sel),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 44,
                      child: ListView.separated(
                        controller: strip,
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        itemCount: GalaxySections.all.length,
                        separatorBuilder: (_, __) => const SizedBox(width: 8),
                        itemBuilder: (context, i) {
                          final s = GalaxySections.all[i];
                          final on = s.id == selected;
                          final p = snaps[s.id]?.p ?? 0;
                          return GestureDetector(
                            onTap: () => _select(s.id),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 150),
                              width: 124,
                              padding: const EdgeInsets.symmetric(horizontal: 10),
                              decoration: BoxDecoration(
                                color: on ? s.body.accent.withAlpha(70) : const Color(0xB30A0C1C),
                                borderRadius: BorderRadius.circular(22),
                                border: Border.all(color: s.body.accent.withAlpha(on ? 230 : 90), width: on ? 1.6 : 1),
                              ),
                              child: Row(children: [
                                SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(value: max(0.02, p), strokeWidth: 3, color: s.body.accent, backgroundColor: Colors.white12),
                                ),
                                const SizedBox(width: 7),
                                Expanded(child: Text(s.fa, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: _ink, fontSize: 12, fontWeight: FontWeight.w800))),
                              ]),
                            ),
                          );
                        },
                      ),
                    ),
                  ]),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _card(GalaxySection s) {
    final b = s.body;
    final snap = snaps[s.id] ?? const _Snap(0, '');
    return Center(
      key: ValueKey(s.id),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 12),
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          decoration: BoxDecoration(
            color: const Color(0xE60A0C1C),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: b.accent.withAlpha(120), width: 1.2),
            boxShadow: [BoxShadow(color: b.accent.withAlpha(60), blurRadius: 26, spreadRadius: -6)],
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(shape: BoxShape.circle, gradient: RadialGradient(colors: [b.accent, b.accent.withAlpha(60)])),
                child: Icon(s.icon, color: Colors.black87, size: 22),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${s.fa} • ${b.fa}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: _ink, fontSize: 16.5, fontWeight: FontWeight.w900)),
                  Row(children: [
                    Flexible(child: Text('${s.en} on ${b.en}', maxLines: 1, overflow: TextOverflow.ellipsis, textDirection: TextDirection.ltr, style: TextStyle(color: b.accent, fontSize: 12, fontWeight: FontWeight.w700))),
                    InkWell(
                      onTap: () => Voice.say(b.en),
                      child: Padding(padding: const EdgeInsets.all(4), child: Icon(Icons.volume_up_rounded, size: 16, color: b.accent)),
                    ),
                  ]),
                ]),
              ),
            ]),
            const SizedBox(height: 6),
            Text(s.desc, maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(color: _soft, fontSize: 12.5, height: 1.65)),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: LinearProgressIndicator(value: snap.p, minHeight: 7, backgroundColor: Colors.white12, color: b.accent),
                ),
              ),
              const SizedBox(width: 8),
              Text('${Cosmos.faNum((snap.p * 100).round())}٪', style: TextStyle(color: b.accent, fontWeight: FontWeight.w900)),
            ]),
            const SizedBox(height: 3),
            Text(snap.label, style: const TextStyle(color: _soft, fontSize: 11.5)),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                flex: 3,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: b.accent, foregroundColor: Colors.black, minimumSize: const Size.fromHeight(46)),
                  onPressed: () => _open(s),
                  icon: const Icon(Icons.rocket_launch_rounded, size: 20),
                  label: Text('ورود به ${s.fa}', maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
              ),
              IconButton(
                tooltip: 'ارسال این بخش به کلاس',
                color: _ink,
                onPressed: () => shareToClass(context, ShareItem('section', {'id': s.id}, s.fa, sub: '${s.en} • ${b.en}')),
                icon: const Icon(Icons.forward_to_inbox_rounded),
              ),
              Expanded(
                flex: 2,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(foregroundColor: _ink, side: BorderSide(color: b.accent.withAlpha(150)), minimumSize: const Size.fromHeight(46)),
                  onPressed: () => openBody(context, b),
                  icon: const Icon(Icons.public_rounded, size: 18),
                  label: const Text('نجوم واقعی', maxLines: 1),
                ),
              ),
            ]),
          ]),
        ),
      ),
    );
  }
}

class _RoundBtn extends StatelessWidget {
  final IconData icon;
  final String tip;
  final VoidCallback onTap;
  const _RoundBtn({required this.icon, required this.tip, required this.onTap});
  @override
  Widget build(BuildContext context) => Tooltip(
        message: tip,
        child: Material(
          color: const Color(0xB30A0C1C),
          shape: const CircleBorder(side: BorderSide(color: Colors.white24)),
          child: InkWell(customBorder: const CircleBorder(), onTap: onTap, child: Padding(padding: const EdgeInsets.all(9), child: Icon(icon, color: _ink, size: 21))),
        ),
      );
}

/// «نمای کهکشانی / ساده» switch used on the map.
class _ViewToggle extends StatelessWidget {
  final VoidCallback onSimple;
  const _ViewToggle({required this.onSimple});
  @override
  Widget build(BuildContext context) => Material(
        color: const Color(0xB30A0C1C),
        shape: const StadiumBorder(side: BorderSide(color: Colors.white24)),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onSimple,
          child: const Padding(
            padding: EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.view_agenda_rounded, color: _ink, size: 18),
              SizedBox(width: 6),
              Text('نمای ساده', style: TextStyle(color: _ink, fontSize: 12.5, fontWeight: FontWeight.w800)),
            ]),
          ),
        ),
      );
}

/// Small «نمای کهکشانی» button for the classic home page.
class GalaxyViewButton extends StatelessWidget {
  const GalaxyViewButton({super.key});
  @override
  Widget build(BuildContext context) => Tooltip(
        message: 'نمای کهکشانی: بخش‌های برنامه روی نقشه کهکشان',
        child: Pressable(
          onTap: () => Store.setHomeView('galaxy'),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              gradient: const LinearGradient(colors: [Color(0xFF0B1240), Color(0xFF4B3BD0)]),
              borderRadius: BorderRadius.circular(20),
            ),
            child: const Row(mainAxisSize: MainAxisSize.min, children: [
              Text('🪐', style: TextStyle(fontSize: 15)),
              SizedBox(width: 4),
              Text('کهکشان', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 12.5)),
            ]),
          ),
        ),
      );
}

// =====================================================================
//  painter
// =====================================================================
class _MapPainter extends CustomPainter {
  final _GalaxyMapViewState s;
  _MapPainter(this.s) : super(repaint: s.clock);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    s.size = size;
    final t = s.t;
    final w = size.width, h = size.height;
    final rect = Offset.zero & size;
    final cam = s.cam, zoom = s.zoom;

    // ---------------- deep space
    canvas.drawRect(
        rect,
        Paint()
          ..shader = ui.Gradient.linear(Offset.zero, Offset(w * 0.35, h), const [Color(0xFF02030B), Color(0xFF070A1C), Color(0xFF030209)], const [0, 0.55, 1]));
    // faint nebulosity drifting with the camera (very far)
    final nb = Offset(w * 0.25, h * 0.3) - cam * 0.02 * zoom;
    canvas.drawCircle(nb, max(w, h) * 0.7, Paint()..shader = ui.Gradient.radial(nb, max(w, h) * 0.7, const [Color(0x223B2BAA), Color(0x00000000)]));
    final nb2 = Offset(w * 0.8, h * 0.75) - cam * 0.025 * zoom;
    canvas.drawCircle(nb2, max(w, h) * 0.6, Paint()..shader = ui.Gradient.radial(nb2, max(w, h) * 0.6, const [Color(0x1AB0306E), Color(0x00000000)]));

    canvas.save();
    canvas.translate(-cam.dx * 0.015 * zoom, -cam.dy * 0.015 * zoom);
    Sky.milkyWay(canvas, size, t, opacity: 0.85);
    canvas.restore();

    // ---------------- stars with parallax layers
    final p = Paint();
    final glow = Paint()..blendMode = BlendMode.screen;
    for (final st in s.stars) {
      final f = 0.02 + 0.10 * st.depth;
      final x = ((st.x * w * 1.3 - cam.dx * zoom * f) % (w * 1.3)) - w * 0.15;
      final y = ((st.y * h * 1.3 - cam.dy * zoom * f) % (h * 1.3)) - h * 0.15;
      if (x < -10 || y < -10 || x > w + 10 || y > h + 10) continue;
      final tw = 0.78 + 0.22 * sin(t * st.speed + st.phase);
      final o = Offset(x, y);
      p.color = st.color.withAlpha((255 * tw * (0.45 + 0.55 * min(1.0, st.r / 1.2))).round().clamp(20, 255));
      canvas.drawCircle(o, st.r, p);
      if (st.r > 1.6) {
        glow.shader = ui.Gradient.radial(o, st.r * 5, [st.color.withAlpha((80 * tw).round()), st.color.withAlpha(0)]);
        canvas.drawCircle(o, st.r * 5, glow);
      }
    }

    s.hits.clear();
    final sections = GalaxySections.all;
    final sun = s.project(Offset.zero, 1);

    // ---------------- deep sky first (far away)
    for (final sec in sections) {
      if (sec.parallax >= 1) continue;
      _drawSection(canvas, size, sec, t, sun);
    }

    // ---------------- orbits
    final orbitPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    for (final sec in sections) {
      if (sec.orbit <= 0) continue;
      final rx = sec.orbit * zoom;
      final on = sec.id == s.selected;
      orbitPaint
        ..color = (on ? sec.body.accent.withAlpha(150) : Colors.white.withAlpha(26))
        ..strokeWidth = on ? 1.6 : 1;
      canvas.drawOval(Rect.fromCenter(center: sun, width: rx * 2, height: rx * 2 * 0.62), orbitPaint);
    }

    // ---------------- sunlight bloom
    final bloomR = 1400 * zoom;
    canvas.drawCircle(sun, bloomR, Paint()..shader = ui.Gradient.radial(sun, bloomR, const [Color(0x30FFD9A0), Color(0x0AFFB860), Color(0x00000000)], const [0, 0.25, 1])..blendMode = BlendMode.screen);

    // ---------------- solar system, back to front
    final near = sections.where((x) => x.parallax >= 1).toList()..sort((a, b) => a.pos.dy.compareTo(b.pos.dy));
    for (final sec in near) {
      _drawSection(canvas, size, sec, t, sun);
    }
  }

  void _drawSection(Canvas canvas, Size size, GalaxySection sec, double t, Offset sun) {
    final b = sec.body;
    final c = s.project(sec.pos, sec.parallax);
    final r = sec.radius * s.zFor(sec.parallax);
    final ringR = r * _ringFactor(b);
    final cull = ringR + 60;
    if (c.dx < -cull || c.dy < -cull || c.dx > size.width + cull || c.dy > size.height + cull) return;

    final on = sec.id == s.selected;
    switch (b.kind) {
      case BodyKind.star:
        CosmoPaint.star(canvas, b, c, max(1.5, r * (b.id == 'sun' ? 0.55 : 0.32)), t, detail: r > 30, spikes: b.id != 'sun');
      case BodyKind.nebula:
        CosmoPaint.nebula(canvas, b, c, r, t, opacity: 0.9);
      case BodyKind.galaxy:
        CosmoPaint.galaxy(canvas, b, c, r, t, opacity: 0.95);
      case BodyKind.blackHole:
        CosmoPaint.blackHole(canvas, b, c, r * 0.38, t, detail: r > 40);
      default:
        final sr = r * (b.look.rings ? 0.56 : 1.0);
        if (sr < 1.2) return;
        final light = sun - c;
        CosmoPaint.sphere(canvas, b, c, sr, t, light: light.distance < 1 ? CosmoPaint.defaultLight : light, detail: sr > 38);
    }

    // ---------------- progress ring
    final snap = s.snaps[sec.id];
    final prog = snap?.p ?? 0;
    final rr = max(ringR, 16.0);
    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = on ? 3.2 : 2.2
      ..color = Colors.white.withAlpha(on ? 60 : 30);
    canvas.drawCircle(c, rr, track);
    if (prog > 0) {
      final arc = Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = on ? 3.6 : 2.6
        ..shader = ui.Gradient.sweep(c, [b.accent.withAlpha(140), b.accent, Colors.white], const [0, 0.7, 1], TileMode.clamp, -pi / 2, -pi / 2 + 2 * pi * max(prog, 0.02));
      canvas.drawArc(Rect.fromCircle(center: c, radius: rr), -pi / 2, 2 * pi * prog, false, arc);
    }
    if (on) {
      final pulse = 0.5 + 0.5 * sin(t * 3);
      canvas.drawCircle(
          c,
          rr + 7 + pulse * 4,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.4
            ..color = b.accent.withAlpha((120 + 100 * pulse).round()));
    }

    // ---------------- label
    final l = s.labels[sec.id];
    if (l != null) {
      final y = c.dy + rr + 6;
      l.$1.paint(canvas, Offset(c.dx - l.$1.width / 2, y));
      l.$2.paint(canvas, Offset(c.dx - l.$2.width / 2, y + l.$1.height));
    }
    s.hits[sec.id] = (c, max(rr, 26.0));
  }

  static double _ringFactor(Body b) {
    switch (b.kind) {
      case BodyKind.star:
        return b.id == 'sun' ? 0.95 : 0.75;
      case BodyKind.nebula:
      case BodyKind.galaxy:
        return 0.45;
      case BodyKind.blackHole:
        return 0.9;
      default:
        return b.look.rings ? 1.4 : 1.3;
    }
  }

  @override
  bool shouldRepaint(covariant _MapPainter old) => old.s != s;
}
