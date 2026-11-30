import 'dart:collection';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../app_state.dart';
import '../finder.dart';
import '../models.dart';
import '../theme.dart';
import 'analyze_sheet.dart';

/// Reports <video>/<audio> sources and media requests to Flutter.
const _sniffJs = r'''
(function () {
  if (window.__khs) return;
  window.__khs = true;
  var seen = {};
  function send(u, kind) {
    if (!u || u.indexOf('blob:') === 0 || u.indexOf('data:') === 0 || seen[u]) return;
    seen[u] = 1;
    try { window.flutter_inappwebview.callHandler('khsMedia', u, kind || ''); } catch (e) {}
  }
  function scan() {
    document.querySelectorAll('video,audio,source').forEach(function (el) {
      var s = el.currentSrc || el.src;
      var k = (el.tagName.toLowerCase() === 'audio') ? 'audio' : 'video';
      if (s) send(s, k);
    });
    try {
      performance.getEntriesByType('resource').forEach(function (e) {
        if (/\.(mp4|webm|m3u8|mp3|m4a|aac|ogg|opus|mov|mkv)(\?|$)/i.test(e.name)) send(e.name, '');
      });
    } catch (e) {}
  }
  setInterval(scan, 1500);
  scan();
})();
''';

class Sniffed {
  Sniffed(this.url, this.kind, this.ext, this.hls);
  final String url;
  final MediaKind kind;
  final String ext;
  final bool hls;
}

class BrowserPage extends StatefulWidget {
  const BrowserPage({super.key, required this.onOpenDownloads});
  final VoidCallback onOpenDownloads;
  @override
  State<BrowserPage> createState() => BrowserPageState();
}

class BrowserPageState extends State<BrowserPage> {
  InAppWebViewController? _web;
  final _bar = TextEditingController();
  final _focus = FocusNode();
  bool _started = false;
  bool _showStart = true;
  String? _initialUrl;
  String _url = '';
  String _title = '';
  double _progress = 0;
  bool _loading = false;
  bool _canBack = false;
  bool _canFwd = false;
  final Map<String, Sniffed> _found = {};

  static const _sites = <(String, String, Color)>[
    ('Facebook', 'https://m.facebook.com', Color(0xFF3B5BDB)),
    ('Instagram', 'https://www.instagram.com', Color(0xFFD6336C)),
    ('X', 'https://x.com', Color(0xFF495057)),
    ('TikTok', 'https://www.tiktok.com', Color(0xFF0CA678)),
    ('YouTube', 'https://m.youtube.com', Color(0xFFE03131)),
    ('Vimeo', 'https://vimeo.com', Color(0xFF1C7ED6)),
    ('Telegram', 'https://web.telegram.org/k/', Color(0xFF1098AD)),
    ('Google', 'https://www.google.com', Color(0xFFF08C00)),
  ];

  @override
  void dispose() {
    _bar.dispose();
    _focus.dispose();
    super.dispose();
  }

  // --------------------------------------------------------------- navigation
  String _normalize(String t) {
    t = t.trim();
    if (RegExp(r'^[a-z][a-z0-9+.-]*://', caseSensitive: false).hasMatch(t)) return t;
    if (!t.contains(' ') && t.contains('.')) return 'https://$t';
    return 'https://www.google.com/search?q=${Uri.encodeQueryComponent(t)}';
  }

  /// Called from the shell too ("Open in browser").
  void open(String input) {
    if (input.trim().isEmpty) return;
    final url = _normalize(input);
    FocusScope.of(context).unfocus();
    setState(() {
      _showStart = false;
      if (!_started) {
        _started = true;
        _initialUrl = url;
      }
    });
    if (_web != null) {
      _web!.loadUrl(urlRequest: URLRequest(url: WebUri(url)));
    }
  }

  void _onNav(String url) {
    if (url == _url) return;
    setState(() {
      _url = url;
      _found.clear();
      if (!_focus.hasFocus) _bar.text = url;
    });
    _refreshNavButtons();
  }

  Future<void> _refreshNavButtons() async {
    final b = await _web?.canGoBack() ?? false;
    final f = await _web?.canGoForward() ?? false;
    if (!mounted) return;
    setState(() {
      _canBack = b;
      _canFwd = f;
    });
  }

