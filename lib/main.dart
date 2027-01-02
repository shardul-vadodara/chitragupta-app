import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'core/note.dart';
import 'data/store.dart';
import 'data/vault.dart';
import 'services/audio.dart';
import 'services/clipper.dart';
import 'services/native.dart';
import 'services/reminders.dart';
import 'services/settings.dart';
import 'services/speech.dart';
import 'services/updater.dart';
import 'ui/composer.dart';
import 'ui/file_sheet.dart';
import 'ui/habit_page.dart';
import 'ui/habits_page.dart';
import 'ui/media.dart';
import 'ui/meeting_sheet.dart';
import 'ui/mentions.dart';
import 'ui/note_page.dart';
import 'ui/quick_page.dart';
import 'ui/scope.dart';
import 'ui/search_page.dart';
import 'ui/settings_page.dart';
import 'ui/stream_page.dart';
import 'ui/theme.dart';
import 'ui/threads_page.dart';
import 'ui/today_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(const ['TinyASR and the speech library'], await rootBundle.loadString('native/speech/LICENSES.txt'));
  });
  final settings = await Settings.load();
  final notifier = PlatformNotifier();
  final temp = (await getTemporaryDirectory()).path;
  final store = Store(settings: settings, notifier: notifier, clipper: Clipper(tempDir: temp), updater: Updater(settings: settings, tempDir: temp), speech: await Speech.start());
  if (settings.vault case final root?) unawaited(store.open(root));
  runApp(ChitraguptaApp(store: store, player: PlayerModel(), recorder: RecorderModel(notifier)));
}

/// Run by RecordingService.kt without a screen: puts what the widget recorded
/// into the vault and transcribes it.
@pragma('vm:entry-point')
Future<void> fileRecordings() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final settings = await Settings.load();
    if (settings.vault case final root?) {
      final store = Store(settings: settings, notifier: SilentNotifier(), clipper: Clipper(tempDir: (await getTemporaryDirectory()).path), speech: await Speech.start())..vault = Vault(root);
      // Another may be recorded while the last is being transcribed.
      while ((await store.takeRecordings()).isNotEmpty) {
        await store.settled();
      }
    }
  } catch (e) {
    debugPrint('Filing: $e'); // still waiting, and taken when the app opens
  } finally {
    await Native.filingDone();
  }
}

class ChitraguptaApp extends StatefulWidget {
  const ChitraguptaApp({super.key, required this.store, required this.player, required this.recorder});
  final Store store;
  final PlayerModel player;
  final RecorderModel recorder;
  @override
  State<ChitraguptaApp> createState() => _ChitraguptaAppState();
}

class _ChitraguptaAppState extends State<ChitraguptaApp> {
  final _nav = GlobalKey<NavigatorState>();

  @override
  Widget build(BuildContext context) => AppScope(
        store: widget.store,
        player: widget.player,
        recorder: widget.recorder,
        child: MaterialApp(
          title: 'Chitragupta',
          debugShowCheckedModeBanner: false,
          navigatorKey: _nav,
          theme: appTheme(Brightness.light),
          darkTheme: appTheme(Brightness.dark),
          themeMode: widget.store.settings.themeMode,
          home: Home(onTheme: () => setState(() {})),
        ),
      );
}

class Home extends StatefulWidget {
  const Home({super.key, required this.onTheme});
  final VoidCallback onTheme;
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> with WidgetsBindingObserver {
  int _tab = 0;
  final _capture = ValueNotifier<Capture?>(null);
  late final Store _store = context.readStore;
  bool _taking = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Native.listen(
        shared: () async {
          await _takeShares();
          await _takeRecordings();
        },
        quick: _quick,
        write: () {
          Navigator.of(context).popUntil((r) => r.isFirst);
          _start(Capture.text);
        },
        closeQuick: _closeQuick);
    _store.notifier.onOpen = _openFrom;
    _store.addListener(_whenLoaded);
    WidgetsBinding.instance.addPostFrameCallback((_) => _whenLoaded());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _store.removeListener(_whenLoaded);
    _capture.dispose();
    _quickText.dispose();
    super.dispose();
  }

  bool _first = true;

  /// A share or a tapped reminder can arrive before the vault has been read.
  Future<void> _whenLoaded() async {
    if (!_first || !_store.loaded || _store.error != null) return;
    _first = false;
    await _takeShares();
    await _takeLostPhotos();
    await _takeRecordings();
    unawaited(_store.resumeWaiting());
    unawaited(_store.updater?.daily());
    if (_store.settings.quickKey) unawaited(Native.stayNearClock(true));
    try {
      if (await _store.notifier.launchedFrom() case final payload?) _openFrom(payload);
    } catch (e) {
      debugPrint('Launch: $e');
    }
  }

