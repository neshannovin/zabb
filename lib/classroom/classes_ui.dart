import 'dart:async';
import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../classroom/teacher_ui.dart';
import '../core/audio.dart';
import '../core/cloud.dart';
import '../core/store.dart';
import '../core/voice.dart';
import '../ui/auth_ui.dart';
import '../ui/common.dart';
import 'class_api.dart';
import 'class_tools.dart';

// =====================================================================
//  Shavix 5.0 – classes UI
//   ClassesHome      my classes, invitations, requests, «پیوستن», «کلاس جدید»
//   JoinClassPage    find a class by name or short id → request
//   ClassChatPage    the class (Telegram-like): text, photo, video, file,
//                    voice, reply, reactions, pin, tools, live class
//   ClassMembersPage requests / invite (name or @username) / mute / remove
//   ClassSettingsPage teacher switches (chat, files, English only …)
// =====================================================================

final _persian = RegExp(r'[\u0600-\u06FF]');

String _hm(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

String _day(DateTime t) {
  final n = DateTime.now();
  final d = DateTime(n.year, n.month, n.day).difference(DateTime(t.year, t.month, t.day)).inDays;
  if (d == 0) return 'امروز';
  if (d == 1) return 'دیروز';
  return '${t.year}/${t.month.toString().padLeft(2, '0')}/${t.day.toString().padLeft(2, '0')}';
}

Widget _avatar(String name, {String emoji = '', double r = 22, List<Color> colors = kAurora}) => Container(
      width: r * 2,
      height: r * 2,
      decoration: BoxDecoration(shape: BoxShape.circle, gradient: LinearGradient(colors: colors)),
      alignment: Alignment.center,
      child: Text(emoji.isNotEmpty ? emoji : (name.trim().isEmpty ? '?' : name.trim().characters.first.toUpperCase()),
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: r * 0.85)),
    );

List<Color> _classColors(String id) {
  const sets = [kAurora, kOcean, kSunset, kRose, kNight, kMint, [Color(0xFF9B5CFF), Color(0xFF6C4DFF)]];
  final h = id.codeUnits.fold<int>(0, (a, b) => (a * 31 + b) & 0x7fffffff);
  return sets[h % sets.length];
}

// =====================================================================
//  home
// =====================================================================
class ClassesHome extends StatefulWidget {
  const ClassesHome({super.key});
  @override
  State<ClassesHome> createState() => _ClassesHomeState();
}

class _ClassesHomeState extends State<ClassesHome> {
  List<Klass> teach = [];
  List<Member> mem = [];
  final unread = <String, int>{};
  bool loading = false;
  String? err;

  @override
  void initState() {
    super.initState();
    Cloud.state.addListener(_load);
    ClassApi.changed.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    Cloud.state.removeListener(_load);
    ClassApi.changed.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    if (!Cloud.signedIn || loading) {
      if (mounted) setState(() {});
      return;
    }
    setState(() {
      loading = true;
      err = null;
    });
    try {
      final t = ClassApi.teaching();
      final m = ClassApi.memberships();
      teach = await t;
      mem = await m;
    } catch (e) {
      err = ClassApi.errorFa(e);
    }
    if (!mounted) return;
    setState(() => loading = false);
    // unread counters in the background
    for (final k in [...teach, ...mem.where((x) => x.status == 'active' && x.klass != null).map((x) => x.klass!)]) {
      ClassApi.unread(k.id, ClassApi.lastSeen(k.id)).then((n) {
        if (mounted && n != (unread[k.id] ?? 0)) setState(() => unread[k.id] = n);
      });
    }
  }

  Future<void> _open(Klass k) async {
    await push(context, ClassChatPage(klass: k));
    if (mounted) setState(() => unread[k.id] = 0);
  }

  Future<void> _profile() async {
    final n = TextEditingController(text: ClassApi.myName.isNotEmpty ? ClassApi.myName : Store.name);
    final u = TextEditingController(text: ClassApi.myUsername);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('نام و نام کاربری'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: n, decoration: const InputDecoration(labelText: 'نام نمایشی (همه اعضای کلاس می‌بینند)')),
          const SizedBox(height: 10),
          TextField(
            controller: u,
            textDirection: TextDirection.ltr,
            decoration: const InputDecoration(labelText: 'نام کاربری (username)', prefixText: '@', helperText: 'حروف کوچک انگلیسی، عدد و _ • استاد با آن پیدایت می‌کند'),
          ),
          const SizedBox(height: 6),
          Text('ایمیل تو هیچ‌وقت به کسی نشان داده نمی‌شود.', style: TextStyle(color: softText(c), fontSize: 12)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('انصراف')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('ذخیره')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ClassApi.setProfile(name: n.text, username: u.text);
      if (mounted) toast(context, 'ذخیره شد ✓');
    } catch (e) {
      if (mounted) toast(context, ClassApi.errorFa(e));
    }
  }

  Future<void> _create() async {
    final k = await showDialog<Klass>(context: context, builder: (_) => const _CreateClassDialog());
    if (k != null && mounted) _open(k);
  }

