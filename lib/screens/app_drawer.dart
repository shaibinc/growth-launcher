import 'package:flutter/material.dart';

import '../services/app_opener.dart';
import '../services/native_launcher.dart';
import '../services/repo.dart';
import '../services/settings.dart';

/// All launchable apps, most used (last 7 days) first. Long-press to pin or unpin.
/// Distracting apps sit greyed in their own section at the bottom and cannot be pinned.
class AppDrawerScreen extends StatefulWidget {
  const AppDrawerScreen({super.key, required this.apps});
  final List<AppInfo> apps;

  @override
  State<AppDrawerScreen> createState() => _AppDrawerScreenState();
}

class _AppDrawerScreenState extends State<AppDrawerScreen> {
  static const _days = 7;
  static Map<String, int> _cache = {}; // last result, so the list is sorted instantly next time
  String _q = '';
  Map<String, int> _week = _cache;

  @override
  void initState() {
    super.initState();
    NativeLauncher.usageRange(_days).then((m) {
      _cache = m;
      if (mounted) setState(() => _week = m);
    }).catchError((_) {});
  }

  int _avg(String pkg) => ((_week[pkg] ?? 0) / _days).round();

  @override
  Widget build(BuildContext context) {
    final q = _q.toLowerCase();
    final apps = widget.apps.where((a) => a.label.toLowerCase().contains(q)).toList()
      ..sort((a, b) {
        final byUse = (_week[b.packageName] ?? 0).compareTo(_week[a.packageName] ?? 0);
        return byUse != 0 ? byUse : a.label.toLowerCase().compareTo(b.label.toLowerCase());
      });
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Search apps', border: InputBorder.none),
          onChanged: (v) => setState(() => _q = v),
        ),
      ),
      body: StreamBuilder<UserSettings>(
        stream: Repo.instance.watchSettings(),
        builder: (context, snap) {
          final s = snap.data ?? UserSettings(null);
          final normal = apps.where((a) => !s.isDistracting(a.packageName)).toList();
          final distracting = apps.where((a) => s.isDistracting(a.packageName)).toList();
          return ListView(children: [
            ...normal.map((a) => _tile(a, s, distracting: false)),
            if (distracting.isNotEmpty) ...[
              const Divider(height: 32),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                child: Text('Distracting', style: Theme.of(context).textTheme.labelLarge),
              ),
              ...distracting.map((a) => _tile(a, s, distracting: true)),
            ],
          ]);
        },
      ),
    );
  }

  Widget _tile(AppInfo a, UserSettings s, {required bool distracting}) {
    final isPinned = s.pinned.contains(a.packageName);
    final avg = _avg(a.packageName);
    final icon = a.icon != null ? Image.memory(a.icon!, width: 36, height: 36) : const Icon(Icons.android);
    return Opacity(
      opacity: distracting ? 0.45 : 1,
      child: ListTile(
        leading: distracting
            ? ColorFiltered(
                colorFilter: const ColorFilter.matrix(<double>[
                  0.33, 0.33, 0.33, 0, 0, //
                  0.33, 0.33, 0.33, 0, 0, //
                  0.33, 0.33, 0.33, 0, 0, //
                  0, 0, 0, 1, 0,
                ]),
                child: icon)
            : icon,
        title: Text(a.label),
        subtitle: avg > 0 ? Text('$avg min/day') : null,
        trailing: isPinned && !distracting ? const Icon(Icons.push_pin, size: 18) : null,
        onTap: () async {
          if (distracting) {
            await AppOpener.open(context, a); // Pause screen first
          } else {
            Navigator.pop(context);
            await NativeLauncher.launch(a.packageName);
          }
        },
        onLongPress: () {
          if (distracting) {
            ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Distracting apps can\'t be pinned to home.')));
            return;
          }
          Repo.instance.togglePin(a.packageName, !isPinned);
        },
      ),
    );
  }
}
