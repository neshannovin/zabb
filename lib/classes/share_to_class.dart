import 'package:flutter/material.dart';
import '../classroom/sync.dart';
import '../core/cloud.dart';
import '../cosmos/galaxy_sections.dart';
import '../data/content.dart';
import '../data/grammar_data.dart';
import '../data/roleplay_data.dart';
import '../data/types.dart';
import '../data/vocab.dart';
import '../series/series_data.dart';
import '../series/series_ui.dart';
import '../ui/auth_ui.dart';
import '../ui/common.dart';
import '../ui/grammar.dart';
import '../ui/reading.dart';
import '../ui/roleplay_ui.dart';
import '../ui/tprs.dart';
import '../ui/vocab_ui.dart';
import 'class_api.dart';

// =====================================================================
//  Shavix 5.0 – «ارسال به کلاس»
//   A small button on every lesson, series scene, grammar lesson, TPRS
//   story, reading story and role-play. The teacher (or a student when
//   the class chat is open) picks a class; the class sees a card with
//   «باز کردن». Lessons that are also assignment types (vocabulary
//   lesson, grammar, TPRS story) can be sent as a real assignment of
//   the existing homework system (mailbox + teacher review).
// =====================================================================

class ShareItem {
  /// unit | grammar | story | reading | roleplay | scene | section
  final String type;
  final Map<String, dynamic> data;
  final String title, sub;
  const ShareItem(this.type, this.data, this.title, {this.sub = ''});

  Map<String, dynamic> toJson() => {'type': type, 'data': data, 'title': title, 'sub': sub};

  factory ShareItem.fromJson(Map<String, dynamic> j) => ShareItem(
        '${j['type'] ?? ''}',
        j['data'] is Map ? Map<String, dynamic>.from(j['data'] as Map) : <String, dynamic>{},
        '${j['title'] ?? ''}',
        sub: '${j['sub'] ?? ''}',
      );

  // ---- shortcuts used by the pages
  static ShareItem unit(int book, int unit) => ShareItem('unit', {'book': book, 'unit': unit}, '${Vocab.shortTitle(book)} • ${Vocab.unitLabel(book, unit)}', sub: 'درس واژگان');
  static ShareItem grammar(GLesson l) => ShareItem('grammar', {'lesson': l.id}, l.title, sub: l.titleEn);
  static ShareItem story(Story s) => ShareItem('story', {'story': s.id}, s.titleFa, sub: s.title);
  static ShareItem reading(Story s) => ShareItem('reading', {'story': s.id}, s.titleFa, sub: s.title);
  static ShareItem roleplay(RpScene s) => ShareItem('roleplay', {'id': s.id}, s.titleFa, sub: s.title);
  static ShareItem scene(TvClip c) => ShareItem('scene', {'key': c.key, 'series': c.series.id, 'clip': c.id}, 'صحنه ${c.number}: ${c.titleFa}', sub: '${c.series.titleFa} • ${c.titleEn}');

  String get kindFa => const {
        'unit': 'درس واژگان',
        'grammar': 'درس گرامر',
        'story': 'داستان TPRS',
        'reading': 'داستان خواندنی',
        'roleplay': 'نقش‌آفرینی',
        'scene': 'صحنه سینما',
        'section': 'بخش برنامه',
      }[type] ??
      'محتوا';

  IconData get icon => const {
        'unit': Icons.style_rounded,
        'grammar': Icons.account_tree_rounded,
        'story': Icons.auto_stories_rounded,
        'reading': Icons.menu_book_rounded,
        'roleplay': Icons.theater_comedy_rounded,
        'scene': Icons.movie_filter_rounded,
        'section': Icons.public_rounded,
      }[type] ??
      Icons.link_rounded;

  List<Color> get colors => const {
        'unit': [Color(0xFF4F8BFF), Color(0xFF12B5A6)],
        'grammar': [Color(0xFF9B5CFF), Color(0xFF6C4DFF)],
        'story': [Color(0xFF2A1F6B), Color(0xFF6C4DFF)],
        'reading': [Color(0xFF12B5A6), Color(0xFF19C39C)],
        'roleplay': [Color(0xFFFF7A45), Color(0xFFFF5FA2)],
        'scene': [Color(0xFFB8283B), Color(0xFF1B2A4A)],
        'section': [Color(0xFF0B1240), Color(0xFF4B3BD0)],
      }[type] ??
      const [Color(0xFF6C4DFF), Color(0xFFFF5FA2)];

