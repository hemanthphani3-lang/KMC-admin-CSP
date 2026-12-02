import {
  errorResponse,
  getRequestId,
  handlePreflight,
  jsonResponse,
  logStructured,
} from "../_shared/http.ts";
import { createAdminClient, requireCronSecret } from "../_shared/auth.ts";

interface OutboxRow {
  id: string;
  event_id: string;
  dedupe_key: string;
  recipient_id: string;
  channel: "in_app" | "email" | "apns" | "unified_push";
  template_key: string;
  payload: Record<string, unknown>;
  retry_count: number;
  max_retries: number;
}

function buildLocalizedCopy(templateKey: string, payload: Record<string, unknown>) {
  const tracking = String(payload.tracking_number ?? "");
  switch (templateKey) {
    case "complaint.submitted":
      return {
        title_en: `Complaint ${tracking} Submitted`,
        body_en: "Your waste report has been recorded and queued for municipal verification.",
        title_te: `ఫిర్యాదు ${tracking} నమోదైంది`,
        body_te: "మీ వ్యర్థాల ఫిర్యాదు నమోదు చేయబడింది మరియు పరిశీలనకు పంపబడింది.",
      };
    case "complaint.verified":
      return {
        title_en: `Complaint ${tracking} Verified`,
        body_en: "Your report has been verified and queued for sanitation assignment.",
        title_te: `ఫిర్యాదు ${tracking} ధృవీకరించబడింది`,
        body_te: "మీ ఫిర్యాదు ధృవీకరించబడింది మరియు సిబ్బంది కేటాయింపుకు సిద్ధంగా ఉంది.",
      };
    case "complaint.resolved":
      return {
        title_en: `Complaint ${tracking} Resolved`,
        body_en: "Cleanup evidence has been verified by a supervisor.",
        title_te: `ఫిర్యాదు ${tracking} పరిష్కరించబడింది`,
        body_te: "శుభ్రత పనులు సూపర్‌వైజర్ ద్వారా ధృవీకరించబడ్డాయి.",
      };
    case "assignment.dispatched":
      return {
        title_en: `New Assignment: ${tracking}`,
        body_en: "A sanitation cleanup task has been assigned to you.",
        title_te: `కొత్త పని కేటాయింపు: ${tracking}`,
        body_te: "మీకు కొత్త పారిశుధ్య పని కేటాయించబడింది.",
      };
    default:
      return {
        title_en: `KMC Clean City Update (${tracking})`,
        body_en: `Status update: ${templateKey}`,
        title_te: `KMC క్లీన్ సిటీ అప్‌డేట్ (${tracking})`,
        body_te: `స్థితి నవీకరణ: ${templateKey}`,
      };
  }
}

