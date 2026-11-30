import 'package:dio/dio.dart';
import 'package:html/parser.dart' as html;

import 'models.dart';

/// Finds downloadable media for a link:
///  1. your own resolver server (yt-dlp) if one is configured in Settings,
///  2. a direct media file / HLS playlist,
///  3. media embedded in a web page (og:video, <video>, <audio>, links, JSON).
class MediaFinder {
  static final Dio _dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 15),
    receiveTimeout: const Duration(seconds: 25),
    followRedirects: true,
    validateStatus: (s) => s != null && s < 500,
    headers: {'User-Agent': kUserAgent, 'Accept-Language': 'en-US,en;q=0.9'},
  ));

  static const _video = {'mp4', 'm4v', 'webm', 'mkv', 'mov', 'avi', 'flv', '3gp', 'ts'};
  static const _audio = {'mp3', 'm4a', 'aac', 'ogg', 'opus', 'wav', 'flac', 'wma'};

  static bool isMediaExt(String e) =>
      _video.contains(e) || _audio.contains(e) || e == 'm3u8';

  static String extOf(String url) {
    final p = Uri.tryParse(url)?.path ?? '';
    final i = p.lastIndexOf('.');
    if (i < 0 || i == p.length - 1) return '';
    return p.substring(i + 1).toLowerCase();
  }

  // ------------------------------------------------------------------ entry
  static Future<MediaInfo> analyze(
    String input, {
    String resolver = '',
    String token = '',
  }) async {
    var url = input.trim();
    if (!RegExp(r'^https?://', caseSensitive: false).hasMatch(url)) {
      url = 'https://$url';
    }
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty || !uri.host.contains('.')) {
      throw Exception('That doesn’t look like a valid link.');
    }

    String? resolverError;
    if (resolver.trim().isNotEmpty) {
      try {
        return await _viaResolver(url, uri, resolver.trim(), token.trim());
      } catch (e) {
        resolverError = _msg(e);
      }
    }
    try {
      return await _scan(url, uri);
    } catch (e) {
      final m = _msg(e);
      if (resolverError != null) {
        if (m.startsWith('No downloadable media')) {
          throw Exception(resolverError);
        }
        throw Exception('Resolver server: $resolverError\nDirect scan: $m');
      }
      throw Exception(m);
    }
  }

  static String _msg(Object e) {
    if (e is DioException) {
      final data = e.response?.data;
      if (data is Map && data['detail'] != null) return '${data['detail']}';
      switch (e.type) {
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.receiveTimeout:
        case DioExceptionType.sendTimeout:
          return 'The connection timed out.';
        case DioExceptionType.connectionError:
          return 'Can’t reach the server. Check your internet connection.';
        case DioExceptionType.badResponse:
          return 'The server answered with HTTP ${e.response?.statusCode}.';
        default:
          return e.message ?? 'Network error.';
      }
    }
    return e.toString().replaceFirst('Exception: ', '');
  }

  // --------------------------------------------------------------- resolver
  static Future<MediaInfo> _viaResolver(
      String url, Uri uri, String server, String token) async {
    final base = server.replaceAll(RegExp(r'/+$'), '');
    final r = await _dio.post(
      '$base/resolve',
      data: {'url': url},
      options: Options(
        contentType: 'application/json',
        receiveTimeout: const Duration(seconds: 90),
        headers: {if (token.isNotEmpty) 'X-Token': token},
      ),
    );
    final d = r.data;
    if ((r.statusCode ?? 0) != 200 || d is! Map) {
      throw Exception(d is Map && d['detail'] != null
          ? '${d['detail']}'
          : 'Server error ${r.statusCode}');
    }
    final options = <MediaOption>[];
    for (final o in (d['options'] as List? ?? [])) {
      final m = Map<String, dynamic>.from(o as Map);
      options.add(MediaOption(
        url: m['url'] as String,
        label: m['label'] as String? ?? 'Download',
        ext: m['ext'] as String? ?? 'mp4',
        kind: m['kind'] == 'audio' ? MediaKind.audio : MediaKind.video,
        size: (m['size'] as num?)?.toInt(),
      ));
    }
    if (options.isEmpty) throw Exception('The server found no formats.');
    final dur = d['duration'] as num?;
    return MediaInfo(
      title: (d['title'] as String?)?.trim().isNotEmpty == true
          ? d['title'] as String
          : uri.host,
      sourceUrl: url,
      host: uri.host,
      thumbnail: d['thumbnail'] as String?,
      duration: dur == null ? null : fmtDuration(dur),
      uploader: d['uploader'] as String?,
      viaResolver: true,
      options: options,
    );
  }

  // ------------------------------------------------------------ direct/page
  static Future<MediaInfo> _scan(String url, Uri uri) async {
    final ext = extOf(url);
    if (isMediaExt(ext)) return _direct(url, uri, ext);

    // Probe the content type so we never download a big file as "a page".
    try {
      final h = await _dio.head(url,
          options: Options(receiveTimeout: const Duration(seconds: 8)));
      final ct = (h.headers.value('content-type') ?? '').toLowerCase();
      if (ct.startsWith('video/') ||
          ct.startsWith('audio/') ||
          ct.contains('mpegurl')) {
        return _direct(url, uri, ct.contains('mpegurl') ? 'm3u8' : _extFromMime(ct));
      }
    } catch (_) {}

    final res = await _dio.get<String>(
      url,
      options: Options(
        responseType: ResponseType.plain,
        headers: {'Accept': 'text/html,application/xhtml+xml,*/*;q=0.8'},
      ),
    );
    if ((res.statusCode ?? 200) >= 400) {
      throw Exception('The site answered with HTTP ${res.statusCode}.');
    }
    final body = res.data ?? '';
    final base = res.realUri;
    final doc = html.parse(body);
    final found = <String, MediaOption>{};

    void add(String? raw) {
      if (raw == null) return;
      final r = raw.trim().replaceAll('&amp;', '&').replaceAll(r'\/', '/');
      if (r.isEmpty ||
          r.startsWith('blob:') ||
          r.startsWith('data:') ||
          r.startsWith('javascript:')) {
        return;
      }
      Uri abs;
      try {
        abs = base.resolve(r);
      } catch (_) {
        return;
      }
      final e = extOf(abs.toString());
      if (!isMediaExt(e)) return;
      final hls = e == 'm3u8';
      final outExt = hls ? 'ts' : e;
      final kind = _audio.contains(outExt) ? MediaKind.audio : MediaKind.video;
      found.putIfAbsent(
        abs.toString(),
        () => MediaOption(
          url: abs.toString(),
          label: hls
              ? 'Stream · HLS'
              : '${kind == MediaKind.video ? 'Video' : 'Audio'} · ${outExt.toUpperCase()}',
          ext: outExt,
          kind: kind,
          hls: hls,
        ),
      );
    }

    for (final m in doc.querySelectorAll(
        'meta[property="og:video"], meta[property="og:video:url"], '
        'meta[property="og:video:secure_url"], meta[property="og:audio"], '
        'meta[property="og:audio:url"], meta[property="og:audio:secure_url"], '
        'meta[name="twitter:player:stream"]')) {
      add(m.attributes['content']);
    }
    for (final el in doc.querySelectorAll('video[src], audio[src], source[src]')) {
      add(el.attributes['src']);
    }
    for (final a in doc.querySelectorAll('a[href]')) {
      add(a.attributes['href']);
    }
    // URLs buried in inline JSON / player configs.
    final normalized = body.replaceAll(r'\/', '/').replaceAll('&amp;', '&');
    final rx = RegExp(
      r'''https?://[^\s"'<>\\)]+?\.(?:mp4|m4v|webm|mkv|mov|mp3|m4a|aac|ogg|opus|wav|flac|m3u8)(?:\?[^\s"'<>\\)]*)?''',
      caseSensitive: false,
    );
    for (final m in rx.allMatches(normalized)) {
      add(m.group(0));
    }

    if (found.isEmpty) {
      throw Exception(
          'No downloadable media found on this page.\n'
          'Many video sites load the file through scripts. Connect a resolver '
          'server in Settings to handle those links.');
    }

    final options = found.values.take(25).toList();
    await Future.wait(options.where((o) => !o.hls).take(10).map((o) async {
      o.size = await sizeOf(o.url);
    }));

    String? meta(String sel) =>
        doc.querySelector(sel)?.attributes['content']?.trim();
    final title = meta('meta[property="og:title"]') ??
        doc.querySelector('title')?.text.trim() ??
        uri.host;
    final thumbRaw =
        meta('meta[property="og:image"]') ?? meta('meta[name="twitter:image"]');
    String? thumb;
    if (thumbRaw != null && thumbRaw.isNotEmpty) {
      try {
        thumb = base.resolve(thumbRaw).toString();
      } catch (_) {}
    }
    return MediaInfo(
      title: title.isEmpty ? uri.host : title,
      sourceUrl: url,
      host: uri.host,
      thumbnail: thumb,
      options: options,
    );
  }

  static Future<MediaInfo> _direct(String url, Uri uri, String ext) async {
    final hls = ext == 'm3u8';
    final e = hls ? 'ts' : ext;
    final kind = _audio.contains(e) ? MediaKind.audio : MediaKind.video;
    final opt = MediaOption(
      url: url,
      label: hls
          ? 'Stream · HLS'
          : '${kind == MediaKind.video ? 'Video' : 'Audio'} · ${e.toUpperCase()}',
      ext: e,
      kind: kind,
      hls: hls,
    );
    if (!hls) opt.size = await sizeOf(url);
    return MediaInfo(
      title: _fileName(uri),
      sourceUrl: url,
      host: uri.host,
      options: [opt],
    );
  }

  static String _fileName(Uri uri) {
    var n = uri.pathSegments.isEmpty ? '' : uri.pathSegments.last;
    try {
      n = Uri.decodeComponent(n);
    } catch (_) {}
    final i = n.lastIndexOf('.');
    if (i > 0) n = n.substring(0, i);
    return n.trim().isEmpty ? uri.host : n.trim();
  }

  static Future<int?> sizeOf(String url, {Map<String, String>? headers}) async {
    try {
      final h = await _dio.head(url,
          options: Options(
              receiveTimeout: const Duration(seconds: 5), headers: headers));
      return int.tryParse(h.headers.value('content-length') ?? '');
    } catch (_) {
      return null;
    }
  }

  static String _extFromMime(String ct) {
    if (ct.contains('webm')) return 'webm';
    if (ct.contains('mpeg') && ct.startsWith('audio/')) return 'mp3';
    if (ct.contains('mp4') && ct.startsWith('audio/')) return 'm4a';
    if (ct.contains('aac')) return 'aac';
    if (ct.contains('ogg')) return 'ogg';
    if (ct.contains('wav')) return 'wav';
    if (ct.contains('flac')) return 'flac';
    return ct.startsWith('audio/') ? 'mp3' : 'mp4';
  }
}
