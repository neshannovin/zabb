import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';
import '../classroom/class_ui.dart';
import '../classroom/sync.dart';
import '../core/audio.dart';
import '../core/cloud.dart';
import '../core/match.dart';
import '../core/platform.dart';
import '../core/store.dart';
import '../core/voice.dart';
import '../data/types.dart';
import '../data/vocab.dart';
import '../ui/common.dart';
import '../ui/mailbox.dart';
import '../ui/speak.dart';
import '../ui/vocab_ui.dart';
import '../ui/voice_widgets.dart';
import 'class_api.dart';
import 'share_to_class.dart';

// =====================================================================
//  Shavix 5.0 – special tools for language classes (+ message bodies)
//   1 🧱 دیوار واژه (Word Wall)      words with voice → flash cards
//   2 🗳 آزمونک / برگه خروج (Exit Ticket) – live quiz, the correct answer
//        stays on the server until the teacher reveals the results
//   3 🎧 املای کلاسی (Class Dictation) – hidden sentence, TTS normal/slow,
//        typed answer is scored on the server, word-by-word feedback
//   4 🩺 کلینیک خطا (Error Clinic) – fix a typical mistake, scored
//   5 🎤 کلینیک تلفظ (Pronunciation Clinic) – shadow a sentence with speech
//        recognition, send the score and/or your voice to the teacher
//   6 🔗 زنجیره داستان (Story Chain) – the class writes one story, sentence
//        by sentence, with target words highlighted
//   7 🇬🇧 «فقط انگلیسی» (English-only mode) – enforced by the server
//   8 👆 لمس واژه – every English word in the chat: meaning + voice
//   9 🔴 کلاس زنده با یک دکمه – notice in the chat + join button
//  10 📤 «ارسال به کلاس» from lessons, scenes, grammar … + assignments
// =====================================================================

/// What a message body needs from the chat page.
abstract class ChatHost {
  Klass get klass;
  bool get isTeacher;
  Answer? myAnswer(String messageId);
  void gotAnswer(Answer a);
  List<Msg> repliesTo(String messageId);
  Future<bool> postReply(Msg parent, String kind, {String text, List<int>? bytes, String? fileName});
  void openLive();
}

bool _mostlyEnglish(String s) {
  final latin = RegExp(r'[A-Za-z]').allMatches(s).length;
  final fa = RegExp(r'[\u0600-\u06FF]').allMatches(s).length;
  return latin > 0 && latin >= fa * 2;
}

String _size(int b) {
  if (b <= 0) return '';
  if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(0)} KB';
  return '${(b / 1024 / 1024).toStringAsFixed(1)} MB';
}

// ------------------------------------------------------------------ text
/// English text where every word can be tapped (meaning + voice).
class TapWordsText extends StatelessWidget {
  final String text;
  final Color? color;
  final double size;
  const TapWordsText(this.text, {super.key, this.color, this.size = 14.5});

  void _word(BuildContext context, String raw) {
    final w = raw.replaceAll(RegExp(r"[^A-Za-z'\-]"), '');
    if (w.isEmpty) return;
    Voice.say(w);
    final fa = Vocab.lookup(w);
    showModalBottomSheet<void>(
      context: context,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(child: En(w, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900))),
              SpeakButton(w),
              SpeakButton(w, rate: 0.25),
            ]),
            const SizedBox(height: 6),
            Text(fa ?? 'معنی این واژه در واژه‌نامه برنامه نیست.', style: TextStyle(fontSize: 16, color: fa == null ? softText(c) : null)),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(fontSize: size, height: 1.55, color: color);
    if (!_mostlyEnglish(text) || text.length > 1200) {
      return SelectableText(text, style: style, textDirection: _mostlyEnglish(text) ? TextDirection.ltr : null);
    }
    final parts = text.split(RegExp(r'(\s+)'));
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Wrap(spacing: 4, runSpacing: 2, children: [
        for (final p in parts)
          if (p.isNotEmpty)
            GestureDetector(
              onTap: () => _word(context, p),
              child: Text(p, style: style.copyWith(decoration: TextDecoration.underline, decorationStyle: TextDecorationStyle.dotted, decorationColor: (color ?? kBrand).withAlpha(90))),
            ),
      ]),
    );
  }
}

// ------------------------------------------------------------------ body
class MsgBody extends StatelessWidget {
  final Msg m;
  final ChatHost host;
  final Color ink;
  const MsgBody({super.key, required this.m, required this.host, required this.ink});

  @override
  Widget build(BuildContext context) {
    switch (m.kind) {
      case 'image':
        return _ImageBody(m);
      case 'video':
        return _FileBody(m, video: true);
      case 'file':
        return _FileBody(m);
      case 'voice':
        return _VoiceBody(m);
      case 'share':
        return _ShareBody(m, ink: ink);
      case 'assignment':
        return _AssignmentBody(m, host: host);
      case 'poll':
        return _PollBody(m, host: host);
      case 'words':
        return _WordsBody(m);
      case 'dictation':
        return _DictationBody(m, host: host);
      case 'fix':
        return _FixBody(m, host: host);
      case 'chain':
        return _ChainBody(m, host: host);
      case 'shadow':
        return _ShadowBody(m, host: host);
      case 'live':
        return _LiveBody(m, host: host);
      default:
        return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          TapWordsText(m.text, color: ink),
          if (_mostlyEnglish(m.text) && m.text.length < 600)
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: InkWell(
                onTap: () => Voice.say(m.text),
                child: Padding(padding: const EdgeInsets.all(2), child: Icon(Icons.volume_up_rounded, size: 17, color: ink.withAlpha(150))),
              ),
            ),
        ]);
    }
  }
}