  void _toast(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(m)));
  }

  // ------------------------------------------------------------------ sniffer
  void _consider(String raw, {MediaKind? hint}) {
    final u = Uri.tryParse(raw);
    if (u == null || (u.scheme != 'http' && u.scheme != 'https')) return;
    final ext = MediaFinder.extOf(raw);
    if (ext == 'ts' || ext == 'm4s' || !MediaFinder.isMediaExt(ext)) return;
    // Facebook-style range fragments -> the whole stream.
    var url = raw
        .replaceAll(RegExp(r'[&?]bytestart=\d+'), '')
        .replaceAll(RegExp(r'[&?]byteend=\d+'), '')
        .replaceFirst('?&', '?');
    if (url.endsWith('?')) url = url.substring(0, url.length - 1);
    if (_found.containsKey(url) || _found.length >= 60) return;
    final hls = ext == 'm3u8';
    final outExt = hls ? 'ts' : ext;
    const audioExt = {'mp3', 'm4a', 'aac', 'ogg', 'opus', 'wav', 'flac'};
    final kind = hint ?? (audioExt.contains(outExt) ? MediaKind.audio : MediaKind.video);
    if (!mounted) return;
    setState(() => _found[url] = Sniffed(url, kind, outExt, hls));
  }

  Future<String> _cookieHeader(String url) async {
    try {
      final list = await CookieManager.instance().getCookies(url: WebUri(url));
      return list.map((c) => '${c.name}=${c.value}').join('; ');
    } catch (_) {
      return '';
    }
  }

  Future<void> _showFound() async {
    final items = _found.values.toList().reversed.take(30).toList();
    final cache = <String, String>{};
    final options = <MediaOption>[];
    for (final s in items) {
      final uri = Uri.parse(s.url);
      var cookie = cache[uri.host];
      if (cookie == null) {
        cookie = await _cookieHeader(s.url);
        cache[uri.host] = cookie;
      }
      final last = uri.pathSegments.isEmpty ? '' : uri.pathSegments.last;
      options.add(MediaOption(
        url: s.url,
        label: s.hls
            ? 'Stream · HLS'
            : '${s.kind == MediaKind.video ? 'Video' : 'Audio'} · ${s.ext.toUpperCase()}',
        ext: s.ext,
        kind: s.kind,
        hls: s.hls,
        detail: '${uri.host}${last.isEmpty ? '' : ' / $last'}',
        headers: {
          'Referer': _url,
          if (cookie.isNotEmpty) 'Cookie': cookie,
        },
      ));
    }
    await Future.wait(options.where((o) => !o.hls).take(10).map((o) async {
      o.size = await MediaFinder.sizeOf(o.url, headers: o.headers);
    }));
    if (!mounted) return;
    final pageHost = Uri.tryParse(_url)?.host ?? '';
    showAnalyzeSheet(
      context,
      MediaInfo(
        title: _title.trim().isEmpty ? pageHost : _title.trim(),
        sourceUrl: _url,
        host: pageHost,
        options: options,
      ),
      widget.onOpenDownloads,
    );
  }

  // -------------------------------------------------------- server features
  String _baseDomain(String host) {
    final p = host.split('.');
    if (p.length <= 2) return host;
    const second = {'co', 'com', 'org', 'net', 'gov', 'ac', 'edu'};
    final n = (p.last.length == 2 && second.contains(p[p.length - 2])) ? 3 : 2;
    return p.sublist(p.length - n).join('.');
  }

  Future<void> _syncLogin() async {
    final s = AppState.I;
    if (s.resolverUrl.isEmpty) {
      _toast('Set your resolver server in Settings first.');
      return;
    }
    if (_url.isEmpty) {
      _toast('Open a site and log in first.');
      return;
    }
    try {
      final host = Uri.parse(_url).host;
      final domain = '.${_baseDomain(host)}';
      final cookies = await CookieManager.instance().getCookies(url: WebUri(_url));
      if (cookies.isEmpty) {
        _toast('No cookies found for this site yet. Log in first.');
        return;
      }
      final exp = DateTime.now().add(const Duration(days: 30)).millisecondsSinceEpoch ~/ 1000;
      final payload = {
        'cookies': [
          for (final c in cookies)
            {
              'name': c.name,
              'value': c.value,
              'domain': (c.domain != null && c.domain!.isNotEmpty) ? c.domain! : domain,
              'path': c.path ?? '/',
              'secure': c.isSecure ?? true,
              'httpOnly': c.isHttpOnly ?? false,
              'expires': exp,
            }
        ],
      };
      final base = s.resolverUrl.replaceAll(RegExp(r'/+$'), '');
      final r = await Dio().post(
        '$base/cookies',
        data: payload,
        options: Options(
          contentType: 'application/json',
          headers: {if (s.resolverToken.isNotEmpty) 'X-Token': s.resolverToken},
          validateStatus: (_) => true,
          receiveTimeout: const Duration(seconds: 15),
        ),
      );
      if (r.statusCode == 200) {
        _toast('Login synced: ${cookies.length} cookies for ${_baseDomain(host)}. '
            'The server can now download protected posts from this site.');
      } else if (r.statusCode == 401) {
        _toast('The server rejected the token. Check Settings.');
      } else {
        _toast('The server answered with HTTP ${r.statusCode}.');
      }
    } catch (_) {
      _toast('Can’t reach the resolver server. Check Settings.');
    }
  }

  Future<void> _findWithServer() async {
    if (_url.isEmpty) {
      _toast('Open a page first.');
      return;
    }
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const AlertDialog(
        backgroundColor: KC.panel,
        content: Row(children: [
          SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2.5, color: KC.aqua)),
          SizedBox(width: 16),
          Expanded(child: Text('Asking the server…')),
        ]),
      ),
    );
    try {
      final s = AppState.I;
      final info = await MediaFinder.analyze(_url, resolver: s.resolverUrl, token: s.resolverToken);
      if (!mounted) return;
      Navigator.of(context, rootNavigator: true).pop();
      showAnalyzeSheet(context, info, widget.onOpenDownloads);
    } catch (e) {
      if (!mounted) return;
      Navigator.of(context, rootNavigator: true).pop();
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: KC.panel,
          title: const Text('Nothing found'),
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
        ),
      );
    }
  }

  Future<void> _clearData() async {
    await CookieManager.instance().deleteAllCookies();
    await _web?.clearCache();
    _toast('Browsing data cleared. You are logged out of all sites.');
  }

  // ----------------------------------------------------------------------- UI
  @override
  Widget build(BuildContext context) {
    return Column(children: [
      _topBar(),
      if (_loading && !_showStart)
        LinearProgressIndicator(
          value: (_progress > 0 && _progress < 1) ? _progress : null,
          minHeight: 2,
          color: KC.aqua,
          backgroundColor: KC.panel,
        )
      else
        const SizedBox(height: 2),
      Expanded(
        child: Stack(children: [
          if (_started) Offstage(offstage: _showStart, child: _webView()),
          if (_showStart) _startPage(),
          if (_found.isNotEmpty && !_showStart)
            Positioned(
              left: 0,
              right: 0,
              bottom: 16,
              child: Center(child: _badge()),
            ),
        ]),
      ),
    ]);
  }

  Widget _webView() {
    return InAppWebView(
      initialUrlRequest: URLRequest(url: WebUri(_initialUrl!)),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        useOnLoadResource: true,
        useShouldOverrideUrlLoading: true,
        userAgent: kUserAgent,
        thirdPartyCookiesEnabled: true,
        supportZoom: true,
        mixedContentMode: MixedContentMode.MIXED_CONTENT_ALWAYS_ALLOW,
      ),
      initialUserScripts: UnmodifiableListView<UserScript>([
        UserScript(source: _sniffJs, injectionTime: UserScriptInjectionTime.AT_DOCUMENT_END),
      ]),
      onWebViewCreated: (c) {
        _web = c;
        c.addJavaScriptHandler(
          handlerName: 'khsMedia',
          callback: (args) {
            if (args.isNotEmpty) {
              _consider(args[0].toString(),
                  hint: (args.length > 1 && args[1] == 'audio') ? MediaKind.audio : null);
            }
            return null;
          },
        );
      },
      shouldOverrideUrlLoading: (c, action) async {
        final scheme = action.request.url?.scheme ?? '';
        const ok = {'http', 'https', 'about', 'data', 'blob', 'javascript'};
        return ok.contains(scheme)
            ? NavigationActionPolicy.ALLOW
            : NavigationActionPolicy.CANCEL;
      },
      onLoadStart: (c, url) {
        setState(() => _loading = true);
        if (url != null) _onNav(url.toString());
      },
      onLoadStop: (c, url) async {
        setState(() => _loading = false);
        if (url != null) _onNav(url.toString());
        _refreshNavButtons();
      },
      onProgressChanged: (c, p) => setState(() => _progress = p / 100),
      onTitleChanged: (c, t) => setState(() => _title = t ?? ''),
      onUpdateVisitedHistory: (c, url, isReload) {
        if (url != null) _onNav(url.toString());
      },
      onLoadResource: (c, r) {
        final u = r.url?.toString();
        if (u != null) _consider(u);
      },
    );
  }

  Widget _topBar() {
    final on = !_showStart;
    return Container(
      color: KC.ink,
      padding: const EdgeInsets.fromLTRB(4, 6, 4, 4),
      child: Row(children: [
        IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: on && _canBack ? () => _web?.goBack() : null,
        ),
        IconButton(
          tooltip: 'Forward',
          icon: const Icon(Icons.arrow_forward_rounded),
          onPressed: on && _canFwd ? () => _web?.goForward() : null,
        ),
        Expanded(
          child: TextField(
            controller: _bar,
            focusNode: _focus,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.go,
            onSubmitted: open,
            onTap: () => _bar.selection =
                TextSelection(baseOffset: 0, extentOffset: _bar.text.length),
            style: const TextStyle(fontSize: 14),
            decoration: InputDecoration(
              isDense: true,
              filled: true,
              fillColor: KC.panel,
              hintText: 'Search or type a link',
              hintStyle: const TextStyle(color: KC.mute),
              prefixIcon: const Icon(Icons.public_rounded, size: 18, color: KC.mute),
              contentPadding: const EdgeInsets.symmetric(vertical: 11),
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
            ),
          ),
        ),
        IconButton(
          tooltip: _loading ? 'Stop' : 'Reload',
          icon: Icon(_loading ? Icons.close_rounded : Icons.refresh_rounded),
          onPressed: on
              ? () {
                  if (_loading) {
                    _web?.stopLoading();
                  } else {
                    _web?.reload();
                  }
                }
              : null,
        ),
        PopupMenuButton<String>(
          icon: const Icon(Icons.more_vert_rounded),
          onSelected: (v) async {
            switch (v) {
              case 'server':
                _findWithServer();
              case 'sync':
                _syncLogin();
              case 'home':
                setState(() => _showStart = true);
              case 'copy':
                await Clipboard.setData(ClipboardData(text: _url));
                _toast('Link copied.');
              case 'clear':
                _clearData();
            }
          },
          itemBuilder: (_) => const [
            PopupMenuItem(
                value: 'server',
                child: ListTile(
                    leading: Icon(Icons.travel_explore_rounded),
                    title: Text('Find media with server'))),
            PopupMenuItem(
                value: 'sync',
                child: ListTile(
                    leading: Icon(Icons.key_rounded),
                    title: Text('Sync login to server'))),
            PopupMenuDivider(),
            PopupMenuItem(
                value: 'home',
                child: ListTile(leading: Icon(Icons.home_rounded), title: Text('Start page'))),
            PopupMenuItem(
                value: 'copy',
                child: ListTile(leading: Icon(Icons.link_rounded), title: Text('Copy link'))),
            PopupMenuItem(
                value: 'clear',
                child: ListTile(
                    leading: Icon(Icons.delete_sweep_rounded, color: KC.coral),
                    title: Text('Clear browsing data'))),
          ],
        ),
      ]),
    );
  }

  Widget _badge() {
    return Material(
      color: Colors.transparent,
      child: Ink(
        decoration: BoxDecoration(
          gradient: KC.brand,
          borderRadius: BorderRadius.circular(30),
          boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 16, offset: Offset(0, 6))],
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(30),
          onTap: _showFound,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.download_rounded, color: KC.ink, size: 20),
              const SizedBox(width: 8),
              Text('${_found.length} media found',
                  style: const TextStyle(
                      color: KC.ink, fontWeight: FontWeight.w800, fontSize: 14)),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _startPage() {
    return Container(
      color: KC.ink,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
        children: [
          const Text('Browse & catch media',
              style: TextStyle(fontSize: 28, fontWeight: FontWeight.w900, letterSpacing: -0.5)),
          const SizedBox(height: 6),
          const Text('Log in to a site, play the video, and tap the badge that appears.',
              style: TextStyle(color: KC.mute, height: 1.4)),
          const SizedBox(height: 22),
          GridView.count(
            crossAxisCount: 4,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 14,
            crossAxisSpacing: 10,
            childAspectRatio: 0.82,
            children: [
              for (final s in _sites)
                InkWell(
                  borderRadius: BorderRadius.circular(18),
                  onTap: () => open(s.$2),
                  child: Column(children: [
                    Container(
                      width: 56,
                      height: 56,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                          color: s.$3.withAlpha(60), borderRadius: BorderRadius.circular(18)),
                      child: Text(s.$1.substring(0, 1),
                          style: TextStyle(
                              color: s.$3 == const Color(0xFF495057) ? Colors.white : s.$3,
                              fontSize: 24,
                              fontWeight: FontWeight.w900)),
                    ),
                    const SizedBox(height: 8),
                    Text(s.$1,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, color: KC.mute)),
                  ]),
                ),
            ],
          ),
          const SizedBox(height: 26),
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(color: KC.panel, borderRadius: BorderRadius.circular(24)),
            child: const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('How it works', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
              SizedBox(height: 10),
              _Tip(Icons.play_circle_outline_rounded,
                  'Play a video. Files it loads are caught automatically (MP4, MP3, HLS streams).'),
              _Tip(Icons.travel_explore_rounded,
                  '⋮ → Find media with server uses yt-dlp for sites that hide their files.'),
              _Tip(Icons.key_rounded,
                  '⋮ → Sync login to server shares your login with the server, so private '
                  'posts work without a cookies.txt.'),
            ]),
          ),
        ],
      ),
    );
  }
}

class _Tip extends StatelessWidget {
  const _Tip(this.icon, this.text);
  final IconData icon;
  final String text;
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, size: 20, color: KC.aqua),
        const SizedBox(width: 12),
        Expanded(child: Text(text, style: const TextStyle(color: KC.mute, height: 1.4))),
      ]),
    );
  }
}
