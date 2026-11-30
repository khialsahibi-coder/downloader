import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../app_state.dart';
import '../theme.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final TextEditingController _url =
      TextEditingController(text: AppState.I.resolverUrl);
  late final TextEditingController _token =
      TextEditingController(text: AppState.I.resolverToken);
  bool _testing = false;

  @override
  void dispose() {
    _url.dispose();
    _token.dispose();
    super.dispose();
  }

  void _save() => AppState.I.setResolver(_url.text, _token.text);

  Future<void> _test() async {
    _save();
    final base = _url.text.trim().replaceAll(RegExp(r'/+$'), '');
    if (base.isEmpty) {
      _toast('Enter the server address first.');
      return;
    }
    setState(() => _testing = true);
    try {
      final r = await Dio().get('$base/health',
          options: Options(
            headers: {if (_token.text.trim().isNotEmpty) 'X-Token': _token.text.trim()},
            receiveTimeout: const Duration(seconds: 8),
            sendTimeout: const Duration(seconds: 8),
            validateStatus: (_) => true,
          ));
      if (r.statusCode == 200) {
        final d = r.data;
        if (d is Map) {
          String yn(dynamic v) => v == true ? 'yes' : 'no';
          _toast('Connected  ·  yt-dlp ${d['yt_dlp'] ?? '?'}\n'
              'ffmpeg: ${yn(d['ffmpeg'])}   cookies (Facebook etc.): ${yn(d['cookies'])}   '
              'Telegram: ${yn(d['telegram'])}');
        } else {
          _toast('Connected. The resolver server is ready.');
        }
      } else if (r.statusCode == 401) {
        _toast('The server is reachable, but the token is wrong.');
      } else {
        _toast('The server answered with HTTP ${r.statusCode}.');
      }
    } catch (_) {
      _toast('Can’t reach the server. Check the address and your network.');
    }
    if (mounted) setState(() => _testing = false);
  }

  void _toast(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  InputDecoration _dec(String label, {String? hint}) => InputDecoration(
        labelText: label,
        hintText: hint,
        filled: true,
        fillColor: KC.ink,
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
      );

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppState.I,
      builder: (context, _) {
        final s = AppState.I;
        return ListView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
          children: [
            const Text('Settings',
                style: TextStyle(fontSize: 28, fontWeight: FontWeight.w900, letterSpacing: -0.5)),
            const SizedBox(height: 18),
            _group('Resolver server', [
              const Text(
                'Optional. Lets the app save from sites that hide their media '
                'behind scripts, by asking your own yt-dlp server (see the '
                'server folder in the project).',
                style: TextStyle(color: KC.mute, height: 1.4),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _url,
                keyboardType: TextInputType.url,
                onChanged: (_) => _save(),
                decoration: _dec('Server address', hint: 'http://192.168.1.20:8000'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _token,
                obscureText: true,
                onChanged: (_) => _save(),
                decoration: _dec('Access token (optional)'),
              ),
              const SizedBox(height: 14),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: _testing ? null : _test,
                  icon: _testing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.wifi_tethering_rounded, size: 18),
                  label: const Text('Test connection'),
                ),
              ),
            ]),
            const SizedBox(height: 16),
            _group('Downloads', [
              const Text('Downloads at the same time',
                  style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<int>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: 1, label: Text('1')),
                    ButtonSegment(value: 2, label: Text('2')),
                    ButtonSegment(value: 3, label: Text('3')),
                    ButtonSegment(value: 4, label: Text('4')),
                  ],
                  selected: {s.maxParallel},
                  onSelectionChanged: (v) => s.setParallel(v.first),
                ),
              ),
              const SizedBox(height: 16),
              const Text('Saved to', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              SelectableText(s.saveDirPath,
                  style: const TextStyle(color: KC.mute, fontSize: 12.5, height: 1.4)),
              const SizedBox(height: 6),
              const Text(
                'Use ⋮ → Share or save to… on a finished download to copy it into '
                'Downloads, Drive or any other app.',
                style: TextStyle(color: KC.mute, fontSize: 12.5, height: 1.4),
              ),
            ]),
            const SizedBox(height: 16),
            _group('About', [
              const Text('KHSDownloader 1.0.0',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
              const SizedBox(height: 6),
              const Text(
                'Save only content you own or have permission to download. '
                'Encrypted or DRM-protected streams aren’t supported.',
                style: TextStyle(color: KC.mute, height: 1.4),
              ),
            ]),
          ],
        );
      },
    );
  }

  Widget _group(String title, List<Widget> children) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(color: KC.panel, borderRadius: BorderRadius.circular(26)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
        const SizedBox(height: 12),
        ...children,
      ]),
    );
  }
}