Widget _taskHeader(BuildContext context, String emoji, String title, {String? sub}) => Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(children: [
        Text(emoji, style: const TextStyle(fontSize: 20)),
        const SizedBox(width: 6),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14.5)),
            if (sub != null) Text(sub, style: TextStyle(color: softText(context), fontSize: 11.5)),
          ]),
        ),
      ]),
    );

/// Downloads a class file once per widget (no re-download on rebuilds).
class _Bytes extends StatefulWidget {
  final Msg m;
  final String thumb;
  final Widget Function(BuildContext context, Uint8List? bytes, Object? error) builder;
  const _Bytes(this.m, {this.thumb = '', required this.builder});
  @override
  State<_Bytes> createState() => _BytesState();
}

class _BytesState extends State<_Bytes> {
  Uint8List? bytes;
  Object? error;

  @override
  void initState() {
    super.initState();
    ClassApi.fileBytes(widget.m, thumb: widget.thumb).then((b) {
      if (mounted) setState(() => bytes = b);
    }, onError: (Object e) {
      if (mounted) setState(() => error = e);
    });
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, bytes, error);
}

// ------------------------------------------------------------------ media
class _ImageBody extends StatelessWidget {
  final Msg m;
  const _ImageBody(this.m);
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        GestureDetector(
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => _ImageViewer(m))),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: _Bytes(
              m,
              thumb: '480x0',
              builder: (context, b, err) {
                if (err != null) return const SizedBox(height: 120, width: 220, child: Center(child: Icon(Icons.broken_image_rounded)));
                if (b == null) return const SizedBox(height: 160, width: 220, child: Center(child: CircularProgressIndicator(strokeWidth: 2)));
                return ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 280, maxWidth: 320),
                  child: Image.memory(b, fit: BoxFit.cover, gaplessPlayback: true, cacheWidth: 640),
                );
              },
            ),
          ),
        ),
        if (m.text.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: TapWordsText(m.text)),
      ]);
}

class _ImageViewer extends StatelessWidget {
  final Msg m;
  const _ImageViewer(this.m);
  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white, title: Text(m.fileName, style: const TextStyle(fontSize: 14))),
        body: _Bytes(
          m,
          builder: (context, b, err) {
            if (err != null) return Center(child: Text(ClassApi.errorFa(err), style: const TextStyle(color: Colors.white70)));
            if (b == null) return const Center(child: CircularProgressIndicator());
            return InteractiveViewer(maxScale: 6, child: Center(child: Image.memory(b)));
          },
        ),
      );
}

class _FileBody extends StatefulWidget {
  final Msg m;
  final bool video;
  const _FileBody(this.m, {this.video = false});
  @override
  State<_FileBody> createState() => _FileBodyState();
}

class _FileBodyState extends State<_FileBody> {
  bool busy = false;

  Future<void> _get() async {
    setState(() => busy = true);
    try {
      final b = await ClassApi.fileBytes(widget.m);
      if (widget.video) {
        final dir = await getTemporaryDirectory();
        final f = File('${dir.path}${Platform.pathSeparator}shx_cls_${widget.m.id}_${widget.m.file}');
        if (!await f.exists()) await f.writeAsBytes(b, flush: true);
        if (!mounted) return;
        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => _VideoViewer(f, widget.m.fileName)));
      } else {
        final f = await Plat.saveBytes(widget.m.fileName.isEmpty ? widget.m.file : widget.m.fileName, b, sub: 'Class files');
        final opened = await Plat.openFile(f.path);
        if (mounted && !opened) toast(context, 'ذخیره شد: ${f.path}');
      }
    } catch (e) {
      if (mounted) toast(context, ClassApi.errorFa(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.m;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: busy ? null : _get,
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: Colors.black.withAlpha(20), borderRadius: BorderRadius.circular(14)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            CircleAvatar(
              radius: 20,
              backgroundColor: (widget.video ? kPink : kSky).withAlpha(50),
              child: busy
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : Icon(widget.video ? Icons.play_arrow_rounded : Icons.insert_drive_file_rounded, color: widget.video ? kPink : kSky),
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(m.fileName.isEmpty ? m.file : m.fileName, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800)),
                Text('${_size(m.fileSize)} • ${widget.video ? 'لمس برای پخش' : 'لمس برای دریافت'}', style: TextStyle(color: softText(context), fontSize: 11.5)),
              ]),
            ),
          ]),
        ),
      ),
      if (m.text.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: TapWordsText(m.text)),
    ]);
  }
}

class _VideoViewer extends StatefulWidget {
  final File file;
  final String title;
  const _VideoViewer(this.file, this.title);
  @override
  State<_VideoViewer> createState() => _VideoViewerState();
}

