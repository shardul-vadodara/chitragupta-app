import 'dart:ui' show PointerDeviceKind;

import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../data/store.dart';
import '../services/audio.dart';

/// Hands the store, the player and the recorder to every screen.
class AppScope extends InheritedNotifier<Store> {
  const AppScope({super.key, required Store store, required this.player, required this.recorder, required super.child}) : super(notifier: store);
  final PlayerModel player;
  final RecorderModel recorder;

  static AppScope _of(BuildContext c) => c.dependOnInheritedWidgetOfExactType<AppScope>()!;
  static AppScope read(BuildContext c) => c.getInheritedWidgetOfExactType<AppScope>()!;
}

extension ScopeX on BuildContext {
  /// Rebuilds this widget when anything in the store changes.
  Store get store => AppScope._of(this).notifier!;
  Store get readStore => AppScope.read(this).notifier!;
  PlayerModel get player => AppScope.read(this).player;
  RecorderModel get recorder => AppScope.read(this).recorder;
  ColorScheme get colors => Theme.of(this).colorScheme;
  TextTheme get text => Theme.of(this).textTheme;
  bool get wide => MediaQuery.sizeOf(this).width >= 720;

  void say(String message, {String? action, VoidCallback? onAction}) => sayOn(ScaffoldMessenger.of(this), message, action: action, onAction: onAction);
}

void sayOn(ScaffoldMessengerState m, String message, {String? action, VoidCallback? onAction}) {
  m
    ..clearSnackBars()
    ..showSnackBar(SnackBar(
      content: Text(message),
      persist: false,
      action: action == null ? null : SnackBarAction(label: action, onPressed: onAction!),
    ));
}

/// Runs [f]; if it fails, says so in place of failing silently.
Future<T?> attempt<T>(BuildContext context, String doing, Future<T> Function() f) async {
  final m = ScaffoldMessenger.of(context);
  try {
    return await f();
  } catch (e) {
    final why = e is FileSystemException ? e.message : '$e';
    sayOn(m, '$doing did not work: $why');
    return null;
  }
}

/// Files chosen by the person, as paths. Some phones hand over a stream
/// instead of a file; that is copied to the cache first.
Future<List<String>> pickPaths({FileType type = FileType.any}) async {
  final files = await FilePicker.pickFiles(type: type);
  final out = <String>[];
  for (final f in files) {
    if (f.path case final path?) {
      out.add(path);
    } else {
      final to = p.join((await getTemporaryDirectory()).path, 'picked', '${DateTime.now().microsecondsSinceEpoch}', p.basename(f.name));
      await Directory(p.dirname(to)).create(recursive: true);
      await f.xFile.saveTo(to);
      out.add(to);
    }
  }
  return out;
}

Future<String?> takePhoto() async => (await ImagePicker().pickImage(source: ImageSource.camera))?.path;
Future<String?> takeVideo() async => (await ImagePicker().pickVideo(source: ImageSource.camera))?.path;

/// A quiet message where a list would be.
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, required this.hint, this.action});
  final IconData icon;
  final String title;
  final String hint;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 340),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 40, color: context.colors.primary),
              const SizedBox(height: 16),
              Text(title, style: context.text.titleMedium, textAlign: TextAlign.center),
              const SizedBox(height: 6),
              Text(hint, style: context.text.bodyMedium?.copyWith(color: context.colors.onSurfaceVariant), textAlign: TextAlign.center),
              if (action != null) ...[const SizedBox(height: 20), action!],
            ]),
          ),
        ),
      );
}

/// Keeps a sheet's content above the keyboard and off the screen's edges.
Future<T?> showSheet<T>(BuildContext context, WidgetBuilder builder) => showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      constraints: const BoxConstraints(maxWidth: 640),
      builder: (c) => Padding(padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(c).bottom), child: builder(c)),
    );

/// A row of chips longer than the screen, which a mouse can drag too.
class ChipRow extends StatelessWidget {
  const ChipRow({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(dragDevices: PointerDeviceKind.values.toSet(), scrollbars: false),
        child: SingleChildScrollView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), child: Row(children: children)),
      );
}