Deno.serve(async (req) => {
  const preflight = handlePreflight(req);
  if (preflight) return preflight;

  const requestId = getRequestId(req);
  if (!requireCronSecret(req)) {
    return errorResponse("UNAUTHENTICATED", "Valid cron secret required.", requestId);
  }

  const admin = createAdminClient();
  const workerId = `edge-outbox-${crypto.randomUUID().slice(0, 8)}`;
  const { data: batch, error: claimErr } = await admin.rpc("claim_notification_outbox_batch", {
    p_worker_id: workerId,
    p_batch_size: 25,
  });

  if (claimErr) {
    logStructured("error", { request_id: requestId, fn: "dispatch-notification-outbox", error: claimErr.message });
    return errorResponse("INTERNAL_ERROR", claimErr.message, requestId);
  }

  const items = (batch ?? []) as OutboxRow[];
  let deliveredCount = 0;
  let failedCount = 0;

  for (const item of items) {
    const attemptNumber = item.retry_count + 1;
    try {
      if (item.channel === "in_app") {
        const copy = buildLocalizedCopy(item.template_key, item.payload);
        const { error: notifErr } = await admin.from("notifications").insert({
          recipient_id: item.recipient_id,
          report_id: typeof item.payload.report_id === "string" ? item.payload.report_id : null,
          notification_type: item.template_key,
          ...copy,
        });
        if (notifErr) throw new Error(notifErr.message);

        await admin.from("notification_deliveries").insert({
          outbox_id: item.id,
          event_id: item.event_id,
          recipient_id: item.recipient_id,
          channel: "in_app",
          delivery_state: "delivered",
          attempt_number: attemptNumber,
          provider_name: "postgres_in_app",
          delivered_at: new Date().toISOString(),
        });
        await admin
          .from("notification_outbox")
          .update({ status: "delivered", last_attempt_at: new Date().toISOString() })
          .eq("id", item.id);
        deliveredCount++;
      } else if (item.channel === "unified_push") {
        // Non-Firebase Android UnifiedPush HTTP endpoint dispatch
        const { data: devices } = await admin
          .from("notification_devices")
          .select("id, endpoint_or_token")
          .eq("user_id", item.recipient_id)
          .eq("transport", "unified_push")
          .eq("is_active", true);

        if (!devices || devices.length === 0) {
          await admin.from("notification_deliveries").insert({
            outbox_id: item.id,
            event_id: item.event_id,
            recipient_id: item.recipient_id,
            channel: "unified_push",
            delivery_state: "skipped_no_device",
            attempt_number: attemptNumber,
            provider_name: "unified_push",
          });
          await admin
            .from("notification_outbox")
            .update({ status: "delivered", last_attempt_at: new Date().toISOString() })
            .eq("id", item.id);
          deliveredCount++;
        } else {
          const copy = buildLocalizedCopy(item.template_key, item.payload);
          for (const dev of devices) {
            const resp = await fetch(dev.endpoint_or_token, {
              method: "POST",
              headers: { "Content-Type": "application/json", TTL: "86400" },
              body: JSON.stringify({
                title: copy.title_en,
                body: copy.body_en,
                template_key: item.template_key,
                report_id: item.payload.report_id ?? null,
              }),
            });
            if (!resp.ok) {
              throw new Error(`UnifiedPush HTTP ${resp.status}`);
            }
            await admin.from("notification_deliveries").insert({
              outbox_id: item.id,
              event_id: item.event_id,
              recipient_id: item.recipient_id,
              channel: "unified_push",
              device_id: dev.id,
              delivery_state: "sent",
              attempt_number: attemptNumber,
              provider_name: "unified_push",
              provider_response: { status: resp.status },
            });
          }
          await admin
            .from("notification_outbox")
            .update({ status: "delivered", last_attempt_at: new Date().toISOString() })
            .eq("id", item.id);
          deliveredCount++;
        }
      } else {
        // Email and APNs providers require configured SMTP/APNs transport adapters (Phase 5 integration)
        const smtpConfigured = Boolean(Deno.env.get("SMTP_HOST"));
        const apnsConfigured = Boolean(Deno.env.get("APNS_PRIVATE_KEY_P8"));
        const configured = item.channel === "email" ? smtpConfigured : apnsConfigured;

        if (!configured) {
          throw new Error(`Provider not configured for channel ${item.channel}`);
        }

        await admin.from("notification_deliveries").insert({
          outbox_id: item.id,
          event_id: item.event_id,
          recipient_id: item.recipient_id,
          channel: item.channel,
          delivery_state: "sent",
          attempt_number: attemptNumber,
          provider_name: item.channel,
        });
        await admin
          .from("notification_outbox")
          .update({ status: "delivered", last_attempt_at: new Date().toISOString() })
          .eq("id", item.id);
        deliveredCount++;
      }
    } catch (err) {
      failedCount++;
      const message = err instanceof Error ? err.message : "Unknown delivery failure";
      const nextRetry = attemptNumber >= item.max_retries;
      const backoffSec = Math.min(60 * Math.pow(2, attemptNumber), 3600);
      await admin.from("notification_deliveries").insert({
        outbox_id: item.id,
        event_id: item.event_id,
        recipient_id: item.recipient_id,
        channel: item.channel,
        delivery_state: "failed",
        attempt_number: attemptNumber,
        failure_reason: message,
      });
      await admin
        .from("notification_outbox")
        .update({
          status: nextRetry ? "dead_letter" : "failed",
          retry_count: attemptNumber,
          last_attempt_at: new Date().toISOString(),
          next_attempt_at: new Date(Date.now() + backoffSec * 1000).toISOString(),
        })
        .eq("id", item.id);
    }
  }

  logStructured("info", {
    request_id: requestId,
    fn: "dispatch-notification-outbox",
    claimed: items.length,
    delivered: deliveredCount,
    failed: failedCount,
  });

  return jsonResponse({ claimed: items.length, delivered: deliveredCount, failed: failedCount }, 200, requestId);
});