class _VideoViewerState extends State<_VideoViewer> {
  late final VideoPlayerController c = VideoPlayerController.file(widget.file);
  bool ready = false;
  String? err;

  @override
  void initState() {
    super.initState();
    c.initialize().then((_) {
      if (!mounted) return;
      setState(() => ready = true);
      c.play();
    }).catchError((Object e) {
      if (mounted) setState(() => err = '$e');
    });
    c.addListener(_tick);
  }

  void _tick() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    c.removeListener(_tick);
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final v = c.value;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white, title: Text(widget.title, style: const TextStyle(fontSize: 14))),
      body: err != null
          ? Center(child: Text('پخش ممکن نشد: $err', style: const TextStyle(color: Colors.white70)))
          : !ready
              ? const Center(child: CircularProgressIndicator())
              : Column(children: [
                  Expanded(child: Center(child: AspectRatio(aspectRatio: v.aspectRatio <= 0 ? 16 / 9 : v.aspectRatio, child: VideoPlayer(c)))),
                  VideoProgressIndicator(c, allowScrubbing: true, padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8)),
                  IconButton(
                    iconSize: 48,
                    color: Colors.white,
                    icon: Icon(v.isPlaying ? Icons.pause_circle_rounded : Icons.play_circle_rounded),
                    onPressed: () => v.isPlaying ? c.pause() : c.play(),
                  ),
                  const SizedBox(height: 16),
                ]),
    );
  }
}

class _VoiceBody extends StatelessWidget {
  final Msg m;
  const _VoiceBody(this.m);
  @override
  Widget build(BuildContext context) => _Bytes(
        m,
        builder: (context, b, err) {
          if (err != null) return const Text('پیام صوتی دریافت نشد');
          if (b == null) return const SizedBox(width: 200, height: 56, child: Center(child: LinearProgressIndicator()));
          return SizedBox(width: 250, child: VoiceBubble(b64: base64Encode(b), id: 'cls_${m.id}', label: m.text.isNotEmpty ? m.text : 'پیام صوتی'));
        },
      );
}

// ------------------------------------------------------------------ share / assignment / live
class _ShareBody extends StatelessWidget {
  final Msg m;
  final Color ink;
  const _ShareBody(this.m, {required this.ink});
  @override
  Widget build(BuildContext context) {
    final item = ShareItem.fromJson(m.payload);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(gradient: LinearGradient(colors: item.colors), borderRadius: BorderRadius.circular(16)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(item.icon, color: Colors.white, size: 28),
          const SizedBox(width: 10),
          Flexible(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(item.kindFa, style: const TextStyle(color: Colors.white70, fontSize: 11)),
              Text(item.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900)),
              if (item.sub.isNotEmpty) Text(item.sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 11)),
            ]),
          ),
        ]),
      ),
      if (m.text.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: TapWordsText(m.text, color: ink)),
      const SizedBox(height: 6),
      FilledButton.tonalIcon(onPressed: () => openShared(context, item), icon: const Icon(Icons.open_in_new_rounded, size: 18), label: const Text('باز کردن')),
    ]);
  }
}

class _AssignmentBody extends StatelessWidget {
  final Msg m;
  final ChatHost host;
  const _AssignmentBody(this.m, {required this.host});
  @override
  Widget build(BuildContext context) {
    final asg = m.payload;
    final t = asgType(asg['type'] as String?);
    final id = '${asg['id'] ?? ''}';
    final due = (asg['due'] as num?)?.toInt() ?? 0;
    final done = Store.mySubs.containsKey(id);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(gradient: LinearGradient(colors: t.colors), borderRadius: BorderRadius.circular(16)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(t.icon, color: Colors.white, size: 30),
          const SizedBox(width: 10),
          Flexible(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('تکلیف • ${t.title}', style: const TextStyle(color: Colors.white70, fontSize: 11)),
              Text('${asg['title'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900)),
              Text(due > 0 ? dueLabel(due) : 'بدون مهلت', style: const TextStyle(color: Colors.white70, fontSize: 11)),
            ]),
          ),
        ]),
      ),
      const SizedBox(height: 6),
      if (!host.isTeacher)
        FilledButton.icon(
          onPressed: id.isEmpty
              ? null
              : () {
                  final inbox = Store.inbox;
                  inbox[id] = asg;
                  Store.inbox = inbox;
                  Store.refresh();
                  push(context, AssignmentPage(asg: Map<String, dynamic>.from(asg)));
                },
          icon: Icon(done ? Icons.check_circle_rounded : Icons.play_arrow_rounded),
          label: Text(done ? 'تحویل داده‌ای • دیدن' : 'انجام تکلیف'),
        )
      else
        Text('برای همه‌ی اعضا فرستاده شد؛ پاسخ‌ها در پنل استاد ← تکالیف.', style: TextStyle(color: softText(context), fontSize: 11.5)),
    ]);
  }
}

class _LiveBody extends StatelessWidget {
  final Msg m;
  final ChatHost host;
  const _LiveBody(this.m, {required this.host});
  @override
  Widget build(BuildContext context) {
    final fresh = DateTime.now().difference(m.created).inHours < 3;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      _taskHeader(context, fresh ? '🔴' : '⚪', fresh ? 'کلاس زنده در حال برگزاری است' : 'کلاس زنده برگزار شد', sub: m.text.isEmpty ? null : m.text),
      FilledButton.icon(
        style: FilledButton.styleFrom(backgroundColor: fresh ? kBad : null),
        onPressed: host.openLive,
        icon: const Icon(Icons.video_call_rounded),
        label: const Text('ورود به کلاس زنده'),
      ),
    ]);
  }
}

