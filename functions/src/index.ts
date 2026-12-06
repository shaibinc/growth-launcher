/**
 * Growth Launcher backend.
 *  - nightlyPlan: every day at 22:00 Doha time, asks Claude to plan tomorrow for each user.
 *  - planTomorrow: the same, on demand from the app's "Plan with Claude" button.
 *
 * Claude only receives compact summaries built here (never raw phone data), and its reply
 * is constrained to a JSON schema with structured outputs, then validated with zod.
 */
import Anthropic from "@anthropic-ai/sdk";
import { initializeApp } from "firebase-admin/app";
import { FieldValue, Timestamp, getFirestore } from "firebase-admin/firestore";
import { defineSecret, defineString } from "firebase-functions/params";
import { HttpsError, onCall } from "firebase-functions/v2/https";
import { onSchedule } from "firebase-functions/v2/scheduler";
import { logger } from "firebase-functions";
import { z } from "zod";

initializeApp();
const db = getFirestore();
const ANTHROPIC_API_KEY = defineSecret("ANTHROPIC_API_KEY");
const TZ = "Asia/Qatar";
// Model is set in functions/.env (CLAUDE_MODEL); change it there and redeploy, no code edit needed.
const CLAUDE_MODEL = defineString("CLAUDE_MODEL", { default: "claude-opus-5-5" });
// Server-side refusal fallback is available on these models only (not Haiku).
const SUPPORTS_FALLBACK = /^claude-(opus-5|sonnet-5-5|fable-5)/;

// ---------- Reply shape ----------
const Plan = z.object({
  insight: z.string(),
  question: z.string(),
  tasks: z
    .array(
      z.object({
        title: z.string(),
        goal: z.string(),
        due: z.string(),
        minutes: z.number(),
        why: z.string(),
        when: z.string().optional(),
      }),
    ),
  focus_rules: z.array(
    z.object({ app: z.string(), after: z.string(), action: z.enum(["pause_screen", "hide_icon"]) }),
  ),
});
type Plan = z.infer<typeof Plan>;

const PLAN_SCHEMA = {
  type: "object",
  additionalProperties: false,
  required: ["insight", "question", "tasks", "focus_rules"],
  properties: {
    insight: { type: "string", description: "One or two sentences on the most important pattern, with numbers." },
    question: { type: "string", description: "One reflective question for the journal." },
    tasks: {
      type: "array",
      description: "3 to 5 tasks for tomorrow.",
      items: {
        type: "object",
        additionalProperties: false,
        required: ["title", "goal", "due", "minutes", "why"],
        properties: {
          title: { type: "string", description: "Concrete action, under 60 characters." },
          goal: { type: "string", description: "Goal id or area, for example: discipline, career, learning, health." },
          due: { type: "string", description: "YYYY-MM-DD" },
          minutes: { type: "integer", description: "Estimated minutes, 0 if not timed." },
          why: { type: "string", description: "One line tying the task to the data." },
          when: {
            type: "string",
            description:
              "Optional suggested time window in local time, e.g. \"05:30-06:00\" or \"after 17:00\". On workdays never inside work hours.",
          },
        },
      },
    },
    focus_rules: {
      type: "array",
      description: "Optional limits for distracting apps, by package name.",
      items: {
        type: "object",
        additionalProperties: false,
        required: ["app", "after", "action"],
        properties: {
          app: { type: "string" },
          after: { type: "string", description: "HH:MM local time" },
          action: { type: "string", enum: ["pause_screen", "hide_icon"] },
        },
      },
    },
  },
} as const;

// Who the coach is talking to. Set your own text in users/{uid}.coachProfile;
// this default is used when that field is empty.
const DEFAULT_PROFILE = `The user wants steady daily progress on a few personal goals: daily habits, career growth, learning and health.`;

