# Working on Chitragupta

Flutter app for Android and Windows. No backend: the user's vault folder is the only store.

```
flutter analyze && flutter test      # what CI runs
flutter build apk --release          # needs Android SDK platform 37
```

## Rules

- **The vault is the user's.** `Vault` re-reads a note before each change and rewrites only what changed. Unknown frontmatter, sections and JSON entries must survive. Writes are atomic; deleting moves to `.trash`.
- **Other apps read these files.** Do not rename a frontmatter key, a heading or a folder. New data goes in a new key or file.
- **CI minutes.** `check.yml` never builds an app. Builds happen only in `release.yml`, on a version tag or by hand.
- **Never commit** keys, API tokens or real notes. Fixtures are invented.
- Import `package:material_ui/material_ui.dart`, not `flutter/material.dart`.

## Layout

- `lib/core`: plain Dart. The file format (`note`, `frontmatter`, `habit`, `tasks`) and the rules (`threads`, `filter`, `links`, `repeat`, `meeting`, `sticky`, `suggest`, `reminder_plan`).
- `lib/data`: `Vault` touches files, `Store` is the one `ChangeNotifier` the screens read, through `AppScope` (`context.store`).
- `native/speech`: a Rust library that decodes a recording and writes it down with TinyASR; `speech.dart` calls it over FFI. Without it the app still runs, offering only Sarvam. `native/android.sh` builds it for Android; for Windows, run `cargo build --release` in its folder before `flutter build`. The language files are fixed to one commit by checksum: change both together. After changing dependencies, bring `LICENSES.txt` up to date.
- `lib/services`: Sarvam, the clipper, audio, notifications, settings, `updater` (GitHub releases), and `native.dart`, which talks to `MainActivity.kt` and `flutter_window.cpp` over `chitragupta/native`.
- `android/.../RecordingService.kt` and its neighbours: the widget and the Quick Settings tile. Kotlin only records, into the app's own folder. Dart files the note: in the app when it is open, otherwise through `fileRecordings` in `main.dart`, run without a screen. A recording is deleted there only after the vault has it.
- `SafeWebClient.kt`: keeps a crashing web page from closing the app. `lib/ui/clip_page.dart` is the in-app browser, Android only.
- `windows/runner/clipboard.cpp`: pictures and files copied in and out. `update.cpp`: a new version replacing the old, run from the new one's own exe (`--replace`). Neither has Flutter in it, so `windows/test` can test them alone; `release.yml` does. `lib/ui/paste.dart` is what text fields use.
- `windows/runner/desk.cpp`: the icon near the clock, Ctrl+Alt+N and the small window, which is the app's own window reshaped while `quick_page.dart` shows. `windows/test/smoke.ps1` tries all of it on a trial run of `release.yml`.
- `lib/ui`: one file a screen. `StreamPage` is the conversation used by the Inbox, threads and archive.

An inbox note has project `[[Inbox]]` and no person or event. A reply keeps the first note it answers in `reply_to` and the rest in `references`. A `[[link]]` in the text is a mention: it files nothing. Saved views are `views.json`. The user's own categories are `thread_kinds.json`; each is a property in the notes, and one taken off the list stays in them. `categories.json` belongs to another app: leave it alone. Ticking a repeating task adds its next turn to the same note. A meeting is a text note with `meeting*` properties; its first recording becomes the note's own, a later one a reply. A sticky note is any note with `sticky: goal` or `renewal`; it is never counted in the Inbox, and a finished one keeps `sticky_done`. Tasks suggested by Sarvam wait in the app's settings, not in the vault, until accepted. A file under `Templates`, in the vault or in `Chitragupta`, is never a note, whatever its properties say. Once a page is read in, `clip_note` keeps the user's own words, so reading it again replaces only the page.

## Tests

`test/support/harness.dart` runs a real `Store` over a temporary folder with a fake web client. `test/app_test.dart` drives the screens. To see them, set `SHOTS` to a folder and `SHOT_FONTS` to one holding the Roboto, MaterialIcons and Noto Sans Gujarati font files, and run it with `--update-goldens`.
