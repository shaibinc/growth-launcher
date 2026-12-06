import 'dart:async';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../services/app_opener.dart';
import '../services/native_launcher.dart';
import '../services/prayer_service.dart';
import '../services/repo.dart';
import '../services/settings.dart';
import 'app_drawer.dart';
import 'checkin_screen.dart';
import 'usage_screen.dart';

/// The launcher's home screen: clock, next prayer, coach, tasks, pinned apps and a dock.
/// Swipe up anywhere to open all apps.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  final _prayers = PrayerService();
  Timer? _tick;
  List<AppInfo> _apps = [];
  List<AppInfo> _dock = [];
  bool _planning = false;
  bool _isDefault = true;
  UserSettings _settings = UserSettings(null);
  StreamSubscription<UserSettings>? _settingsSub;
  ({String label, int minutes})? _overrun; // distracting app used past its 10 minutes

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _tick = Timer.periodic(const Duration(seconds: 20), (_) => setState(() {}));
    _loadApps();
    _checkDefault();
    Repo.instance.seedIfNeeded();
    Repo.instance.syncUsageToday();
    _settingsSub = Repo.instance.watchSettings().listen((s) {
      if (mounted) setState(() => _settings = s);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _settingsSub?.cancel();
    _tick?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkDefault();
      setState(() {});
      Repo.instance.syncUsageToday(); // every return home refreshes today's usage
      _checkDistractingSession();
    }
  }

  /// Back home after opening a distracting app "for 10 min": if it ran longer, say so gently.
  Future<void> _checkDistractingSession() async {
    final s = AppOpener.lastSession;
    if (s == null) return;
    AppOpener.lastSession = null;
    final used = await NativeLauncher.minutesSince(s.packageName, s.startedAt);
    if (used <= 10) return;
    final today = await NativeLauncher.usageToday();
    final minutes = today.apps
        .where((a) => a.packageName == s.packageName)
        .fold<int>(0, (sum, a) => sum + a.minutes);
    if (mounted) setState(() => _overrun = (label: s.label, minutes: minutes));
  }

  Future<void> _checkDefault() async {
    final d = await NativeLauncher.isDefaultHome();
    if (mounted && d != _isDefault) setState(() => _isDefault = d);
  }

  Widget _defaultBanner(ThemeData theme) => Card(
        color: theme.colorScheme.primaryContainer,
        child: ListTile(
          leading: const Icon(Icons.home_outlined),
          title: const Text('Make Growth Launcher your home screen'),
          subtitle: const Text('Then the Home button always opens your goals, not Instagram.'),
          trailing: FilledButton(onPressed: NativeLauncher.requestDefaultHome, child: const Text('Set')),
        ),
      );

  Future<void> _loadApps() async {
    final results = await Future.wait([NativeLauncher.installedApps(), NativeLauncher.dockApps()]);
    if (!mounted) return;
    setState(() {
      _apps = results[0];
      _dock = results[1];
    });
  }

  void _openDrawer() => Navigator.push(
        context,
        PageRouteBuilder(
          pageBuilder: (_, __, ___) => AppDrawerScreen(apps: _apps),
          transitionsBuilder: (_, a, __, child) => SlideTransition(
            position: Tween(begin: const Offset(0, 1), end: Offset.zero)
                .animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)),
            child: child,
          ),
        ),
      );

  Future<void> _planTomorrow() async {
    setState(() => _planning = true);
    try {
      await Repo.instance.syncUsageToday();
      await FirebaseFunctions.instance.httpsCallable('planTomorrow').call();
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Claude added new suggestions')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Coach failed: $e')));
      }
    } finally {
      if (mounted) setState(() => _planning = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final next = _prayers.next();
    final left = next.time.difference(now);
    final theme = Theme.of(context);

    return PopScope(
      canPop: false, // a launcher never closes on Back
      child: Scaffold(
        backgroundColor: Colors.black.withValues(alpha: 0.45), // wallpaper shows through
        body: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onVerticalDragEnd: (d) {
            if ((d.primaryVelocity ?? 0) < -400) _openDrawer();
          },
          child: SafeArea(
            child: Column(children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 24, 20, 12),
                  children: [
                    if (!_isDefault) _defaultBanner(theme),
                    Text(DateFormat('HH:mm').format(now),
                        style: theme.textTheme.displayLarge?.copyWith(fontWeight: FontWeight.w300)),
                    Text(DateFormat('EEEE, d MMMM').format(now), style: theme.textTheme.titleMedium),
                    if (_settings.work.isWorkTime())
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Chip(
                            avatar: const Icon(Icons.work_outline, size: 18),
                            label: Text('Work mode · until ${_settings.work.end}'),
                          ),
                        ),
                      ),
                    const SizedBox(height: 16),
                    if (_overrun != null) _overrunCard(theme),
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.mosque_outlined),
                        title: Text('${_cap(next.name)} at ${DateFormat.jm().format(next.time)}'),
                        subtitle: Text('in ${left.inHours}h ${left.inMinutes % 60}m  ·  tap to check in'),
                        onTap: () => Navigator.push(
                            context, MaterialPageRoute(builder: (_) => const CheckinScreen())),
                      ),
                    ),
                    _coachCard(theme),
                    const SizedBox(height: 12),
                    Row(children: [
                      Text('Today', style: theme.textTheme.titleLarge),
                      const Spacer(),
                      TextButton.icon(
                        onPressed: _planning ? null : _planTomorrow,
                        icon: _planning
                            ? const SizedBox(
                                width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.auto_awesome),
                        label: const Text('Ask Claude'),
                      ),
                    ]),
                    _tasks(),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                          onPressed: _addTask, icon: const Icon(Icons.add), label: const Text('Add task')),
                    ),
                    const SizedBox(height: 8),
                    _pinned(),
                    const SizedBox(height: 8),
                    Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                      _shortcut(Icons.checklist, 'Check-in',
                          () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CheckinScreen()))),
                      _shortcut(Icons.bar_chart, 'Screen time',
                          () => Navigator.push(context, MaterialPageRoute(builder: (_) => const UsageScreen()))),
                      _shortcut(Icons.apps, 'All apps', _openDrawer),
                    ]),
                  ],
                ),
              ),
              _dockBar(theme),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _overrunCard(ThemeData theme) {
    final o = _overrun!;
    return Card(
      color: theme.colorScheme.tertiaryContainer,
      child: ListTile(
        leading: const Icon(Icons.spa_outlined),
        title: Text('${o.label} ran past 10 minutes'),
        subtitle: Text('${o.minutes} min today of your ${_settings.dailyLimitMinutes} min limit. '
            'No guilt; pick one small task next.'),
        trailing: IconButton(
          icon: const Icon(Icons.close),
          tooltip: 'Dismiss',
          onPressed: () => setState(() => _overrun = null),
        ),
      ),
    );
  }

  Widget _coachCard(ThemeData theme) => StreamBuilder(
        stream: Repo.instance.watchLatestInsight(),
        builder: (context, snap) {
          final i = snap.data;
          if (i == null) return const SizedBox.shrink();
          return Card(
            color: theme.colorScheme.secondaryContainer,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Coach', style: theme.textTheme.labelLarge),
                const SizedBox(height: 6),
                Text('${i['insight'] ?? ''}'),
                if ('${i['question'] ?? ''}'.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text('${i['question']}', style: const TextStyle(fontStyle: FontStyle.italic)),
                ],
              ]),
            ),
          );
        },
      );

  Widget _tasks() => StreamBuilder(
        stream: Repo.instance.watchOpenTasks(),
        builder: (context, snap) {
          if (snap.hasError) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text('Could not load tasks: ${snap.error}'),
            );
          }
          final docs = snap.data?.docs ?? [];
          if (docs.isEmpty) {
            return const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text('No open tasks. Tap "Ask Claude" or add one.'),
            );
          }
          return Column(
            children: docs.map((d) {
              final t = d.data();
              final fromClaude = t['source'] == 'claude';
              final suggested = t['status'] == 'suggested';
              return Card(
                child: ListTile(
                  leading: Icon(fromClaude ? Icons.auto_awesome : Icons.radio_button_unchecked),
                  title: Text('${t['title'] ?? ''}'),
                  subtitle: t['why'] == null && t['when'] == null
                      ? null
                      : Text([
                          if ('${t['when'] ?? ''}'.isNotEmpty) '${t['when']}',
                          if (t['why'] != null) '${t['why']}',
                        ].join('  ·  ')),
                  trailing: suggested
                      ? Row(mainAxisSize: MainAxisSize.min, children: [
                          IconButton(
                              icon: const Icon(Icons.close),
                              tooltip: 'Reject',
                              onPressed: () => Repo.instance.setTaskStatus(d.id, 'rejected')),
                          IconButton(
                              icon: const Icon(Icons.add_task),
                              tooltip: 'Accept',
                              onPressed: () => Repo.instance.setTaskStatus(d.id, 'open')),
                        ])
                      : IconButton(
                          icon: const Icon(Icons.check_circle_outline),
                          tooltip: 'Done',
                          onPressed: () => Repo.instance.setTaskStatus(d.id, 'done')),
                ),
              );
            }).toList(),
          );
        },
      );

  Widget _pinned() => Builder(
        builder: (context) {
          final pinned = _settings.pinned;
          final apps = _apps
              .where((a) => pinned.contains(a.packageName) && !_settings.isDistracting(a.packageName))
              .toList();
          if (apps.isEmpty) {
            return const Text('Tip: long-press an app in All apps to pin it here.',
                style: TextStyle(fontSize: 12));
          }
          return Wrap(spacing: 12, runSpacing: 12, children: apps.map((a) => _AppIcon(app: a)).toList());
        },
      );

  Widget _dockBar(ThemeData theme) => Container(
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
          borderRadius: BorderRadius.circular(28),
        ),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: _dock
                .where((a) => !_settings.isDistracting(a.packageName))
                .map((a) => _AppIcon(app: a, showLabel: false, size: 52))
                .toList(),
          ),
          const SizedBox(height: 6),
          Icon(Icons.keyboard_arrow_up, size: 18, color: theme.colorScheme.onSurfaceVariant),
        ]),
      );

  Widget _shortcut(IconData icon, String label, VoidCallback onTap) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Column(children: [Icon(icon), const SizedBox(height: 4), Text(label, style: const TextStyle(fontSize: 12))]),
        ),
      );

  Future<void> _addTask() async {
    final c = TextEditingController();
    final title = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New task'),
        content: TextField(controller: c, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Add')),
        ],
      ),
    );
    if (title != null && title.isNotEmpty) await Repo.instance.addTask(title);
  }

  String _cap(String s) => s[0].toUpperCase() + s.substring(1);
}

class _AppIcon extends StatelessWidget {
  const _AppIcon({required this.app, this.showLabel = true, this.size = 48});
  final AppInfo app;
  final bool showLabel;
  final double size;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () => AppOpener.open(context, app),
      child: SizedBox(
        width: size + 16,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          app.icon != null
              ? Image.memory(app.icon!, width: size, height: size)
              : Icon(Icons.android, size: size),
          if (showLabel) ...[
            const SizedBox(height: 4),
            Text(app.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11)),
          ],
        ]),
      ),
    );
  }
}