// ------------------------------------------------------------------ 1 word wall
class _WordsBody extends StatelessWidget {
  final Msg m;
  const _WordsBody(this.m);
  @override
  Widget build(BuildContext context) {
    final words = <Word>[
      for (final w in (m.payload['words'] as List?) ?? const [])
        if (w is Map && '${w['en'] ?? ''}'.trim().isNotEmpty) Word('${w['en']}'.trim(), '${w['fa'] ?? ''}'.trim(), 0, 0),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      _taskHeader(context, '🧱', 'دیوار واژه • Word Wall', sub: m.text.isEmpty ? '${words.length} واژه برای این جلسه' : m.text),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final w in words)
          ActionChip(
            avatar: const Icon(Icons.volume_up_rounded, size: 16),
            label: Text('${w.en} • ${w.fa}'),
            onPressed: () => Voice.say(w.en),
          ),
      ]),
      const SizedBox(height: 6),
      if (words.isNotEmpty)
        FilledButton.tonalIcon(
          onPressed: () => push(context, FlashcardsPage(title: 'دیوار واژه کلاس', words: words)),
          icon: const Icon(Icons.style_rounded, size: 18),
          label: const Text('تمرین با فلش‌کارت'),
        ),
    ]);
  }
}

// ------------------------------------------------------------------ 2 poll / exit ticket
class _PollBody extends StatefulWidget {
  final Msg m;
  final ChatHost host;
  const _PollBody(this.m, {required this.host});
  @override
  State<_PollBody> createState() => _PollBodyState();
}

class _PollBodyState extends State<_PollBody> {
  bool busy = false;
  List<Answer>? results;

  Map<String, dynamic> get p => widget.m.payload;
  List<String> get options => [for (final o in (p['options'] as List?) ?? const []) '$o'];
  bool get closed => p['closed'] == true;
  int get correct => (p['correct'] as num?)?.toInt() ?? -1;

  Future<void> _vote(int i) async {
    setState(() => busy = true);
    try {
      final a = await ClassApi.answer(widget.m, choice: i);
      widget.host.gotAnswer(a);
    } catch (e) {
      if (mounted) toast(context, ClassApi.errorFa(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _load() async {
    try {
      final r = await ClassApi.answers(widget.m.id);
      if (mounted) setState(() => results = r);
    } catch (e) {
      if (mounted) toast(context, ClassApi.errorFa(e));
    }
  }

  Future<void> _reveal() async {
    final r = results ?? await ClassApi.answers(widget.m.id);
    final counts = List<int>.filled(options.length, 0);
    for (final a in r) {
      if (a.choice >= 0 && a.choice < counts.length) counts[a.choice]++;
    }
    final key = Store.p.getInt('cls_key_${widget.m.id}') ?? -1;
    try {
      await ClassApi.updatePayload(widget.m.id, {...p, 'closed': true, 'correct': key, 'counts': counts, 'total': r.length});
      if (mounted) toast(context, 'نتیجه برای همه اعلام شد');
    } catch (e) {
      if (mounted) toast(context, ClassApi.errorFa(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final mine = widget.host.myAnswer(widget.m.id);
    final counts = closed ? [for (final c in (p['counts'] as List?) ?? const []) (c as num).toInt()] : <int>[];
    var live = <int>[];
    if (results != null) {
      live = List<int>.filled(options.length, 0);
      for (final a in results!) {
        if (a.choice >= 0 && a.choice < live.length) live[a.choice]++;
      }
    }
    final shown = closed ? counts : live;
    final total = shown.fold<int>(0, (a, b) => a + b);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      _taskHeader(context, '🗳', p['ticket'] == true ? 'برگه خروج • Exit Ticket' : 'آزمونک زنده • Quick Quiz', sub: closed ? 'نتیجه اعلام شد' : (mine != null ? 'پاسخت ثبت شد' : 'یک گزینه را انتخاب کن')),
      TapWordsText('${p['q'] ?? ''}'),
      const SizedBox(height: 6),
      for (var i = 0; i < options.length; i++)
        Padding(
          padding: const EdgeInsets.only(bottom: 5),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: (widget.host.isTeacher || mine != null || closed || busy) ? null : () => _vote(i),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: closed && i == correct
                    ? kGood.withAlpha(60)
                    : (mine?.choice == i ? kBrand.withAlpha(50) : Colors.black.withAlpha(14)),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: mine?.choice == i ? kBrand : Colors.transparent),
              ),
              child: Row(children: [
                Text('${String.fromCharCode(65 + i)}) ', style: const TextStyle(fontWeight: FontWeight.w900)),
                Expanded(child: En(options[i])),
                if (closed && i == correct) const Icon(Icons.check_circle_rounded, color: kGood, size: 18),
                if (shown.length > i && total > 0) Text('  ${(shown[i] * 100 / total).round()}٪', style: TextStyle(color: softText(context), fontSize: 12)),
              ]),
            ),
          ),
        ),
      if (mine != null && closed && correct >= 0)
        Text(mine.choice == correct ? 'آفرین! درست جواب دادی ✓' : 'جواب درست: ${String.fromCharCode(65 + correct)}', style: TextStyle(color: mine.choice == correct ? kGood : kBad, fontWeight: FontWeight.w800)),
      if (widget.host.isTeacher && !closed)
        Row(children: [
          TextButton.icon(onPressed: _load, icon: const Icon(Icons.bar_chart_rounded, size: 18), label: Text(results == null ? 'نتایج زنده' : 'به‌روزرسانی (${results!.length} پاسخ)')),
          const Spacer(),
          FilledButton.tonal(onPressed: _reveal, child: const Text('اعلام نتیجه')),
        ]),
    ]);
  }
}

// ------------------------------------------------------------------ 3 dictation
class _DictationBody extends StatefulWidget {
  final Msg m;
  final ChatHost host;
  const _DictationBody(this.m, {required this.host});
  @override
  State<_DictationBody> createState() => _DictationBodyState();
}

class _DictationBodyState extends State<_DictationBody> {
  final ctrl = TextEditingController();
  bool busy = false;
  List<Answer>? results;

