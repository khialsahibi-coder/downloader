import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'hls.dart';
import 'models.dart';

class AppState extends ChangeNotifier {
  AppState._();
  static final AppState I = AppState._();

  late SharedPreferences _p;
  final List<DownloadTask> tasks = [];
  String resolverUrl = '';
  String resolverToken = '';
  int maxParallel = 2;
  String saveDirPath = '';

  final Dio _dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 20),
    followRedirects: true,
    headers: {'User-Agent': kUserAgent},
  ));
  final Map<String, List<int>> _marks = {};
  int _lastNotify = 0;

  // ------------------------------------------------------------------- init
  Future<void> init() async {
    _p = await SharedPreferences.getInstance();
    resolverUrl = _p.getString('resolverUrl') ?? '';
    resolverToken = _p.getString('resolverToken') ?? '';
    maxParallel = _p.getInt('maxParallel') ?? 2;
    final raw = _p.getString('tasks');
    if (raw != null) {
      try {
        for (final j in jsonDecode(raw) as List) {
          final t = DownloadTask.fromJson(Map<String, dynamic>.from(j as Map));
          if (t.active) {
            t.status = TaskStatus.failed;
            t.error = 'Interrupted. Tap retry to start again.';
          }
          tasks.add(t);
        }
      } catch (_) {}
    }
    saveDirPath = (await _dir()).path;
  }

  Future<Directory> _dir() async {
    Directory? base;
    try {
      base = await getExternalStorageDirectory();
    } catch (_) {}
    base ??= await getApplicationDocumentsDirectory();
    final d = Directory('${base.path}/KHSDownloader');
    if (!await d.exists()) await d.create(recursive: true);
    return d;
  }

  void _persist() {
    try {
      _p.setString('tasks', jsonEncode(tasks.map((t) => t.toJson()).toList()));
    } catch (_) {}
  }

  // --------------------------------------------------------------- settings
  void setResolver(String url, String token) {
    resolverUrl = url.trim();
    resolverToken = token.trim();
    _p.setString('resolverUrl', resolverUrl);
    _p.setString('resolverToken', resolverToken);
    notifyListeners();
  }

  void setParallel(int n) {
    maxParallel = n.clamp(1, 4);
    _p.setInt('maxParallel', maxParallel);
    _pump();
    notifyListeners();
  }

  // ------------------------------------------------------------------ stats
  List<DownloadTask> get activeTasks => tasks.where((t) => t.active).toList();
  List<DownloadTask> get doneTasks =>
      tasks.where((t) => !t.active && t.status == TaskStatus.done).toList();
  List<DownloadTask> get finishedTasks =>
      tasks.where((t) => !t.active).toList();
  int get videoCount => doneTasks.where((t) => t.kind == MediaKind.video).length;
  int get audioCount => doneTasks.where((t) => t.kind == MediaKind.audio).length;
  int get storageBytes => doneTasks.fold(0, (s, t) => s + t.bytes);
  double get totalSpeed => tasks
      .where((t) => t.status == TaskStatus.downloading)
      .fold(0.0, (s, t) => s + t.speed);

  // ------------------------------------------------------------------ queue
  void enqueue(MediaInfo info, MediaOption o) {
    final t = DownloadTask(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      title: info.title,
      url: o.url,
      sourceUrl: info.sourceUrl,
      host: info.host,
      ext: o.ext,
      kind: o.kind,
      hls: o.hls,
      headers: o.headers,
      thumbnail: info.thumbnail,
    );
    tasks.insert(0, t);
    _persist();
    _pump();
    notifyListeners();
  }

  void _pump() {
    final running = tasks
        .where((t) =>
            t.status == TaskStatus.preparing ||
            t.status == TaskStatus.downloading)
        .length;
    var slots = maxParallel - running;
    for (final t in tasks.reversed) {
      if (slots <= 0) break;
      if (t.status == TaskStatus.queued) {
        slots--;
        t.status = TaskStatus.preparing;
        _run(t);
      }
    }
  }

  Future<void> _run(DownloadTask t) async {
    final cancel = CancelToken();
    t.cancelToken = cancel;
    t.error = null;
    t.received = 0;
    t.total = 0;
    t.bytes = 0;
    t.speed = 0;
    notifyListeners();
    try {
      final dir = await _dir();
      final path = await _uniquePath(dir, t.title, t.ext);
      t.path = path;
      final headers = <String, String>{
        'User-Agent': kUserAgent,
        'Referer': t.sourceUrl,
        ...?t.headers,
      };
      if (t.hls) {
        await Hls.download(_dio, t.url, path, headers, cancel,
            (done, total, bytes) => _progress(t, done, total, bytes));
      } else {
        await _dio.download(
          t.url,
          path,
          cancelToken: cancel,
          deleteOnError: true,
          options: Options(headers: headers),
          onReceiveProgress: (r, total) =>
              _progress(t, r, total < 0 ? 0 : total, r),
        );
      }
      final f = File(path);
      t.bytes = await f.exists() ? await f.length() : t.bytes;
      t.status = TaskStatus.done;
      t.received = t.total = 1;
      t.speed = 0;
    } on DioException catch (e) {
      await _cleanup(t);
      if (CancelToken.isCancel(e)) {
        t.status = TaskStatus.canceled;
      } else {
        t.status = TaskStatus.failed;
        t.error = e.response?.statusCode != null
            ? 'The server refused the download (HTTP ${e.response?.statusCode}).'
            : (e.message ?? 'Network error.');
      }
    } catch (e) {
      await _cleanup(t);
      if (cancel.isCancelled) {
        t.status = TaskStatus.canceled;
      } else {
        t.status = TaskStatus.failed;
        t.error = e.toString().replaceFirst('Exception: ', '');
      }
    } finally {
      t.cancelToken = null;
      t.speed = 0;
      _marks.remove(t.id);
      _persist();
      _pump();
      notifyListeners();
    }
  }

  void _progress(DownloadTask t, int received, int total, int bytes) {
    if (t.status == TaskStatus.preparing) t.status = TaskStatus.downloading;
    t.received = received;
    t.total = total;
    t.bytes = bytes;
    final now = DateTime.now().millisecondsSinceEpoch;
    final m = _marks[t.id];
    if (m == null) {
      _marks[t.id] = [now, bytes];
    } else if (now - m[0] >= 700) {
      t.speed = (bytes - m[1]) * 1000 / (now - m[0]);
      _marks[t.id] = [now, bytes];
    }
    if (now - _lastNotify > 150) {
      _lastNotify = now;
      notifyListeners();
    }
  }

  Future<void> _cleanup(DownloadTask t) async {
    try {
      if (t.path != null) {
        final f = File(t.path!);
        if (await f.exists()) await f.delete();
      }
    } catch (_) {}
    t.path = null;
  }

  Future<String> _uniquePath(Directory dir, String title, String ext) async {
    var name = title.replaceAll(RegExp(r'[\\/:*?"<>|\r\n\t]'), '_').trim();
    if (name.length > 80) name = name.substring(0, 80).trim();
    if (name.isEmpty) name = 'download';
    var p = '${dir.path}/$name.$ext';
    var n = 1;
    while (await File(p).exists()) {
      p = '${dir.path}/$name ($n).$ext';
      n++;
    }
    return p;
  }

  // ---------------------------------------------------------------- actions
  void cancel(DownloadTask t) {
    if (t.cancelToken != null) {
      t.cancelToken!.cancel('user');
    } else if (t.status == TaskStatus.queued) {
      t.status = TaskStatus.canceled;
      _persist();
      notifyListeners();
    }
  }

  void retry(DownloadTask t) {
    t.status = TaskStatus.queued;
    t.error = null;
    _persist();
    _pump();
    notifyListeners();
  }

  Future<void> remove(DownloadTask t, {bool deleteFile = false}) async {
    if (t.active) cancel(t);
    if (deleteFile && t.path != null) {
      try {
        final f = File(t.path!);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
    tasks.remove(t);
    _persist();
    notifyListeners();
  }

  Future<void> clearFinished({bool deleteFiles = false}) async {
    for (final t in List.of(finishedTasks)) {
      await remove(t, deleteFile: deleteFiles);
    }
  }

  Future<bool> fileExists(DownloadTask t) async =>
      t.path != null && await File(t.path!).exists();
}
