import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:intl/intl.dart';

import 'native_launcher.dart';
import 'settings.dart';

String dayKey([DateTime? d]) => DateFormat('yyyy-MM-dd').format(d ?? DateTime.now());

/// All Firestore access. Data lives under users/{uid}/... (see firestore.rules).
class Repo {
  Repo._();
  static final instance = Repo._();

  final _db = FirebaseFirestore.instance;
  String get _uid => FirebaseAuth.instance.currentUser!.uid;
  DocumentReference<Map<String, dynamic>> get _user => _db.collection('users').doc(_uid);

  // ---- First sign-in: load the real plan (goals + this week's tasks) ----
  Future<void> seedIfNeeded() async {
    final snap = await _user.get();
    await _seedV2Defaults(snap.data());
    if (snap.data()?['seededV1'] == true) return;

    final batch = _db.batch();
    // Example goals for a first run. Edit them in the app or in Firestore.
    final goals = <String, Map<String, dynamic>>{
      'discipline': {
        'title': '7-day streak: prayers on time, 30 min exercise, journal',
        'progress': 0,
        'nextStep': 'Do the check-in tonight',
      },
      'career': {
        'title': 'Grow my career',
        'progress': 0,
        'nextStep': 'Write down the one career step that matters most this month',
      },
      'learning': {
        'title': 'Learn one new skill',
        'progress': 0,
        'nextStep': '1 hour of focused study',
      },
    };
    goals.forEach((id, g) => batch.set(_user.collection('goals').doc(id), {
          ...g,
          'createdAt': FieldValue.serverTimestamp(),
        }));

    final tasks = <Map<String, String>>[
      {'title': '1 hour of focused study', 'goal': 'learning'},
      {'title': '30 min exercise', 'goal': 'discipline'},
      {'title': 'Write tonight\'s journal in the check-in', 'goal': 'discipline'},
      {'title': 'Set Growth Launcher as default Home app and allow usage access', 'goal': 'discipline'},
    ];
    for (final t in tasks) {
      batch.set(_user.collection('tasks').doc(), {
        ...t,
        'status': 'open',
        'source': 'me',
        'due': dayKey(),
        'createdAt': FieldValue.serverTimestamp(),
      });
    }

    batch.set(_user, {
      'seededV1': true,
      'coachEnabled': true, // nightly 22:00 plan from Claude
      'timezone': 'Asia/Qatar',
    }, SetOptions(merge: true));
    await batch.commit();
  }

  /// v0.3.0 settings: work schedule and Instagram limits. Only fills fields that are missing.
  Future<void> _seedV2Defaults(Map<String, dynamic>? d) async {
    final missing = <String, dynamic>{
      if (d?['workSchedule'] == null) 'workSchedule': WorkSchedule.defaults.toMap(),
      if (d?['distractingApps'] == null) 'distractingApps': UserSettings.defaultDistractingApps,
      if (d?['dailyLimitMinutes'] == null) 'dailyLimitMinutes': 30,
    };
    if (missing.isNotEmpty) await _user.set(missing, SetOptions(merge: true));
  }

  Stream<UserSettings> watchSettings() => _user.snapshots().map((s) => UserSettings(s.data()));

  Future<UserSettings> settings() async => UserSettings((await _user.get()).data());

  Stream<bool> watchCoachEnabled() =>
      _user.snapshots().map((s) => s.data()?['coachEnabled'] == true);

  Future<void> setCoachEnabled(bool v) => _user.set({'coachEnabled': v}, SetOptions(merge: true));

  // ---- Day check-in (prayers, habits, mood, journal) ----
  DocumentReference<Map<String, dynamic>> dayRef([DateTime? d]) =>
      _user.collection('days').doc(dayKey(d));

  Stream<Map<String, dynamic>> watchDay([DateTime? d]) =>
      dayRef(d).snapshots().map((s) => s.data() ?? {});

  Future<void> updateDay(Map<String, dynamic> fields, [DateTime? d]) =>
      dayRef(d).set({...fields, 'updatedAt': FieldValue.serverTimestamp()}, SetOptions(merge: true));

  // ---- Usage summary (written from the phone, read by the Cloud Function) ----
  Future<void> syncUsageToday() async {
    if (!await NativeLauncher.hasUsagePermission()) return;
    final u = await NativeLauncher.usageToday();
    final private = await privateApps();
    final total = u.apps.fold<int>(0, (s, a) => s + a.minutes);
    await _user.collection('usage').doc(dayKey()).set({
      'totalMinutes': total,
      'unlocks': u.unlocks,
      'apps': u.apps
          .take(25)
          .map((a) => {
                'package': a.packageName,
                'label': private.contains(a.packageName) ? 'private app' : a.label,
                'minutes': a.minutes,
                'lastUsed': a.lastUsed?.toIso8601String(),
              })
          .toList(),
      'syncedAt': FieldValue.serverTimestamp(),
    });
  }

  Future<Set<String>> privateApps() async {
    final s = await _user.get();
    return {...((s.data()?['privateApps'] as List?) ?? []).cast<String>()};
  }

  // ---- Pinned apps ----
  Stream<List<String>> watchPinned() => _user
      .snapshots()
      .map((s) => ((s.data()?['pinnedApps'] as List?) ?? []).cast<String>());

  /// Distracting apps can never be pinned (see [UserSettings.distractingApps]).
  Future<void> togglePin(String pkg, bool pin) => _user.set({
        'pinnedApps': pin ? FieldValue.arrayUnion([pkg]) : FieldValue.arrayRemove([pkg]),
      }, SetOptions(merge: true));

  // ---- Tasks (yours and Claude's) ----
  Stream<QuerySnapshot<Map<String, dynamic>>> watchOpenTasks() => _user
      .collection('tasks')
      .where('status', whereIn: ['suggested', 'open'])
      .orderBy('createdAt', descending: true)
      .limit(20)
      .snapshots();

  Future<void> setTaskStatus(String id, String status) =>
      _user.collection('tasks').doc(id).update({'status': status, 'updatedAt': FieldValue.serverTimestamp()});

  Future<void> addTask(String title) => _user.collection('tasks').add({
        'title': title,
        'status': 'open',
        'source': 'me',
        'due': dayKey(),
        'createdAt': FieldValue.serverTimestamp(),
      });

  // ---- Latest Claude insight ----
  Stream<Map<String, dynamic>?> watchLatestInsight() => _user
      .collection('insights')
      .orderBy('createdAt', descending: true)
      .limit(1)
      .snapshots()
      .map((q) => q.docs.isEmpty ? null : q.docs.first.data());

  /// The first task already accepted (status open), newest first; null if none.
  Future<String?> topOpenTask() async {
    final q = await _user
        .collection('tasks')
        .where('status', whereIn: ['suggested', 'open'])
        .orderBy('createdAt', descending: true)
        .limit(20)
        .get();
    final open = q.docs.where((d) => d.data()['status'] == 'open');
    final pick = open.isNotEmpty ? open.first : (q.docs.isNotEmpty ? q.docs.first : null);
    return pick?.data()['title'] as String?;
  }

  // ---- Distraction attempts (Pause screen) ----
  Future<void> logDistraction({
    required String app,
    required bool opened,
    required String reason,
    required bool workHours,
  }) =>
      _user.collection('distractions').add({
        'app': app,
        'at': FieldValue.serverTimestamp(),
        'opened': opened,
        'reason': reason,
        'workHours': workHours,
      });
}
