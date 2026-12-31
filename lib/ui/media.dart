import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';

import '../core/dates.dart';
import '../core/note.dart';
import '../core/threads.dart';
import '../data/store.dart';
import '../services/native.dart';
import 'mentions.dart';
import 'paste.dart';
import 'scope.dart';

bool isImage(String path) => imageExtensions.contains(Store.extensionOf(path));
bool isVideo(String path) => videoExtensions.contains(Store.extensionOf(path));

class PhotoGrid extends StatelessWidget {
  const PhotoGrid({super.key, required this.paths});
  final List<String> paths;

  @override
  Widget build(BuildContext context) {
    Widget tile(int i, {int more = 0}) => GestureDetector(
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PhotoViewer(paths: paths, start: i))),
          child: Stack(fit: StackFit.expand, children: [
            Semantics(label: 'Photo ${i + 1} of ${paths.length}', image: true, button: true, child: photo(context, paths[i])),
            if (more > 0)
              ColoredBox(color: Colors.black54, child: Center(child: Text('+$more', style: context.text.headlineSmall?.copyWith(color: Colors.white)))),
          ]),
        );
    final n = paths.length;
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: AspectRatio(
        aspectRatio: n == 1 ? 4 / 3 : (n == 2 ? 2 : 1),
        child: n == 1
            ? tile(0)
            : Column(children: [
                Expanded(child: Row(children: [Expanded(child: tile(0)), const SizedBox(width: 3), Expanded(child: tile(1))])),
                if (n > 2) const SizedBox(height: 3),
                if (n > 2)
                  Expanded(
                      child: Row(children: [
                    Expanded(child: tile(2)),
                    if (n > 3) const SizedBox(width: 3),
                    if (n > 3) Expanded(child: tile(3, more: n - 4)),
                  ])),
              ]),
      ),
    );
  }

  static Widget photo(BuildContext context, String path, {BoxFit fit = BoxFit.cover, int? width = 800}) => Image.file(File(path),
      fit: fit,
      cacheWidth: width,
      errorBuilder: (c, _, _) => ColoredBox(color: c.colors.surfaceContainerHigh, child: Icon(Icons.broken_image_outlined, color: c.colors.onSurfaceVariant)));
}

class PhotoViewer extends StatefulWidget {
  const PhotoViewer({super.key, required this.paths, this.start = 0});
  final List<String> paths;
  final int start;
  @override
  State<PhotoViewer> createState() => _PhotoViewerState();
}

class _PhotoViewerState extends State<PhotoViewer> {
  late final _pages = PageController(initialPage: widget.start);
  late int _at = widget.start;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white, actions: [
          IconButton(tooltip: 'Copy photo', icon: const Icon(Icons.copy), onPressed: () => copyPhoto(context, widget.paths[_at])),
          IconButton(tooltip: 'Share photo', icon: const Icon(Icons.share_outlined), onPressed: () => attempt(context, 'Sharing', () => SharePlus.instance.share(ShareParams(files: [XFile(widget.paths[_at])])))),
        ]),
        body: PageView(controller: _pages, onPageChanged: (i) => setState(() => _at = i), children: [
          for (final f in widget.paths) InteractiveViewer(maxScale: 5, child: Center(child: PhotoGrid.photo(context, f, fit: BoxFit.contain, width: null))),
        ]),
      );
}

/// A still with a play button. Plays here on a phone, and in the computer's
/// own player on the desktop.
class VideoTile extends StatelessWidget {
  const VideoTile({super.key, required this.path, this.length});
  final String path;
  final Duration? length;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: 'Play video',
        child: GestureDetector(
          onTap: () => isPhone
              ? Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => VideoPage(path: path)))
              : attempt(context, 'Opening the video', () => Native.openFile(path)),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: Stack(fit: StackFit.expand, children: [
                FutureBuilder(
                  future: Native.still(path),
                  builder: (c, s) => s.data == null ? const ColoredBox(color: Color(0xFF22302F)) : PhotoGrid.photo(c, s.data!),
                ),
                const Center(child: CircleAvatar(radius: 26, backgroundColor: Colors.black54, child: Icon(Icons.play_arrow_rounded, color: Colors.white, size: 34))),
                if (length != null)
                  Positioned(
                      right: 8,
                      bottom: 8,
                      child: DecoratedBox(
                          decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(6)),
                          child: Padding(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2), child: Text(formatDuration(length!), style: const TextStyle(color: Colors.white, fontSize: 12))))),
              ]),
            ),
          ),
        ),
      );
}

class VideoPage extends StatefulWidget {
  const VideoPage({super.key, required this.path});
  final String path;
  @override
  State<VideoPage> createState() => _VideoPageState();
}

class _VideoPageState extends State<VideoPage> {
  late final _video = VideoPlayerController.file(File(widget.path));
  String? _error;

  @override
  void initState() {
    super.initState();
    _video.initialize().then((_) {
      if (!mounted) return;
      setState(() {});
      _video.play();
    }, onError: (Object e) {
      if (mounted) setState(() => _error = 'This video could not be played');
    });
  }