  /// The matching assignment of the homework system (or null).
  Map<String, dynamic>? assignmentData() {
    switch (type) {
      case 'unit':
        return {'type': 'unit', 'data': {'book': data['book'], 'unit': data['unit'], 'n': 12}};
      case 'grammar':
        return {'type': 'grammar', 'data': {'lesson': data['lesson']}};
      case 'story':
        return {'type': 'story', 'data': {'story': data['story']}};
    }
    return null;
  }
}

/// AppBar / toolbar button.
class ShareToClassButton extends StatelessWidget {
  final ShareItem Function() item;
  final Color? color;
  const ShareToClassButton({super.key, required this.item, this.color});
  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: 'ارسال به کلاس',
        color: color,
        icon: const Icon(Icons.forward_to_inbox_rounded),
        onPressed: () => shareToClass(context, item()),
      );
}

class _Target {
  final Klass k;
  final bool teacher;
  const _Target(this.k, this.teacher);
}

Future<void> shareToClass(BuildContext context, ShareItem item) async {
  if (!Cloud.signedIn) {
    toast(context, 'برای ارسال به کلاس، اول وارد حساب شو.');
    await push(context, const AuthPage());
    return;
  }
  final nav = Navigator.of(context);
  showDialog<void>(context: context, barrierDismissible: false, builder: (_) => const Center(child: CircularProgressIndicator()));
  final targets = <_Target>[];
  String? err;
  try {
    for (final k in await ClassApi.teaching()) {
      targets.add(_Target(k, true));
    }
    for (final m in await ClassApi.memberships()) {
      final k = m.klass;
      if (m.status == 'active' && k != null && k.allowChat && !m.muted && !targets.any((t) => t.k.id == k.id)) targets.add(_Target(k, false));
    }
  } catch (e) {
    err = ClassApi.errorFa(e);
  }
  nav.pop();
  if (!context.mounted) return;
  if (err != null) {
    toast(context, err);
    return;
  }
  if (targets.isEmpty) {
    toast(context, 'هنوز عضو کلاسی نیستی (یا گفتگوی کلاس‌هایت بسته است).');
    return;
  }
  final res = await showModalBottomSheet<(_Target, String, bool)>(
    context: context,
    isScrollControlled: true,
    builder: (c) => _SharePicker(item: item, targets: targets),
  );
  if (res == null || !context.mounted) return;
  final (t, note, asAssignment) = res;
  try {
    if (asAssignment && t.teacher) {
      await sendAssignmentToClass(t.k, item.assignmentData()!..addAll({'title': item.title, 'note': note}));
    } else {
      await ClassApi.send(t.k.id, 'share', text: note, payload: item.toJson());
    }
    if (context.mounted) toast(context, 'برای «${t.k.name}» فرستاده شد ✓');
  } catch (e) {
    if (context.mounted) toast(context, ClassApi.errorFa(e));
  }
}

/// Sends an assignment of the existing homework system to all active
/// members of [k] (MQTT mailbox, as before) and posts it in the class.
Future<void> sendAssignmentToClass(Klass k, Map<String, dynamic> base, {int dueDays = 3, int xp = 10}) async {
  final now = DateTime.now().millisecondsSinceEpoch;
  final asg = <String, dynamic>{
    'id': (base['id'] as String?) ?? newId(),
    'type': base['type'],
    'title': base['title'] ?? 'تکلیف',
    'note': base['note'] ?? '',
    if (base['voice'] != null) 'voice': base['voice'],
    'due': (base['due'] as num?)?.toInt() ?? (dueDays == 0 ? 0 : now + dueDays * 86400000),
    'xp': (base['xp'] as num?)?.toInt() ?? xp,
    'at': now,
    'data': base['data'] ?? <String, dynamic>{},
    'class': k.id,
    'class_name': k.name,
  };
  final members = await ClassApi.members(k.id);
  final ids = [for (final m in members) if (m.status == 'active') m.userId];
  // the mailbox (MQTT) only when the class has members – an empty target
  // list would mean «every student of the school»
  if (ids.isNotEmpty) await ClassSync.send(asg, ids);
  await ClassApi.send(k.id, 'assignment', text: '${asg['note']}', payload: asg);
}

class _SharePicker extends StatefulWidget {
  final ShareItem item;
  final List<_Target> targets;
  const _SharePicker({required this.item, required this.targets});
  @override
  State<_SharePicker> createState() => _SharePickerState();
}