function systemPrompt(profile: string): string {
  return `You are a personal growth coach inside an Android launcher.
About the user: ${profile}

Each night you receive JSON with today's check-in, today's phone usage, the last 7 days, active goals, and the outcome of tasks you suggested before.
Plan tomorrow:
- Give 3 to 5 tasks. Each must be small, specific and doable tomorrow, and tied to a goal. Prefer fewer tasks if completion has been low.
- Learn from history: do not repeat a task the user rejected; shrink tasks that keep slipping.
- Use the numbers. Point at real patterns (for example late-night app use before an early start), not generic advice.
- Be kind and direct. No guilt, no lectures.
- Only suggest focus_rules for apps that clearly hurt the goals in the data.

Work: workSchedule in the data says when the user is at work. On workdays, plan personal tasks outside those hours and keep them light; put the bigger tasks on days off. Use the optional "when" field to suggest a time window that fits around work and prayer times.

Distractions: the launcher shows a Pause screen before the apps in distractingApps and logs each attempt in distractions (attempts, how many were opened anyway, how many fell in work hours) against a daily limit of dailyLimitMinutes. When the data shows overuse (over the limit, many opened attempts, use during work hours or late at night), give exactly one concrete, kind step about it, either as a task or in the insight. Never shame.
Dates use the user's local timezone (${TZ}).`;
}

// ---------- Helpers ----------
function localDate(offsetDays = 0): string {
  const d = new Date(Date.now() + offsetDays * 86400000);
  return new Intl.DateTimeFormat("en-CA", { timeZone: TZ }).format(d); // YYYY-MM-DD
}

async function buildContext(uid: string) {
  const user = db.collection("users").doc(uid);
  const days = Array.from({ length: 7 }, (_, i) => localDate(-i));

  const weekAgo = Timestamp.fromMillis(Date.now() - 7 * 86400000);
  const [profile, dayDocs, usageDocs, goals, tasks, distractionDocs] = await Promise.all([
    user.get(),
    Promise.all(days.map((d) => user.collection("days").doc(d).get())),
    Promise.all(days.map((d) => user.collection("usage").doc(d).get())),
    user.collection("goals").get(),
    user.collection("tasks").orderBy("createdAt", "desc").limit(40).get(),
    user.collection("distractions").where("at", ">=", weekAgo).get(),
  ]);

  // Pause-screen attempts per local day: how often the user reached for a distracting app.
  const byDay = new Map<string, { attempts: number; opened: number; duringWork: number }>();
  for (const d of distractionDocs.docs) {
    const at = d.get("at") as Timestamp | undefined;
    if (!at) continue;
    const date = new Intl.DateTimeFormat("en-CA", { timeZone: TZ }).format(at.toDate());
    const row = byDay.get(date) ?? { attempts: 0, opened: 0, duringWork: 0 };
    row.attempts++;
    if (d.get("opened") === true) row.opened++;
    if (d.get("workHours") === true) row.duringWork++;
    byDay.set(date, row);
  }

  const shareJournal = profile.get("shareJournalWithCoach") === true;
  const history = days.map((date, i) => {
    const day = dayDocs[i].data() ?? {};
    const usage = usageDocs[i].data() ?? {};
    return {
      date,
      prayers: day.prayers ?? {},
      habits: day.habits ?? {},
      mood: day.mood ?? null,
      energy: day.energy ?? null,
      journal: shareJournal ? day.note ?? null : undefined,
      screenMinutes: usage.totalMinutes ?? null,
      unlocks: usage.unlocks ?? null,
      topApps: (usage.apps ?? []).slice(0, 8),
    };
  });

  return {
    coachProfile: String(profile.get("coachProfile") ?? DEFAULT_PROFILE),
    today: localDate(),
    tomorrow: localDate(1),
    tomorrowWeekday: new Intl.DateTimeFormat("en-US", { timeZone: TZ, weekday: "long" }).format(
      new Date(Date.now() + 86400000),
    ),
    workSchedule: profile.get("workSchedule") ?? { days: [0, 1, 2, 3, 4], start: "09:30", end: "17:00", tz: TZ },
    distractingApps: profile.get("distractingApps") ?? ["com.instagram.android"],
    dailyLimitMinutes: profile.get("dailyLimitMinutes") ?? 30,
    distractions: {
      last7Days: {
        attempts: distractionDocs.size,
        opened: distractionDocs.docs.filter((d) => d.get("opened") === true).length,
        duringWork: distractionDocs.docs.filter((d) => d.get("workHours") === true).length,
      },
      byDay: Object.fromEntries(byDay),
    },
    history, // newest first
    goals: goals.docs.map((g) => ({ id: g.id, ...g.data() })),
    recentTasks: tasks.docs.map((t) => {
      const d = t.data();
      return { title: d.title, source: d.source, status: d.status, due: d.due };
    }),
  };
}

