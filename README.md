English | [简体中文](README.zh-CN.md)

# CipherShield (密盾)

CipherShield is an offline, local-only encrypted vault for Android. Photos, videos and
files are encrypted on import and stay on the device; browsing, playback and export run
through in-memory streaming decryption, so plaintext never touches disk. There is no
account, no cloud and no telemetry — the only network socket is a `127.0.0.1` loopback
used to feed decrypted media to the player.

The UI is Flutter, the crypto core is Rust (CBOX/CBBX formats, AES-256-GCM, Argon2id),
and the Kotlin layer binds keys to the Android Keystore and verifies APK integrity.

Current snapshot version: **3.1.0+35** (see [CHANGELOG.md](CHANGELOG.md)).

---

## Contents

- [Key features](#key-features)
- [Architecture](#architecture)
- [Privacy commitments](#privacy-commitments)
- [Security boundaries (honest notes)](#security-boundaries-honest-notes)
- [Data safety and disclaimer (read first)](#data-safety-and-disclaimer-read-first)
- [Building](#building)
- [Documentation](#documentation)
- [License](#license)

---

## Key features

**Vault and encryption**

- Two unlock paths: master password and recovery key; Argon2id key derivation
  (default 256 MiB profile), AES-256-GCM streaming encryption.
- Hardware binding: an Android Keystore secret takes part in password-slot derivation,
  so after a device change / uninstall / data wipe the vault needs the recovery key.
- CBBX v1 full-vault backup and restore, plus an offline Windows recovery tool
  (`rust/cbx_recover`, single self-contained binary, no network access).
- Secure deletion, delete password (crypto-shredding on trigger), duress password
  (fake empty vault), and a three-tier unlock-failure policy (delay / lock / destroy).
- Auto-lock (delayed on backgrounding, immediate, or one tap from the quick-settings
  tile), intruder log, biometrics only as a second confirmation after unlock.

**Library and browsing**

- Timeline grouping (year → day), tiled grid, pinch to change column count, adjustable
  corner radius / spacing / thumbnail quality.
- Filter capsules (recent, favorites, large files, inbox, unsorted, …) and smart albums
  (last 30 days, screenshots, camera, downloads). Capsules are customizable: long-press
  to edit — hide or reorder the presets, and build custom capsules from combined filter
  conditions ([docs/18](docs/18-分类胶囊自定义设计.md)).
- Multi-select: long-press to enter, drag to select a run, auto-scroll at the grid edge;
  favorites, inbox, move to album, delete.
- Thumbnails decrypt asynchronously with an in-memory LRU, concurrent-request dedup and
  real video frames; one tap to blur previews.
- Album management (cover / sort / rename / per-album dedup), including moving videos
  into albums — the video player shows the current album state and offers a move action.
- Recycle bin with a configurable retention period, storage analysis, and duplicate
  detection for exact and similar images. One-tap clear keeps one item per group
  (earliest for exact duplicates, highest resolution for similar images) and moves the
  rest to the recycle bin ([docs/19](docs/19-查重一键清除设计.md)).

**Viewing and playback**

- Image viewer: double-tap zoom, pinch 1–5x, two-finger rotation snapping to 90°,
  edge-relay paging, swipe up for info, swipe down to close, filmstrip.
- Video player: single/double-tap gestures, brightness and volume on the left/right half
  of the screen, fullscreen scrubbing, long-press speed-up, fine-grained dragging
  (slow while held).
- Picture-in-picture, background playback (foreground service), notification media
  controls, loudness enhancement, remembered position, auto-play next, intro/outro skip.
- Plays alongside other audio apps without stealing audio focus
  ([docs/11](docs/11-视频音频混播与后台策略.md)).
- Built-in PDF rendering (scrollable/zoomable pages, ciphertext in memory only).

**Import / export / system integration**

- SAF streaming import (single file, multi-select, folder tree), system share receiver,
  direct camera capture.
- Export can strip EXIF; selective encrypted export is supported.
- Disguise shell: 300+ built-in disguise icons with 10 quick-switch aliases (generic
  artwork, one tap to switch the launcher icon and label).
- Permission center, security score, dark-mode schedule, custom app/lock-screen
  backgrounds, liquid-glass UI with a unified set of transitions.
- Interface in Simplified Chinese and English: pick the language on first launch
  in the setup wizard, or any time in Settings → Appearance (follow system also
  available).

---

## Architecture

```mermaid
flowchart LR
    A[Flutter UI<br/>pages / overlays / gestures / design system] --> B[Dart services<br/>state / orchestration / index views]
    B -->|Dart FFI opaque handles| C[Rust cbx_core<br/>CBOX/CBBX · AES-256-GCM<br/>Argon2id · streaming crypto<br/>127.0.0.1 loopback streaming]
    B -->|MethodChannel| D[Kotlin native layer<br/>Android Keystore hardware binding<br/>APK integrity verification<br/>FLAG_SECURE / peek-proof mask<br/>disguise alias switching]
```

- **Flutter UI**: everything the user sees. Viewer, settings and album pages are
  overlays; going back keeps scroll position, filters and multi-select state.
- **Dart FFI ↔ Rust `cbx_core`**: Dart only holds opaque session handles (`u64`) and
  never sees master or object key plaintext. Keys are generated, used and zeroized on
  the Rust side. Video/PDF playback and thumbnails decrypt through memory streams.
- **Rust loopback streaming**: video decryption playback runs a server bound to a
  random port on `127.0.0.1` with a per-session 128-bit path token. Plaintext bytes
  stay inside the loopback interface — they never cross the Dart heap and never hit disk.
- **Kotlin native layer**: Android Keystore secrets, APK integrity verification
  (RSA-3072 manifest pinning plus release signing certificate pinning), `FLAG_SECURE`
  screenshot prevention and peek-proof masking, disguise activity-alias switching,
  media foreground service.

Byte-level specs of the data formats (CBOX objects, CBBX backups, `vault.meta`, index)
are in [docs/03-格式规格（M0实现版）.md](docs/03-格式规格（M0实现版）.md).

---

## Privacy commitments

- **Fully offline**: no INTERNET capability is declared and no external request is ever
  made. The only socket in the app is the loopback decryption server on `127.0.0.1`,
  which feeds decrypted bytes to the player; data never leaves the device.
- **No telemetry**: no usage data, crash reports or device information is collected or
  uploaded; no analytics SDK, no third-party ads.
- **Excluded from system backup**: `allowBackup=false`, with cloud backup and device
  transfer disabled (`dataExtractionRules`), so vault data cannot leave the device
  through the backup channel.
- **Sanitized logs**: file names, notes, paths and user input are never logged; only
  entry ids and byte counts are.

---

## Security boundaries (honest notes)

The design goal is simple: **with the device offline and in someone else's hands, the
data stays encrypted without the password**. The boundaries below matter as much as the
features:

1. **No defence against root, Frida, or memory forensics on an unlocked session.** If
   the device is rooted and the attacker can dump process memory or hook the running
   app after you have typed your password, no on-device encryption scheme helps; this
   is a shared boundary of every local encryption app.
2. **Integrity verification detects tampering, not repackaging.** The APK integrity
   manifest (RSA-3072 plus signing certificate pinning) notices modified or downgraded
   builds. An attacker who recompiles from source and signs with their own key gets
   "a different app", which this mechanism cannot identify.
3. **Hardware binding has a migration cost.** After a device change, uninstall, data
   wipe, or loss of the Keystore key, the master password no longer unlocks the vault;
   the **recovery key** is required to reset and rebuild the binding. **Losing the
   recovery key means the data is unrecoverable** — write it down offline when the
   vault is created.
4. **CBBX backups can be cracked offline.** A backup file is protected only by the
   master password (or recovery key) that existed when it was created, with no device
   hardware involved — so anyone holding the file can attack it offline. **Use a strong
   master password** (built-in policy: ≥12 characters, weak-password blacklist,
   obvious-pattern rejection, optional 20-character random generator).
5. **Self-destruct and crypto-shredding are opt-in advanced features.** Both are
   irreversible; a misread or a mistyped trigger means permanent data loss, which is
   why they are explicit opt-ins. The default unlock-failure policy is "lock" (recover
   with the recovery key, no destruction) and can be changed.
6. **A weak-password blacklist does not mean unguessable.** Passing the policy is not
   the same as resistance to guessing; the real cost of an offline attack is set by the
   Argon2id parameters and the password entropy together.

The full threat model (in scope / out of scope) is in [SECURITY.md](SECURITY.md).

---

## Data safety and disclaimer (read first)

> **This app is not responsible for your data itself.** Confidentiality,
> integrity, availability and recoverability are your own responsibility;
> always back up your encrypted files (`.cbbx`) *and* your recovery key —
> both are required.

Full terms: [docs/22-数据丢失风险与免责声明.md](docs/22-数据丢失风险与免责声明.md)
(risk panorama · unrecoverable scenarios · data-loss cases · disclaimer ·
backup requirements). Key points:

- **Local-only, no backdoor, no key escrow**: the developer never touches,
  reads, or recovers your data. Forgetting the master password *and* losing
  the recovery key means the data is permanently unreadable — by anyone,
  including the developer.
- **Irreversible destruction mechanisms are built in**: delete password,
  fail-policy "lock and destroy", tamper/rollback self-destruction, permanent
  deletion, recycle-bin expiry (30 days by default) — all permanent.
- **Hardware-bound master key (vault v2)**: after a device change, reinstall,
  or data wipe the master password stops working; the recovery key (shown
  only once at creation, stored nowhere) is the only way back.
- **Your own backups are the only lifeline**: export `.cbbx` regularly
  (3-2-1 rule: 3 copies, 2 media, 1 off-site), keep the recovery key offline
  and separate from backups, and re-back up after upgrades.
- **Security boundary**: no protection against root / Frida / IME sniffing /
  screenshots at runtime; "permanent deletion" does not promise physical
  unrecoverability on flash storage; backups can be attacked offline —
  strength comes from a strong master password (≥12 characters).

**Using this app means you have read and accepted the full risk disclosure
and disclaimer.**

---

## Building

**Requirements**

| Component | Version / notes |
|---|---|
| Flutter | 3.50.x (Dart ^3.14.2, see `app/pubspec.yaml`) |
| Rust | 1.94+ (`rust/cbx_core`, `rust/cbx_recover`) |
| Android SDK / NDK | SDK + NDK; cross-compiling `libcbx_core.so` needs `rustup target add aarch64-linux-android armv7-linux-androideabi x86_64-linux-android` |
| JDK | 17 |
| Python 3 | needs `pycryptodome` (integrity manifest generation/verification) |
| apksigner | from Android SDK build-tools (release gate checks the signature) |

**Quick start (debug build and tests)**

```bash
# Flutter tests (real FFI tests need the host-side Rust library; build it first)
cd app
flutter pub get
cd ..
cargo build --release --manifest-path rust/cbx_core/Cargo.toml
cd app
flutter test           # use CBX_CORE_LIB if the library is not in the default place

# Rust core tests
cd ../rust/cbx_core
cargo test

# Cross-compile the Android core (writes app/android/app/src/main/jniLibs/; required before building an APK)
cd ../..
bash tools/build-rust-android.sh

# Debug build (no release signing, no integrity manifest)
bash tools/build-apk.sh
```

Test suite: 819 Flutter tests, 141 `cbx_core` tests (plus 1 ignored benchmark) and
13 `cbx_recover` tests.

**Release builds (strict flow)**

Release builds go through one path only:

```bash
bash tools/build-apk.sh --release
```

which runs the closed loop in `tools/build-release-apk.sh` (build → generate the
integrity manifest from the APK → rebuild → verify → gate). Never deliver a package
produced by a bare `flutter build apk --release`: it does not refresh the bundled
`assets/integrity.json`, and a stale manifest makes an existing install look tampered
with on the next cold start, which triggers vault destruction (data unrecoverable).
Full flow, key management, versioning rules and gate details are in
[CONTRIBUTING.md](CONTRIBUTING.md).

The offline Windows backup recovery tool (`rust/cbx_recover`) is documented in
[rust/cbx_recover/README.md](rust/cbx_recover/README.md).

---

## Documentation

[docs/README.md](docs/README.md) indexes all design documents: feature baseline,
implementation plan, format specification, security hardening, UI motion design, media
playback policy, filter capsule customization and duplicate cleanup.

---

## License

Released under **GPL-3.0-or-later** (GNU General Public License v3.0 or any later
version); see [LICENSE](LICENSE). Third-party dependencies and bundled binaries are
listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md); the in-app
"Settings → About → Open source licenses" screen shows all dependency licenses through
Flutter's `LicenseRegistry`.

- Contributing: [CONTRIBUTING.md](CONTRIBUTING.md)
- Code of conduct: [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md)
- Vulnerability reports: [SECURITY.md](SECURITY.md)
- Changelog: [CHANGELOG.md](CHANGELOG.md)