class _SharePickerState extends State<_SharePicker> {
  final note = TextEditingController();
  late _Target sel = widget.targets.first;
  bool asAssignment = false;

  @override
  void dispose() {
    note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final canAsg = sel.teacher && widget.item.assignmentData() != null;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 14, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('ارسال «${widget.item.title}» به کلاس', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 260),
            child: ListView(shrinkWrap: true, children: [
              for (final t in widget.targets)
                ListTile(
                  dense: true,
                  leading: Icon(sel.k.id == t.k.id ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, color: kBrand),
                  title: Text(t.k.name, style: const TextStyle(fontWeight: FontWeight.w800)),
                  subtitle: Text('@${t.k.handle}${t.teacher ? ' • کلاس خودت' : ''}', textDirection: TextDirection.ltr, textAlign: TextAlign.right),
                  onTap: () => setState(() => sel = t),
                ),
            ]),
          ),
          TextField(controller: note, maxLines: 2, minLines: 1, decoration: const InputDecoration(labelText: 'یادداشت (اختیاری)', isDense: true)),
          if (canAsg)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: asAssignment,
              onChanged: (v) => setState(() => asAssignment = v),
              title: const Text('به‌عنوان تکلیف بفرست'),
              subtitle: const Text('مهلت ۳ روز • ۱۰ XP • پاسخ‌ها در پنل استاد'),
            ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: () => Navigator.pop(context, (sel, note.text.trim(), canAsg && asAssignment)),
            icon: const Icon(Icons.send_rounded),
            label: Text(canAsg && asAssignment ? 'ارسال تکلیف' : 'ارسال'),
          ),
        ]),
      ),
    );
  }
}

/// Opens a shared item (card «باز کردن» in the class chat).
Future<void> openShared(BuildContext context, ShareItem item) async {
  final d = item.data;
  try {
    switch (item.type) {
      case 'unit':
        final b = ((d['book'] as num?)?.toInt() ?? 0).clamp(0, Vocab.books.length - 1);
        final u = ((d['unit'] as num?)?.toInt() ?? 0).clamp(0, Vocab.unitCount(b) - 1);
        await push(context, UnitPage(book: b, unit: u));
        return;
      case 'grammar':
        await push(context, GrammarLessonPage(lesson: kGrammar.firstWhere((g) => g.id == d['lesson'], orElse: () => kGrammar.first)));
        return;
      case 'story':
        await push(context, TprsSession(story: Content.stories.firstWhere((s) => s.id == d['story'], orElse: () => Content.stories.first)));
        return;
      case 'reading':
        await push(context, Reader(story: Content.stories.firstWhere((s) => s.id == d['story'], orElse: () => Content.stories.first)));
        return;
      case 'roleplay':
        await push(context, RoleplayPage(scene: kRoleplays.firstWhere((s) => s.id == d['id'], orElse: () => kRoleplays.first)));
        return;
      case 'section':
        final s = GalaxySections.byId('${d['id']}');
        if (s != null) await push(context, s.page());
        return;
      case 'scene':
        final nav = Navigator.of(context);
        showDialog<void>(context: context, barrierDismissible: false, builder: (_) => const Center(child: CircularProgressIndicator()));
        TvClip? clip;
        SeriesSeason? season;
        try {
          final cat = await SeriesRepo.catalog();
          final info = cat.where((i) => i.id == d['series']).toList();
          if (info.isNotEmpty) {
            season = await SeriesRepo.season(info.first);
            final cs = season?.clips.where((c) => c.id == d['clip'] || c.key == d['key']).toList() ?? const <TvClip>[];
            if (cs.isNotEmpty) clip = cs.first;
          }
        } finally {
          nav.pop();
        }
        if (!context.mounted) return;
        if (clip == null) {
          toast(context, 'این صحنه پیدا نشد (شاید اینترنت قطع است).');
          return;
        }
        if (TvProgress.family && clip.sensitivity >= 3) {
          toast(context, 'این صحنه در حالت خانواده پنهان است');
          return;
        }
        await push(context, SeriesClipPage(clip: clip, season: season));
        return;
    }
    toast(context, 'این نوع محتوا در این نسخه باز نمی‌شود.');
  } catch (e) {
    if (context.mounted) toast(context, 'باز کردن ممکن نشد: $e');
  }
}