  @override
  void dispose() {
    _video.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white, actions: [
          IconButton(tooltip: 'Open in another app', icon: const Icon(Icons.open_in_new), onPressed: () => Native.openFile(widget.path)),
        ]),
        body: Center(
          child: _error != null
              ? Text(_error!, style: const TextStyle(color: Colors.white))
              : !_video.value.isInitialized
                  ? const CircularProgressIndicator()
                  : ValueListenableBuilder(
                      valueListenable: _video,
                      builder: (c, v, _) => GestureDetector(
                        onTap: () => v.isPlaying ? _video.pause() : _video.play(),
                        child: AspectRatio(
                          aspectRatio: v.aspectRatio,
                          child: Stack(alignment: Alignment.bottomCenter, children: [
                            VideoPlayer(_video),
                            if (!v.isPlaying) const Center(child: Icon(Icons.play_circle, color: Colors.white, size: 72)),
                            VideoProgressIndicator(_video, allowScrubbing: true, padding: const EdgeInsets.symmetric(vertical: 12)),
                          ]),
                        ),
                      ),
                    ),
        ),
      );
}

/// What will be sent, with room for a caption: the last look before photos,
/// videos and files are saved.
class MediaPreviewPage extends StatefulWidget {
  const MediaPreviewPage({super.key, required this.paths, this.caption = '', this.to = const [], this.refs = const []});
  final List<String> paths;
  final String caption;
  final List<ThreadId> to;
  final List<String> refs;
  @override
  State<MediaPreviewPage> createState() => _MediaPreviewPageState();
}

class _MediaPreviewPageState extends State<MediaPreviewPage> {
  late final _caption = LinkController(text: widget.caption);
  late final _paths = [...widget.paths];
  int _at = 0;
  bool _saving = false;

  @override
  void dispose() {
    _caption.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final more = await attempt(context, 'Choosing files', pickPaths);
    if (more != null && mounted) setState(() => _paths.addAll(more));
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final store = context.readStore, nav = Navigator.of(context);
    final notes = await attempt(context, 'Saving', () => store.addMedia(_paths, caption: _caption.text, to: widget.to, refs: widget.refs));
    if (!mounted) return;
    notes == null ? setState(() => _saving = false) : nav.pop(notes);
  }

  @override
  Widget build(BuildContext context) {
    final at = _at.clamp(0, _paths.length - 1), path = _paths[at];
    final where = widget.to.isEmpty ? inboxName : widget.to.map((t) => t.name).join(', ');
    return Scaffold(
      appBar: AppBar(
        leading: const CloseButton(),
        title: Text(_paths.length == 1 ? 'Add a caption' : '${at + 1} of ${_paths.length}'),
        actions: [
          if (_paths.length > 1)
            IconButton(tooltip: 'Remove this one', icon: const Icon(Icons.delete_outline), onPressed: () => setState(() => _paths.removeAt(at))),
          IconButton(tooltip: 'Add more', icon: const Icon(Icons.add_photo_alternate_outlined), onPressed: _add),
        ],
      ),
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Center(
                child: isImage(path)
                    ? PhotoGrid.photo(context, path, fit: BoxFit.contain, width: 1400)
                    : isVideo(path)
                        ? VideoTile(path: path)
                        : Column(mainAxisSize: MainAxisSize.min, children: [
                            Icon(Icons.insert_drive_file_outlined, size: 56, color: context.colors.primary),
                            const SizedBox(height: 12),
                            Text(p.basename(path), textAlign: TextAlign.center),
                          ]),
              ),
            ),
          ),
          if (_paths.length > 1)
            SizedBox(
              height: 64,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                itemCount: _paths.length,
                separatorBuilder: (_, _) => const SizedBox(width: 6),
                itemBuilder: (c, i) => InkWell(
                  onTap: () => setState(() => _at = i),
                  child: Container(
                    width: 56,
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        color: c.colors.surfaceContainerHigh,
                        border: Border.all(width: 2, color: i == at ? c.colors.primary : Colors.transparent)),
                    child: isImage(_paths[i]) ? PhotoGrid.photo(c, _paths[i], width: 160) : Icon(isVideo(_paths[i]) ? Icons.videocam_outlined : Icons.insert_drive_file_outlined),
                  ),
                ),
              ),
            ),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: MentionHints(controller: _caption)),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Expanded(
                child: MediaPaste(
                  onPaste: (f) => setState(() => _paths.addAll(f)),
                  builder: (_, menu, keyboard) => TextField(
                  controller: _caption,
                  contextMenuBuilder: menu,
                  contentInsertionConfiguration: keyboard,
                  minLines: 1,
                  maxLines: 5,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(
                      hintText: 'Caption', filled: true, fillColor: context.colors.surfaceContainerLowest, border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none)),
                ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
                onPressed: _saving ? null : _save,
                icon: _saving ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.send),
                label: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 110), child: Text(where, overflow: TextOverflow.ellipsis)),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}
