# Growth Launcher

**An Android home screen with an AI coach.** Every night at 22:00 a Cloud Function sends the last 7 days of screen time, habits and task history to Claude, and gets back a structured plan for tomorrow: 3 to 5 small tasks, one insight, and optional focus rules.

<!-- TODO: screenshot of the home screen and a 60-second demo GIF -->

## What it does

- **Replaces your launcher.** Home shows today's tasks, the next prayer time, the coach's insight and pinned apps. A swipe-up drawer sorts apps by how much you actually use them.
- **Reads real usage data.** A Kotlin MethodChannel reads `UsageStatsManager` (minutes per app, unlocks) and syncs it to Firestore.
- **Puts a pause between you and distracting apps.** Before opening an app on your list, a pause screen asks if you really want to, counts against a daily limit, and logs every attempt, with stricter rules during work hours.
- **Plans tomorrow with Claude.** The nightly planner learns from history: it drops tasks you rejected, shrinks tasks that keep slipping, and plans around your work hours.

## Architecture

```mermaid
flowchart LR
  subgraph Phone["Android phone"]
    UI["Flutter launcher UI"]
    K["Kotlin MethodChannel<br/>UsageStatsManager, app list"]
    UI <--> K
  end
  FS[("Firestore<br/>users/{uid}/days, usage,<br/>goals, tasks, distractions")]
  CF["Cloud Functions (TypeScript)<br/>nightlyPlan 22:00 · planTomorrow"]
  C["Claude API<br/>structured outputs"]
  UI <-->|"StreamBuilder"| FS
  CF -->|"7-day context"| C
  C -->|"JSON plan"| CF
  CF <--> FS
```

## Tech stack

| Layer | Tools |
| --- | --- |
| App | Flutter, Dart, Kotlin (platform channel), Android HOME intent |
| Data | Cloud Firestore with per-user security rules, Firebase Auth (Google) |
| Backend | Cloud Functions for Firebase (TypeScript, Node 22), Cloud Scheduler |
| AI | Claude via the Anthropic SDK, JSON schema structured outputs, validated with Zod |

## Interesting decisions

**A nightly planner instead of a chat.** Opening a chat is one more thing to do. The coach runs at night, so the plan is already there when you unlock the phone, and the model call never sits in front of the user.

**Structured outputs, not text parsing.** The model gets a JSON schema for tasks, insight and focus rules. The response is checked again with Zod before anything is written, so the app only ever reads typed fields from Firestore.

**The user stays in charge.** Coach tasks arrive as `suggested`. You accept or reject each one, and rejections go into the next night's context, so the plan adapts instead of repeating itself.

**Native where Flutter can't reach.** Usage stats, the installed-app list and launching apps go through a small Kotlin channel. Everything else stays in Dart.

## Run it

Requirements: Flutter 3.4x, Node 22, Firebase CLI, a Firebase project on the Blaze plan, an Anthropic API key, Android 9+ (minSdk 28).

```bash
# 1. Connect your own Firebase project (writes google-services.json and firebase_options.dart, both git-ignored)
dart pub global activate flutterfire_cli
flutterfire configure --project <your-project-id> --platforms=android
firebase use <your-project-id>

# 2. Store the Claude key as a Firebase secret (never in code)
firebase functions:secrets:set ANTHROPIC_API_KEY
cp functions/.env.example functions/.env

# 3. Deploy rules, indexes and functions
cd functions && npm install && cd ..
firebase deploy --only firestore,functions

# 4. Run on a phone
flutter run
```

Then choose **Growth Launcher** as the default Home app, open **Screen time** and allow **Usage access**. On Android 13+, a sideloaded APK needs **Allow restricted settings** first.

Optional, on your `users/{uid}` document in Firestore:

- `coachProfile`: a few sentences about you and your priorities. The coach reads this every night.
- `workSchedule`, `distractingApps`, `dailyLimitMinutes`: work hours and the apps that get a pause screen.
- `shareJournalWithCoach: true` to include journal text in the nightly context.

## Project layout

```
lib/                      Flutter app (screens + services)
android/app/src/main/     manifest with HOME intent filter, MainActivity.kt (usage stats, app list)
functions/src/index.ts    nightly planner: context builder, Claude call, schema, Firestore writes
firestore.rules           each user can only read and write users/{their uid}
```

## What's next

- Weekly report and an "ask the coach" screen
- Background usage sync with WorkManager
- Home-screen widgets

## License

MIT
