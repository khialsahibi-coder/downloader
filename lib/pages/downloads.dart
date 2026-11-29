import 'package:flutter/material.dart';

import '../app_state.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets.dart';

class DownloadsPage extends StatefulWidget {
  const DownloadsPage({super.key});
  @override
  State<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends State<DownloadsPage> {
  bool _showActive = true;

  Future<void> _confirmClear(BuildContext context) async {
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: KC.panel,
        title: const Text('Clear finished downloads?'),
        content: const Text('You can keep the files on your phone or delete them too.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, 'list'),
              child: const Text('Clear list only')),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: KC.coral),
              onPressed: () => Navigator.pop(ctx, 'files'),
              child: const Text('Delete files too')),
        ],
      ),
    );
    if (choice == 'list') await AppState.I.clearFinished();
    if (choice == 'files') await AppState.I.clearFinished(deleteFiles: true);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppState.I,
      builder: (context, _) {
        final s = AppState.I;
        final active = s.activeTasks;
        final finished = s.finishedTasks;
        final list = _showActive ? active : finished;
        return ListView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
          children: [
            Row(children: [
              const Expanded(
                child: Text('Downloads',
                    style: TextStyle(fontSize: 28, fontWeight: FontWeight.w900, letterSpacing: -0.5)),
              ),
              if (!_showActive && finished.isNotEmpty)
                TextButton(
                  onPressed: () => _confirmClear(context),
                  child: const Text('Clear',
                      style: TextStyle(color: KC.coral, fontWeight: FontWeight.w700)),
                ),
            ]),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(color: KC.panel, borderRadius: BorderRadius.circular(18)),
              child: Row(children: [
                _tab('In progress', active.length, _showActive, () => setState(() => _showActive = true)),
                _tab('Finished', finished.length, !_showActive, () => setState(() => _showActive = false)),
              ]),
            ),
            const SizedBox(height: 8),
            if (list.isEmpty)
              EmptyState(
                icon: _showActive ? Icons.hourglass_empty_rounded : Icons.folder_open_rounded,
                title: _showActive ? 'Nothing downloading' : 'No finished downloads',
                body: _showActive
                    ? 'Paste a link on the Home tab and tap Save on the format you want.'
                    : 'Completed, failed and canceled downloads appear here.',
              )
            else
              for (var i = 0; i < list.length; i++) ...[
                DownloadRow(list[i]),
                if (i < list.length - 1) const RowDivider(),
              ],
          ],
        );
      },
    );
  }

  Widget _tab(String label, int n, bool selected, VoidCallback onTap) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(vertical: 11),
          decoration: BoxDecoration(
            color: selected ? KC.violet.withAlpha(120) : Colors.transparent,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Center(
            child: Text(n > 0 ? '$label  $n' : label,
                style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: selected ? Colors.white : KC.mute)),
          ),
        ),
      ),
    );
  }
}
