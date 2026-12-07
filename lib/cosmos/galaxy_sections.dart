import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import '../classes/classes_ui.dart';
import '../core/store.dart';
import '../data/content.dart';
import '../data/grammar_data.dart';
import '../data/roleplay_data.dart';
import '../data/vocab.dart';
import '../series/series_data.dart';
import '../series/series_ui.dart';
import '../ui/accent.dart';
import '../ui/achievements.dart';
import '../ui/games.dart';
import '../ui/grammar.dart';
import '../ui/labs_v3.dart';
import '../ui/listening.dart';
import '../ui/mailbox.dart';
import '../ui/pages.dart';
import '../ui/placement.dart';
import '../ui/reading.dart';
import '../ui/roleplay_ui.dart';
import '../ui/tprs.dart';
import '../ui/vocab_ui.dart';
import '../ui/writing.dart';
import 'cosmos_data.dart';

// =====================================================================
//  Shavix 5 – every section of the app is a real celestial body
//   The galaxy map (galaxy_map.dart) places these in one living solar
//   system + deep sky. The real astronomy of each body (facts, wonders,
//   English words) stays in BodyPage and is linked from the map.
//   World units: the Sun is at (0, 0); deep-sky objects use a smaller
//   parallax factor so they feel far away.
// =====================================================================

class GalaxySection {
  final String id, fa, en, desc, bodyId;
  final IconData icon;

  /// Position in world units (Sun = 0,0).
  final Offset pos;

  /// World radius of the body on the map.
  final double radius;

  /// 1 = moves with the camera, < 1 = far away (deep sky).
  final double parallax;

  /// Planet orbit drawn around the Sun (0 = none).
  final double orbit;
  final double Function() progress;
  final String Function() label;
  final Widget Function() page;
  const GalaxySection({
    required this.id,
    required this.fa,
    required this.en,
    required this.desc,
    required this.bodyId,
    required this.icon,
    required this.pos,
    required this.radius,
    required this.progress,
    required this.label,
    required this.page,
    this.parallax = 1,
    this.orbit = 0,
  });

  Body get body => Cosmos.body(bodyId);
}

double _r(num a, num b) => b <= 0 ? 0 : (a / b).clamp(0.0, 1.0).toDouble();
String _fa(num n) => Cosmos.faInt(n);

Offset _orbit(double r, double deg) => Offset(cos(deg * pi / 180) * r, sin(deg * pi / 180) * r * 0.62);

int _mainWords() {
  var n = 0;
  for (final b in Vocab.mainBookIds) {
    n += Vocab.books[b].length;
  }
  return max(1, n);
}

int _prefix(String p) => Store.p.getKeys().where((k) => k.startsWith(p)).length;

int _capsules() {
  try {
    return (jsonDecode(Store.p.getString('fluency_caps') ?? '[]') as List).length;
  } catch (_) {
    return 0;
  }
}

