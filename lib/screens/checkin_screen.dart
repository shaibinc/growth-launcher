import 'package:flutter/material.dart';

import '../services/prayer_service.dart';
import '../services/repo.dart';

/// This week's habits. Language practice and content creation get added
/// once a 7-day streak holds. Edit this list to change them.
const habits = ['exercise_30_min', 'ai_agent_study_1_hour', 'journal'];

/// One-screen daily check-in: 5 prayers, habits, mood, energy, journal.
class CheckinScreen extends StatelessWidget {
  const CheckinScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final repo = Repo.instance;
    return Scaffold(
      appBar: AppBar(title: const Text('Daily check-in')),
      body: StreamBuilder<Map<String, dynamic>>(
        stream: repo.watchDay(),
        builder: (context, snap) {
          final day = snap.data ?? {};
          final prayers = Map<String, dynamic>.from(day['prayers'] ?? {});
          final done = Map<String, dynamic>.from(day['habits'] ?? {});
          return ListView(padding: const EdgeInsets.all(16), children: [
            Text('Prayers', style: Theme.of(context).textTheme.titleMedium),
            ...prayerNames.map((p) => Row(children: [
                  SizedBox(width: 90, child: Text(p[0].toUpperCase() + p.substring(1))),
                  Expanded(
                    child: SegmentedButton<String>(
                      segments: const [
                        ButtonSegment(value: 'on_time', label: Text('On time')),
                        ButtonSegment(value: 'late', label: Text('Late')),
                        ButtonSegment(value: 'missed', label: Text('Missed')),
                      ],
                      emptySelectionAllowed: true,
                      selected: {if (prayers[p] != null) prayers[p] as String},
                      onSelectionChanged: (s) =>
                          repo.updateDay({'prayers': {...prayers, p: s.isEmpty ? null : s.first}}),
                    ),
                  ),
                ])),
            const Divider(height: 32),
            Text('Habits', style: Theme.of(context).textTheme.titleMedium),
            ...habits.map((h) => CheckboxListTile(
                  title: Text(h.replaceAll('_', ' ')),
                  value: done[h] == true,
                  onChanged: (v) => repo.updateDay({'habits': {...done, h: v == true}}),
                )),
            const Divider(height: 32),
            _Scale(label: 'Mood', value: day['mood'], onChanged: (v) => repo.updateDay({'mood': v})),
            _Scale(label: 'Energy', value: day['energy'], onChanged: (v) => repo.updateDay({'energy': v})),
            const SizedBox(height: 16),
            TextFormField(
              key: ValueKey(day['note'] == null),
              initialValue: day['note'] ?? '',
              maxLines: 4,
              decoration: const InputDecoration(labelText: 'Journal', border: OutlineInputBorder()),
              onFieldSubmitted: (v) => repo.updateDay({'note': v}),
              onChanged: (v) => repo.updateDay({'note': v}),
            ),
          ]);
        },
      ),
    );
  }
}

class _Scale extends StatelessWidget {
  const _Scale({required this.label, required this.value, required this.onChanged});
  final String label;
  final dynamic value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(children: [
      SizedBox(width: 70, child: Text(label)),
      ...List.generate(5, (i) {
        final v = i + 1;
        return Padding(
          padding: const EdgeInsets.only(right: 6),
          child: ChoiceChip(label: Text('$v'), selected: value == v, onSelected: (_) => onChanged(v)),
        );
      }),
    ]);
  }
}