  Widget _tile(Klass k, {String? sub, Widget? trailing, VoidCallback? onTap}) {
    final n = unread[k.id] ?? 0;
    return SoftCard(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      onTap: onTap ?? () => _open(k),
      child: Row(children: [
        _avatar(k.name, colors: _classColors(k.id)),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(k.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15.5)),
            Text(sub ?? '@${k.handle}${k.teacherName.isNotEmpty ? ' • ${k.teacherName}' : ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: softText(context), fontSize: 12)),
          ]),
        ),
        if (trailing != null) trailing else if (n > 0) Badge(label: Text('$n'), backgroundColor: kPink) else Icon(Icons.chevron_left_rounded, color: softText(context)),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!Cloud.signedIn) {
      return Scaffold(
        appBar: AppBar(title: const Text('کلاس‌های من')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const EmptyState(Icons.groups_rounded, 'کلاس‌ها روی حساب کاربری کار می‌کنند. وارد شو تا به کلاس استادت بپیوندی.'),
              const SizedBox(height: 12),
              FilledButton.icon(onPressed: () => push(context, const AuthPage()), icon: const Icon(Icons.login_rounded), label: const Text('ورود یا ساخت حساب')),
            ]),
          ),
        ),
      );
    }
    final invites = mem.where((m) => m.status == 'invited' && m.klass != null).toList();
    final active = mem.where((m) => m.status == 'active' && m.klass != null).toList();
    final requested = mem.where((m) => m.status == 'requested' && m.klass != null).toList();
    final noUsername = ClassApi.myUsername.isEmpty || ClassApi.myName.isEmpty;
    return Scaffold(
      appBar: AppBar(
        title: const Text('کلاس‌های من'),
        actions: [
          IconButton(tooltip: 'نام و نام کاربری', onPressed: _profile, icon: const Icon(Icons.badge_rounded)),
          loading
              ? const Padding(padding: EdgeInsets.all(14), child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)))
              : IconButton(onPressed: _load, icon: const Icon(Icons.refresh_rounded)),
        ],
      ),
      floatingActionButton: Cloud.isTeacher ? FloatingActionButton.extended(onPressed: _create, icon: const Icon(Icons.add_rounded), label: const Text('کلاس جدید')) : null,
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 100), children: [
          GradientBox(
            colors: kNight,
            child: Row(children: [
              const Text('👥', style: TextStyle(fontSize: 34)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(ClassApi.myName.isNotEmpty ? ClassApi.myName : 'بدون نام', style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w900)),
                  Text(ClassApi.myUsername.isNotEmpty ? '@${ClassApi.myUsername}' : 'نام کاربری نداری', textDirection: TextDirection.ltr, textAlign: TextAlign.right, style: const TextStyle(color: Colors.white70)),
                ]),
              ),
              FilledButton.tonal(onPressed: () => push(context, const JoinClassPage()), child: const Text('پیوستن به کلاس')),
            ]),
          ),
          if (noUsername)
            SoftCard(
              onTap: _profile,
              child: const Row(children: [
                Icon(Icons.alternate_email_rounded, color: kOrange),
                SizedBox(width: 10),
                Expanded(child: Text('یک نام نمایشی و نام کاربری انتخاب کن تا استاد بتواند با نام یا @username پیدایت کند و دعوتت کند.', style: TextStyle(height: 1.6))),
              ]),
            ),
          if (err != null) InfoBox(err!, icon: Icons.cloud_off_rounded, color: kBad),
          if (invites.isNotEmpty) ...[
            const SectionTitle('دعوت‌نامه‌ها'),
            for (final m in invites)
              _tile(m.klass!,
                  sub: 'استاد ${m.klass!.teacherName} تو را دعوت کرده',
                  onTap: () {},
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(
                      tooltip: 'رد',
                      icon: const Icon(Icons.close_rounded, color: kBad),
                      onPressed: () async {
                        try {
                          await ClassApi.removeMember(m.id);
                        } catch (e) {
                          if (context.mounted) toast(context, ClassApi.errorFa(e));
                        }
                      },
                    ),
                    FilledButton(
                      onPressed: () async {
                        try {
                          await ClassApi.acceptInvite(m);
                          if (context.mounted) _open(m.klass!);
                        } catch (e) {
                          if (context.mounted) toast(context, ClassApi.errorFa(e));
                        }
                      },
                      child: const Text('پذیرفتن'),
                    ),
                  ])),
          ],
          if (teach.isNotEmpty) ...[
            const SectionTitle('کلاس‌هایی که درس می‌دهی'),
            for (final k in teach) _tile(k, sub: '@${k.handle} • شناسه برای دانش‌آموزان'),
          ],
          if (active.isNotEmpty) ...[
            const SectionTitle('کلاس‌های من'),
            for (final m in active) _tile(m.klass!),
          ],
          if (requested.isNotEmpty) ...[
            const SectionTitle('در انتظار تأیید استاد'),
            for (final m in requested)
              _tile(m.klass!,
                  sub: 'درخواست فرستاده شد',
                  onTap: () {},
                  trailing: TextButton(
                    onPressed: () async {
                      try {
                        await ClassApi.removeMember(m.id);
                      } catch (e) {
                        if (context.mounted) toast(context, ClassApi.errorFa(e));
                      }
                    },
                    child: const Text('لغو'),
                  )),
          ],
          if (!loading && teach.isEmpty && active.isEmpty && invites.isEmpty && requested.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 24),
              child: EmptyState(Icons.forum_rounded, 'هنوز در هیچ کلاسی نیستی. با نام یا شناسه کلاس (مثل @english_a2) بگرد و درخواست بده، یا منتظر دعوت استاد بمان.'),
            ),
          const SizedBox(height: 10),
          InfoBox(
            Cloud.isTeacher
                ? 'هر کلاس یک گروه مثل تلگرام است: پیام، عکس، ویدیو، فایل، صدا، پاسخ، واکنش و سنجاق؛ به‌علاوه ابزارهای ویژه (دیوار واژه، آزمونک، املا، کلینیک خطا و تلفظ، زنجیره داستان) و دکمه «شروع کلاس زنده». تو تعیین می‌کنی دانش‌آموزان گفتگو کنند یا فایل بفرستند.'
                : 'در کلاس با استاد و هم‌کلاسی‌ها تمرین می‌کنی. پیام خصوصی بین دانش‌آموزان وجود ندارد و ایمیلت به هیچ‌کس نشان داده نمی‌شود.',
            icon: Icons.info_outline_rounded,
            color: kSky,
          ),
        ]),
      ),
    );
  }
}

class _CreateClassDialog extends StatefulWidget {
  const _CreateClassDialog();
  @override
  State<_CreateClassDialog> createState() => _CreateClassDialogState();
}

class _CreateClassDialogState extends State<_CreateClassDialog> {
  final name = TextEditingController();
  final handle = TextEditingController(text: ClassApi.suggestHandle(''));
  final desc = TextEditingController();
  bool handleEdited = false, discoverable = true, busy = false;
  String level = '';

  @override
  void dispose() {
    name.dispose();
    handle.dispose();
    desc.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    final h = handle.text.trim().toLowerCase().replaceAll('@', '');
    if (name.text.trim().length < 2) {
      toast(context, 'نام کلاس را بنویس');
      return;
    }
    if (!RegExp(r'^[a-z][a-z0-9_]{3,23}$').hasMatch(h)) {
      toast(context, 'شناسه: با حرف انگلیسی شروع شود؛ فقط حروف کوچک، عدد و _ (۴ تا ۲۴)');
      return;
    }
    setState(() => busy = true);
    try {
      final k = await ClassApi.createClass(name: name.text, handle: h, description: desc.text, level: level, discoverable: discoverable);
      if (mounted) Navigator.pop(context, k);
    } catch (e) {
      if (mounted) {
        toast(context, ClassApi.errorFa(e));
        setState(() => busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('کلاس جدید'),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(
                controller: name,
                decoration: const InputDecoration(labelText: 'نام کلاس', hintText: 'مثلاً زبان A2 – عصر دوشنبه'),
                onChanged: (v) {
                  if (!handleEdited) handle.text = ClassApi.suggestHandle(v);
                },
              ),
              const SizedBox(height: 10),
              TextField(
                controller: handle,
                textDirection: TextDirection.ltr,
                onChanged: (_) => handleEdited = true,
                decoration: const InputDecoration(labelText: 'شناسه کوتاه یکتا', prefixText: '@', helperText: 'دانش‌آموزان با این شناسه کلاس را پیدا می‌کنند'),
              ),
              const SizedBox(height: 10),
              TextField(controller: desc, maxLines: 2, decoration: const InputDecoration(labelText: 'توضیح (اختیاری)')),
              const SizedBox(height: 10),
              Wrap(spacing: 6, children: [
                for (final l in const ['', 'A1', 'A2', 'B1', 'B2', 'C1'])
                  ChoiceChip(label: Text(l.isEmpty ? 'همه سطوح' : l), selected: level == l, onSelected: (_) => setState(() => level = l)),
              ]),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: discoverable,
                onChanged: (v) => setState(() => discoverable = v),
                title: const Text('با جستجوی نام پیدا شود'),
                subtitle: const Text('خاموش: فقط با شناسه دقیق یا دعوت'),
              ),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: busy ? null : () => Navigator.pop(context), child: const Text('انصراف')),
          FilledButton(onPressed: busy ? null : _go, child: busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('ساختن')),
        ],
      );
}

