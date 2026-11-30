import 'package:flutter/material.dart';

import '../app_state.dart';
import '../models.dart';
import '../theme.dart';

void showAnalyzeSheet(BuildContext context, MediaInfo info, VoidCallback onOpenDownloads) {
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => AnalyzeSheet(info: info, onOpenDownloads: onOpenDownloads),
  );
}

class AnalyzeSheet extends StatefulWidget {
  const AnalyzeSheet({super.key, required this.info, required this.onOpenDownloads});
  final MediaInfo info;
  final VoidCallback onOpenDownloads;
  @override
  State<AnalyzeSheet> createState() => _AnalyzeSheetState();
}

class _AnalyzeSheetState extends State<AnalyzeSheet> {
  MediaKind? _filter;
  final Set<String> _added = {};

  @override
  Widget build(BuildContext context) {
    final info = widget.info;
    final hasVideo = info.options.any((o) => o.kind == MediaKind.video);
    final hasAudio = info.options.any((o) => o.kind == MediaKind.audio);
    final shown = info.options
        .where((o) => _filter == null || o.kind == _filter)
        .toList();

    return DraggableScrollableSheet(
      initialChildSize: 0.74,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      expand: false,
      builder: (ctx, scroll) => Container(
        decoration: const BoxDecoration(
          color: KC.panel,
          borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
        ),
        child: ListView(
          controller: scroll,
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 24),
          children: [
            Center(
              child: Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                      color: KC.line, borderRadius: BorderRadius.circular(4))),
            ),
            const SizedBox(height: 18),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _Cover(url: info.thumbnail),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(info.title,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 17, fontWeight: FontWeight.w800, height: 1.25)),
                  const SizedBox(height: 6),
                  Text(
                    [
                      info.host,
                      if (info.duration != null) info.duration!,
                      if (info.uploader != null) info.uploader!,
                    ].join('  ·  '),
                    style: const TextStyle(color: KC.mute, fontSize: 12.5),
                  ),
                ]),
              ),
            ]),
            const SizedBox(height: 18),
            if (hasVideo && hasAudio)
              Wrap(spacing: 8, children: [
                _chip('All', null),
                _chip('Video', MediaKind.video),
                _chip('Audio', MediaKind.audio),
              ]),
            const SizedBox(height: 6),
            for (final o in shown) ...[
              _OptionRow(
                option: o,
                added: _added.contains(o.url),
                onSave: () {
                  AppState.I.enqueue(info, o);
                  setState(() => _added.add(o.url));
                },
              ),
              const Divider(height: 1, color: KC.line),
            ],
            const SizedBox(height: 18),
            if (_added.isNotEmpty)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () {
                    Navigator.pop(context);
                    widget.onOpenDownloads();
                  },
                  icon: const Icon(Icons.download_done_rounded, color: KC.aqua),
                  label: Text('Open downloads (${_added.length} added)',
                      style: const TextStyle(color: KC.aqua, fontWeight: FontWeight.w700)),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _chip(String label, MediaKind? kind) {
    final sel = _filter == kind;
    return ChoiceChip(
      label: Text(label),
      selected: sel,
      showCheckmark: false,
      selectedColor: KC.violet.withAlpha(110),
      backgroundColor: KC.ink,
      side: BorderSide(color: sel ? KC.violet : KC.line),
      labelStyle: TextStyle(fontWeight: FontWeight.w700, color: sel ? Colors.white : KC.mute),
      onSelected: (_) => setState(() => _filter = kind),
    );
  }
}

class _Cover extends StatelessWidget {
  const _Cover({this.url});
  final String? url;
  @override
  Widget build(BuildContext context) {
    final fallback = Container(
      width: 112,
      height: 76,
      decoration: BoxDecoration(gradient: KC.brand, borderRadius: BorderRadius.circular(18)),
      child: const Icon(Icons.movie_rounded, color: KC.ink, size: 32),
    );
    if (url == null) return fallback;
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: Image.network(url!,
          width: 112, height: 76, fit: BoxFit.cover, errorBuilder: (_, __, ___) => fallback),
    );
  }
}

class _OptionRow extends StatelessWidget {
  const _OptionRow({required this.option, required this.added, required this.onSave});
  final MediaOption option;
  final bool added;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    final audio = option.kind == MediaKind.audio;
    final sub = <String>[
      if (option.size != null) fmtBytes(option.size!) else if (!option.hls) 'Size unknown',
      if (option.hls) 'Segmented stream',
      if (option.detail != null) option.detail!,
    ].join('  ·  ');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(children: [
        Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
              color: (audio ? KC.coral : KC.violet).withAlpha(45),
              borderRadius: BorderRadius.circular(13)),
          child: Icon(audio ? Icons.graphic_eq_rounded : Icons.videocam_rounded,
              color: audio ? KC.coral : KC.violet, size: 22),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(option.label,
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
            const SizedBox(height: 2),
            Text(sub,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: KC.mute, fontSize: 12.5)),
          ]),
        ),
        added
            ? const Padding(
                padding: EdgeInsets.symmetric(horizontal: 12),
                child: Icon(Icons.check_circle_rounded, color: KC.lime))
            : _SaveButton(onTap: onSave),
      ]),
    );
  }
}

class _SaveButton extends StatelessWidget {
  const _SaveButton({required this.onTap});
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: Ink(
        decoration: BoxDecoration(gradient: KC.brand, borderRadius: BorderRadius.circular(12)),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: const Padding(
            padding: EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.download_rounded, size: 18, color: KC.ink),
              SizedBox(width: 6),
              Text('Save',
                  style: TextStyle(color: KC.ink, fontWeight: FontWeight.w800, fontSize: 13)),
            ]),
          ),
        ),
      ),
    );
  }
}