  @override
  void dispose() {
    ctrl.dispose();
    super.dispose();
  }

  String get sentence => '${widget.m.payload['text'] ?? ''}';

  Future<void> _send() async {
    if (ctrl.text.trim().isEmpty) return;
    setState(() => busy = true);
    try {
      final a = await ClassApi.answer(widget.m, text: ctrl.text.trim());
      widget.host.gotAnswer(a);
      await Store.addXp(a.score ~/ 20, skill: 'listening');
    } catch (e) {
      if (mounted) toast(context, ClassApi.errorFa(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final mine = widget.host.myAnswer(widget.m.id);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      _taskHeader(context, '🎧', 'املای کلاسی • Dictation', sub: 'بشنو و دقیق بنویس'),
      Row(children: [
        FilledButton.tonalIcon(onPressed: () => Voice.say(sentence), icon: const Icon(Icons.volume_up_rounded, size: 18), label: const Text('پخش')),
        const SizedBox(width: 6),
        OutlinedButton.icon(onPressed: () => Voice.say(sentence, rate: 0.25), icon: const Icon(Icons.slow_motion_video_rounded, size: 18), label: const Text('آهسته')),
      ]),
      const SizedBox(height: 6),
      if (widget.host.isTeacher) ...[
        En(sentence, style: TextStyle(color: softText(context))),
        TextButton.icon(
          onPressed: () async {
            final r = await ClassApi.answers(widget.m.id);
            if (mounted) setState(() => results = r);
          },
          icon: const Icon(Icons.fact_check_rounded, size: 18),
          label: Text(results == null ? 'دیدن پاسخ‌ها' : '${results!.length} پاسخ'),
        ),
        if (results != null)
          for (final a in results!) Text('${a.userName}: ${a.score}٪ — ${a.text}', textDirection: TextDirection.ltr, style: const TextStyle(fontSize: 12)),
      ] else if (mine == null) ...[
        TextField(controller: ctrl, textDirection: TextDirection.ltr, decoration: const InputDecoration(hintText: 'Type what you hear…', isDense: true)),
        const SizedBox(height: 6),
        FilledButton(onPressed: busy ? null : _send, child: const Text('ثبت پاسخ')),
      ] else ...[
        Text('نمره تو: ${mine.score}٪', style: TextStyle(fontWeight: FontWeight.w900, color: mine.score >= 80 ? kGood : kOrange)),
        const SizedBox(height: 4),
        WordDiff(TextMatch.words(sentence), TextMatch.align(sentence, mine.text)),
        const SizedBox(height: 4),
        En(sentence, style: TextStyle(color: softText(context), fontSize: 12.5)),
      ],
    ]);
  }
}

// ------------------------------------------------------------------ 4 error clinic
class _FixBody extends StatefulWidget {
  final Msg m;
  final ChatHost host;
  const _FixBody(this.m, {required this.host});
  @override
  State<_FixBody> createState() => _FixBodyState();
}

class _FixBodyState extends State<_FixBody> {
  final ctrl = TextEditingController();
  bool busy = false;
  List<Answer>? results;

  @override
  void initState() {
    super.initState();
    ctrl.text = '${widget.m.payload['wrong'] ?? ''}';
  }