// =====================================================================
//  join
// =====================================================================
class JoinClassPage extends StatefulWidget {
  const JoinClassPage({super.key});
  @override
  State<JoinClassPage> createState() => _JoinClassPageState();
}

class _JoinClassPageState extends State<JoinClassPage> {
  final q = TextEditingController();
  Timer? debounce;
  List<Klass> hits = [];
  bool busy = false;
  String? err;

  @override
  void dispose() {
    debounce?.cancel();
    q.dispose();
    super.dispose();
  }

  void _changed(String v) {
    debounce?.cancel();
    debounce = Timer(const Duration(milliseconds: 400), _search);
  }

  Future<void> _search() async {
    final t = q.text.trim();
    if (t.length < 2) {
      setState(() => hits = []);
      return;
    }
    setState(() {
      busy = true;
      err = null;
    });
    try {
      final r = await ClassApi.search(t);
      if (mounted && q.text.trim() == t) setState(() => hits = r);
    } catch (e) {
      if (mounted) setState(() => err = ClassApi.errorFa(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _request(Klass k) async {
    final note = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('درخواست عضویت در «${k.name}»'),
        content: TextField(controller: note, maxLines: 2, decoration: const InputDecoration(labelText: 'پیام برای استاد (اختیاری)', hintText: 'مثلاً: سلام، علی هستم از کلاس دوشنبه')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('انصراف')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('ارسال درخواست')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ClassApi.requestJoin(k, note: note.text);
      if (mounted) {
        toast(context, 'درخواست فرستاده شد؛ بعد از تأیید استاد، کلاس در «کلاس‌های من» می‌آید.');
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) toast(context, '${ClassApi.errorFa(e)} اگر قبلاً دعوت شده‌ای، از صفحه «کلاس‌های من» بپذیر.');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('پیوستن به کلاس')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          TextField(
            controller: q,
            autofocus: true,
            onChanged: _changed,
            onSubmitted: (_) => _search(),
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search_rounded),
              hintText: 'نام کلاس یا شناسه (مثلاً english_a2)',
              suffixIcon: busy ? const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))) : null,
            ),
          ),
          const SizedBox(height: 10),
          if (err != null) InfoBox(err!, icon: Icons.error_outline_rounded, color: kBad),
          for (final k in hits)
            SoftCard(
              child: Row(children: [
                _avatar(k.name, colors: _classColors(k.id)),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(k.name, style: const TextStyle(fontWeight: FontWeight.w900)),
                    Text('@${k.handle}${k.teacherName.isNotEmpty ? ' • استاد ${k.teacherName}' : ''}${k.level.isNotEmpty ? ' • ${k.level}' : ''}', style: TextStyle(color: softText(context), fontSize: 12)),
                    if (k.description.isNotEmpty) Text(k.description, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5)),
                  ]),
                ),
                FilledButton.tonal(onPressed: k.acceptRequests ? () => _request(k) : null, child: Text(k.acceptRequests ? 'درخواست' : 'بسته')),
              ]),
            ),
          if (!busy && hits.isEmpty && q.text.trim().length >= 2) const EmptyState(Icons.search_off_rounded, 'کلاسی پیدا نشد. شناسه دقیق را از استادت بپرس.'),
        ]),
      );
}

// =====================================================================
//  chat
// =====================================================================
class ClassChatPage extends StatefulWidget {
  final Klass klass;
  const ClassChatPage({super.key, required this.klass});
  @override
  State<ClassChatPage> createState() => _ClassChatPageState();
}

class _ClassChatPageState extends State<ClassChatPage> with WidgetsBindingObserver implements ChatHost {
  late Klass k = widget.klass;
  final msgs = <Msg>[]; // newest first
  final byId = <String, Msg>{};
  final reacts = <String, Reaction>{};
  Map<String, Answer> answers = {};
  Member? mine;
  int memberCount = 0;
  bool loading = true, loadingOld = false, noMore = false, sending = false, recording = false;
  String? error;
  Msg? replying;
  Future<void> Function()? _unsub;
  Timer? _poll, _recTimer;
  int recSecs = 0;
  final input = TextEditingController();
  final scroll = ScrollController();

