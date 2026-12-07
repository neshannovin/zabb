#!/usr/bin/env python3
"""Shavix 5.0 – stable Android release signing in GitHub Actions.

Reads four GitHub Secrets from the environment:
  KEYSTORE_BASE64   the .jks keystore, base64 encoded (one line)
  KEYSTORE_PASSWORD store password
  KEY_ALIAS         key alias (e.g. shavix)
  KEY_PASSWORD      key password

All four present  -> android/app/shavix-release.jks + android/key.properties
                     are written and android/app/build.gradle(.kts) is patched
                     so that `flutter build apk --release` uses this key
                     (same SHA-1 on every build -> Google sign-in keeps working).
Any one missing   -> nothing is changed: the build uses the debug key
                     (a new one on every CI machine, so the SHA-1 changes).

The secrets are never printed. Only the (public) SHA-1 fingerprint is.
Writes SIGNING=release|debug to $GITHUB_ENV.
"""
import base64
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ANDROID = os.path.join(ROOT, "android")
APP = os.path.join(ANDROID, "app")


def env_out(k, v):
    path = os.environ.get("GITHUB_ENV")
    if path:
        with open(path, "a", encoding="utf-8") as f:
            f.write(f"{k}={v}\n")


def warn(msg):
    print(f"::warning::{msg}")


KTS_BLOCK = '''
    // ---- Shavix: stable release signing (ci/android_signing.py) ----
    signingConfigs {
        create("shavixRelease") {
            val shxProps = java.util.Properties()
            val shxFile = rootProject.file("key.properties")
            if (shxFile.exists()) java.io.FileInputStream(shxFile).use { shxProps.load(it) }
            storeFile = file(shxProps.getProperty("storeFile") ?: "shavix-release.jks")
            storePassword = shxProps.getProperty("storePassword")
            keyAlias = shxProps.getProperty("keyAlias")
            keyPassword = shxProps.getProperty("keyPassword")
        }
    }
'''

GROOVY_BLOCK = '''
    // ---- Shavix: stable release signing (ci/android_signing.py) ----
    signingConfigs {
        shavixRelease {
            def shxProps = new Properties()
            def shxFile = rootProject.file('key.properties')
            if (shxFile.exists()) { shxFile.withInputStream { shxProps.load(it) } }
            storeFile file(shxProps['storeFile'] ?: 'shavix-release.jks')
            storePassword shxProps['storePassword']
            keyAlias shxProps['keyAlias']
            keyPassword shxProps['keyPassword']
        }
    }
'''


def patch_gradle():
    kts = os.path.join(APP, "build.gradle.kts")
    groovy = os.path.join(APP, "build.gradle")
    path = kts if os.path.exists(kts) else groovy
    if not os.path.exists(path):
        warn("android/app/build.gradle(.kts) not found – using debug signing")
        return False
    src = open(path, encoding="utf-8").read()
    if "shavixRelease" in src:
        return True
    is_kts = path.endswith(".kts")
    m = re.search(r"^android\s*\{\s*$", src, flags=re.M)
    if not m:
        warn("no 'android {' block found – using debug signing")
        return False
    src = src[: m.end()] + (KTS_BLOCK if is_kts else GROOVY_BLOCK) + src[m.end():]
    if is_kts:
        src, n = re.subn(r'signingConfig\s*=\s*signingConfigs\.getByName\("debug"\)', 'signingConfig = signingConfigs.getByName("shavixRelease")', src)
        if n == 0:
            # no signingConfig line in release {} – add one
            src, n = re.subn(r"(release\s*\{)", r'\1\n            signingConfig = signingConfigs.getByName("shavixRelease")', src, count=1)
    else:
        src, n = re.subn(r"signingConfig\s+signingConfigs\.debug", "signingConfig signingConfigs.shavixRelease", src)
        if n == 0:
            src, n = re.subn(r"(release\s*\{)", r"\1\n            signingConfig signingConfigs.shavixRelease", src, count=1)
    if n == 0:
        warn("could not set the release signingConfig – using debug signing")
        return False
    open(path, "w", encoding="utf-8").write(src)
    print(f"patched {os.path.relpath(path, ROOT)}")
    return True


def fingerprint(jks, store_pass, alias):
    try:
        out = subprocess.run(
            ["keytool", "-list", "-v", "-keystore", jks, "-alias", alias, "-storepass:env", "SHX_STOREPASS"],
            env={**os.environ, "SHX_STOREPASS": store_pass},
            capture_output=True,
            text=True,
            timeout=60,
        ).stdout
        for line in out.splitlines():
            if "SHA1:" in line or "SHA-1:" in line or "SHA256:" in line:
                print("   ", line.strip())
    except Exception as e:  # keytool is optional here
        print(f"(could not print the fingerprint: {e})")


def main():
    b64 = os.environ.get("KEYSTORE_BASE64", "").strip()
    store_pass = os.environ.get("KEYSTORE_PASSWORD", "")
    alias = os.environ.get("KEY_ALIAS", "").strip()
    key_pass = os.environ.get("KEY_PASSWORD", "")
    if not (b64 and store_pass and alias and key_pass):
        warn("Signing secrets are not set (KEYSTORE_BASE64, KEYSTORE_PASSWORD, KEY_ALIAS, KEY_PASSWORD) – "
             "the APK is signed with a temporary debug key. Native Google sign-in needs the stable key.")
        env_out("SIGNING", "debug")
        return 0
    try:
        data = base64.b64decode(re.sub(r"\s+", "", b64), validate=False)
    except Exception:
        warn("KEYSTORE_BASE64 is not valid base64 – using debug signing")
        env_out("SIGNING", "debug")
        return 0
    if len(data) < 100:
        warn("KEYSTORE_BASE64 looks empty – using debug signing")
        env_out("SIGNING", "debug")
        return 0
    os.makedirs(APP, exist_ok=True)
    jks = os.path.join(APP, "shavix-release.jks")
    with open(jks, "wb") as f:
        f.write(data)
    with open(os.path.join(ANDROID, "key.properties"), "w", encoding="utf-8") as f:
        # java .properties: escape backslashes; values are never printed
        def esc(v):
            return v.replace("\\", "\\\\").replace("\n", "")
        f.write(f"storePassword={esc(store_pass)}\nkeyPassword={esc(key_pass)}\nkeyAlias={esc(alias)}\nstoreFile=shavix-release.jks\n")
    if not patch_gradle():
        env_out("SIGNING", "debug")
        return 0
    print("Release signing configured. Certificate fingerprints (public, put the SHA-1 in Google Cloud):")
    fingerprint(jks, store_pass, alias)
    env_out("SIGNING", "release")
    return 0


if __name__ == "__main__":
    sys.exit(main())
