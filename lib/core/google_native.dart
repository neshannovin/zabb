import 'dart:io' show Platform;
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'applog.dart';

// =====================================================================
//  Shavix 5.0 – native Google sign-in (Android only)
//   google_sign_in 7 → Android Credential Manager: the account picker
//   is shown inside the app (no browser, no realtime connection).
//   The Google ID token is sent to POST /api/shavix/google-native
//   (pb_hooks), which checks it with Google's tokeninfo endpoint and
//   returns a normal PocketBase session.
//   Windows keeps the browser flow (Cloud.loginGoogle).
//   The Web Client ID is public (not a secret).
// =====================================================================

class GoogleNativeError implements Exception {
  final String fa;
  final bool canceled;
  final bool config;
  GoogleNativeError(this.fa, {this.canceled = false, this.config = false});
  @override
  String toString() => fa;
}

class GoogleNative {
  static const webClientId = '572264697200-lg5frf8nvtrb031vhkrb9hr1r4lb1179.apps.googleusercontent.com';

  static Future<void>? _init;

  /// Native sign-in is used only on Android.
  static bool get supported => !kIsWeb && Platform.isAndroid;

  static Future<void> _ensure() => _init ??= GoogleSignIn.instance.initialize(serverClientId: webClientId);

  /// Shows the in-app account picker and returns a Google ID token.
  static Future<String> idToken() async {
    if (!supported) throw GoogleNativeError('ورود بومی گوگل فقط در اندروید است.');
    try {
      await _ensure();
    } catch (e) {
      _init = null;
      AppLog.w('google init: $e');
      throw GoogleNativeError('سرویس ورود گوگل روی این گوشی آماده نشد.', config: true);
    }
    try {
      final acc = await GoogleSignIn.instance.authenticate();
      final t = acc.authentication.idToken;
      if (t == null || t.isEmpty) throw GoogleNativeError('گوگل توکن ورود را برنگرداند.', config: true);
      return t;
    } on GoogleNativeError {
      rethrow;
    } on GoogleSignInException catch (e) {
      final code = e.code.name;
      AppLog.w('google sign-in: $code ${e.description ?? ''}');
      if (code == 'canceled' || code == 'interrupted') {
        throw GoogleNativeError('ورود با گوگل لغو شد.', canceled: true);
      }
      if (code == 'clientConfigurationError' || code == 'providerConfigurationError') {
        throw GoogleNativeError('تنظیمات ورود گوگل برای این نسخه کامل نیست (SHA-1 / Android client).', config: true);
      }
      if (code == 'uiUnavailable') throw GoogleNativeError('پنجره انتخاب حساب گوگل باز نشد.');
      throw GoogleNativeError('ورود با گوگل انجام نشد.');
    } catch (e) {
      AppLog.w('google sign-in: $e');
      final s = '$e'.toLowerCase();
      if (s.contains('cancel')) throw GoogleNativeError('ورود با گوگل لغو شد.', canceled: true);
      throw GoogleNativeError('ورود با گوگل انجام نشد.');
    }
  }

  /// Forget the chosen account (so the picker shows again next time).
  static Future<void> signOut() async {
    if (!supported) return;
    try {
      await _ensure();
      await GoogleSignIn.instance.signOut();
    } catch (_) {}
  }
}
