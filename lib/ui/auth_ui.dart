import 'package:flutter/material.dart';
import 'package:pocketbase/pocketbase.dart';
import '../classroom/teacher_ui.dart';
import '../core/cloud.dart';
import '../core/google_native.dart';
import '../core/store.dart';
import 'common.dart';

// =====================================================================
//  Shavix 4.1 / 5.0 – accounts
//   v5: Android uses the native Google account picker; on failure a
//       «روش دیگر» (old browser flow) is offered. Windows unchanged.
//   AuthPage          Google / email+password (sign in & sign up) /
//                     teacher sign-in / «continue without an account»
//   AccountCard       account box in Settings (status, sync now, sign out)
//   openTeacherPanel  teacher button: role is checked on the server
//   ensureTeacher     for teacher-only actions (e.g. watermark mask)
// =====================================================================

final _emailRe = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]{2,}$');

class AuthPage extends StatefulWidget {
  /// Opened from «ورود استاد».
  final bool teacher;

  /// Shown before the app (offers «ادامه بدون حساب»).
  final bool gate;

  /// In teacher mode: open the teacher panel after a successful check.
  final bool openPanel;
  final VoidCallback? onDone;
  const AuthPage({super.key, this.teacher = false, this.gate = false, this.openPanel = true, this.onDone});
  @override
  State<AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends State<AuthPage> {
  late bool teacherMode = widget.teacher;
  bool showEmail = false, signup = false, hide = true, googleWaiting = false;
  /// v5: the native (in-app) Google sign-in failed once → offer «روش دیگر».
  bool nativeFailed = false;
  bool nativeBusy = false;
  String? busy;
  final emailC = TextEditingController(), passC = TextEditingController(), nameC = TextEditingController();

  @override
  void dispose() {
    emailC.dispose();
    passC.dispose();
    nameC.dispose();
    super.dispose();
  }

  Future<void> _run(Future<RecordAuth> Function() login, {bool google = false, bool native = false}) async {
    if (busy != null) return;
    setState(() {
      busy = native ? 'در حال ورود با حساب گوگل…' : (google ? 'در انتظار تأیید گوگل…' : 'در حال ورود…');
      googleWaiting = google && !native;
      nativeBusy = native;
    });
    var loggedIn = false;
    try {
      final a = await login();
      loggedIn = true;
      if (!mounted) return;
      setState(() {
        googleWaiting = false;
        busy = 'در حال بازیابی پیشرفت از حساب…';
      });
      await Cloud.afterLogin(a);
      if (!mounted) return;
      var teacherOk = false;
      if (teacherMode) {
        teacherOk = Cloud.isTeacher;
        if (!teacherOk) toast(context, 'این حساب استاد نیست');
      } else {
        toast(context, Cloud.status.value.startsWith('همگام') ? 'خوش آمدی! پیشرفتت با حساب همگام شد ✨' : 'وارد شدی. ${Cloud.status.value}');
      }
      _finish(teacherOk);
    } on GoogleNativeError catch (e) {
      if (mounted) {
        if (e.canceled) {
          toast(context, e.fa);
        } else {
          setState(() => nativeFailed = true);
          _offerBrowser(e.fa);
        }
      }
    } on CloudError catch (e) {
      if (mounted) {
        if (native && !loggedIn) {
          setState(() => nativeFailed = true);
          _offerBrowser(e.fa);
        } else {
          toast(context, e.fa);
        }
      }
    } catch (e) {
      if (mounted) {
        if (native && !loggedIn) {
          setState(() => nativeFailed = true);
          _offerBrowser(Cloud.errorFa(e));
        } else {
          toast(context, Cloud.errorFa(e));
        }
      }
    } finally {
      if (mounted) {
        setState(() {
          busy = null;
          googleWaiting = false;
          nativeBusy = false;
        });
      }
    }
  }

  /// Google button: Android → in-app account picker; Windows → browser.
  void _google() {
    if (GoogleNative.supported) {
      _run(Cloud.loginGoogleNative, google: true, native: true);
    } else {
      _run(Cloud.loginGoogle, google: true);
    }
  }

  /// «روش دیگر»: the old browser flow (also available after a failure).
  void _googleBrowser() => _run(Cloud.loginGoogle, google: true);

  Future<void> _offerBrowser(String why) async {
    final other = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('ورود با گوگل انجام نشد'),
        content: Text('$why\n\nمی‌توانی با «روش دیگر» (صفحه ورود گوگل در مرورگر) یا با ایمیل و رمز وارد شوی.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('بستن')),
          FilledButton.icon(onPressed: () => Navigator.pop(c, true), icon: const Icon(Icons.open_in_browser_rounded), label: const Text('روش دیگر')),
        ],
      ),
    );
    if (other == true && mounted) _googleBrowser();
  }

  void _finish(bool teacherOk) {
    final nav = Navigator.of(context);
    final panel = teacherOk && widget.openPanel;
    if (widget.gate) {
      widget.onDone?.call();
      if (panel) nav.push(MaterialPageRoute(builder: (_) => const TeacherHome()));
      return;
    }
    if (panel) {
      nav.pushReplacement(MaterialPageRoute(builder: (_) => const TeacherHome()));
    } else {
      nav.pop(teacherOk);
    }
  }

  void _email() {
    final e = emailC.text.trim(), p = passC.text;
    if (!_emailRe.hasMatch(e)) {
      toast(context, 'ایمیل را درست وارد کن.');
      return;
    }
    if (p.length < 8) {
      toast(context, 'رمز باید حداقل ۸ حرف باشد.');
      return;
    }
    _run(() => signup ? Cloud.signUpEmail(e, p, nameC.text.trim().isNotEmpty ? nameC.text.trim() : Store.name) : Cloud.loginEmail(e, p));
  }

  Future<void> _forgot() async {
    final e = emailC.text.trim();
    if (!_emailRe.hasMatch(e)) {
      toast(context, 'اول ایمیلت را در کادر بنویس.');
      return;
    }
    try {
      await Cloud.requestPasswordReset(e);
      if (mounted) toast(context, 'اگر این ایمیل ثبت شده باشد، لینک تغییر رمز برایش فرستاده شد.');
    } on CloudError catch (x) {
      if (mounted) toast(context, x.fa);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: widget.gate ? null : AppBar(title: Text(teacherMode ? 'ورود استاد' : 'حساب کاربری')),
      body: SafeArea(
        child: Stack(children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(22, 24, 22, 24), children: [
                Icon(teacherMode ? Icons.admin_panel_settings_rounded : Icons.account_circle_rounded, size: 76, color: cs.primary),
                const SizedBox(height: 10),
                Text(teacherMode ? 'ورود استاد' : 'به شاوکس خوش آمدی', textAlign: TextAlign.center, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
                const SizedBox(height: 6),
                Text(
                  teacherMode
                      ? 'با حساب استادت (گوگل یا ایمیل) وارد شو. دسترسی پنل فقط برای حساب‌هایی است که روی سرور نقش «استاد» دارند.'
                      : 'با ورود به حساب، همه پیشرفت‌هایت روی سرور نگه داشته می‌شود و با نصب دوباره یا روی دستگاه دیگر برمی‌گردد.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: softText(context), height: 1.7, fontSize: 13),
                ),
                const SizedBox(height: 22),
                FilledButton.icon(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)),
                  onPressed: busy == null ? _google : null,
                  icon: const Text('G', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
                  label: const Text('ورود با حساب گوگل', style: TextStyle(fontWeight: FontWeight.w800)),
                ),
                if (GoogleNative.supported && nativeFailed)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: TextButton.icon(
                      onPressed: busy == null ? _googleBrowser : null,
                      icon: const Icon(Icons.open_in_browser_rounded, size: 18),
                      label: const Text('روش دیگر: ورود با گوگل در مرورگر'),
                    ),
                  ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                  onPressed: busy == null ? () => setState(() => showEmail = !showEmail) : null,
                  icon: const Icon(Icons.alternate_email_rounded),
                  label: const Text('ورود/ثبت‌نام با ایمیل و رمز'),
                ),
                AnimatedSize(
                  duration: const Duration(milliseconds: 250),
                  child: !showEmail
                      ? const SizedBox(width: double.infinity)
                      : Padding(
                          padding: const EdgeInsets.only(top: 14),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                            SegmentedButton<bool>(
                              segments: const [ButtonSegment(value: false, label: Text('ورود')), ButtonSegment(value: true, label: Text('ثبت‌نام'))],
                              selected: {signup},
                              onSelectionChanged: (s) => setState(() => signup = s.first),
                            ),
                            const SizedBox(height: 12),
                            if (signup) ...[
                              TextField(controller: nameC, decoration: const InputDecoration(labelText: 'نام (اختیاری)', prefixIcon: Icon(Icons.person_rounded))),
                              const SizedBox(height: 10),
                            ],
                            TextField(
                              controller: emailC,
                              keyboardType: TextInputType.emailAddress,
                              textDirection: TextDirection.ltr,
                              autofillHints: const [AutofillHints.email],
                              decoration: const InputDecoration(labelText: 'ایمیل', prefixIcon: Icon(Icons.mail_rounded)),
                            ),
                            const SizedBox(height: 10),
                            TextField(
                              controller: passC,
                              obscureText: hide,
                              textDirection: TextDirection.ltr,
                              autofillHints: [signup ? AutofillHints.newPassword : AutofillHints.password],
                              decoration: InputDecoration(
                                labelText: 'رمز (حداقل ۸ حرف)',
                                prefixIcon: const Icon(Icons.lock_rounded),
                                suffixIcon: IconButton(icon: Icon(hide ? Icons.visibility : Icons.visibility_off), onPressed: () => setState(() => hide = !hide)),
                              ),
                              onSubmitted: (_) => _email(),
                            ),
                            const SizedBox(height: 12),
                            FilledButton.tonal(
                              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                              onPressed: busy == null ? _email : null,
                              child: Text(signup ? 'ساخت حساب و ورود' : 'ورود'),
                            ),
                            if (!signup) TextButton(onPressed: busy == null ? _forgot : null, child: const Text('رمز را فراموش کرده‌ام')),
                          ]),
                        ),
                ),
                const SizedBox(height: 14),
                if (!widget.teacher)
                  TextButton.icon(
                    onPressed: busy == null ? () => setState(() => teacherMode = !teacherMode) : null,
                    icon: Icon(teacherMode ? Icons.school_rounded : Icons.admin_panel_settings_rounded),
                    label: Text(teacherMode ? 'ورود دانش‌آموز' : 'ورود استاد'),
                  ),
                if (widget.gate)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: TextButton(
                      onPressed: busy == null
                          ? () async {
                              await Cloud.setSkipped(true);
                              widget.onDone?.call();
                            }
                          : null,
                      child: Text('ادامه بدون حساب', style: TextStyle(color: softText(context), fontSize: 12.5, decoration: TextDecoration.underline)),
                    ),
                  ),
              ]),
            ),
          ),
          if (busy != null)
            Positioned.fill(
              child: ColoredBox(
                color: Colors.black54,
                child: Center(
                  child: Card(
                    margin: const EdgeInsets.all(28),
                    child: Padding(
                      padding: const EdgeInsets.all(22),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        const CircularProgressIndicator(),
                        const SizedBox(height: 16),
                        Text(busy!, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w800)),
                        if (googleWaiting) ...[
                          const SizedBox(height: 8),
                          Text('صفحه ورود گوگل در مرورگر باز شد. بعد از انتخاب حساب، به برنامه برگرد.', textAlign: TextAlign.center, style: TextStyle(color: softText(context), height: 1.7, fontSize: 12.5)),
                          const SizedBox(height: 8),
                          TextButton(onPressed: Cloud.cancelOAuth, child: const Text('انصراف')),
                        ],
                      ]),
                    ),
                  ),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}