  @override
  void dispose() {
    ctrl.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    setState(() => busy = true);
    try {
      final a = await ClassApi.answer(widget.m, text: ctrl.text.trim());
      widget.host.gotAnswer(a);
      await Store.addXp(a.score ~/ 20, skill: 'writing');
    } catch (e) {
      if (mounted) toast(context, ClassApi.errorFa(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _reveal() async {
    final right = Store.p.getString('cls_fix_${widget.m.id}') ?? '';
    var r = right;
    if (r.isEmpty) {
      final c = TextEditingController();
      final ok = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: const Text('جمله درست'),
          content: TextField(controller: c, textDirection: TextDirection.ltr),
          actions: [TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('انصراف')), FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('اعلام'))],
        ),
      );
      if (ok != true) return;
      r = c.text.trim();
    }
    try {
      await ClassApi.updatePayload(widget.m.id, {...widget.m.payload, 'closed': true, 'right': r});
    } catch (e) {
      if (mounted) toast(context, ClassApi.errorFa(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.m.payload;
    final mine = widget.host.myAnswer(widget.m.id);
    final closed = p['closed'] == true;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      _taskHeader(context, '🩺', 'کلینیک خطا • Fix the mistake', sub: '${p['hint'] ?? 'جمله را درست کن'}'),
      Row(children: [const Text('❌ '), Expanded(child: En('${p['wrong'] ?? ''}', style: const TextStyle(decoration: TextDecoration.lineThrough)))]),
      if (closed && '${p['right'] ?? ''}'.isNotEmpty) Row(children: [const Text('✅ '), Expanded(child: En('${p['right']}', style: const TextStyle(color: kGood, fontWeight: FontWeight.w800)))]),
      const SizedBox(height: 6),
      if (widget.host.isTeacher)
        Row(children: [
          TextButton(
            onPressed: () async {
              final r = await ClassApi.answers(widget.m.id);
              if (mounted) setState(() => results = r);
            },
            child: Text(results == null ? 'دیدن پاسخ‌ها' : '${results!.length} پاسخ'),
          ),
          const Spacer(),
          if (!closed) FilledButton.tonal(onPressed: _reveal, child: const Text('اعلام جواب')),
        ])
      else if (mine == null && !closed) ...[
        TextField(controller: ctrl, textDirection: TextDirection.ltr, maxLines: 2, minLines: 1, decoration: const InputDecoration(isDense: true)),
        const SizedBox(height: 6),
        FilledButton(onPressed: busy ? null : _send, child: const Text('ثبت اصلاح')),
      ] else if (mine != null)
        Text('اصلاح تو: ${mine.text}\nامتیاز: ${mine.score}٪', textDirection: TextDirection.rtl, style: TextStyle(color: mine.score >= 90 ? kGood : kOrange, fontWeight: FontWeight.w700)),
      if (results != null)
        for (final a in results!) Text('${a.userName}: ${a.score}٪ — ${a.text}', style: const TextStyle(fontSize: 12)),
    ]);
  }
}

// ------------------------------------------------------------------ 5 pronunciation clinic
class _ShadowBody extends StatefulWidget {
  final Msg m;
  final ChatHost host;
  const _ShadowBody(this.m, {required this.host});
  @override
  State<_ShadowBody> createState() => _ShadowBodyState();
}

class _ShadowBodyState extends State<_ShadowBody> {
  bool rec = false;

  String get sentence => '${widget.m.payload['text'] ?? ''}';

  Future<void> _drill() async {
    double? score;
    await push(
      context,
      SpeakDrill(
        title: 'کلینیک تلفظ',
        items: [SpeakItem(sentence, '${widget.m.payload['fa'] ?? 'جمله استاد'}')],
        onComplete: (avg, scores, heard) => score = avg,
      ),
    );
    final s = score;
    if (s == null || !mounted) return;
    final ok = await widget.host.postReply(widget.m, 'text', text: '🎤 ${(s * 100).round()}% — $sentence');
    if (ok && mounted) toast(context, 'نمره تلفظت برای کلاس ثبت شد');
  }

  Future<void> _voice() async {
    if (!rec) {
      final ok = await VoiceNotes.start();
      if (!mounted) return;
      if (!ok) {
        toast(context, 'دسترسی به میکروفون داده نشد');
        return;
      }
      setState(() => rec = true);
      return;
    }
    final b64 = await VoiceNotes.stop();
    if (!mounted) return;
    setState(() => rec = false);
    if (b64 == null) return;
    await widget.host.postReply(widget.m, 'voice', text: '🎤 $sentence', bytes: base64Decode(b64), fileName: 'shadow.m4a');
  }

  @override
  Widget build(BuildContext context) {
    final replies = widget.host.repliesTo(widget.m.id);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      _taskHeader(context, '🎤', 'کلینیک تلفظ • Pronunciation', sub: 'بشنو، تکرار کن، نمره بگیر'),
      Row(children: [
        Expanded(child: TapWordsText(sentence)),
        SpeakButton(sentence, size: 20),
        SpeakButton(sentence, rate: 0.25, size: 20),
      ]),
      if (!widget.host.isTeacher)
        Wrap(spacing: 6, runSpacing: 6, children: [
          FilledButton.icon(onPressed: _drill, icon: const Icon(Icons.record_voice_over_rounded, size: 18), label: const Text('تمرین و نمره')),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(foregroundColor: rec ? kBad : null),
            onPressed: _voice,
            icon: Icon(rec ? Icons.stop_circle_rounded : Icons.mic_rounded, size: 18),
            label: Text(rec ? 'پایان و ارسال صدا' : 'ضبط صدا برای استاد'),
          ),
        ]),
      if (replies.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text('${replies.length} نفر تمرین کرده‌اند', style: TextStyle(color: softText(context), fontSize: 11.5)),
        ),
    ]);
  }
}

// ------------------------------------------------------------------ 6 story chain
class _ChainBody extends StatelessWidget {
  final Msg m;
  final ChatHost host;
  const _ChainBody(this.m, {required this.host});

