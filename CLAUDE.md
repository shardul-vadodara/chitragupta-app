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

- `lib/core`: plain Dart. The file format (`note`, `frontmatter`, `habit`, `tasks`) and the rules (`threads`, `filter`, `links`, `reminder_plan`).
- `lib/data`: `Vault` touches files, `Store` is the one `ChangeNotifier` the screens read, through `AppScope` (`context.store`).
- `lib/services`: Sarvam, the clipper, audio, notifications, settings, and `native.dart`, which talks to `MainActivity.kt` and, for the clipboard only, `flutter_window.cpp` over `chitragupta/native`.
- `android/.../RecordingService.kt` and its neighbours: the widget and the Quick Settings tile. Kotlin only records, into the app's own folder. Dart files the note: in the app when it is open, otherwise through `fileRecordings` in `main.dart`, run without a screen. A recording is deleted there only after the vault has it.
- `SafeWebClient.kt`: keeps a crashing web page from closing the app. `lib/ui/clip_page.dart` is the in-app browser, Android only.
- `windows/runner/clipboard.cpp`: pictures and files copied in and out. It has no Flutter in it, so `windows/test` can test it alone; `release.yml` does. `lib/ui/paste.dart` is what text fields use.
- `lib/ui`: one file a screen. `StreamPage` is the conversation used by the Inbox, threads and archive.

An inbox note has project `[[Inbox]]` and no person or event. A reply keeps the first note it answers in `reply_to` and the rest in `references`. A `[[link]]` in the text is a mention: it files nothing. Saved views are `views.json`. A file under `Templates`, in the vault or in `Chitragupta`, is never a note, whatever its properties say. Once a page is read in, `clip_note` keeps the user's own words, so reading it again replaces only the page.

## Tests

`test/support/harness.dart` runs a real `Store` over a temporary folder with a fake web client. `test/app_test.dart` drives the screens. To see them, set `SHOTS` to a folder and `SHOT_FONTS` to one holding the Roboto, MaterialIcons and Noto Sans Gujarati font files, and run it with `--update-goldens`.
