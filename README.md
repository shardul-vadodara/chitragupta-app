# Chitragupta

Speak it, write it, share it. A second brain for Android and Windows that keeps everything as plain Markdown, audio and pictures in a folder you own. It works beside Obsidian, or without it. No account, no server.

- **Capture**: voice notes, written notes, photos and videos with captions, and anything shared from WhatsApp, a browser or another app. All of it lands in the Inbox.
- **Copy and paste**: paste a photo, a screenshot or a copied file wherever you write: from the keyboard, the long-press menu, **+** or Ctrl+V. Open a photo to copy it out.
- **Links**: YouTube links get their title, channel and picture. Articles are clipped as Markdown with their pictures. On Android, a page that needs a sign-in can be opened in the app and saved whole, or only the part you select.
- **Quick capture** (Android): a home-screen widget and a Quick Settings tile record without opening the app, even with the screen locked. Add the widget from Settings.
- **Quick capture** (Windows): Ctrl+Alt+N opens a small window over any program to type, paste or speak. Once closed, the app stays near the clock so that this works. Turn it off in Settings.
- **Transcripts**: recordings are turned into text on the device itself, free and offline, with [TinyASR](https://github.com/dkaraush/tinyasr) (Gujarati, Hindi, English and eleven more; each language is downloaded once). Or by [Sarvam](https://www.sarvam.ai) with your own API key, which can also suggest the tasks you spoke of, which you add or dismiss one by one.
- **File**: give notes a project, people, an event, tags or a reminder, one at a time or many together.
- **Converse**: each project, person and event is a thread. Add categories of your own, such as Place or Book. Swipe a note to reply to it, or choose several and reply to them all.
- **Mention**: type `@` to link a person, project, event or note. Each shows where it is mentioned. Links typed in Obsidian count too.
- **Views**: narrow a search by thread, tag, date or kind, and save it to the top of Threads.
- **Today**: the day's tasks, what is due, and your habits.
- **Sticky notes**: long-term goals, and things to renew by a date. Coloured cards on Today and on a board, with reminders well ahead. *Mark renewed* moves one to its next date.
- **Meetings and calls**: plan one from **+** or the calendar, with a reminder and a button to join or call. What you write or record for it stays in its note.
- **Repeat**: tasks and reminders can come back daily, on chosen weekdays, monthly or yearly.
- **Templates**: eight ready-made ones (meeting, daily and weekly review, project, book, study, trip, decision), which can be customised or hidden. Save any note as a template and start new ones from it. Files in the vault's `Templates` folder work too, with `{{date}}`, `{{time}}` and `{{title}}`.
- **Calendar**: tap the date on Today to see any day's notes, what is due and habits.
- **Habits**: tick, count or avoid, with streaks and a month view. Write about any day, past days too, with photos or a recording.

## Install

Get the latest build from **Releases**.

- **Android** (8 or newer): open the APK. The app asks for "All files access" because your vault is an ordinary folder that other apps use too.
- **Windows**: unzip anywhere and run `chitragupta.exe`. Windows may warn that the app is unsigned: choose *More info*, then *Run anyway*.

The app looks for a new version once a day and shows *Update* on Today. Android asks you to allow this the first time. Notes are not touched.

On first run, choose your vault. Notes are kept in its `Chitragupta` folder; one that is already there is used as it is.

## What leaves your device

- Recordings stay on the device unless you choose Sarvam and add a key. Language files for transcribing on the device come from GitHub. You can switch off automatic transcription, or mark a note *Never send to Sarvam*.
- Suggesting tasks sends the transcript, and what you wrote with it, to Sarvam. This happens after each transcription unless you turn off *Suggest tasks*, or when you choose *Find tasks* on a note.
- Once a day the app asks GitHub for its latest version. Turn off *Check for updates* to stop this.
- Saving a link fetches that page and its pictures.
- *Open and clip* shows the page as a browser does, so the site can set cookies and run its scripts. *Sign out of all sites* in Settings clears them.

Nothing else is sent. There are no analytics. The API key is stored encrypted on the device and never in the vault.

## Files

A note is a `.md` file: YAML frontmatter, then `## Context` (or `## Note`), `## Tasks` and `## Transcript`. A recording sits beside its note under the same name. A repeating task is written `- [ ] Water plants 🔁 every week on Monday ⏰ 2027-01-04 09:00`, with the words the Obsidian Tasks plugin uses. A meeting is a note with `meeting` properties, and a sticky note one with `sticky` properties. Habits are one file each. Saved views are in `views.json`. Edit anything in Obsidian: properties and headings that the app does not know are left alone.

## Build

Flutter 3.50.4.

```bash
flutter pub get
flutter test
native/android.sh                    # transcription on the device; needs Rust and the NDK
flutter build apk --release
(cd native/speech && cargo build --release)   # the same, for Windows
flutter build windows --release
```

## Release

Pull requests and `main` only run the analyzer and tests. Builds happen when a version tag is pushed:

```bash
git tag v1.0.0 && git push origin v1.0.0
```

Or create the tag while publishing a release on the GitHub *Releases* page: the files are added to it when the build ends.

*Run workflow* on the release action builds both apps without publishing them.

Android installs an update only if it is signed with the same key as before. Make one key, once, and keep a backup of the file and its password somewhere safe:

```bash
keytool -genkeypair -keystore release.jks -storetype PKCS12 -alias chitragupta -keyalg RSA -keysize 4096 -validity 20000 -dname "CN=Chitragupta"
```

Add two repository secrets under *Settings → Secrets and variables → Actions*: `SIGNING_KEYSTORE`, the file in base64, and `SIGNING_PASSWORD`. To get the base64 on Windows, in PowerShell:

```powershell
[Convert]::ToBase64String([IO.File]::ReadAllBytes("$PWD\release.jks")) | Set-Clipboard
```

or on Linux:

```bash
base64 -w0 release.jks
```

Never commit the key.

## Licence

[GPL-3.0-or-later](LICENSE). Use it, change it and share it; a version you distribute must stay open under the same terms.