class GalaxySections {
  static final List<GalaxySection> all = [
    GalaxySection(
      id: 'achievements',
      fa: 'افتخارات',
      en: 'Achievements',
      desc: 'قلب کهکشان تو: نشان‌ها، رکورد روزهای پیاپی و رتبه‌بندی کلاس.',
      bodyId: 'sun',
      icon: Icons.emoji_events_rounded,
      pos: Offset.zero,
      radius: 96,
      progress: () {
        final b = allBadges();
        return _r(b.where((x) => x.unlocked).length, b.length);
      },
      label: () {
        final b = allBadges();
        return '${_fa(b.where((x) => x.unlocked).length)} از ${_fa(b.length)} نشان';
      },
      page: () => const AchievementsPage(),
    ),
    GalaxySection(
      id: 'writing',
      fa: 'نوشتن',
      en: 'Writing',
      desc: 'تیر، پیک تیزپای خدایان؛ این‌جا جمله می‌سازی، ترجمه می‌کنی و تله‌های فینگلیش را می‌شناسی.',
      bodyId: 'mercury',
      icon: Icons.edit_rounded,
      pos: _orbit(240, 205),
      orbit: 240,
      radius: 22,
      progress: () => _r(Store.skillXp('writing'), 600),
      label: () => '${_fa(Store.skillXp('writing'))} XP نوشتن',
      page: () => const WritingHub(),
    ),
    GalaxySection(
      id: 'accent',
      fa: 'دکتر لهجه',
      en: 'Accent Doctor',
      desc: 'زهره، درخشان‌ترین سیاره‌ی آسمان؛ صداهای سخت انگلیسی (W/V، TH، تکیه) را این‌جا درمان کن.',
      bodyId: 'venus',
      icon: Icons.healing_rounded,
      pos: _orbit(345, 318),
      orbit: 345,
      radius: 34,
      progress: () => _r(Store.skillXp('speaking'), 800),
      label: () => '${_fa(Store.skillXp('speaking'))} XP گفتاری',
      page: () => const AccentHub(),
    ),
    GalaxySection(
      id: 'vocab',
      fa: 'واژگان',
      en: 'Vocabulary',
      desc: 'زمین، خانه‌ی واژه‌ها؛ شش کتاب، لغات تصویری با کلیپ واقعی، جعبه‌ی لایتنر و مرور روزانه.',
      bodyId: 'earth',
      icon: Icons.style_rounded,
      pos: _orbit(470, 28),
      orbit: 470,
      radius: 40,
      progress: () => _r(Store.learnedCount, _mainWords()),
      label: () => '${_fa(Store.learnedCount)} واژه یاد گرفته‌ای',
      page: () => const VocabHome(),
    ),
    GalaxySection(
      id: 'tprs',
      fa: 'داستان TPRS',
      en: 'TPRS Stories',
      desc: 'ماه، همدم قصه‌های شب؛ با داستان و پرسش‌های چرخشی، زبان را طبیعی بشنو و بازگو کن.',
      bodyId: 'moon',
      icon: Icons.auto_stories_rounded,
      pos: _orbit(470, 28) + const Offset(86, -62),
      radius: 15,
      progress: () => _r(Store.doneCount('tprs_'), Content.stories.length),
      label: () => '${_fa(Store.doneCount('tprs_'))} از ${_fa(Content.stories.length)} داستان',
      page: () => const TprsHub(),
    ),
    GalaxySection(
      id: 'roleplay',
      fa: 'نقش‌آفرینی',
      en: 'Role-play',
      desc: 'مریخ، سیاره‌ی ماجراجویی؛ در فرودگاه، رستوران، مصاحبه‌ی کاری و ده‌ها موقعیت واقعی نقش بازی کن.',
      bodyId: 'mars',
      icon: Icons.theater_comedy_rounded,
      pos: _orbit(610, 140),
      orbit: 610,
      radius: 30,
      progress: () => _r(_prefix('rp3_best_'), kRoleplays.length),
      label: () => '${_fa(_prefix('rp3_best_'))} از ${_fa(kRoleplays.length)} موقعیت',
      page: () => const RoleplayHub(),
    ),
    GalaxySection(
      id: 'grammar',
      fa: 'گرامر',
      en: 'Grammar',
      desc: 'مشتری، غول منظومه؛ ساختار زبان را با مقایسه‌ی فارسی، مثال شنیدنی و آزمونک بساز.',
      bodyId: 'jupiter',
      icon: Icons.account_tree_rounded,
      pos: _orbit(790, 248),
      orbit: 790,
      radius: 70,
      progress: () => _r(Store.doneCount('gram_'), kGrammar.length),
      label: () => '${_fa(Store.doneCount('gram_'))} از ${_fa(kGrammar.length)} درس',
      page: () => const GrammarHub(),
    ),
    GalaxySection(
      id: 'games',
      fa: 'بازی‌ها',
      en: 'Games',
      desc: 'آیو، آتشفشانی‌ترین جای منظومه؛ رگبار ۶۰ ثانیه، حدس کلمه و باران کلمات.',
      bodyId: 'io',
      icon: Icons.sports_esports_rounded,
      pos: _orbit(790, 248) + const Offset(-118, 74),
      radius: 14,
      progress: () => _r(Store.skillXp('games'), 500),
      label: () => '${_fa(Store.skillXp('games'))} XP بازی',
      page: () => const GamesHub(),
    ),
    GalaxySection(
      id: 'reading',
      fa: 'خواندن',
      en: 'Reading',
      desc: 'اروپا، قمری با اقیانوس پنهان زیر یخ؛ مثل متن، معنی زیر سطح است. داستان تعاملی و تندخوانی.',
      bodyId: 'europa',
      icon: Icons.menu_book_rounded,
      pos: _orbit(790, 248) + const Offset(112, 58),
      radius: 14,
      progress: () => _r(Store.doneCount('read_'), Content.stories.length),
      label: () => '${_fa(Store.doneCount('read_'))} داستان خوانده‌ای',
      page: () => const ReadingHub(),
    ),
    GalaxySection(
      id: 'cinema',
      fa: 'سینما',
      en: 'Cinema',
      desc: 'زحل با حلقه‌هایی مثل حلقه‌ی فیلم؛ سریال و فیلم واقعی با زیرنویس دوزبانه، دوبله، آزمون و نشان.',
      bodyId: 'saturn',
      icon: Icons.movie_filter_rounded,
      pos: _orbit(985, 62),
      orbit: 985,
      radius: 50,
      progress: () => _r(TvProgress.totalBadges(), 200),
      label: () => '${_fa(TvProgress.totalBadges())} نشان سینما • ${_fa(TvProgress.completedClips())} صحنه کامل',
      page: () => const SeriesHub(standalone: true),
    ),
    GalaxySection(
      id: 'mailbox',
      fa: 'تکالیف',
      en: 'Homework',
      desc: 'تیتان، تنها قمر با جوّ غلیظ؛ تکالیف، آزمون‌ها، پیام صوتی و بازخورد استاد این‌جا می‌رسد.',
      bodyId: 'titan',
      icon: Icons.mark_email_unread_rounded,
      pos: _orbit(985, 62) + const Offset(-128, 70),
      radius: 15,
      progress: () {
        final n = Store.inbox.length;
        return n == 0 ? 0 : _r(n - Store.pendingCount, n);
      },
      label: () => Store.pendingCount > 0 ? '${_fa(Store.pendingCount)} تکلیف منتظر توست' : 'همه تکالیف انجام شده',
      page: () => const MailboxPage(),
    ),
    GalaxySection(
      id: 'capsule',
      fa: 'کپسول زمان',
      en: 'Fluency Capsule',
      desc: 'اورانوس، سیاره‌ای که به پهلو می‌چرخد؛ هر روز ۶۰ ثانیه حرف بزن و رشد روانی‌ات را در زمان ببین.',
      bodyId: 'uranus',
      icon: Icons.hourglass_bottom_rounded,
      pos: _orbit(1160, 178),
      orbit: 1160,
      radius: 36,
      progress: () => _r(_capsules(), 30),
      label: () => '${_fa(_capsules())} کپسول ضبط شده',
      page: () => const FluencyCapsulePage(),
    ),
    GalaxySection(
      id: 'listening',
      fa: 'شنیدن',
      en: 'Listening',
      desc: 'نپتون، آبیِ ژرف و دوردست؛ گوشت را با دیکته، اعداد، نردبان سرعت و جای خالی تیز کن.',
      bodyId: 'neptune',
      icon: Icons.headphones_rounded,
      pos: _orbit(1330, 300),
      orbit: 1330,
      radius: 34,
      progress: () => _r(Store.skillXp('listening'), 600),
      label: () => '${_fa(Store.skillXp('listening'))} XP شنیداری',
      page: () => const ListeningHub(),
    ),
    GalaxySection(
      id: 'debate',
      fa: 'میدان مناظره',
      en: 'Debate Arena',
      desc: 'پلوتو، کوچک اما سرسخت؛ با حریف بحث کن و داور استدلالت را بسنجد.',
      bodyId: 'pluto',
      icon: Icons.forum_rounded,
      pos: _orbit(1480, 112),
      orbit: 1480,
      radius: 13,
      progress: () => _r(_prefix('deb_'), 8),
      label: () => '${_fa(_prefix('deb_'))} مناظره',
      page: () => const DebateArenaPage(),
    ),
    // ------------------------------------------------ deep sky (far away)
    GalaxySection(
      id: 'classes',
      fa: 'کلاس‌ها',
      en: 'Classes',
      desc: 'سحابی شکارچی، زایشگاه ستاره‌ها؛ کلاس‌های تو مثل گروه تلگرام: گفتگو، تمرین، تکلیف و کلاس زنده.',
      bodyId: 'orion',
      icon: Icons.groups_rounded,
      pos: const Offset(-1500, -980),
      radius: 210,
      parallax: 0.62,
      progress: () => _r(Store.count('homework'), 20),
      label: () => '${_fa(Store.count('homework'))} تکلیف تحویل داده‌ای',
      page: () => const ClassesHome(),
    ),
    GalaxySection(
      id: 'speaking',
      fa: 'گفتن',
      en: 'Speaking',
      desc: 'شعرای یمانی، درخشان‌ترین ستاره‌ی شب؛ سایه‌خوانی، مصاحبه و زبان‌پیچ با نمره‌ی تلفظ.',
      bodyId: 'sirius',
      icon: Icons.mic_rounded,
      pos: const Offset(-1650, 640),
      radius: 60,
      parallax: 0.7,
      progress: () => _r(Store.skillXp('speaking'), 600),
      label: () => '${_fa(Store.skillXp('speaking'))} XP گفتاری',
      page: () => const SpeakingHub(),
    ),
    GalaxySection(
      id: 'placement',
      fa: 'تعیین سطح',
      en: 'Placement',
      desc: 'ستاره‌ی قطبی، راهنمای مسافران؛ با آزمون ۸ دقیقه‌ای جای دقیق خودت را پیدا کن.',
      bodyId: 'polaris',
      icon: Icons.explore_rounded,
      pos: const Offset(-120, -1380),
      radius: 50,
      parallax: 0.7,
      progress: () => Store.placed ? 1.0 : 0.0,
      label: () => Store.placed ? 'سطح تو: ${Store.levelName(Store.level)}' : 'هنوز انجام نشده',
      page: () => const PlacementTest(),
    ),
    GalaxySection(
      id: 'memory',
      fa: 'کهکشان حافظه',
      en: 'Memory Galaxy',
      desc: 'آندرومدا، نزدیک‌ترین کهکشان بزرگ؛ هر واژه یک ستاره است و ستاره‌های قرمز منتظر مرورند.',
      bodyId: 'andromeda',
      icon: Icons.blur_on_rounded,
      pos: const Offset(1700, -1040),
      radius: 240,
      parallax: 0.55,
      progress: () => _r(Store.masteredCount, 300),
      label: () => '${_fa(Store.masteredCount)} واژه‌ی مسلط',
      page: () => const MemoryGalaxyPage(),
    ),
    GalaxySection(
      id: 'review',
      fa: 'مرور امروز',
      en: 'Daily Review',
      desc: 'کمان A*، سیاهچاله‌ی قلب کهکشان؛ واژه‌هایی که به سمت فراموشی کشیده می‌شوند را نجات بده.',
      bodyId: 'sgra',
      icon: Icons.replay_rounded,
      pos: const Offset(1640, 1040),
      radius: 90,
      parallax: 0.6,
      progress: () {
        final due = Store.dueIds().where((e) => Vocab.byId.containsKey(e)).length;
        final learned = max(1, Store.learnedCount);
        return Store.learnedCount == 0 ? 0 : (1 - due / learned).clamp(0.0, 1.0);
      },
      label: () {
        final due = Store.dueIds().where((e) => Vocab.byId.containsKey(e)).length;
        return due == 0 ? 'امروز مروری نمانده' : '${_fa(due)} کارت منتظر مرور';
      },
      page: () {
        final ids = Store.dueIds().where((e) => Vocab.byId.containsKey(e)).take(60);
        final words = ids.map((e) => Vocab.byId[e]!).toList();
        if (words.isEmpty) return const VocabHome();
        return FlashcardsPage(title: 'مرور امروز', words: words);
      },
    ),
  ];

  static GalaxySection? byId(String id) {
    for (final s in all) {
      if (s.id == id) return s;
    }
    return null;
  }

  /// Section that lives on [bodyId] (for the astronomy page).
  static GalaxySection? onBody(String bodyId) {
    for (final s in all) {
      if (s.bodyId == bodyId) return s;
    }
    return null;
  }

  /// Average progress of all sections (0..1).
  static double overall() {
    var t = 0.0;
    for (final s in all) {
      try {
        t += s.progress();
      } catch (_) {}
    }
    return t / all.length;
  }
}