  Future<void> _add(BuildContext context) async {
    final c = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('جمله بعدی داستان'),
        content: TextField(controller: c, autofocus: true, textDirection: TextDirection.ltr, maxLines: 3, minLines: 1, decoration: const InputDecoration(hintText: 'Then, suddenly…')),
        actions: [TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('انصراف')), FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('افزودن'))],
      ),
    );
    if (ok == true && c.text.trim().isNotEmpty) await host.postReply(m, 'text', text: c.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    final targets = [for (final w in (m.payload['words'] as List?) ?? const []) '$w'.trim()].where((e) => e.isNotEmpty).toList();
    final lines = host.repliesTo(m.id);
    final used = <String>{for (final w in targets) if (lines.any((l) => Vocab.textUses(l.text, w))) w};
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      _taskHeader(context, '🔗', 'زنجیره داستان • Story Chain', sub: 'هر نفر یک جمله؛ واژه‌های هدف را به کار ببر'),
      TapWordsText('${m.payload['start'] ?? m.text}'),
      if (targets.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Wrap(spacing: 4, runSpacing: 4, children: [
            for (final w in targets) Chip(visualDensity: VisualDensity.compact, label: Text(w), avatar: Icon(used.contains(w) ? Icons.check_circle_rounded : Icons.circle_outlined, size: 16, color: used.contains(w) ? kGood : null)),
          ]),
        ),
      if (lines.isNotEmpty) ...[
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: Colors.black.withAlpha(14), borderRadius: BorderRadius.circular(12)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final l in lines)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${l.senderEmoji.isEmpty ? '✍️' : l.senderEmoji} ', style: const TextStyle(fontSize: 13)),
                  Expanded(child: En(l.text, style: const TextStyle(height: 1.5))),
                ]),
              ),
          ]),
        ),
      ],
      const SizedBox(height: 6),
      Row(children: [
        FilledButton.tonalIcon(onPressed: () => _add(context), icon: const Icon(Icons.add_comment_rounded, size: 18), label: const Text('جمله بعدی')),
        const SizedBox(width: 6),
        if (lines.isNotEmpty)
          IconButton(tooltip: 'خواندن کل داستان', onPressed: () => Voice.say([m.payload['start'] ?? '', ...lines.map((e) => e.text)].join(' ')), icon: const Icon(Icons.volume_up_rounded)),
      ]),
    ]);
  }
}