  @override
  Klass get klass => k;
  @override
  bool get isTeacher => k.mine;
  bool get active => isTeacher || mine?.status == 'active';
  bool get muted => !isTeacher && (mine?.muted ?? false);
  bool get canChat => isTeacher || (active && !muted && k.allowChat);
  bool get canFiles => isTeacher || (canChat && k.allowFiles);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    scroll.addListener(_onScroll);
    _load();
    _poll = Timer.periodic(const Duration(seconds: 20), (_) => _refreshNewest());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    _recTimer?.cancel();
    if (recording) VoiceNotes.cancel();
    final u = _unsub;
    if (u != null) unawaited(u());
    ClassApi.markSeen(k.id);
    input.dispose();
    scroll.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshNewest();
      _resubscribe();
    }
  }

  // ------------------------------------------------------------ data
  Future<void> _load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final fMsgs = ClassApi.messages(k.id);
      final fAns = ClassApi.myAnswers(k.id);
      final fClass = ClassApi.getClass(k.id);
      final fMem = ClassApi.members(k.id);
      final list = await fMsgs;
      _merge(list);
      k = await fClass;
      final members = await fMem;
      memberCount = members.where((m) => m.status == 'active').length;
      if (!isTeacher) {
        final me = members.where((m) => m.userId == ClassApi.me).toList();
        mine = me.isEmpty ? null : me.first;
      }
      answers = await fAns;
      if (list.isNotEmpty) {
        for (final r in await ClassApi.reactions(k.id, list.last.created)) {
          reacts[r.id] = r;
        }
      }
      ClassApi.markSeen(k.id);
    } catch (e) {
      error = ClassApi.errorFa(e);
    }
    if (!mounted) return;
    setState(() => loading = false);
    _resubscribe();
  }

  Future<void> _resubscribe() async {
    final old = _unsub;
    _unsub = null;
    if (old != null) await old();
    final u = await ClassApi.subscribe(
      k.id,
      onMessage: (action, m) {
        if (!mounted) return;
        setState(() {
          if (action == 'delete') {
            byId.remove(m.id);
            msgs.removeWhere((x) => x.id == m.id);
          } else {
            _put(m);
          }
        });
      },
      onReaction: (action, r) {
        if (!mounted) return;
        setState(() {
          if (action == 'delete') {
            reacts.remove(r.id);
          } else {
            reacts[r.id] = r;
          }
        });
      },
    );
    if (!mounted) {
      await u();
      return;
    }
    _unsub = u;
  }

  Future<void> _refreshNewest() async {
    if (!mounted || loading) return;
    try {
      final l = await ClassApi.messages(k.id, count: 30);
      if (!mounted) return;
      setState(() => _merge(l));
    } catch (_) {}
  }

  void _onScroll() {
    if (loadingOld || noMore || msgs.isEmpty) return;
    if (scroll.position.pixels > scroll.position.maxScrollExtent - 400) _loadOlder();
  }

  Future<void> _loadOlder() async {
    loadingOld = true;
    try {
      final l = await ClassApi.messages(k.id, before: msgs.last.created);
      if (l.isEmpty) noMore = true;
      if (mounted) setState(() => _merge(l));
    } catch (_) {}
    loadingOld = false;
  }

  void _merge(List<Msg> list) {
    for (final m in list) {
      _put(m);
    }
  }

  void _put(Msg m) {
    final had = byId.containsKey(m.id);
    byId[m.id] = m;
    if (had) {
      final i = msgs.indexWhere((x) => x.id == m.id);
      if (i >= 0) msgs[i] = m;
      return;
    }
    var i = 0;
    while (i < msgs.length && msgs[i].created.isAfter(m.created)) {
      i++;
    }
    msgs.insert(i, m);
  }

  // ------------------------------------------------------------ ChatHost
  @override
  Answer? myAnswer(String messageId) => answers[messageId];

  @override
  void gotAnswer(Answer a) => setState(() => answers[a.messageId] = a);

  @override
  List<Msg> repliesTo(String messageId) => msgs.where((m) => m.replyTo == messageId).toList().reversed.toList();

  @override
  Future<bool> postReply(Msg parent, String kind, {String text = '', List<int>? bytes, String? fileName}) async {
    try {
      final m = await ClassApi.send(k.id, kind, text: text, replyTo: parent.id, bytes: bytes, fileName: fileName);
      if (mounted) setState(() => _put(m));
      return true;
    } catch (e) {
      if (mounted) toast(context, ClassApi.errorFa(e));
      return false;
    }
  }

  @override
  void openLive() => openLiveClass(context, k, teacher: isTeacher);

  // ------------------------------------------------------------ sending
  Future<Msg?> _send(String kind, {String text = '', Map<String, dynamic>? payload, List<int>? bytes, String? fileName}) async {
    if (sending) return null;
    setState(() => sending = true);
    try {
      final m = await ClassApi.send(k.id, kind, text: text, payload: payload, replyTo: replying?.id, bytes: bytes, fileName: fileName);
      if (!mounted) return m;
      setState(() {
        _put(m);
        replying = null;
      });
      if (scroll.hasClients) scroll.jumpTo(0);
      return m;
    } catch (e) {
      if (mounted) toast(context, ClassApi.errorFa(e));
      return null;
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  Future<void> _sendText() async {
    final t = input.text.trim();
    if (t.isEmpty) return;
    if (k.englishOnly && !isTeacher && _persian.hasMatch(t)) {
      toast(context, 'English only! 🇬🇧 این کلاس فقط پیام انگلیسی می‌پذیرد.');
      return;
    }
    final m = await _send('text', text: t);
    if (m != null) input.clear();
  }

  Future<void> _attach() async {
    final kind = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(leading: const Icon(Icons.image_rounded, color: kSky), title: const Text('عکس'), onTap: () => Navigator.pop(c, 'image')),
          ListTile(leading: const Icon(Icons.movie_rounded, color: kPink), title: const Text('ویدیو'), onTap: () => Navigator.pop(c, 'video')),
          ListTile(leading: const Icon(Icons.attach_file_rounded, color: kTeal), title: const Text('فایل (PDF، Word، …)'), onTap: () => Navigator.pop(c, 'file')),
        ]),
      ),
    );
    if (kind == null) return;
    try {
      final picked = await FilePicker.pickFiles(type: kind == 'image' ? FileType.image : (kind == 'video' ? FileType.video : FileType.any));
      if (picked.isEmpty) return;
      final pf = picked.first;
      final bytes = await pf.readAsBytes();
      if (bytes.length > ClassApi.maxUpload) {
        if (mounted) toast(context, 'حجم فایل بیشتر از ۵۰ مگابایت است.');
        return;
      }
      final caption = input.text.trim();
      final m = await _send(kind, text: caption, bytes: bytes, fileName: pf.name);
      if (m != null && caption.isNotEmpty) input.clear();
    } catch (e) {
      if (mounted) toast(context, 'انتخاب فایل ممکن نشد: $e');
    }
  }

  Future<void> _toggleRecord() async {
    if (!recording) {
      final ok = await VoiceNotes.start();
      if (!mounted) return;
      if (!ok) {
        toast(context, 'دسترسی به میکروفون داده نشد');
        return;
      }
      setState(() {
        recording = true;
        recSecs = 0;
      });
      _recTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        setState(() => recSecs++);
        if (recSecs >= VoiceNotes.maxSeconds) _toggleRecord();
      });
      return;
    }
    _recTimer?.cancel();
    final b64 = await VoiceNotes.stop();
    if (!mounted) return;
    setState(() => recording = false);
    if (b64 == null) {
      toast(context, 'ضبط انجام نشد');
      return;
    }
    await _send('voice', bytes: base64Decode(b64), fileName: 'voice_${DateTime.now().millisecondsSinceEpoch}.m4a');
  }

  Future<void> _startLive() async {
    if (isTeacher) unawaited(_send('live', text: 'برای ورود دکمه را بزنید'));
    openLiveClass(context, k, teacher: isTeacher);
  }

  void _tools() => openTeacherTools(
        context,
        k,
        post: (kind, {String text = '', Map<String, dynamic>? payload}) => _send(kind, text: text, payload: payload),
        startLive: _startLive,
        newAssignment: () => push(context, Composer(roster: const {}, klass: k)),
      );

  // ------------------------------------------------------------ actions
  Future<void> _actions(Msg m) async {
    final pick = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
            child: Wrap(alignment: WrapAlignment.center, spacing: 6, children: [
              for (final e in ClassApi.reactionEmojis)
                InkWell(
                  borderRadius: BorderRadius.circular(20),
                  onTap: () => Navigator.pop(c, 'r:$e'),
                  child: Padding(padding: const EdgeInsets.all(6), child: Text(e, style: const TextStyle(fontSize: 26))),
                ),
            ]),
          ),
          if (canChat) ListTile(leading: const Icon(Icons.reply_rounded), title: const Text('پاسخ'), onTap: () => Navigator.pop(c, 'reply')),
          if (m.text.isNotEmpty) ListTile(leading: const Icon(Icons.copy_rounded), title: const Text('کپی متن'), onTap: () => Navigator.pop(c, 'copy')),
          if (m.text.isNotEmpty && RegExp(r'[A-Za-z]').hasMatch(m.text)) ListTile(leading: const Icon(Icons.volume_up_rounded), title: const Text('خواندن با صدا'), onTap: () => Navigator.pop(c, 'speak')),
          if (isTeacher) ListTile(leading: Icon(m.pinned ? Icons.push_pin_outlined : Icons.push_pin_rounded), title: Text(m.pinned ? 'برداشتن سنجاق' : 'سنجاق کردن'), onTap: () => Navigator.pop(c, 'pin')),
          if (isTeacher && !m.mine && !m.fromTeacher) ...[
            ListTile(leading: const Icon(Icons.volume_off_rounded, color: kOrange), title: Text('بی‌صدا کردن ${m.senderName}'), onTap: () => Navigator.pop(c, 'mute')),
            ListTile(leading: const Icon(Icons.person_remove_rounded, color: kBad), title: Text('بیرون کردن ${m.senderName}'), onTap: () => Navigator.pop(c, 'kick')),
          ],
          if (isTeacher || m.mine) ListTile(leading: const Icon(Icons.delete_outline_rounded, color: kBad), title: const Text('حذف پیام'), onTap: () => Navigator.pop(c, 'delete')),
        ]),
      ),
    );
    if (pick == null || !mounted) return;
    try {
      if (pick.startsWith('r:')) {
        await ClassApi.react(m, pick.substring(2), reacts.values.toList());
        // realtime brings the change; refresh locally if it is off
        final l = await ClassApi.reactions(k.id, m.created);
        if (mounted) {
          setState(() {
            reacts.removeWhere((_, r) => r.messageId == m.id);
            for (final r in l) {
              reacts[r.id] = r;
            }
          });
        }
      } else if (pick == 'reply') {
        setState(() => replying = m);
      } else if (pick == 'copy') {
        await Clipboard.setData(ClipboardData(text: m.text));
        if (mounted) toast(context, 'کپی شد');
      } else if (pick == 'speak') {
        Voice.say(m.text);
      } else if (pick == 'pin') {
        await ClassApi.setPinned(m.id, !m.pinned);
        await _refreshNewest();
      } else if (pick == 'delete') {
        await ClassApi.deleteMessage(m.id);
        setState(() {
          byId.remove(m.id);
          msgs.removeWhere((x) => x.id == m.id);
        });
      } else if (pick == 'mute' || pick == 'kick') {
        final list = await ClassApi.members(k.id);
        final hit = list.where((x) => x.userId == m.senderId).toList();
        if (hit.isEmpty) {
          if (mounted) toast(context, 'این عضو دیگر در کلاس نیست');
          return;
        }
        if (pick == 'mute') {
          await ClassApi.setMember(hit.first.id, {'muted': true});
          if (mounted) toast(context, '${m.senderName} بی‌صدا شد');
        } else {
          await ClassApi.removeMember(hit.first.id);
          if (mounted) toast(context, '${m.senderName} از کلاس بیرون رفت');
        }
      }
    } catch (e) {
      if (mounted) toast(context, ClassApi.errorFa(e));
    }
  }

  Future<void> _showList(String title, Future<List<Msg>> Function() load) async {
    final future = load(); // once – the sheet rebuilds while it is dragged
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (c) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.7,
        builder: (c, sc) => FutureBuilder<List<Msg>>(
          future: future,
          builder: (c, snap) {
            final l = snap.data;
            return ListView(controller: sc, padding: const EdgeInsets.all(16), children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 17)),
              const SizedBox(height: 8),
              if (l == null) const Center(child: Padding(padding: EdgeInsets.all(20), child: CircularProgressIndicator())),
              if (l != null && l.isEmpty) const EmptyState(Icons.inbox_rounded, 'چیزی نیست'),
              for (final m in l ?? const <Msg>[])
                SoftCard(
                  padding: const EdgeInsets.all(12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${m.senderName} • ${_day(m.created)} ${_hm(m.created)}', style: TextStyle(color: softText(c), fontSize: 11.5)),
                    const SizedBox(height: 4),
                    MsgBody(m: m, host: this, ink: Theme.of(c).colorScheme.onSurface),
                  ]),
                ),
            ]);
          },
        ),
      ),
    );
  }

  Future<void> _menu(String v) async {
    switch (v) {
      case 'members':
        await push(context, ClassMembersPage(klass: k));
        _load();
      case 'settings':
        final nk = await push<Klass>(context, ClassSettingsPage(klass: k));
        if (nk != null && mounted) setState(() => k = nk);
        if (!mounted) return;
        if (nk == null) {
          // maybe deleted
          try {
            await ClassApi.getClass(k.id);
          } catch (_) {
            if (mounted) Navigator.of(context).pop();
          }
        }
      case 'pins':
        await _showList('پیام‌های سنجاق‌شده', () => ClassApi.pinned(k.id));
      case 'homework':
        await _showList('تکالیف این کلاس', () => ClassApi.byKind(k.id, 'assignment'));
      case 'copy':
        await Clipboard.setData(ClipboardData(text: '@${k.handle}'));
        if (mounted) toast(context, 'شناسه @${k.handle} کپی شد؛ برای دانش‌آموزان بفرست.');
      case 'leave':
        final m = mine;
        if (m == null) return;
        final ok = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('خروج از کلاس'),
            content: Text('از «${k.name}» خارج می‌شوی. برای برگشتن باید دوباره درخواست بدهی.'),
            actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('انصراف')), FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('خروج'))],
          ),
        );
        if (ok != true) return;
        try {
          await ClassApi.removeMember(m.id);
          if (mounted) Navigator.of(context).pop();
        } catch (e) {
          if (mounted) toast(context, ClassApi.errorFa(e));
        }
    }
  }

  // ------------------------------------------------------------ build
  @override
  Widget build(BuildContext context) {
    final pins = msgs.where((m) => m.pinned).toList();
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: InkWell(
          onTap: () => _menu('members'),
          child: Row(children: [
            _avatar(k.name, r: 18, colors: _classColors(k.id)),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(k.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
                Text('@${k.handle} • ${memberCount} عضو${k.englishOnly ? ' • English only 🇬🇧' : ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: softText(context), fontWeight: FontWeight.w500)),
              ]),
            ),
          ]),
        ),
        actions: [
          if (active) IconButton(tooltip: isTeacher ? 'شروع کلاس زنده' : 'ورود به کلاس زنده', onPressed: _startLive, icon: const Icon(Icons.videocam_rounded)),
          if (isTeacher) IconButton(tooltip: 'ابزارهای کلاس زبان', onPressed: _tools, icon: const Icon(Icons.auto_awesome_rounded)),
          PopupMenuButton<String>(
            onSelected: _menu,
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'members', child: Text('اعضا')),
              const PopupMenuItem(value: 'homework', child: Text('تکالیف کلاس')),
              const PopupMenuItem(value: 'pins', child: Text('سنجاق‌شده‌ها')),
              const PopupMenuItem(value: 'copy', child: Text('کپی شناسه کلاس')),
              if (isTeacher) const PopupMenuItem(value: 'settings', child: Text('تنظیمات کلاس')),
              if (!isTeacher && mine != null) const PopupMenuItem(value: 'leave', child: Text('خروج از کلاس')),
            ],
          ),
        ],
      ),
      body: Column(children: [
        if (pins.isNotEmpty)
          Material(
            color: cardColor(context),
            child: InkWell(
              onTap: () => _menu('pins'),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                child: Row(children: [
                  const Icon(Icons.push_pin_rounded, size: 18, color: kBrand),
                  const SizedBox(width: 8),
                  Expanded(child: Text(pins.first.text.isNotEmpty ? pins.first.text : 'پیام سنجاق‌شده (${pins.first.kind})', maxLines: 1, overflow: TextOverflow.ellipsis)),
                  if (pins.length > 1) Text('+${pins.length - 1}', style: TextStyle(color: softText(context))),
                ]),
              ),
            ),
          ),
        Expanded(child: _list()),
        _composer(),
      ]),
    );
  }

  Widget _list() {
    if (loading && msgs.isEmpty) return const Center(child: CircularProgressIndicator());
    if (error != null && msgs.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            EmptyState(Icons.cloud_off_rounded, error!),
            FilledButton.tonal(onPressed: _load, child: const Text('تلاش دوباره')),
          ]),
        ),
      );
    }
    if (msgs.isEmpty) {
      return EmptyState(Icons.forum_rounded, isTeacher ? 'اولین پیام را بفرست، یا از ✨ یک تمرین ویژه بساز.' : 'هنوز پیامی نیست.');
    }
    return ListView.builder(
      controller: scroll,
      reverse: true,
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
      itemCount: msgs.length + 1,
      itemBuilder: (context, i) {
        if (i == msgs.length) {
          return noMore || msgs.length < 40
              ? Padding(padding: const EdgeInsets.all(10), child: Center(child: Text('آغاز گفتگوی کلاس', style: TextStyle(color: softText(context), fontSize: 12))))
              : const Padding(padding: EdgeInsets.all(12), child: Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))));
        }
        final m = msgs[i];
        final older = i + 1 < msgs.length ? msgs[i + 1] : null;
        final newDay = older == null || _day(older.created) != _day(m.created);
        return Column(children: [
          if (newDay)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Center(child: Pill(_day(m.created), color: kBrand)),
            ),
          RepaintBoundary(child: _bubble(m)),
        ]);
      },
    );
  }

  Widget _bubble(Msg m) {
    if (m.kind == 'system') {
      return Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Center(child: Text(m.text, style: TextStyle(color: softText(context), fontSize: 12))));
    }
    final me = m.mine;
    final dark = isDark(context);
    final bg = me ? (dark ? const Color(0xFF3A2C8F) : const Color(0xFFE6E0FF)) : cardColor(context);
    final ink = dark ? Colors.white : kInk;
    final parent = m.replyTo.isEmpty ? null : byId[m.replyTo];
    final rs = reacts.values.where((r) => r.messageId == m.id).toList();
    final counts = <String, int>{};
    for (final r in rs) {
      counts[r.emoji] = (counts[r.emoji] ?? 0) + 1;
    }
    final maxW = (MediaQuery.sizeOf(context).width * 0.82).clamp(220.0, 560.0);
    return Align(
      alignment: me ? AlignmentDirectional.centerStart : AlignmentDirectional.centerEnd,
      child: GestureDetector(
        onLongPress: () => _actions(m),
        onSecondaryTap: () => _actions(m),
        child: Container(
          constraints: BoxConstraints(maxWidth: maxW),
          margin: const EdgeInsets.symmetric(vertical: 3),
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(18),
              topRight: const Radius.circular(18),
              bottomLeft: Radius.circular(me ? 18 : 4),
              bottomRight: Radius.circular(me ? 4 : 18),
            ),
            border: m.pinned ? Border.all(color: kBrand.withAlpha(150)) : null,
            boxShadow: softShadow(context),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            if (!me)
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (m.senderEmoji.isNotEmpty) Text('${m.senderEmoji} ', style: const TextStyle(fontSize: 13)),
                  Flexible(child: Text(m.senderName, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w900, fontSize: 12.5, color: m.fromTeacher ? kOrange : kBrand))),
                  if (m.fromTeacher) const Padding(padding: EdgeInsetsDirectional.only(start: 4), child: Icon(Icons.verified_rounded, size: 14, color: kOrange)),
                ]),
              ),
            if (parent != null)
              Container(
                margin: const EdgeInsets.only(bottom: 5),
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
                decoration: BoxDecoration(
                  color: kBrand.withAlpha(26),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(parent.senderName, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: kBrand)),
                  Text(parent.text.isNotEmpty ? parent.text : _kindFa(parent.kind), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
                ]),
              ),
            MsgBody(m: m, host: this, ink: ink),
            const SizedBox(height: 3),
            Row(mainAxisSize: MainAxisSize.min, children: [
              if (counts.isNotEmpty)
                Flexible(
                  child: Wrap(spacing: 4, runSpacing: 4, children: [
                    for (final e in counts.entries)
                      InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () async {
                          try {
                            await ClassApi.react(m, e.key, reacts.values.toList());
                          } catch (x) {
                            if (mounted) toast(context, ClassApi.errorFa(x));
                          }
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: rs.any((r) => r.emoji == e.key && r.userId == ClassApi.me) ? kBrand.withAlpha(60) : Colors.black.withAlpha(16),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text('${e.key} ${e.value}', style: const TextStyle(fontSize: 12)),
                        ),
                      ),
                  ]),
                ),
              const SizedBox(width: 6),
              if (m.pinned) const Icon(Icons.push_pin_rounded, size: 12, color: kBrand),
              Text(' ${_hm(m.created)}', style: TextStyle(fontSize: 10.5, color: softText(context))),
            ]),
          ]),
        ),
      ),
    );
  }

  static String _kindFa(String k) =>
      const {
        'image': '🖼 عکس',
        'video': '🎬 ویدیو',
        'file': '📎 فایل',
        'voice': '🎙 پیام صوتی',
        'share': '📤 محتوا',
        'assignment': '📝 تکلیف',
        'poll': '🗳 آزمونک',
        'words': '🧱 دیوار واژه',
        'dictation': '🎧 املا',
        'fix': '🩺 کلینیک خطا',
        'chain': '🔗 زنجیره داستان',
        'shadow': '🎤 کلینیک تلفظ',
        'live': '🔴 کلاس زنده',
      }[k] ??
      'پیام';

  Widget _composer() {
    if (!active) {
      return const SafeArea(top: false, child: Padding(padding: EdgeInsets.all(14), child: Text('هنوز عضو فعال این کلاس نیستی.', textAlign: TextAlign.center)));
    }
    if (!canChat) {
      return SafeArea(
        top: false,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          color: cardColor(context),
          child: Text(
            muted ? '🔇 استاد تو را در این کلاس بی‌صدا کرده است.' : '🔒 استاد گفتگو را بسته است؛ فقط به تمرین‌ها (زنجیره داستان، کلینیک تلفظ، آزمونک‌ها) می‌توانی پاسخ بدهی.',
            textAlign: TextAlign.center,
            style: TextStyle(color: softText(context), height: 1.6),
          ),
        ),
      );
    }
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
        decoration: BoxDecoration(color: cardColor(context), boxShadow: softShadow(context)),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (replying != null)
            Row(children: [
              const Icon(Icons.reply_rounded, size: 18, color: kBrand),
              const SizedBox(width: 6),
              Expanded(child: Text('پاسخ به ${replying!.senderName}: ${replying!.text.isNotEmpty ? replying!.text : _kindFa(replying!.kind)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5))),
              IconButton(visualDensity: VisualDensity.compact, onPressed: () => setState(() => replying = null), icon: const Icon(Icons.close_rounded, size: 18)),
            ]),
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            if (canFiles && !recording) IconButton(tooltip: 'پیوست', onPressed: sending ? null : _attach, icon: const Icon(Icons.attach_file_rounded)),
            Expanded(
              child: recording
                  ? Padding(
                      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
                      child: Text('● در حال ضبط… ${recSecs ~/ 60}:${(recSecs % 60).toString().padLeft(2, '0')}', style: const TextStyle(color: kBad, fontWeight: FontWeight.w800)),
                    )
                  : TextField(
                      controller: input,
                      minLines: 1,
                      maxLines: 5,
                      textInputAction: TextInputAction.newline,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        hintText: k.englishOnly && !isTeacher ? 'English only 🇬🇧 – write in English' : 'پیام…',
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      ),
                    ),
            ),
            const SizedBox(width: 4),
            if (input.text.trim().isEmpty && canFiles)
              IconButton.filled(
                tooltip: recording ? 'پایان و ارسال' : 'پیام صوتی',
                style: IconButton.styleFrom(backgroundColor: recording ? kBad : kBrand),
                onPressed: sending ? null : _toggleRecord,
                icon: Icon(recording ? Icons.send_rounded : Icons.mic_rounded),
              )
            else
              IconButton.filled(
                tooltip: 'ارسال',
                onPressed: sending ? null : _sendText,
                icon: sending ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.send_rounded),
              ),
          ]),
        ]),
      ),
    );
  }
}

