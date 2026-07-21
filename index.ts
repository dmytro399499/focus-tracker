// push-scheduler
//
// Викликається щохвилини через pg_cron (див. schema.sql). Для кожного
// збереженого push-підписника дивиться його розклад дня (focus_meta.schedule,
// або дефолтний шаблон трекера, якщо юзер його не міняв) і, якщо саме зараз
// (за київським часом) починається блок, шле коротке push-нагадування.
//
// Секрети (Edge Functions → push-scheduler → Secrets), задаються в
// Supabase Dashboard, НЕ в репозиторії:
//   VAPID_PUBLIC_KEY, VAPID_PRIVATE_KEY  — пара ключів для Web Push
//   VAPID_SUBJECT                        — 'mailto:твій@email.com'
// SUPABASE_URL і SUPABASE_SERVICE_ROLE_KEY доступні автоматично.
//
// На самій функції в Dashboard треба вимкнути "Enforce JWT verification" —
// її викликає cron-джоба, а не залогінений юзер.

import webpush from "npm:web-push@3.6.7";
import { createClient } from "npm:@supabase/supabase-js@2";

const VAPID_PUBLIC_KEY = Deno.env.get("VAPID_PUBLIC_KEY") ?? "";
const VAPID_PRIVATE_KEY = Deno.env.get("VAPID_PRIVATE_KEY") ?? "";
const VAPID_SUBJECT = Deno.env.get("VAPID_SUBJECT") ?? "mailto:example@example.com";
const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";

// Той самий дефолтний розклад, що і в index.html — використовується, якщо
// юзер ще не зберігав власний розклад (meta.schedule порожній).
const DEFAULT_BLOCKS = [
  { id: "b0", start: 9 * 60, label: "Проснувся: аналіз крео, заповнення таблиць", kind: "focus" },
  { id: "b1", start: 9 * 60 + 30, label: "Зідзвон", kind: "focus" },
  { id: "b2", start: 10 * 60, label: "Пошук товарів", kind: "focus" },
  { id: "b3", start: 10 * 60 + 45, label: "Запит на закуп товарів", kind: "focus" },
  { id: "b4", start: 11 * 60 + 15, label: "Перерва", kind: "rest" },
  { id: "b5", start: 11 * 60 + 25, label: "Створення статики", kind: "focus" },
  { id: "b6", start: 12 * 60 + 25, label: "Створення сайтів", kind: "focus" },
  { id: "b7", start: 13 * 60 + 25, label: "Обід", kind: "rest" },
  { id: "b8", start: 14 * 60 + 25, label: "Створення відео", kind: "focus" },
  { id: "b9", start: 15 * 60 + 40, label: "Створення кампаній", kind: "focus" },
  { id: "b10", start: 16 * 60 + 40, label: "Перерва", kind: "rest" },
  { id: "b11", start: 16 * 60 + 50, label: "Запуск", kind: "focus" },
  { id: "b12", start: 17 * 60 + 20, label: "Подача на бюджет", kind: "focus" },
  { id: "b13", start: 17 * 60 + 50, label: "Подача на скрипт", kind: "focus" },
  { id: "b14", start: 18 * 60 + 20, label: "Прогрів", kind: "focus" },
  { id: "b15", start: 18 * 60 + 50, label: "Створення фанки", kind: "focus" },
  { id: "b16", start: 19 * 60 + 20, label: "Підсумок дня", kind: "rest" },
];

function nowMinutesKyiv(): number {
  const parts = new Intl.DateTimeFormat("en-GB", {
    timeZone: "Europe/Kyiv",
    hour: "2-digit",
    minute: "2-digit",
    hour12: false,
  }).formatToParts(new Date());
  const hh = Number(parts.find((p) => p.type === "hour")?.value ?? "0");
  const mm = Number(parts.find((p) => p.type === "minute")?.value ?? "0");
  return hh * 60 + mm;
}

Deno.serve(async () => {
  if (!VAPID_PUBLIC_KEY || !VAPID_PRIVATE_KEY || !SUPABASE_URL || !SERVICE_ROLE_KEY) {
    return new Response("push-scheduler: відсутні секрети (VAPID_* / SUPABASE_SERVICE_ROLE_KEY)", { status: 500 });
  }
  webpush.setVapidDetails(VAPID_SUBJECT, VAPID_PUBLIC_KEY, VAPID_PRIVATE_KEY);

  const supabase = createClient(SUPABASE_URL, SERVICE_ROLE_KEY);
  const minute = nowMinutesKyiv();

  const { data: subs, error: subsErr } = await supabase.from("push_subscriptions").select("*");
  if (subsErr) return new Response(`subs error: ${subsErr.message}`, { status: 500 });
  if (!subs || subs.length === 0) return new Response("no subscriptions", { status: 200 });

  const userIds = [...new Set(subs.map((s) => s.user_id))];
  const { data: metas } = await supabase.from("focus_meta").select("user_id, schedule").in("user_id", userIds);
  const scheduleByUser = new Map(
    (metas ?? []).map((m) => [m.user_id, Array.isArray(m.schedule) && m.schedule.length ? m.schedule : DEFAULT_BLOCKS])
  );

  let sent = 0;
  for (const sub of subs) {
    const schedule = scheduleByUser.get(sub.user_id) ?? DEFAULT_BLOCKS;
    const block = schedule.find((b: { start: number }) => b.start === minute);
    if (!block) continue;

    const pushSub = { endpoint: sub.endpoint, keys: { p256dh: sub.p256dh, auth: sub.auth } };
    const payload = JSON.stringify({
      title: "Фокус-трекер",
      body: (block.kind === "focus" ? "Час фокусу: " : "Перерва: ") + block.label,
      tag: `${sub.user_id}-${block.id}`,
    });

    try {
      await webpush.sendNotification(pushSub, payload);
      sent++;
    } catch (e) {
      const statusCode = (e as { statusCode?: number })?.statusCode;
      if (statusCode === 404 || statusCode === 410) {
        // Підписка більше не дійсна (юзер вимкнув сповіщення/перевстановив) — приберемо її.
        await supabase.from("push_subscriptions").delete().eq("user_id", sub.user_id).eq("endpoint", sub.endpoint);
      }
    }
  }

  return new Response(`ok, sent ${sent}`, { status: 200 });
});
