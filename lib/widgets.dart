import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:share_plus/share_plus.dart';

import 'app_state.dart';
import 'models.dart';
import 'theme.dart';

// ------------------------------------------------------------- equalizer bars
/// Hero backdrop. Bars rise with download activity (energy 0..1).
class EqPainter extends CustomPainter {
  EqPainter(this.t, this.energy);
  final double t;
  final double energy;

  @override
  void paint(Canvas canvas, Size size) {
    const n = 30;
    final slot = size.width / n;
    final w = slot * 0.46;
    final paint = Paint()..color = Colors.white.withAlpha(38);
    for (var i = 0; i < n; i++) {
      final wave = 0.5 + 0.5 * math.sin(t * 2 * math.pi * (1 + (i % 5) * 0.35) + i * 0.7);
      final h = size.height * (0.12 + 0.88 * wave) * (0.3 + 0.7 * energy);
      final x = i * slot + (slot - w) / 2;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromLTWH(x, size.height - h, w, h), Radius.circular(w / 2)),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(EqPainter old) => old.t != t || old.energy != energy;
}

// -------------------------------------------------------------- ring progress
class RingPainter extends CustomPainter {
  RingPainter(this.value);
  final double value;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 4.5;
    final rect = Offset.zero & size;
    final c = rect.center;
    final r = (size.shortestSide - stroke) / 2;
    canvas.drawCircle(
        c,
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..color = Colors.white.withAlpha(30));
    final sweep = 2 * math.pi * value.clamp(0.0, 1.0);
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: r),
      -math.pi / 2,
      sweep,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = stroke
        ..shader = SweepGradient(
          startAngle: 0,
          endAngle: 2 * math.pi,
          colors: const [KC.violet, KC.aqua],
          transform: const GradientRotation(-math.pi / 2),
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(RingPainter old) => old.value != value;
}

class Ring extends StatelessWidget {
  const Ring({super.key, required this.value, this.size = 46});
  final double value;
  final double size;
  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: Stack(alignment: Alignment.center, children: [
        CustomPaint(size: Size.square(size), painter: RingPainter(value)),
        Text('${(value * 100).round()}',
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
      ]),
    );
  }
}

// --------------------------------------------------------------------- buttons
class GradientButton extends StatelessWidget {
  const GradientButton(
      {super.key, required this.label, required this.onTap, this.compact = false, this.icon});
  final String label;
  final VoidCallback? onTap;
  final bool compact;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: onTap == null ? 0.5 : 1,
      child: Material(
        color: Colors.transparent,
        child: Ink(
          decoration: BoxDecoration(
            gradient: KC.brand,
            borderRadius: BorderRadius.circular(compact ? 12 : 16),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(compact ? 12 : 16),
            onTap: onTap,
            child: Padding(
              padding: EdgeInsets.symmetric(
                  horizontal: compact ? 16 : 24, vertical: compact ? 9 : 15),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (icon != null) ...[
                  Icon(icon, size: 18, color: KC.ink),
                  const SizedBox(width: 8),
                ],
                Text(label,
                    style: TextStyle(
                        color: KC.ink,
                        fontWeight: FontWeight.w800,
                        fontSize: compact ? 13 : 15)),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

// ----------------------------------------------------------------- thumbnails
class Thumb extends StatelessWidget {
  const Thumb(this.t, {super.key, this.size = 56});
  final DownloadTask t;
  final double size;
  @override
  Widget build(BuildContext context) {
    final audio = t.kind == MediaKind.audio;
    final fallback = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
          gradient: audio ? KC.warm : KC.brand,
          borderRadius: BorderRadius.circular(16)),
      child: Icon(audio ? Icons.music_note_rounded : Icons.play_arrow_rounded,
          color: KC.ink, size: size * 0.5),
    );
    if (t.thumbnail == null) return fallback;
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: Image.network(t.thumbnail!,
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => fallback),
    );
  }
}

// -------------------------------------------------------------- download row
Future<void> openTask(BuildContext context, DownloadTask t) async {
  if (t.path == null || !await AppState.I.fileExists(t)) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('The file was moved or deleted.')));
    }
    return;
  }
  final r = await OpenFilex.open(t.path!);
  if (r.type != ResultType.done && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(r.type == ResultType.noAppToOpen
            ? 'No app installed can play this file. Try Share instead.'
            : 'Couldn’t open the file.')));
  }
}