/// «ورود استاد» button: the role comes from the server every time.
Future<void> openTeacherPanel(BuildContext context) async {
  if (!Cloud.signedIn) {
    await push(context, const AuthPage(teacher: true));
    return;
  }
  final nav = Navigator.of(context);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const Center(child: Card(child: Padding(padding: EdgeInsets.all(22), child: CircularProgressIndicator()))),
  );
  String? role;
  String? err;
  try {
    role = await Cloud.fetchRole();
  } on CloudError catch (e) {
    err = e.fa;
  } catch (e) {
    err = Cloud.errorFa(e);
  }
  if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
  if (!context.mounted) return;
  if (err != null) {
    toast(context, err);
  } else if (role == 'teacher') {
    nav.push(MaterialPageRoute(builder: (_) => const TeacherHome()));
  } else {
    toast(context, 'این حساب استاد نیست');
  }
}

/// For teacher-only actions outside the panel. Returns true for a teacher.
Future<bool> ensureTeacherAccount(BuildContext context) async {
  if (Cloud.isTeacher) return true;
  if (!Cloud.signedIn) {
    toast(context, 'برای این کار با حساب استاد وارد شو.');
    await push(context, const AuthPage(teacher: true, openPanel: false));
    return Cloud.isTeacher;
  }
  try {
    final r = await Cloud.fetchRole();
    if (r == 'teacher') return true;
    if (context.mounted) toast(context, 'این حساب استاد نیست');
  } on CloudError catch (e) {
    if (context.mounted) toast(context, e.fa);
  }
  return false;
}

