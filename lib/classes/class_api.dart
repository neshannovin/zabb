import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:pocketbase/pocketbase.dart';
import '../core/applog.dart';
import '../core/cloud.dart';
import '../core/store.dart';

// =====================================================================
//  Shavix 5.0 – classes on PocketBase (like Telegram groups)
//   collections (server/pb_migrations): classes, class_members,
//   class_messages, class_reactions, class_answers
//   + routes (server/pb_hooks): /api/shavix/user-search,
//     /api/shavix/class-by-handle/{handle}
//  Every permission is checked on the server; the app only hides
//  buttons that would be refused anyway. E-mails are never requested.
// =====================================================================

String _s(dynamic v, [String d = '']) => v is String ? v : (v == null ? d : '$v');
bool _b(dynamic v) => v == true;
int _i(dynamic v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;
DateTime _date(dynamic v) => DateTime.tryParse(_s(v))?.toLocal() ?? DateTime.now();
Map<String, dynamic> _map(dynamic v) {
  if (v is Map) return Map<String, dynamic>.from(v);
  if (v is String && v.isNotEmpty) {
    try {
      final d = jsonDecode(v);
      if (d is Map) return Map<String, dynamic>.from(d);
    } catch (_) {}
  }
  return <String, dynamic>{};
}

/// First expanded record of [field] (PocketBase returns a map or a list).
Map<String, dynamic>? _expand(Map<String, dynamic> j, String field) {
  final e = j['expand'];
  if (e is! Map) return null;
  final v = e[field];
  if (v is Map) return Map<String, dynamic>.from(v);
  if (v is List && v.isNotEmpty && v.first is Map) return Map<String, dynamic>.from(v.first as Map);
  return null;
}

class ClassError implements Exception {
  final String fa;
  ClassError(this.fa);
  @override
  String toString() => fa;
}

// ------------------------------------------------------------------ models
class Klass {
  final String id, name, handle, teacherId, teacherName, description, level;
  final bool discoverable, acceptRequests, allowChat, allowFiles, englishOnly;
  const Klass({
    required this.id,
    required this.name,
    required this.handle,
    required this.teacherId,
    this.teacherName = '',
    this.description = '',
    this.level = '',
    this.discoverable = false,
    this.acceptRequests = true,
    this.allowChat = true,
    this.allowFiles = true,
    this.englishOnly = false,
  });

  factory Klass.fromJson(Map<String, dynamic> j) => Klass(
        id: _s(j['id']),
        name: _s(j['name']),
        handle: _s(j['handle']),
        teacherId: _s(j['teacher']),
        teacherName: _s(j['teacher_name']),
        description: _s(j['description']),
        level: _s(j['level']),
        discoverable: _b(j['discoverable']),
        acceptRequests: j.containsKey('accept_requests') ? _b(j['accept_requests']) : true,
        allowChat: _b(j['allow_chat']),
        allowFiles: _b(j['allow_files']),
        englishOnly: _b(j['english_only']),
      );

  bool get mine => teacherId.isNotEmpty && teacherId == ClassApi.me;

  /// Room of the existing live-class system (MQTT + WebRTC) for this class.
  String get liveRoom => 'cls-${handle.replaceAll('_', '-')}';
}

class Member {
  final String id, classId, userId, status, name, username, emoji, note;
  final bool muted;
  final Klass? klass;
  const Member({
    required this.id,
    required this.classId,
    required this.userId,
    required this.status,
    this.name = '',
    this.username = '',
    this.emoji = '',
    this.note = '',
    this.muted = false,
    this.klass,
  });

  factory Member.fromJson(Map<String, dynamic> j) {
    final k = _expand(j, 'classroom');
    return Member(
      id: _s(j['id']),
      classId: _s(j['classroom']),
      userId: _s(j['user']),
      status: _s(j['status']),
      name: _s(j['name']),
      username: _s(j['username']),
      emoji: _s(j['emoji']),
      note: _s(j['note']),
      muted: _b(j['muted']),
      klass: k == null ? null : Klass.fromJson(k),
    );
  }

  String get display => name.isNotEmpty ? name : (username.isNotEmpty ? '@$username' : 'دانش‌آموز');
}

class Msg {
  final String id, classId, collectionId, senderId, senderName, senderRole, senderEmoji, kind, text, file, fileName, replyTo;
  final int fileSize;
  final Map<String, dynamic> payload;
  final bool pinned;
  final DateTime created;
  const Msg({
    required this.id,
    required this.classId,
    required this.collectionId,
    required this.senderId,
    required this.senderName,
    required this.senderRole,
    required this.senderEmoji,
    required this.kind,
    required this.text,
    required this.file,
    required this.fileName,
    required this.fileSize,
    required this.payload,
    required this.pinned,
    required this.replyTo,
    required this.created,
  });

  factory Msg.fromJson(Map<String, dynamic> j) => Msg(
        id: _s(j['id']),
        classId: _s(j['classroom']),
        collectionId: _s(j['collectionId']),
        senderId: _s(j['sender']),
        senderName: _s(j['sender_name'], 'کاربر'),
        senderRole: _s(j['sender_role'], 'student'),
        senderEmoji: _s(j['sender_emoji']),
        kind: _s(j['kind'], 'text'),
        text: _s(j['text']),
        file: _s(j['file']),
        fileName: _s(j['file_name']),
        fileSize: _i(j['file_size']),
        payload: _map(j['payload']),
        pinned: _b(j['pinned']),
        replyTo: _s(j['reply_to']),
        created: _date(j['created']),
      );

  bool get mine => senderId == ClassApi.me;
  bool get fromTeacher => senderRole == 'teacher';
  bool get hasFile => file.isNotEmpty;
}

class Reaction {
  final String id, messageId, userId, emoji;
  const Reaction(this.id, this.messageId, this.userId, this.emoji);
  factory Reaction.fromJson(Map<String, dynamic> j) => Reaction(_s(j['id']), _s(j['message']), _s(j['user']), _s(j['emoji']));
}

class Answer {
  final String id, messageId, userId, userName, text;
  final int choice, score;
  final DateTime created;
  const Answer(this.id, this.messageId, this.userId, this.userName, this.text, this.choice, this.score, this.created);
  factory Answer.fromJson(Map<String, dynamic> j) =>
      Answer(_s(j['id']), _s(j['message']), _s(j['user']), _s(j['user_name']), _s(j['text']), _i(j['choice']), _i(j['score']), _date(j['created']));
}

class UserHit {
  final String id, name, username, role;
  const UserHit(this.id, this.name, this.username, this.role);
  String get display => name.isNotEmpty ? name : '@$username';
}

// ------------------------------------------------------------------ api
class ClassApi {
  static PocketBase get pb => Cloud.pb;
  static String get me => Cloud.ready ? Cloud.userId : '';
  static bool get ready => Cloud.signedIn;

  static const reactionEmojis = ['👍', '❤️', '😂', '😮', '👏', '🔥', '🎉', '🤔'];
  static const maxUpload = 50 * 1024 * 1024;

  /// Bumped when my classes / memberships change (lists listen to it).
  static final ValueNotifier<int> changed = ValueNotifier<int>(0);

  /// Pending invitations (for the badge on the classes tile).
  static final ValueNotifier<int> invites = ValueNotifier<int>(0);

  static String errorFa(Object e) {
    if (e is ClassError) return e.fa;
    if (e is TimeoutException) return 'سرور در زمان مقرر پاسخ نداد. اینترنت را بررسی کن.';
    if (e is ClientException) {
      final msg = _s(e.response['message']);
      if (msg.contains('muted')) return 'استاد تو را در این کلاس بی‌صدا کرده است.';
      if (msg.contains('closed the chat')) return 'استاد گفتگوی کلاس را بسته است.';
      if (msg.contains('does not allow files')) return 'استاد ارسال فایل را در این کلاس بسته است.';
      if (msg.contains('English only')) return 'این کلاس «فقط انگلیسی» است؛ پیامت را انگلیسی بنویس. English only! 🇬🇧';
      if (msg.contains('Only the teacher')) return 'این کار فقط برای استاد است.';
      if (msg.contains('not a member')) return 'عضو این کلاس نیستی.';
      if (msg.contains('does not accept requests')) return 'این کلاس فعلاً درخواست عضویت نمی‌پذیرد.';
      if (msg.contains('question is closed')) return 'مهلت پاسخ به این سؤال تمام شده است.';
      if (msg.contains('Only teachers')) return 'این کار فقط با حساب استاد ممکن است.';
      final data = e.response['data'];
      if (e.statusCode == 400 && data is Map) {
        if (data['handle'] is Map) {
          final code = _s((data['handle'] as Map)['code']);
          if (code.contains('unique')) return 'این شناسه قبلاً گرفته شده؛ شناسه دیگری انتخاب کن.';
          return 'شناسه باید با حرف انگلیسی شروع شود و فقط حروف کوچک انگلیسی، عدد و _ داشته باشد (۴ تا ۲۴ حرف).';
        }
        if (data['username'] is Map) {
          final code = _s((data['username'] as Map)['code']);
          if (code.contains('unique')) return 'این نام کاربری قبلاً گرفته شده است.';
          return 'نام کاربری فقط حروف کوچک انگلیسی، عدد و _ (۳ تا ۲۴ حرف).';
        }
        if (data['user'] is Map || data['classroom'] is Map) return 'این عضویت قبلاً ثبت شده است.';
        if (data['file'] is Map) return 'فایل پذیرفته نشد (حداکثر ۵۰ مگابایت).';
      }
      if (e.statusCode == 404) return 'پیدا نشد (شاید سرور هنوز به‌روز نشده یا دسترسی نداری).';
      if (e.statusCode == 403) return 'اجازه این کار را نداری.';
    }
    return Cloud.errorFa(e);
  }

  static Future<T> _guard<T>(Future<T> Function() f) async {
    if (!ready) throw ClassError('برای کلاس‌ها اول وارد حساب شو.');
    try {
      return await f().timeout(const Duration(seconds: 30));
    } on ClassError {
      rethrow;
    } catch (e) {
      AppLog.w('classes: $e');
      throw ClassError(errorFa(e));
    }
  }

  static RecordService get _classes => pb.collection('classes');
  static RecordService get _members => pb.collection('class_members');
  static RecordService get _messages => pb.collection('class_messages');
  static RecordService get _reactions => pb.collection('class_reactions');
  static RecordService get _answers => pb.collection('class_answers');

  // ---------------------------------------------------------------- profile
  static String get myUsername {
    final r = Cloud.ready ? pb.authStore.record : null;
    if (r == null) return '';
    return _s(r.toJson()['username']);
  }

  static String get myName => Cloud.displayName;

  /// Display name + unique username (what teachers search for; the e-mail
  /// is never shown to anybody).
  static Future<void> setProfile({required String name, required String username}) => _guard(() async {
        final v = username.trim().toLowerCase().replaceAll('@', '');
        if (!RegExp(r'^[a-z0-9_]{3,24}$').hasMatch(v)) throw ClassError('نام کاربری فقط حروف کوچک انگلیسی، عدد و _ (۳ تا ۲۴ حرف).');
        final n = name.trim();
        if (n.length < 2) throw ClassError('نام نمایشی را بنویس (حداقل ۲ حرف).');
        final r = await _users().update(me, body: {'username': v, 'name': n.length > 80 ? n.substring(0, 80) : n});
        pb.authStore.save(pb.authStore.token, r);
        Cloud.state.value++;
        changed.value++;
      });

  static RecordService _users() => pb.collection('users');

  // ---------------------------------------------------------------- classes
  static Future<List<Klass>> teaching() => _guard(() async {
        final l = await _classes.getFullList(filter: pb.filter('teacher = {:me}', {'me': me}), sort: '-created');
        return [for (final r in l) Klass.fromJson(r.toJson())];
      });

  /// All my memberships (invited / requested / active / banned) with the class.
  static Future<List<Member>> memberships() => _guard(() async {
        final l = await _members.getFullList(filter: pb.filter('user = {:me}', {'me': me}), expand: 'classroom', sort: '-updated');
        final out = [for (final r in l) Member.fromJson(r.toJson())];
        invites.value = out.where((m) => m.status == 'invited').length;
        return out;
      });

  static Future<Klass> getClass(String id) => _guard(() async => Klass.fromJson((await _classes.getOne(id)).toJson()));

  static Future<Klass> createClass({required String name, required String handle, String description = '', String level = '', bool discoverable = true}) =>
      _guard(() async {
        final r = await _classes.create(body: {
          'name': name.trim(),
          'handle': handle.trim().toLowerCase(),
          'teacher': me,
          'description': description.trim(),
          'level': level,
          'discoverable': discoverable,
          'accept_requests': true,
          'allow_chat': true,
          'allow_files': true,
          'english_only': false,
        });
        changed.value++;
        return Klass.fromJson(r.toJson());
      });

  static Future<Klass> updateClass(String id, Map<String, dynamic> body) => _guard(() async {
        final r = await _classes.update(id, body: body);
        changed.value++;
        return Klass.fromJson(r.toJson());
      });

  static Future<void> deleteClass(String id) => _guard(() async {
        await _classes.delete(id);
        changed.value++;
      });

  /// Discoverable classes by name / short id + an exact short-id match
  /// (also for hidden classes).
  static Future<List<Klass>> search(String q) => _guard(() async {
        final t = q.trim().replaceAll('@', '');
        if (t.length < 2) return <Klass>[];
        final found = <String, Klass>{};
        final h = t.toLowerCase();
        if (RegExp(r'^[a-z][a-z0-9_]{3,23}$').hasMatch(h)) {
          try {
            final res = await pb.send('/api/shavix/class-by-handle/$h');
            if (res is Map) {
              final k = Klass.fromJson({...Map<String, dynamic>.from(res), 'teacher': ''});
              found[k.id] = k;
            }
          } catch (_) {}
        }
        final l = await _classes.getList(
          page: 1,
          perPage: 20,
          filter: pb.filter('discoverable = true && (name ~ {:q} || handle ~ {:q})', {'q': t}),
          sort: 'name',
          skipTotal: true,
        );
        for (final r in l.items) {
          final k = Klass.fromJson(r.toJson());
          found[k.id] = k;
        }
        return found.values.toList();
      });

  static Future<void> requestJoin(Klass k, {String note = ''}) => _guard(() async {
        await _members.create(body: {
          'classroom': k.id,
          'user': me,
          'status': 'requested',
          'note': note.trim().length > 300 ? note.trim().substring(0, 300) : note.trim(),
          'emoji': Store.avatar,
        });
        changed.value++;
      });

  // ---------------------------------------------------------------- members
  static Future<List<Member>> members(String classId) => _guard(() async {
        final l = await _members.getFullList(filter: pb.filter('classroom = {:c}', {'c': classId}), sort: 'name');
        return [for (final r in l) Member.fromJson(r.toJson())];
      });

  static Future<List<UserHit>> searchUsers(String q) => _guard(() async {
        final res = await pb.send('/api/shavix/user-search', query: {'q': q.trim()});
        final items = res is Map ? res['items'] : null;
        if (items is! List) return <UserHit>[];
        return [
          for (final it in items)
            if (it is Map) UserHit(_s(it['id']), _s(it['name']), _s(it['username']), _s(it['role'], 'student')),
        ];
      });

  static Future<void> invite(String classId, String userId) => _guard(() async {
        await _members.create(body: {'classroom': classId, 'user': userId, 'status': 'invited'});
      });

  static Future<void> setMember(String memberId, Map<String, dynamic> body) => _guard(() async {
        await _members.update(memberId, body: body);
        changed.value++;
      });

  static Future<void> removeMember(String memberId) => _guard(() async {
        await _members.delete(memberId);
        changed.value++;
      });

  static Future<void> acceptInvite(Member m) => setMember(m.id, {'status': 'active', 'emoji': Store.avatar});

  // ---------------------------------------------------------------- messages
  static Future<List<Msg>> messages(String classId, {DateTime? before, int count = 40}) => _guard(() async {
        final f = before == null
            ? pb.filter('classroom = {:c}', {'c': classId})
            : pb.filter('classroom = {:c} && created < {:t}', {'c': classId, 't': before.toUtc().toIso8601String().replaceFirst('T', ' ')});
        final l = await _messages.getList(page: 1, perPage: count, filter: f, sort: '-created', skipTotal: true);
        return [for (final r in l.items) Msg.fromJson(r.toJson())];
      });

  static Future<List<Msg>> pinned(String classId) => _guard(() async {
        final l = await _messages.getList(page: 1, perPage: 20, filter: pb.filter('classroom = {:c} && pinned = true', {'c': classId}), sort: '-created', skipTotal: true);
        return [for (final r in l.items) Msg.fromJson(r.toJson())];
      });

  static Future<List<Msg>> byKind(String classId, String kind) => _guard(() async {
        final l = await _messages.getList(page: 1, perPage: 100, filter: pb.filter('classroom = {:c} && kind = {:k}', {'c': classId, 'k': kind}), sort: '-created', skipTotal: true);
        return [for (final r in l.items) Msg.fromJson(r.toJson())];
      });

  static Future<List<Msg>> replies(String messageId) => _guard(() async {
        final l = await _messages.getList(page: 1, perPage: 200, filter: pb.filter('reply_to = {:m}', {'m': messageId}), sort: 'created', skipTotal: true);
        return [for (final r in l.items) Msg.fromJson(r.toJson())];
      });

  /// Unread messages since [since] (0 when the request fails).
  static Future<int> unread(String classId, DateTime since) async {
    if (!ready) return 0;
    try {
      final l = await _messages
          .getList(page: 1, perPage: 1, filter: pb.filter('classroom = {:c} && created > {:t} && sender != {:me}', {'c': classId, 't': since.toUtc().toIso8601String().replaceFirst('T', ' '), 'me': me}))
          .timeout(const Duration(seconds: 12));
      return l.totalItems;
    } catch (_) {
      return 0;
    }
  }

  static Future<Msg> send(
    String classId,
    String kind, {
    String text = '',
    Map<String, dynamic>? payload,
    String? replyTo,
    List<int>? bytes,
    String? fileName,
  }) =>
      _guard(() async {
        if (bytes != null && bytes.length > maxUpload) throw ClassError('حجم فایل بیشتر از ۵۰ مگابایت است.');
        final body = <String, dynamic>{
          'classroom': classId,
          'sender': me,
          'kind': kind,
          'sender_emoji': Store.avatar,
          if (text.isNotEmpty) 'text': text.length > 4000 ? text.substring(0, 4000) : text,
          if (payload != null) 'payload': payload,
          if (replyTo != null && replyTo.isNotEmpty) 'reply_to': replyTo,
          if (bytes != null) 'file_name': fileName ?? 'file',
          if (bytes != null) 'file_size': bytes.length,
        };
        final files = <http.MultipartFile>[
          if (bytes != null) http.MultipartFile.fromBytes('file', bytes, filename: _safeName(fileName ?? 'file')),
        ];
        // multipart: json values must be strings
        if (files.isNotEmpty && payload != null) body['payload'] = jsonEncode(payload);
        final r = await _messages.create(body: body, files: files);
        return Msg.fromJson(r.toJson());
      });

  static String _safeName(String n) {
    final s = n.replaceAll(RegExp(r'[^A-Za-z0-9._\-]'), '_');
    return s.isEmpty ? 'file' : (s.length > 80 ? s.substring(s.length - 80) : s);
  }

  static Future<void> deleteMessage(String id) => _guard(() async => _messages.delete(id));

  static Future<void> setPinned(String id, bool v) => _guard(() async {
        await _messages.update(id, body: {'pinned': v});
      });

  static Future<void> updatePayload(String id, Map<String, dynamic> payload) => _guard(() async {
        await _messages.update(id, body: {'payload': payload});
      });

  // ---------------------------------------------------------------- realtime
  /// Live updates for one class (messages + reactions). Returns a function
  /// that stops them. Falls back silently (the page also polls).
  static Future<Future<void> Function()> subscribe(
    String classId, {
    required void Function(String action, Msg m) onMessage,
    required void Function(String action, Reaction r) onReaction,
  }) async {
    final stops = <Future<void> Function()>[];
    try {
      final f = pb.filter('classroom = {:c}', {'c': classId});
      stops.add(await _messages.subscribe('*', (e) {
        final r = e.record;
        if (r == null) return;
        onMessage(e.action, Msg.fromJson(r.toJson()));
      }, filter: f));
      stops.add(await _reactions.subscribe('*', (e) {
        final r = e.record;
        if (r == null) return;
        onReaction(e.action, Reaction.fromJson(r.toJson()));
      }, filter: f));
    } catch (e) {
      AppLog.w('classes realtime: $e');
    }
    return () async {
      for (final s in stops) {
        try {
          await s();
        } catch (_) {}
      }
    };
  }

  // ---------------------------------------------------------------- reactions
  static Future<List<Reaction>> reactions(String classId, DateTime since) => _guard(() async {
        final l = await _reactions.getList(
          page: 1,
          perPage: 500,
          filter: pb.filter('classroom = {:c} && created >= {:t}', {'c': classId, 't': since.toUtc().subtract(const Duration(days: 1)).toIso8601String().replaceFirst('T', ' ')}),
          skipTotal: true,
        );
        return [for (final r in l.items) Reaction.fromJson(r.toJson())];
      });

  static Future<void> react(Msg m, String emoji, List<Reaction> current) => _guard(() async {
        Reaction? mine;
        for (final r in current) {
          if (r.messageId == m.id && r.userId == me && r.emoji == emoji) mine = r;
        }
        if (mine != null) {
          await _reactions.delete(mine.id);
        } else {
          await _reactions.create(body: {'message': m.id, 'classroom': m.classId, 'user': me, 'emoji': emoji});
        }
      });

  // ---------------------------------------------------------------- answers
  static Future<Answer> answer(Msg m, {int choice = -1, String text = ''}) => _guard(() async {
        final r = await _answers.create(body: {'message': m.id, 'classroom': m.classId, 'user': me, 'choice': choice, 'text': text});
        return Answer.fromJson(r.toJson());
      });

  /// Teacher: all answers of a question. Student: only the own one.
  static Future<List<Answer>> answers(String messageId) => _guard(() async {
        final l = await _answers.getFullList(filter: pb.filter('message = {:m}', {'m': messageId}), sort: 'created');
        return [for (final r in l) Answer.fromJson(r.toJson())];
      });

  static Future<Map<String, Answer>> myAnswers(String classId) async {
    if (!ready) return {};
    try {
      final l = await _answers.getFullList(filter: pb.filter('classroom = {:c} && user = {:me}', {'c': classId, 'me': me})).timeout(const Duration(seconds: 15));
      return {for (final r in l) _s(r.toJson()['message']): Answer.fromJson(r.toJson())};
    } catch (_) {
      return {};
    }
  }

  // ---------------------------------------------------------------- files
  static String? _fileToken;
  static int _fileTokenAt = 0;

  static Future<String> _token() async {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_fileToken != null && now - _fileTokenAt < 100000) return _fileToken!;
    final res = await pb.send('/api/files/token', method: 'POST');
    _fileToken = res is Map ? _s(res['token']) : '';
    _fileTokenAt = now;
    return _fileToken!;
  }

  /// URL of a protected class file (short-lived token).
  static Future<String> fileUrl(Msg m, {String thumb = ''}) async {
    final t = await _token();
    final base = Cloud.baseUrl;
    final q = <String>['token=${Uri.encodeQueryComponent(t)}', if (thumb.isNotEmpty) 'thumb=$thumb'];
    return '$base/api/files/${m.collectionId}/${m.id}/${Uri.encodeComponent(m.file)}?${q.join('&')}';
  }

  static final Map<String, Uint8List> _bytesCache = {};
  static int _cacheSize = 0;

  /// Downloads (and caches in memory, ~40 MB) a class file.
  static Future<Uint8List> fileBytes(Msg m, {String thumb = ''}) async {
    final key = '${m.id}/$thumb';
    final c = _bytesCache[key];
    if (c != null) return c;
    final url = await fileUrl(m, thumb: thumb);
    final res = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 90));
    if (res.statusCode != 200) throw ClassError('دریافت فایل ممکن نشد (${res.statusCode}).');
    final b = res.bodyBytes;
    if (_cacheSize + b.length > 40 * 1024 * 1024) {
      _bytesCache.clear();
      _cacheSize = 0;
    }
    _bytesCache[key] = b;
    _cacheSize += b.length;
    return b;
  }

  // ---------------------------------------------------------------- local
  static DateTime lastSeen(String classId) {
    final ms = Store.p.getInt('cls_seen_$classId') ?? 0;
    return ms == 0 ? DateTime.now().subtract(const Duration(days: 3650)) : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  static void markSeen(String classId) => Store.p.setInt('cls_seen_$classId', DateTime.now().millisecondsSinceEpoch);

  /// Suggest a short id from a (maybe Persian) class name.
  static String suggestHandle(String name) {
    var s = name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_').replaceAll(RegExp(r'_+'), '_');
    s = s.replaceAll(RegExp(r'^_+|_+$'), '');
    if (s.isEmpty || !RegExp(r'^[a-z]').hasMatch(s)) s = 'class_$s';
    final r = Random();
    s = '${s.length > 16 ? s.substring(0, 16) : s}_${100 + r.nextInt(900)}';
    return s.replaceAll(RegExp(r'_+'), '_');
  }
}