async function askClaude(apiKey: string, context: { coachProfile: string }): Promise<Plan> {
  const { coachProfile, ...data } = context;
  const client = new Anthropic({ apiKey });
  const model = CLAUDE_MODEL.value();
  const fallback = SUPPORTS_FALLBACK.test(model);
  const res = await client.beta.messages.create({
    model,
    max_tokens: 16000,
    thinking: { type: "adaptive" },
    output_config: { effort: "medium", format: { type: "json_schema", schema: PLAN_SCHEMA } },
    // If a safety classifier declines, the API retries on a suitable model in the same call.
    ...(fallback ? { betas: ["server-side-fallback-2026-07-01"], fallbacks: "default" as const } : {}),
    system: systemPrompt(coachProfile),
    messages: [{ role: "user", content: JSON.stringify(data) }],
  });

  if (res.stop_reason === "refusal") throw new Error("Claude declined to plan this day");
  const text = res.content.flatMap((b) => (b.type === "text" ? [b.text] : [])).join("");
  return Plan.parse(JSON.parse(text));
}

async function planFor(uid: string, apiKey: string) {
  const context = await buildContext(uid);
  const plan = await askClaude(apiKey, context);
  const user = db.collection("users").doc(uid);

  const open = new Set(
    context.recentTasks.filter((t) => t.status === "open" || t.status === "suggested").map((t) => String(t.title).toLowerCase()),
  );
  const batch = db.batch();
  for (const t of plan.tasks.slice(0, 5)) {
    if (open.has(t.title.toLowerCase())) continue; // no duplicates
    const { when, ...rest } = t;
    batch.set(user.collection("tasks").doc(), {
      ...rest,
      ...(when ? { when } : {}), // Firestore rejects undefined fields
      source: "claude",
      status: "suggested",
      createdAt: FieldValue.serverTimestamp(),
    });
  }
  batch.set(user.collection("insights").doc(context.tomorrow), {
    insight: plan.insight,
    question: plan.question,
    focusRules: plan.focus_rules,
    model: CLAUDE_MODEL.value(),
    createdAt: FieldValue.serverTimestamp(),
  });
  await batch.commit();
  return plan;
}

// ---------- Entry points ----------
export const nightlyPlan = onSchedule(
  { schedule: "0 22 * * *", timeZone: TZ, secrets: [ANTHROPIC_API_KEY], timeoutSeconds: 540 },
  async () => {
    const users = await db.collection("users").where("coachEnabled", "==", true).get();
    for (const u of users.docs) {
      try {
        await planFor(u.id, ANTHROPIC_API_KEY.value());
      } catch (e) {
        logger.error("nightly plan failed", { uid: u.id, error: String(e) });
      }
    }
  },
);

export const planTomorrow = onCall({ secrets: [ANTHROPIC_API_KEY], timeoutSeconds: 300 }, async (req) => {
  if (!req.auth) throw new HttpsError("unauthenticated", "Sign in first");
  try {
    const plan = await planFor(req.auth.uid, ANTHROPIC_API_KEY.value());
    return { tasks: plan.tasks.length };
  } catch (e) {
    logger.error("planTomorrow failed", { uid: req.auth.uid, error: String(e) });
    throw new HttpsError("internal", "Coach is unavailable right now");
  }
});
