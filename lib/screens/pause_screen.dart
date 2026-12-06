import 'dart:async';

import 'package:flutter/material.dart';

import '../services/app_opener.dart';
import '../services/native_launcher.dart';
import '../services/repo.dart';
import '../services/settings.dart';

/// Shown instead of launching a distracting app (Instagram by default).
/// A short wait, today's minutes against the daily limit, and the top task as an alternative.
class PauseScreen extends StatefulWidget {
  const PauseScreen({super.key, required this.app, required this.settings});
  final AppInfo app;
  final UserSettings settings;

  @override
  State<PauseScreen> createState() => _PauseScreenState();
}

class _PauseScreenState extends State<PauseScreen> {
  final _reason = TextEditingController();
  Timer? _timer;
  int _todayMinutes = 0;
  String? _task;
  bool _loading = true;
  bool _logged = false;
  late final bool _workHours = widget.settings.work.isWorkTime();
  late final bool _lateNight = widget.settings.work.isLateNight();
  bool get _strict => _workHours || _lateNight;
  bool get _overLimit => _todayMinutes >= widget.settings.dailyLimitMinutes;
  int _left = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final results = await Future.wait([
      NativeLauncher.usageToday().catchError((_) => (apps: <AppUsage>[], unlocks: 0)),
      Repo.instance.topOpenTask().catchError((_) => null),
    ]);
    final usage = results[0] as ({List<AppUsage> apps, int unlocks});
    if (!mounted) return;
    setState(() {
      _todayMinutes = usage.apps
          .where((a) => a.packageName == widget.app.packageName)
          .fold<int>(0, (s, a) => s + a.minutes);
      _task = results[1] as String?;
      _loading = false;
      _left = _overLimit ? 60 : (_strict ? 30 : 10);
    });
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return;
      setState(() => _left = _left > 0 ? _left - 1 : 0);
      if (_left == 0) t.cancel();
    });
  }

  void _log(bool opened) {
    if (_logged) return;
    _logged = true;
    Repo.instance.logDistraction(
      app: widget.app.packageName,
      opened: opened,
      reason: _reason.text.trim(),
      workHours: _workHours,
    );
  }

  @override
  void dispose() {
    _log(false); // closed with Back or "Do this instead"
    _timer?.cancel();
    _reason.dispose();
    super.dispose();
  }

  void _home() => Navigator.of(context).popUntil((r) => r.isFirst);

  bool get _canOpen => !_loading && _left == 0 && (!_strict || _reason.text.trim().isNotEmpty);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final limit = widget.settings.dailyLimitMinutes;
    final when = _workHours
        ? 'It\'s work time (until ${widget.settings.work.end}).'
        : _lateNight
            ? 'It\'s late. Sleep now protects Fajr.'
            : 'Take a breath first.';
    return Scaffold(
      appBar: AppBar(title: Text('Pause before ${widget.app.label}')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.all(24), children: [
              Text('$_todayMinutes / $limit min today',
                  style: theme.textTheme.headlineMedium
                      ?.copyWith(color: _overLimit ? theme.colorScheme.error : null)),
              const SizedBox(height: 8),
              LinearProgressIndicator(value: (_todayMinutes / limit).clamp(0, 1).toDouble()),
              const SizedBox(height: 16),
              Text(_overLimit ? 'You\'re over today\'s limit. $when' : when,
                  style: theme.textTheme.titleMedium),
              const SizedBox(height: 24),
              if (_task != null)
                Card(
                  color: theme.colorScheme.secondaryContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Your top task', style: theme.textTheme.labelLarge),
                      const SizedBox(height: 6),
                      Text(_task!, style: theme.textTheme.titleMedium),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        icon: const Icon(Icons.task_alt),
                        label: const Text('Do this instead'),
                        onPressed: _home,
                      ),
                    ]),
                  ),
                ),
              const SizedBox(height: 24),
              if (_strict) ...[
                TextField(
                  controller: _reason,
                  decoration: const InputDecoration(
                    labelText: 'Why do you need it right now? (one line)',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 16),
              ],
              OutlinedButton(
                onPressed: _canOpen
                    ? () async {
                        _log(true);
                        _home();
                        await AppOpener.launchDistracting(widget.app);
                      }
                    : null,
                child: Text(_left > 0 ? 'Open for 10 min (wait ${_left}s)' : 'Open for 10 min'),
              ),
              const SizedBox(height: 8),
              TextButton(onPressed: _home, child: const Text('Not now')),
            ]),
    );
  }
}