/// Account box for the settings page.
class AccountCard extends StatelessWidget {
  const AccountCard({super.key});

  Future<void> _signOut(BuildContext context) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('خروج از حساب'),
        content: const Text('آخرین تغییرات روی سرور ذخیره می‌شود و بعد داده‌های این حساب از روی این دستگاه برداشته می‌شود. با ورود دوباره همه‌چیز برمی‌گردد.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('انصراف')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('خروج')),
        ],
      ),
    );
    if (yes != true || !context.mounted) return;
    final ok = await Cloud.signOut();
    if (ok || !context.mounted) return;
    final force = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('ذخیره روی سرور انجام نشد'),
        content: Text('${Cloud.status.value}\nاگر الان خارج شوی، تغییراتی که هنوز به سرور نرسیده‌اند از این دستگاه پاک می‌شوند.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('بمان و بعداً تلاش کن')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('باز هم خارج شو')),
        ],
      ),
    );
    if (force == true) await Cloud.signOut(force: true);
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: Cloud.state,
      builder: (context, _, __) {
        if (!Cloud.signedIn) {
          return SoftCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.cloud_off_rounded),
                title: Text('بدون حساب'),
                subtitle: Text('پیشرفتت فقط روی همین دستگاه است. با ورود، همه‌چیز روی سرور نگه داشته می‌شود.'),
              ),
              FilledButton.icon(
                onPressed: () => push(context, const AuthPage()),
                icon: const Icon(Icons.login_rounded),
                label: const Text('ورود یا ساخت حساب'),
              ),
            ]),
          );
        }
        return SoftCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.cloud_done_rounded, color: kGood),
              title: Text(Cloud.displayName.isNotEmpty ? Cloud.displayName : 'حساب من'),
              subtitle: Text(Cloud.email, textDirection: TextDirection.ltr, textAlign: TextAlign.right),
              trailing: Cloud.isTeacher ? const Chip(label: Text('استاد')) : null,
            ),
            ValueListenableBuilder<String>(
              valueListenable: Cloud.status,
              builder: (_, s, __) => s.isEmpty ? const SizedBox.shrink() : Text(s, style: TextStyle(color: softText(context), fontSize: 12.5)),
            ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: ValueListenableBuilder<bool>(
                  valueListenable: Cloud.busy,
                  builder: (_, b, __) => OutlinedButton.icon(
                    onPressed: b ? null : () => Cloud.sync(reason: 'manual', force: true),
                    icon: b ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.sync_rounded),
                    label: const Text('همگام‌سازی'),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(foregroundColor: kBad),
                  onPressed: () => _signOut(context),
                  icon: const Icon(Icons.logout_rounded),
                  label: const Text('خروج از حساب'),
                ),
              ),
            ]),
          ]),
        );
      },
    );
  }
}
