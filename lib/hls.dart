import 'dart:io';

import 'package:dio/dio.dart';

/// Minimal HLS downloader: picks the best variant, downloads every segment
/// in order and writes one .ts file. Encrypted (AES-128 / DRM) streams are
/// rejected with a clear message.
class Hls {
  static Future<String> _text(Dio dio, String url, Map<String, String> headers,
      CancelToken cancel) async {
    final r = await dio.get<String>(url,
        cancelToken: cancel,
        options: Options(responseType: ResponseType.plain, headers: headers));
    if ((r.statusCode ?? 200) >= 400) {
      throw Exception('Playlist request failed (HTTP ${r.statusCode}).');
    }
    return r.data ?? '';
  }

  static Future<void> download(
    Dio dio,
    String playlistUrl,
    String path,
    Map<String, String> headers,
    CancelToken cancel,
    void Function(int done, int total, int bytes) onProgress,
  ) async {
    var url = playlistUrl;
    var text = await _text(dio, url, headers, cancel);

    if (text.contains('#EXT-X-STREAM-INF')) {
      final lines = text.split('\n').map((e) => e.trim()).toList();
      var best = -1;
      String? bestUrl;
      for (var i = 0; i < lines.length; i++) {
        if (!lines[i].startsWith('#EXT-X-STREAM-INF')) continue;
        final bw = int.tryParse(
                RegExp(r'BANDWIDTH=(\d+)').firstMatch(lines[i])?.group(1) ?? '') ??
            0;
        var j = i + 1;
        while (j < lines.length && (lines[j].isEmpty || lines[j].startsWith('#'))) {
          j++;
        }
        if (j < lines.length && bw > best) {
          best = bw;
          bestUrl = Uri.parse(url).resolve(lines[j]).toString();
        }
      }
      if (bestUrl == null) throw Exception('The playlist is empty.');
      url = bestUrl;
      text = await _text(dio, url, headers, cancel);
    }

    if (RegExp(r'#EXT-X-KEY:.*METHOD=(?!NONE)').hasMatch(text)) {
      throw Exception('This stream is encrypted and can’t be downloaded.');
    }

    final base = Uri.parse(url);
    final segs = <String>[];
    String? init;
    for (final raw in text.split('\n')) {
      final l = raw.trim();
      if (l.isEmpty) continue;
      if (l.startsWith('#EXT-X-MAP')) {
        final m = RegExp(r'URI="([^"]+)"').firstMatch(l);
        if (m != null) init = base.resolve(m.group(1)!).toString();
        continue;
      }
      if (l.startsWith('#')) continue;
      segs.add(base.resolve(l).toString());
    }
    if (segs.isEmpty) throw Exception('No segments found in the playlist.');

    final all = [if (init != null) init, ...segs];
    final sink = File(path).openWrite();
    try {
      var bytes = 0;
      for (var i = 0; i < all.length; i++) {
        if (cancel.isCancelled) {
          throw cancel.cancelError ??
              DioException.requestCancelled(
                requestOptions: RequestOptions(path: all[i]),
                reason: 'Cancelled',
              );
        }
        List<int>? data;
        for (var attempt = 0; attempt < 3; attempt++) {
          try {
            final r = await dio.get<List<int>>(all[i],
                cancelToken: cancel,
                options: Options(
                    responseType: ResponseType.bytes, headers: headers));
            data = r.data;
            break;
          } on DioException catch (e) {
            if (cancel.isCancelled || e.type == DioExceptionType.cancel) {
              rethrow;
            }
            if (attempt == 2) rethrow;
            await Future.delayed(Duration(milliseconds: 300 * (attempt + 1)));
          }
        }
        final chunk = data ?? const <int>[];
        sink.add(chunk);
        bytes += chunk.length;
        onProgress(i + 1, all.length, bytes);
      }
    } finally {
      await sink.flush();
      await sink.close();
    }
  }
}