// =====================================================================
//  members
// =====================================================================
class ClassMembersPage extends StatefulWidget {
  final Klass klass;
  const ClassMembersPage({super.key, required this.klass});
  @override
  State<ClassMembersPage> createState() => _ClassMembersPageState();
}

class _ClassMembersPageState extends State<ClassMembersPage> {
  List<Member> list = [];
  bool loading = true;
  String? err;

  Klass get k => widget.klass;
  bool get teacher => k.mine;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => loading = true);
    try {
      list = await ClassApi.members(k.id);
      err = null;
    } catch (e) {
      err = ClassApi.errorFa(e);
    }
    if (mounted) setState(() => loading = false);
  }

  Future<void> _do(Future<void> Function() f, String ok) async {
    try {
      await f();
      if (mounted) toast(context, ok);
    } catch (e) {
      if (mounted) toast(context, ClassApi.errorFa(e));
    }
    _load();
  }

  Future<void> _invite() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _InviteSheet(klass: k, existing: {for (final m in list) m.userId: m.status}),
    );
    _load();
  }

  Widget _row(Member m, List<Widget> actions) => SoftCard(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(children: [
          _avatar(m.display, emoji: m.emoji, r: 19),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(m.display, style: const TextStyle(fontWeight: FontWeight.w800)),
              if (m.username.isNotEmpty) Text('@${m.username}', textDirection: TextDirection.ltr, textAlign: TextAlign.right, style: TextStyle(color: softText(context), fontSize: 11.5)),
              if (m.note.isNotEmpty) Text('«${m.note}»', style: const TextStyle(fontSize: 12)),
              if (m.muted) const Text('🔇 بی‌صدا', style: TextStyle(fontSize: 11.5, color: kOrange)),
            ]),
          ),
          ...actions,
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final req = list.where((m) => m.status == 'requested').toList();
    final inv = list.where((m) => m.status == 'invited').toList();
    final act = list.where((m) => m.status == 'active').toList();
    final ban = list.where((m) => m.status == 'banned').toList();
    return Scaffold(
      appBar: AppBar(title: Text('اعضای ${k.name}')),
      floatingActionButton: teacher ? FloatingActionButton.extended(onPressed: _invite, icon: const Icon(Icons.person_add_rounded), label: const Text('دعوت دانش‌آموز')) : null,
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 90), children: [
          if (loading) const LinearProgressIndicator(),
          if (err != null) InfoBox(err!, icon: Icons.error_outline_rounded, color: kBad),
          if (teacher && req.isNotEmpty) ...[
            SectionTitle('درخواست‌های عضویت (${req.length})'),
            for (final m in req)
              _row(m, [
                IconButton(tooltip: 'رد', icon: const Icon(Icons.close_rounded, color: kBad), onPressed: () => _do(() => ClassApi.removeMember(m.id), 'رد شد')),
                FilledButton(onPressed: () => _do(() => ClassApi.setMember(m.id, {'status': 'active'}), '${m.display} عضو شد'), child: const Text('تأیید')),
              ]),
          ],
          if (teacher && inv.isNotEmpty) ...[
            SectionTitle('دعوت‌شده‌ها (${inv.length})'),
            for (final m in inv) _row(m, [TextButton(onPressed: () => _do(() => ClassApi.removeMember(m.id), 'دعوت لغو شد'), child: const Text('لغو دعوت'))]),
          ],
          SectionTitle('اعضا (${act.length})'),
          if (act.isEmpty && !loading) const EmptyState(Icons.group_off_rounded, 'هنوز عضوی نیست'),
          for (final m in act)
            _row(m, [
              if (teacher)
                PopupMenuButton<String>(
                  onSelected: (v) {
                    if (v == 'mute') _do(() => ClassApi.setMember(m.id, {'muted': !m.muted}), m.muted ? 'صدای ${m.display} باز شد' : '${m.display} بی‌صدا شد');
                    if (v == 'kick') _do(() => ClassApi.removeMember(m.id), '${m.display} بیرون رفت');
                    if (v == 'ban') _do(() => ClassApi.setMember(m.id, {'status': 'banned'}), '${m.display} مسدود شد');
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(value: 'mute', child: Text(m.muted ? 'برداشتن بی‌صدا' : 'بی‌صدا کردن')),
                    const PopupMenuItem(value: 'kick', child: Text('بیرون کردن')),
                    const PopupMenuItem(value: 'ban', child: Text('بیرون کردن و مسدود')),
                  ],
                ),
            ]),
          if (teacher && ban.isNotEmpty) ...[
            SectionTitle('مسدودها (${ban.length})'),
            for (final m in ban) _row(m, [TextButton(onPressed: () => _do(() => ClassApi.removeMember(m.id), 'رفع مسدودی'), child: const Text('رفع'))]),
          ],
          const SizedBox(height: 8),
          InfoBox(
            teacher
                ? 'دانش‌آموز را با نام یا @نام‌کاربری دعوت کن، یا شناسه کلاس (@${k.handle}) را بده تا خودش درخواست بدهد. ایمیل هیچ عضوی نمایش داده نمی‌شود.'
                : 'فقط نام اعضا دیده می‌شود. گفتگوی خصوصی بین دانش‌آموزان وجود ندارد.',
            icon: Icons.privacy_tip_rounded,
            color: kTeal,
          ),
        ]),
      ),
    );
  }
}

