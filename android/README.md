# TunerGrid — Android TV

A native Android TV client for a self-hosted **Dispatcharr** IPTV server. This is
the Kotlin/Jetpack Compose port of the tvOS app in this repo (`../Apps/TVApp`),
re-implementing the same API contract, EPG guide, and libVLC-based playback.

## What's here (Core MVP)

- **Onboarding / auth** — server URL + username/password, JWT with 401→refresh→re-auth.
- **EPG guide** — channel rail + horizontally-scrolling program grid with a focused-program
  detail pane, D-pad focus, and a "now" indicator.
- **Playback** — full-screen **libVLC** player; D-pad up/down change channel (wrapping),
  Back returns to the guide.

Deferred (see `../CLAUDE`/plan): disk snapshot cache, logo disk cache, proactive
JWT pre-refresh, background→foreground refresh, row-windowing, time-anchored vertical focus.

## Toolchain (one-time setup)

This module was authored without a local Android toolchain, so before the first
build you need:

1. **Android Studio** (Ladybug / 2024.2+) — bundles the Android SDK and a compatible JDK (17/21).
   Java 25 on this machine is **too new** for the Android Gradle Plugin; use Studio's bundled JBR
   or install a JDK 17.
2. **Android SDK** with **API 35** (compileSdk) and build-tools. Studio installs these on first sync.
3. The Gradle **wrapper jar** is not checked in (it's a binary). Generate it once:
   - Open `android/` in Android Studio and let it sync (it provisions Gradle automatically), **or**
   - with a local Gradle 8.11+: `cd android && gradle wrapper`

Create `android/local.properties` (Studio does this automatically) pointing at the SDK:

```
sdk.dir=/Users/<you>/Library/Android/sdk
```

## Build & test

```bash
cd android
./gradlew :app:assembleDebug          # build the APK
./gradlew :app:testDebugUnitTest      # data + domain unit tests
```

## Run on Android TV

1. Create an **Android TV / Google TV emulator** (AVD) with API 26+ (Tools ▸ Device Manager ▸
   TV category), or connect a physical Android TV / Nvidia Shield (`adb connect <ip>`).
2. Install & launch:

```bash
./gradlew :app:installDebug
adb shell monkey -p io.paratek.tunergrid -c android.intent.category.LEANBACK_LAUNCHER 1
```

3. Drive with the emulator D-pad (arrow keys + Enter; Esc = Back), or `adb shell input keyevent`
   (`DPAD_UP` 19, `DPAD_DOWN` 20, `DPAD_CENTER` 23, `BACK` 4).

## End-to-end smoke test (needs a Dispatcharr server)

Sign in with a server URL + credentials, then verify: guide loads → D-pad navigates and the
detail pane updates → selecting a channel plays the live TS stream → up/down changes channels →
Back returns to the guide. Cleartext (http) servers are allowed
(`usesCleartextTraffic=true`); channel logos load with the Bearer token.

## Layout

```
app/src/main/java/io/paratek/tunergrid/
  data/model/       Channel, EpgProgram, EpgData, custom serializers
  data/remote/      DispatcharrClient (OkHttp), envelope decoder, errors
  data/auth/        TokenStore (EncryptedSharedPreferences), AuthManager
  domain/           EpgSchedule (slots/gaps), GuideSnapshot builder
  ui/onboarding/    OnboardingScreen
  ui/guide/         GuideScreen, GuideViewModel, channel visuals
  ui/player/        PlayerOverlay, VlcPlayerController (libVLC)
  ui/theme/         TvTheme (tokens ported from TVStyle.swift)
```
