import http from "k6/http";
import { check, sleep } from "k6";

// Phase 8 Load Test: 100-concurrent-report scenario against STAGING/LOCAL ONLY (never run against unapproved prod).
// Usage:
//   k6 run -e SUPABASE_URL=http://127.0.0.1:54321 \
//          -e SUPABASE_PUBLISHABLE_KEY=... \
//          -e CITIZEN_JWT=... \
//          -e CATEGORY_ID=... \
//          infrastructure/k6/concurrent_reports_load_test.js

export const options = {
  scenarios: {
    concurrent_100_reports: {
      executor: "per-vu-iterations",
      vus: 100,
      iterations: 1,
      maxDuration: "2m",
    },
  },
  thresholds: {
    http_req_failed: ["rate<0.02"],
    http_req_duration: ["p(95)<2500"],
  },
};

function uuidv4() {
  return "xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx".replace(/[xy]/g, (c) => {
    const r = (Math.random() * 16) | 0;
    const v = c === "x" ? r : (r & 0x3) | 0x8;
    return v.toString(16);
  });
}

export default function () {
  const url = `${__ENV.SUPABASE_URL}/functions/v1/submit-citizen-report`;
  const idempotencyKey = uuidv4();
  const payload = JSON.stringify({
    idempotencyKey,
    categoryId: __ENV.CATEGORY_ID,
    description: `Load test waste report VU ${__VU}`,
    originalLocation: {
      latitude: 16.97 + (__VU % 10) * 0.0002,
      longitude: 82.23 + (__VU % 10) * 0.0002,
    },
    currentLocation: {
      latitude: 16.97 + (__VU % 10) * 0.0002,
      longitude: 82.23 + (__VU % 10) * 0.0002,
    },
    locationAccuracyM: 12.0,
    locationSource: "gps",
    mediaPaths: [],
  });

  const headers = {
    "Content-Type": "application/json",
    apikey: __ENV.SUPABASE_PUBLISHABLE_KEY,
    Authorization: `Bearer ${__ENV.CITIZEN_JWT}`,
  };

  const first = http.post(url, payload, { headers });
  check(first, {
    "created status 201 or 200": (r) => r.status === 201 || r.status === 200,
    "tracking number returned": (r) => r.json("tracking_number") !== undefined,
  });

  // Immediate idempotent replay check with same idempotencyKey
  const replay = http.post(url, payload, { headers });
  check(replay, {
    "idempotent replay returns 200": (r) => r.status === 200,
    "same tracking number on replay": (r) =>
      r.json("tracking_number") === first.json("tracking_number"),
  });

  sleep(0.5);
}