class _InviteSheet extends StatefulWidget {
  final Klass klass;
  final Map<String, String> existing;
  const _InviteSheet({required this.klass, required this.existing});
  @override
  State<_InviteSheet> createState() => _InviteSheetState();
}

class _InviteSheetState extends State<_InviteSheet> {
  final q = TextEditingController();
  Timer? t;
  List<UserHit> hits = [];
  final done = <String>{};
  bool busy = false;
  String? err;

  @override
  void dispose() {
    t?.cancel();
    q.dispose();
    super.dispose();
  }

  void _changed(String _) {
    t?.cancel();
    t = Timer(const Duration(milliseconds: 400), _search);
  }

  Future<void> _search() async {
    final s = q.text.trim();
    if (s.length < 2) return;
    setState(() {
      busy = true;
      err = null;
    });
    try {
      final r = await ClassApi.searchUsers(s);
      if (mounted) setState(() => hits = r);
    } catch (e) {
      if (mounted) setState(() => err = ClassApi.errorFa(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 14, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('دعوت به «${widget.klass.name}»', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
            const SizedBox(height: 10),
            TextField(
              controller: q,
              autofocus: true,
              onChanged: _changed,
              onSubmitted: (_) => _search(),
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search_rounded),
                hintText: 'نام یا @نام‌کاربری',
                suffixIcon: busy ? const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))) : null,
              ),
            ),
            if (err != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(err!, style: const TextStyle(color: kBad))),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 340),
              child: ListView(shrinkWrap: true, children: [
                for (final u in hits)
                  ListTile(
                    leading: _avatar(u.display, r: 18),
                    title: Text(u.display),
                    subtitle: Text(u.username.isNotEmpty ? '@${u.username}' : '', textDirection: TextDirection.ltr, textAlign: TextAlign.right),
                    trailing: widget.existing.containsKey(u.id) || done.contains(u.id)
                        ? Text(done.contains(u.id) || widget.existing[u.id] == 'invited' ? 'دعوت شد' : 'عضو است', style: TextStyle(color: softText(context)))
                        : FilledButton.tonal(
                            onPressed: () async {
                              try {
                                await ClassApi.invite(widget.klass.id, u.id);
                                if (mounted) setState(() => done.add(u.id));
                              } catch (e) {
                                if (context.mounted) toast(context, ClassApi.errorFa(e));
                              }
                            },
                            child: const Text('دعوت'),
                          ),
                  ),
              ]),
            ),
          ]),
        ),
      );
}