Future<void> shareTask(BuildContext context, DownloadTask t) async {
  if (t.path == null || !await AppState.I.fileExists(t)) return;
  await Share.shareXFiles([XFile(t.path!)], text: t.title);
}

class DownloadRow extends StatelessWidget {
  const DownloadRow(this.t, {super.key});
  final DownloadTask t;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: t.status == TaskStatus.done ? () => openTask(context, t) : null,
      borderRadius: BorderRadius.circular(18),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(children: [
          Thumb(t),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(t.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15, height: 1.2)),
              const SizedBox(height: 4),
              _subtitle(),
            ]),
          ),
          const SizedBox(width: 8),
          _trailing(context),
        ]),
      ),
    );
  }

  Widget _subtitle() {
    const style = TextStyle(color: KC.mute, fontSize: 12.5, height: 1.2);
    switch (t.status) {
      case TaskStatus.queued:
        return const Text('Waiting in queue', style: style);
      case TaskStatus.preparing:
        return const Text('Getting the file ready…', style: style);
      case TaskStatus.downloading:
        final parts = <String>[
          if (t.total > 0) '${(t.progress * 100).round()}%',
          fmtBytes(t.bytes),
          if (t.speed > 0) fmtSpeed(t.speed),
        ];
        return Text(parts.join('  ·  '), style: style.copyWith(color: KC.aqua));
      case TaskStatus.done:
        return Text('${fmtBytes(t.bytes)}  ·  ${t.ext.toUpperCase()}  ·  ${t.host}',
            style: style);
      case TaskStatus.failed:
        return Text(t.error ?? 'Download failed.',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: style.copyWith(color: KC.coral));
      case TaskStatus.canceled:
        return const Text('Canceled', style: style);
    }
  }

  Widget _trailing(BuildContext context) {
    final s = AppState.I;
    switch (t.status) {
      case TaskStatus.queued:
      case TaskStatus.preparing:
      case TaskStatus.downloading:
        return Row(mainAxisSize: MainAxisSize.min, children: [
          if (t.status == TaskStatus.downloading && t.total > 0)
            Ring(value: t.progress)
          else
            const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2.5, color: KC.aqua)),
          IconButton(
            tooltip: 'Cancel',
            icon: const Icon(Icons.close_rounded, color: KC.mute),
            onPressed: () => s.cancel(t),
          ),
        ]);
      case TaskStatus.failed:
      case TaskStatus.canceled:
        return Row(mainAxisSize: MainAxisSize.min, children: [
          IconButton(
            tooltip: 'Try again',
            icon: const Icon(Icons.refresh_rounded, color: KC.aqua),
            onPressed: () => s.retry(t),
          ),
          IconButton(
            tooltip: 'Remove',
            icon: const Icon(Icons.delete_outline_rounded, color: KC.mute),
            onPressed: () => s.remove(t),
          ),
        ]);
      case TaskStatus.done:
        return PopupMenuButton<String>(
          icon: const Icon(Icons.more_vert_rounded, color: KC.mute),
          onSelected: (v) async {
            if (v == 'open') await openTask(context, t);
            if (v == 'share') await shareTask(context, t);
            if (v == 'list') await s.remove(t);
            if (v == 'delete') await s.remove(t, deleteFile: true);
          },
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'open', child: Text('Open')),
            PopupMenuItem(value: 'share', child: Text('Share or save to…')),
            PopupMenuItem(value: 'list', child: Text('Remove from list')),
            PopupMenuItem(value: 'delete', child: Text('Delete file')),
          ],
        );
    }
  }
}

class RowDivider extends StatelessWidget {
  const RowDivider({super.key});
  @override
  Widget build(BuildContext context) =>
      const Divider(height: 1, thickness: 1, color: KC.line);
}

// -------------------------------------------------------------- empty states
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, required this.body});
  final IconData icon;
  final String title;
  final String body;
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 24),
      child: Column(children: [
        Container(
          width: 64,
          height: 64,
          decoration: BoxDecoration(
              color: KC.panel, borderRadius: BorderRadius.circular(22)),
          child: Icon(icon, color: KC.aqua, size: 30),
        ),
        const SizedBox(height: 16),
        Text(title,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        Text(body,
            textAlign: TextAlign.center,
            style: const TextStyle(color: KC.mute, height: 1.4)),
      ]),
    );
  }
}
