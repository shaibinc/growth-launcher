import 'package:flutter/material.dart';

import '../services/native_launcher.dart';

/// Today's screen time per app, straight from Android's UsageStatsManager.
class UsageScreen extends StatelessWidget {
  const UsageScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Screen time today')),
      body: FutureBuilder<bool>(
        future: NativeLauncher.hasUsagePermission(),
        builder: (context, perm) {
          if (!perm.hasData) return const Center(child: CircularProgressIndicator());
          if (perm.data == false) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Text('Allow "Usage access" so the launcher can see how long you use each app. '
                      'The data stays in your own Firebase project.\n\n'
                      'If the switch is greyed out: Settings > Apps > Growth Launcher > ⋮ > Allow restricted settings.'),
                  const SizedBox(height: 16),
                  FilledButton(onPressed: NativeLauncher.openUsageSettings, child: const Text('Open settings')),
                ]),
              ),
            );
          }
          return FutureBuilder(
            future: NativeLauncher.usageToday(),
            builder: (context, snap) {
              if (!snap.hasData) return const Center(child: CircularProgressIndicator());
              final apps = snap.data!.apps;
              final total = apps.fold<int>(0, (s, a) => s + a.minutes);
              final top = apps.isEmpty ? 1 : apps.first.minutes;
              return ListView(padding: const EdgeInsets.all(16), children: [
                Text('${total ~/ 60}h ${total % 60}m  ·  ${snap.data!.unlocks} unlocks',
                    style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 16),
                const _WellbeingTip(),
                const SizedBox(height: 16),
                ...apps.take(20).map((a) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [Expanded(child: Text(a.label)), Text('${a.minutes} min')]),
                        const SizedBox(height: 4),
                        LinearProgressIndicator(value: a.minutes / top),
                      ]),
                    )),
              ]);
            },
          );
        },
      ),
    );
  }
}

/// The launcher only catches launches from home; a Digital Wellbeing app timer also blocks
/// Instagram opened from notifications or recents. Button shows only if this phone has it.
class _WellbeingTip extends StatelessWidget {
  const _WellbeingTip();

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Recommended: set a hard 30 min app timer for Instagram in Digital Wellbeing. '
              'It also stops Instagram opened from notifications, which the launcher can\'t catch.'),
          FutureBuilder<bool>(
            future: NativeLauncher.canOpenDigitalWellbeing(),
            builder: (context, snap) => snap.data == true
                ? Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      icon: const Icon(Icons.timer_outlined),
                      label: const Text('Open Digital Wellbeing'),
                      onPressed: NativeLauncher.openDigitalWellbeing,
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ]),
      ),
    );
  }
}
