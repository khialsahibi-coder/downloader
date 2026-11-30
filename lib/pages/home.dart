import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../finder.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets.dart';
import 'analyze_sheet.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.onOpenDownloads, required this.onOpenBrowser});
  final VoidCallback onOpenDownloads;
  final void Function(String? url) onOpenBrowser;
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with SingleTickerProviderStateMixin {
  final _link = TextEditingController();
  late final AnimationController _eq =
      AnimationController(vsync: this, duration: const Duration(seconds: 5));
  bool _busy = false;
  String? _error;
  String? _clip;

  @override
  void initState() {
    super.initState();
    _eq.repeat();
    _checkClipboard();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Respect "remove animations".
    if (MediaQuery.of(context).disableAnimations) {
      _eq.stop();
      _eq.value = 0.3;
    } else if (!_eq.isAnimating) {
      _eq.repeat();
    }
  }

  @override
  void dispose() {
    _eq.dispose();
    _link.dispose();
    super.dispose();
  }

  Future<void> _checkClipboard() async {
    try {
      final d = await Clipboard.getData('text/plain');
      final t = d?.text?.trim() ?? '';
      if (RegExp(r'^https?://\S+$', caseSensitive: false).hasMatch(t) && t != _link.text) {
        if (mounted) setState(() => _clip = t);
      }
    } catch (_) {}
  }

  Future<void> _paste() async {
    final d = await Clipboard.getData('text/plain');
    final t = d?.text?.trim() ?? '';
    if (t.isNotEmpty) {
      setState(() {
        _link.text = t;
        _clip = null;
        _error = null;
      });
    }
  }

  Future<void> _analyze() async {
    final text = _link.text.trim();
    if (text.isEmpty) {
      setState(() => _error = 'Paste a link first.');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final s = AppState.I;
      final info = await MediaFinder.analyze(text,
          resolver: s.resolverUrl, token: s.resolverToken);
      if (!mounted) return;
      setState(() => _busy = false);
      showAnalyzeSheet(context, info, widget.onOpenDownloads);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppState.I,
      builder: (context, _) {
        final s = AppState.I;
        final active = s.activeTasks;
        final recent = s.doneTasks.take(5).toList();
        return ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
          children: [
            _header(s),
            const SizedBox(height: 20),
            _hero(s),
            const SizedBox(height: 20),
            _statStrip(s),
            if (active.isNotEmpty) ...[
              const SizedBox(height: 28),
              _sectionTitle('Downloading now', trailing: 'See all', onTap: widget.onOpenDownloads),
              for (var i = 0; i < active.length.clamp(0, 3); i++) ...[
                DownloadRow(active[i]),
                if (i < active.length.clamp(0, 3) - 1) const RowDivider(),
              ],
            ],
            const SizedBox(height: 28),
            _sectionTitle('Recently saved'),
            if (recent.isEmpty)
              const EmptyState(
                icon: Icons.cloud_download_rounded,
                title: 'Nothing saved yet',
                body: 'Paste a direct file link, a page with a video or audio '
                    'player, or an .m3u8 stream. Saved files show up here.',
              )
            else
              for (var i = 0; i < recent.length; i++) ...[
                DownloadRow(recent[i]),
                if (i < recent.length - 1) const RowDivider(),
              ],
          ],
        );
      },
    );
  }

  // ------------------------------------------------------------------ pieces
  Widget _header(AppState s) {
    final speed = s.totalSpeed;
    return Row(children: [
      ClipRRect(
        borderRadius: BorderRadius.circular(13),
        child: Image.asset('assets/icon/logo.png', width: 44, height: 44),
      ),
      const SizedBox(width: 12),
      const Expanded(
        child: Text('KHSDownloader',
            style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800, letterSpacing: -0.3)),
      ),
      if (speed > 0)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
              color: KC.aqua.withAlpha(36), borderRadius: BorderRadius.circular(20)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.south_rounded, size: 15, color: KC.aqua),
            const SizedBox(width: 4),
            Text(fmtSpeed(speed),
                style: const TextStyle(
                    color: KC.aqua, fontWeight: FontWeight.w800, fontSize: 12.5)),
          ]),
        ),
    ]);
  }

  Widget _hero(AppState s) {
    final energy = s.activeTasks.isEmpty ? 0.3 : 1.0;
    return ClipRRect(
      borderRadius: BorderRadius.circular(32),
      child: Container(
        decoration: const BoxDecoration(gradient: KC.hero),
        child: Stack(children: [
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 110,
            child: AnimatedBuilder(
              animation: _eq,
              builder: (_, __) => CustomPaint(painter: EqPainter(_eq.value, energy)),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 26, 22, 22),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Drop a link.',
                  style: TextStyle(
                      fontSize: 34,
                      height: 1.05,
                      fontWeight: FontWeight.w900,
                      letterSpacing: -1,
                      color: Colors.white)),
              const SizedBox(height: 8),
              const Text('We find the video or audio and save it to your phone.',
                  style: TextStyle(color: Color(0xE6FFFFFF), fontSize: 14.5, height: 1.35)),
              const SizedBox(height: 18),
              Container(
                decoration: BoxDecoration(
                    color: Colors.black.withAlpha(60),
                    borderRadius: BorderRadius.circular(18)),
                child: TextField(
                  controller: _link,
                  keyboardType: TextInputType.url,
                  textInputAction: TextInputAction.go,
                  onSubmitted: (_) => _analyze(),
                  onChanged: (_) {
                    if (_error != null) setState(() => _error = null);
                  },
                  style: const TextStyle(color: Colors.white, fontSize: 15),
                  cursorColor: Colors.white,
                  decoration: InputDecoration(
                    hintText: 'https://…',
                    hintStyle: const TextStyle(color: Color(0x99FFFFFF)),
                    prefixIcon: const Icon(Icons.link_rounded, color: Colors.white70),
                    suffixIcon: IconButton(
                      tooltip: 'Paste',
                      icon: const Icon(Icons.content_paste_rounded, color: Colors.white),
                      onPressed: _paste,
                    ),
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(vertical: 16),
                  ),
                ),
              ),
              if (_clip != null) ...[
                const SizedBox(height: 10),
                GestureDetector(
                  onTap: () => setState(() {
                    _link.text = _clip!;
                    _clip = null;
                  }),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                        color: Colors.white.withAlpha(36),
                        borderRadius: BorderRadius.circular(14)),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.content_paste_go_rounded, size: 16, color: Colors.white),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text('Use copied link: $_clip',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white, fontSize: 12.5)),
                      ),
                    ]),
                  ),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
                  decoration: BoxDecoration(
                      color: KC.ink.withAlpha(170), borderRadius: BorderRadius.circular(14)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Icon(Icons.error_outline_rounded, size: 18, color: KC.coral),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(_error!,
                            style: const TextStyle(
                                color: Colors.white, fontSize: 13, height: 1.35)),
                      ),
                    ]),
                    TextButton.icon(
                      onPressed: () => widget.onOpenBrowser(_link.text.trim()),
                      icon: const Icon(Icons.public_rounded, size: 18, color: KC.aqua),
                      label: const Text('Open in browser instead',
                          style: TextStyle(color: KC.aqua, fontWeight: FontWeight.w700)),
                    ),
                  ]),
                ),
              ],
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _busy ? null : _analyze,
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: KC.ink,
                    disabledBackgroundColor: Colors.white70,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                  ),
                  child: _busy
                      ? const Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                          SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2.5, color: KC.ink)),
                          SizedBox(width: 10),
                          Text('Looking for media…',
                              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                        ])
                      : const Text('Find media',
                          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                ),
              ),
              const SizedBox(height: 4),
              Center(
                child: TextButton(
                  onPressed: () => widget.onOpenBrowser(null),
                  child: const Text('Or browse a site and catch its media',
                      style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                ),
              ),
              const SizedBox(height: 46), // room for the equalizer
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _statStrip(AppState s) {
    Widget cell(IconData icon, Color color, String value, String label) => Expanded(
          child: Column(children: [
            Icon(icon, color: color, size: 20),
            const SizedBox(height: 8),
            Text(value,
                style: const TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                    fontFeatures: [FontFeature.tabularFigures()])),
            const SizedBox(height: 2),
            Text(label, style: const TextStyle(color: KC.mute, fontSize: 12)),
          ]),
        );
    Widget gap() => Container(width: 1, height: 44, color: KC.line);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 18),
      decoration: BoxDecoration(color: KC.panel, borderRadius: BorderRadius.circular(26)),
      child: Row(children: [
        cell(Icons.download_done_rounded, KC.lime, '${s.doneTasks.length}', 'Saved'),
        gap(),
        cell(Icons.videocam_rounded, KC.violet, '${s.videoCount}', 'Videos'),
        gap(),
        cell(Icons.graphic_eq_rounded, KC.coral, '${s.audioCount}', 'Audio'),
        gap(),
        cell(Icons.sd_storage_rounded, KC.aqua, fmtBytes(s.storageBytes), 'Used'),
      ]),
    );
  }

  Widget _sectionTitle(String t, {String? trailing, VoidCallback? onTap}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(children: [
        Expanded(
            child: Text(t,
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
        if (trailing != null)
          TextButton(
            onPressed: onTap,
            child: Text(trailing,
                style: const TextStyle(color: KC.aqua, fontWeight: FontWeight.w700)),
          ),
      ]),
    );
  }
}