  // --- Ctrl+Alt+N on Windows ---

  final _quickText = LinkController();
  Route<void>? _quickRoute;

  Future<void> _quick() async {
    if (_quickRoute != null) return unawaited(Native.quickReady()); // already open: only bring it forward
    final route = _quickRoute = QuickPage.route(_quickText);
    await Navigator.of(context).push(route);
    _quickRoute = null;
    await Native.quickDone();
  }

  /// The small window's own close button: the pages opened from it go too.
  void _closeQuick() {
    final route = _quickRoute;
    if (route == null) return;
    final nav = Navigator.of(context);
    nav.popUntil((r) => r == route || r.isFirst);
    if (route.isCurrent) nav.pop();
  }

  /// What the widget recorded and could not file by itself.
  Future<void> _takeRecordings() async {
    if (!_store.loaded || _store.error != null) return;
    try {
      final made = await _store.takeRecordings();
      if (made.isEmpty || !mounted) return;
      context.say(made.length == 1 ? 'Recording saved to Inbox' : '${made.length} recordings saved to Inbox');
    } catch (e) {
      if (mounted) context.say('A recording from the widget is not saved yet: $e');
    }
  }

  Future<void> _allowMicrophone() async {
    try {
      final ok = await microphoneAllowed();
      if (mounted) context.say(ok ? 'Ready. The widget can record now' : 'Allow the microphone to record voice notes');
      if (ok) await _store.notifier.askPermission(); // to show Stop while it records
    } on PlatformException catch (e) {
      debugPrint('Microphone: $e');
    }
  }

  /// A button on the widget.
  void _widget(String what) {
    if (what == 'microphone') {
      unawaited(_allowMicrophone());
      return;
    }
    Navigator.of(context).popUntil((r) => r.isFirst);
    _start(what == 'photo' ? Capture.photo : Capture.text);
  }

  /// Android may close the app while its camera is open. The photo is then
  /// waiting here on the next start.
  Future<void> _takeLostPhotos() async {
    if (!isPhone) return;
    try {
      final files = (await ImagePicker().retrieveLostData()).files ?? const [];
      if (files.isEmpty || !mounted) return;
      await Navigator.of(context).push(MaterialPageRoute<List<Note>>(builder: (_) => MediaPreviewPage(paths: [for (final f in files) f.path])));
    } catch (e) {
      debugPrint('Lost photos: $e');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || _store.vault == null) return;
    // Obsidian or a sync may have changed files while we were away.
    unawaited(_store.refresh().then((_) => _takeRecordings()).then((_) => _store.resumeWaiting()));
    unawaited(_store.updater?.daily());
  }

  void _openFrom(String payload) {
    if (!mounted) return;
    unawaited(Native.showWindow());
    final stem = payload.split(':').skip(1).join(':');
    if (payload.startsWith('join:')) {
      if (_store.byStem(stem) case final n?) unawaited(joinMeeting(context, n));
      return;
    }
    if (payload.startsWith('note:')) {
      if (_store.byStem(stem) case final n?) openNote(context, n);
    } else if (_store.habits.where((h) => h.stem == stem).firstOrNull case final h?) {
      openHabit(context, h);
    }
  }

  /// Text and links go straight to the Inbox; photos, videos and files stop
  /// for a caption first.
  Future<void> _takeShares() async {
    if (_taking || !_store.loaded || _store.error != null) return; // taken once the vault is ready
    _taking = true;
    try {
      for (var shares = await Native.takeShares(); shares.isNotEmpty; shares = await Native.takeShares()) {
        for (final s in shares) {
          if (!mounted) return;
          if (s.action case final what?) {
            _widget(what); // not awaited: a question left unanswered must not hold up what is shared next
            continue;
          }
          if (s.failed > 0) context.say(s.failed == 1 ? 'One shared file could not be read' : '${s.failed} shared files could not be read');
          List<Note>? made;
          final voice = s.paths.isNotEmpty && s.paths.every((f) => mediaExtensions.contains(Store.extensionOf(f)) && !isVideo(f));
          if (s.paths.isEmpty) {
            if (s.text.trim().isEmpty) continue;
            final n = await attempt(context, 'Saving what you shared', () => _store.addText(s.text, subject: s.subject));
            made = n == null ? null : [n];
          } else if (voice) {
            made = await attempt(context, 'Saving what you shared', () => _store.addMedia(s.paths, caption: s.text));
          } else {
            made = await Navigator.of(context).push<List<Note>>(MaterialPageRoute(builder: (_) => MediaPreviewPage(paths: s.paths, caption: s.text)));
          }
          if (made == null || !mounted) continue;
          final stems = [for (final n in made) n.stem];
          setState(() => _tab = 1);
          context.say('Saved to Inbox', action: 'File', onAction: () => fileNotes(context, [for (final x in stems) ?_store.byStem(x)]));
        }
      }
    } on PlatformException catch (e) {
      debugPrint('Shares: $e');
    } finally {
      _taking = false;
    }
  }

