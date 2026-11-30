import 'package:dio/dio.dart';

const kUserAgent =
    'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36';

enum MediaKind { video, audio }

enum TaskStatus { queued, preparing, downloading, done, failed, canceled }

class MediaOption {
  final String url;
  final String label;
  final String ext;
  final MediaKind kind;
  final bool hls;
  final Map<String, String>? headers; // e.g. Referer / Cookie for sniffed media
  final String? detail;
  int? size;
  MediaOption({
    required this.url,
    required this.label,
    required this.ext,
    required this.kind,
    this.hls = false,
    this.size,
    this.headers,
    this.detail,
  });
}

class MediaInfo {
  final String title;
  final String sourceUrl;
  final String host;
  final String? thumbnail;
  final String? duration;
  final String? uploader;
  final bool viaResolver;
  final List<MediaOption> options;
  MediaInfo({
    required this.title,
    required this.sourceUrl,
    required this.host,
    required this.options,
    this.thumbnail,
    this.duration,
    this.uploader,
    this.viaResolver = false,
  });
}

class DownloadTask {
  final String id;
  final String title;
  final String url;
  final String sourceUrl;
  final String host;
  final String ext;
  final MediaKind kind;
  final bool hls;
  final DateTime createdAt;
  final Map<String, String>? headers;
  String? thumbnail;
  String? path;
  String? error;
  TaskStatus status;
  int received = 0; // bytes, or segments for HLS
  int total = 0; // 0 = unknown
  int bytes = 0; // bytes written so far
  double speed = 0; // bytes / second
  CancelToken? cancelToken;

  DownloadTask({
    required this.id,
    required this.title,
    required this.url,
    required this.sourceUrl,
    required this.host,
    required this.ext,
    required this.kind,
    required this.hls,
    this.headers,
    this.thumbnail,
    this.status = TaskStatus.queued,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  bool get active =>
      status == TaskStatus.queued ||
      status == TaskStatus.preparing ||
      status == TaskStatus.downloading;

  double get progress =>
      total > 0 ? (received / total).clamp(0.0, 1.0).toDouble() : 0.0;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'url': url,
        'sourceUrl': sourceUrl,
        'host': host,
        'ext': ext,
        'kind': kind.name,
        'hls': hls,
        'headers': headers,
        'thumbnail': thumbnail,
        'path': path,
        'status': status.name,
        'bytes': bytes,
        'error': error,
        'createdAt': createdAt.toIso8601String(),
      };

  factory DownloadTask.fromJson(Map<String, dynamic> j) {
    final t = DownloadTask(
      id: j['id'] as String,
      title: j['title'] as String? ?? 'Untitled',
      url: j['url'] as String? ?? '',
      sourceUrl: j['sourceUrl'] as String? ?? '',
      host: j['host'] as String? ?? '',
      ext: j['ext'] as String? ?? 'mp4',
      kind: MediaKind.values.firstWhere((k) => k.name == j['kind'],
          orElse: () => MediaKind.video),
      hls: j['hls'] as bool? ?? false,
      headers: (j['headers'] as Map?)?.map((k, v) => MapEntry('$k', '$v')),
      thumbnail: j['thumbnail'] as String?,
      status: TaskStatus.values.firstWhere((s) => s.name == j['status'],
          orElse: () => TaskStatus.failed),
      createdAt: DateTime.tryParse(j['createdAt'] as String? ?? ''),
    );
    t.path = j['path'] as String?;
    t.bytes = (j['bytes'] as num?)?.toInt() ?? 0;
    t.error = j['error'] as String?;
    return t;
  }
}

// ----------------------------------------------------------------- formatting
String fmtBytes(num b) {
  if (b <= 0) return '0 B';
  const u = ['B', 'KB', 'MB', 'GB', 'TB'];
  var v = b.toDouble();
  var i = 0;
  while (v >= 1024 && i < u.length - 1) {
    v /= 1024;
    i++;
  }
  return '${v.toStringAsFixed(v >= 100 || i == 0 ? 0 : 1)} ${u[i]}';
}

String fmtSpeed(double bps) => '${fmtBytes(bps)}/s';

String fmtDuration(num seconds) {
  final s = seconds.round();
  final h = s ~/ 3600;
  final m = (s % 3600) ~/ 60;
  final sec = s % 60;
  String two(int n) => n.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(sec)}' : '$m:${two(sec)}';
}