// =====================================================================
//  settings
// =====================================================================
class ClassSettingsPage extends StatefulWidget {
  final Klass klass;
  const ClassSettingsPage({super.key, required this.klass});
  @override
  State<ClassSettingsPage> createState() => _ClassSettingsPageState();
}

class _ClassSettingsPageState extends State<ClassSettingsPage> {
  late final name = TextEditingController(text: widget.klass.name);
  late final desc = TextEditingController(text: widget.klass.description);
  late bool chat = widget.klass.allowChat,
      files = widget.klass.allowFiles,
      english = widget.klass.englishOnly,
      disc = widget.klass.discoverable,
      req = widget.klass.acceptRequests;
  late String level = widget.klass.level;
  bool busy = false;

  @override
  void dispose() {
    name.dispose();
    desc.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => busy = true);
    try {
      final k = await ClassApi.updateClass(widget.klass.id, {
        'name': name.text.trim(),
        'description': desc.text.trim(),
        'level': level,
        'allow_chat': chat,
        'allow_files': files,
        'english_only': english,
        'discoverable': disc,
        'accept_requests': req,
      });
      if (mounted) Navigator.pop(context, k);
    } catch (e) {
      if (mounted) {
        toast(context, ClassApi.errorFa(e));
        setState(() => busy = false);
      }
    }
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('حذف کلاس'),
        content: Text('«${widget.klass.name}» با همه پیام‌ها و فایل‌هایش برای همیشه حذف می‌شود. مطمئنی؟'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('انصراف')),
          FilledButton(style: FilledButton.styleFrom(backgroundColor: kBad), onPressed: () => Navigator.pop(c, true), child: const Text('حذف')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ClassApi.deleteClass(widget.klass.id);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) toast(context, ClassApi.errorFa(e));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('تنظیمات کلاس')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          TextField(controller: name, decoration: const InputDecoration(labelText: 'نام کلاس')),
          const SizedBox(height: 10),
          TextField(controller: desc, maxLines: 2, decoration: const InputDecoration(labelText: 'توضیح')),
          const SizedBox(height: 10),
          Text('شناسه: @${widget.klass.handle}', textDirection: TextDirection.ltr, textAlign: TextAlign.right, style: TextStyle(color: softText(context))),
          const SizedBox(height: 6),
          Wrap(spacing: 6, children: [
            for (final l in const ['', 'A1', 'A2', 'B1', 'B2', 'C1']) ChoiceChip(label: Text(l.isEmpty ? 'همه سطوح' : l), selected: level == l, onSelected: (_) => setState(() => level = l)),
          ]),
          const SectionTitle('دانش‌آموزان'),
          SwitchListTile(value: chat, onChanged: (v) => setState(() => chat = v), title: const Text('می‌توانند گفتگو کنند'), subtitle: const Text('خاموش: فقط به تمرین‌های ویژه پاسخ می‌دهند')),
          SwitchListTile(value: files, onChanged: (v) => setState(() => files = v), title: const Text('می‌توانند عکس، ویدیو، فایل و صدا بفرستند')),
          SwitchListTile(value: english, onChanged: (v) => setState(() => english = v), title: const Text('حالت «فقط انگلیسی» 🇬🇧'), subtitle: const Text('پیام‌های دارای حروف فارسی از دانش‌آموزان پذیرفته نمی‌شود')),
          const SectionTitle('پیوستن'),
          SwitchListTile(value: disc, onChanged: (v) => setState(() => disc = v), title: const Text('با جستجوی نام پیدا شود')),
          SwitchListTile(value: req, onChanged: (v) => setState(() => req = v), title: const Text('درخواست عضویت بپذیرد')),
          const SizedBox(height: 12),
          FilledButton.icon(onPressed: busy ? null : _save, icon: const Icon(Icons.save_rounded), label: const Text('ذخیره')),
          const SizedBox(height: 20),
          OutlinedButton.icon(style: OutlinedButton.styleFrom(foregroundColor: kBad), onPressed: _delete, icon: const Icon(Icons.delete_forever_rounded), label: const Text('حذف کلاس')),
        ]),
      );
}