  void _start(Capture what) {
    setState(() => _tab = 1);
    _capture.value = what;
  }

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    if (store.vault == null) return const WelcomePage();
    if (!store.loaded) return const Scaffold(body: Center(child: CircularProgressIndicator(semanticsLabel: 'Reading your notes')));
    if (store.error != null) {
      return Scaffold(
        body: EmptyState(
          icon: Icons.folder_off_outlined,
          title: 'Your vault could not be opened',
          hint: store.error!,
          action: Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
            FilledButton(onPressed: store.refresh, child: const Text('Try again')),
            OutlinedButton(onPressed: () => chooseVault(context), child: const Text('Choose folder')),
          ]),
        ),
      );
    }
    final waiting = store.toFile;
    final actions = [
      IconButton(tooltip: 'Search', icon: const Icon(Icons.search), onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SearchPage()))),
      IconButton(tooltip: 'Settings', icon: const Icon(Icons.settings_outlined), onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => SettingsPage(onTheme: widget.onTheme)))),
    ];
    final pages = [
      TodayPage(actions: actions, capture: _start, openInboxTab: () => setState(() => _tab = 1), openHabitsTab: () => setState(() => _tab = 3)),
      StreamPage(
          title: const Text('Inbox'),
          pick: (s) => s.inbox,
          filing: true,
          actions: actions,
          start: _capture,
          empty: const EmptyState(icon: Icons.inbox_outlined, title: 'Inbox is clear', hint: 'Speak, write or share something. File it when you have a moment.')),
      ThreadsPage(actions: actions),
      HabitsPage(actions: actions),
    ];
    const tabs = [
      (Icons.wb_sunny_outlined, Icons.wb_sunny, 'Today'),
      (Icons.inbox_outlined, Icons.inbox, 'Inbox'),
      (Icons.forum_outlined, Icons.forum, 'Threads'),
      (Icons.spa_outlined, Icons.spa, 'Habits'),
    ];
    Widget icon(int i, {bool on = false}) => Badge(isLabelVisible: i == 1 && waiting > 0, label: Text('$waiting', semanticsLabel: '$waiting to file'), child: Icon(on ? tabs[i].$2 : tabs[i].$1));
    final body = IndexedStack(index: _tab, children: [for (final (i, p) in pages.indexed) TickerMode(enabled: i == _tab, child: p)]);
    final page = context.wide
        ? Scaffold(
            body: Row(children: [
              NavigationRail(
                  labelType: NavigationRailLabelType.all,
                  selectedIndex: _tab,
                  onDestinationSelected: (i) => setState(() => _tab = i),
                  destinations: [for (var i = 0; i < 4; i++) NavigationRailDestination(icon: icon(i), selectedIcon: icon(i, on: true), label: Text(tabs[i].$3))]),
              Expanded(child: body),
            ]),
          )
        : Scaffold(
            body: body,
            bottomNavigationBar: NavigationBar(
                selectedIndex: _tab,
                onDestinationSelected: (i) => setState(() => _tab = i),
                destinations: [for (var i = 0; i < 4; i++) NavigationDestination(icon: icon(i), selectedIcon: icon(i, on: true), label: tabs[i].$3)]),
          );
    void go(int i) => setState(() => _tab = i);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyN, control: true): () => _start(Capture.text),
        const SingleActivator(LogicalKeyboardKey.keyR, control: true): () => _start(Capture.voice),
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SearchPage())),
        const SingleActivator(LogicalKeyboardKey.digit1, control: true): () => go(0),
        const SingleActivator(LogicalKeyboardKey.digit2, control: true): () => go(1),
        const SingleActivator(LogicalKeyboardKey.digit3, control: true): () => go(2),
        const SingleActivator(LogicalKeyboardKey.digit4, control: true): () => go(3),
      },
      child: Focus(autofocus: true, child: page),
    );
  }
}