// =====================================================================
//  teacher tool sheet: create the special messages
// =====================================================================
Future<void> openTeacherTools(BuildContext context, Klass k, {required Future<Msg?> Function(String kind, {String text, Map<String, dynamic>? payload}) post, required VoidCallback startLive, required VoidCallback newAssignment}) async {
  final pick = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('ابزارهای ویژه کلاس زبان', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 17)),
          const SizedBox(height: 8),
          for (final t in const [
            ['live', '🔴', 'شروع کلاس زنده', 'تصویر، صدا، تخته هوشمند؛ اعلان در گفتگو'],
            ['assignment', '📝', 'تکلیف / آزمون برای این کلاس', 'همان سامانه تکلیف؛ برای همه اعضا'],
            ['words', '🧱', 'دیوار واژه', 'واژه‌های جلسه با تلفظ و فلش‌کارت'],
            ['poll', '🗳', 'آزمونک زنده', 'چندگزینه‌ای؛ جواب درست تا اعلام نتیجه مخفی'],
            ['ticket', '🎫', 'برگه خروج (Exit Ticket)', 'یک سؤال پایان جلسه برای سنجش فهم'],
            ['dictation', '🎧', 'املای کلاسی', 'جمله پنهان با تلفظ؛ نمره کلمه‌به‌کلمه'],
            ['fix', '🩺', 'کلینیک خطا', 'جمله غلط رایج؛ دانش‌آموزان اصلاح می‌کنند'],
            ['shadow', '🎤', 'کلینیک تلفظ', 'سایه‌خوانی با نمره و ارسال صدا'],
            ['chain', '🔗', 'زنجیره داستان', 'داستان گروهی، جمله‌به‌جمله با واژه‌های هدف'],
          ])
            ListTile(
              leading: Text(t[1], style: const TextStyle(fontSize: 24)),
              title: Text(t[2], style: const TextStyle(fontWeight: FontWeight.w800)),
              subtitle: Text(t[3]),
              onTap: () => Navigator.pop(c, t[0]),
            ),
        ]),
      ),
    ),
  );
  if (pick == null || !context.mounted) return;
  switch (pick) {
    case 'live':
      startLive();
      return;
    case 'assignment':
      newAssignment();
      return;
    case 'words':
      final r3 = await _form(context, 'دیوار واژه', [
        _F('words', 'هر خط: word = معنی', lines: 6, ltr: true, hint: 'reluctant = بی‌میل\nsoar = اوج گرفتن'),
        _F('note', 'توضیح (اختیاری)'),
      ]);
      if (r3 == null) return;
      final words = <Map<String, String>>[];
      for (final l in r3['words']!.split('\n')) {
        final i = l.indexOf('=');
        final en = (i > 0 ? l.substring(0, i) : l).trim();
        final fa = i > 0 ? l.substring(i + 1).trim() : (Vocab.lookup(en) ?? '');
        if (en.isNotEmpty) words.add({'en': en, 'fa': fa});
      }
      if (words.isEmpty) return;
      await post('words', text: r3['note']!, payload: {'words': words});
      return;
    case 'poll':
    case 'ticket':
      final r5 = await _form(context, pick == 'ticket' ? 'برگه خروج' : 'آزمونک زنده', [
        _F('q', 'سؤال', lines: 2),
        _F('o', 'گزینه‌ها (هر خط یک گزینه؛ گزینه درست را با * شروع کن)', lines: 5, ltr: true, hint: '*went\ngoed\ngone'),
      ]);
      if (r5 == null) return;
      var correct = -1;
      final opts = <String>[];
      for (final l in r5['o']!.split('\n')) {
        var t = l.trim();
        if (t.isEmpty) continue;
        if (t.startsWith('*')) {
          correct = opts.length;
          t = t.substring(1).trim();
        }
        opts.add(t);
      }
      if (opts.length < 2 || r5['q']!.trim().isEmpty) {
        if (context.mounted) toast(context, 'سؤال و حداقل دو گزینه لازم است');
        return;
      }
      final sent5 = await post('poll', payload: {'q': r5['q']!.trim(), 'options': opts, if (correct >= 0) 'correct': correct, if (pick == 'ticket') 'ticket': true});
      // the server hides the correct answer from everybody; the teacher's
      // app remembers it for «اعلام نتیجه»
      if (sent5 != null && correct >= 0) Store.p.setInt('cls_key_${sent5.id}', correct);
      return;
    case 'dictation':
      final r6 = await _form(context, 'املای کلاسی', [_F('text', 'جمله انگلیسی (برای دانش‌آموزان پنهان است)', lines: 2, ltr: true)]);
      if (r6 == null || r6['text']!.trim().isEmpty) return;
      await post('dictation', payload: {'text': r6['text']!.trim()});
      return;
    case 'fix':
      final r7 = await _form(context, 'کلینیک خطا', [
        _F('wrong', 'جمله غلط', lines: 2, ltr: true, hint: 'He go to school every day.'),
        _F('right', 'جمله درست (مخفی تا اعلام جواب)', lines: 2, ltr: true, hint: 'He goes to school every day.'),
        _F('hint', 'راهنما (اختیاری)', hint: 'به فعل دقت کن'),
      ]);
      if (r7 == null || r7['wrong']!.trim().isEmpty || r7['right']!.trim().isEmpty) return;
      final sent7 = await post('fix', payload: {'wrong': r7['wrong']!.trim(), 'right': r7['right']!.trim(), if (r7['hint']!.trim().isNotEmpty) 'hint': r7['hint']!.trim()});
      if (sent7 != null) Store.p.setString('cls_fix_${sent7.id}', r7['right']!.trim());
      return;
    case 'shadow':
      final r8 = await _form(context, 'کلینیک تلفظ', [_F('text', 'جمله انگلیسی', lines: 2, ltr: true, hint: 'I thought this thing was worth three thousand.'), _F('fa', 'ترجمه (اختیاری)')]);
      if (r8 == null || r8['text']!.trim().isEmpty) return;
      await post('shadow', payload: {'text': r8['text']!.trim(), if (r8['fa']!.trim().isNotEmpty) 'fa': r8['fa']!.trim()});
      return;
    case 'chain':
      final r9 = await _form(context, 'زنجیره داستان', [
        _F('start', 'شروع داستان', lines: 2, ltr: true, hint: 'It was a dark and stormy night…'),
        _F('words', 'واژه‌های هدف (با کاما جدا کن)', ltr: true, hint: 'reluctant, whisper, sudden'),
      ]);
      if (r9 == null || r9['start']!.trim().isEmpty) return;
      await post('chain', payload: {'start': r9['start']!.trim(), 'words': r9['words']!.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList()});
      return;
  }
}

class _F {
  final String key, label;
  final int lines;
  final bool ltr;
  final String? hint;
  const _F(this.key, this.label, {this.lines = 1, this.ltr = false, this.hint});
}

Future<Map<String, String>?> _form(BuildContext context, String title, List<_F> fields) async {
  final ctrls = {for (final f in fields) f.key: TextEditingController()};
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final f in fields)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: TextField(
                  controller: ctrls[f.key],
                  maxLines: f.lines,
                  minLines: 1,
                  textDirection: f.ltr ? TextDirection.ltr : null,
                  decoration: InputDecoration(labelText: f.label, hintText: f.hint, alignLabelWithHint: true),
                ),
              ),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('انصراف')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('ارسال')),
      ],
    ),
  );
  final out = {for (final e in ctrls.entries) e.key: e.value.text};
  for (final c in ctrls.values) {
    c.dispose();
  }
  return ok == true ? out : null;
}

/// Opens the existing live class (MQTT + WebRTC, unchanged) for a class.
void openLiveClass(BuildContext context, Klass k, {required bool teacher}) {
  final name = Cloud.displayName.isNotEmpty ? Cloud.displayName : (Store.name.isNotEmpty ? Store.name : 'کاربر');
  push(context, ClassRoomPage(room: k.liveRoom, name: name, teacher: teacher, title: 'کلاس زنده: ${k.name}'));
}
