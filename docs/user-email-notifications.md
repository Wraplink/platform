# User email notifications

Requires compatible backend and web releases. Disabled by default. Existing verification and password-reset emails are unaffected by this feature flag.

## Enable

In the platform environment file used by Docker Compose:

```dotenv
WRAPLINK_EMAIL_NOTIFICATIONS_ENABLED=true
WRAPLINK_EMAIL_NOTIFICATIONS_SCAN_INTERVAL=1m
```

The scan interval is a Go duration, minimum 10s. The backend uses the existing internal SMTP relay. Ensure the relay is working before enabling.

For the standard production deployment, from the platform root:

```sh
docker compose -f compose.yml -f compose.prod.yml up -d --build backend
docker compose -f compose.yml -f compose.prod.yml logs --tail=100 backend
```

Use the same environment file and Compose overrides as your existing deployment. The backend initializes notification tables at startup. Deploy the compatible web release as well.

## Verify

Open /admin/email-notifications as an authorized administrator. Review supported events, global settings, delivery history, and send a test email to your verified address. Relay acceptance is not proof of inbox delivery. Check customer preferences and confirm actual inbox receipt.

## Disable

Set WRAPLINK_EMAIL_NOTIFICATIONS_ENABLED=false and recreate the backend. Optional worker and scanner stop; stored settings and outbox records remain. Pending records may be processed when re-enabled. Do not delete the notification tables as part of routine rollback.

Enable new notification features only after the compatible backend, web and platform revisions have been reviewed and tested together.

## Release checklist

- Deploy compatible backend, web and platform revisions together; keep the feature flag false until all are available.
- Back up PostgreSQL before first enablement. Startup creates notification tables and may upgrade publication constraints.
- Validate Compose configuration with `docker compose -f compose.yml -f compose.prod.yml config --quiet` using the production environment.
- Grant the `email_notifications` administrator section permission to authorized operators. Customer search also requires the users section permission.
- Enable the flag, recreate the backend and inspect logs for migration, scanner or worker errors.
- Test relay acceptance and actual inbox receipt, including Persian and English messages.
- Check that disabling an optional event prevents delivery, and that verification and password-reset emails remain available.
- Review failed and suppressed deliveries before re-enabling after a prolonged outage.

## Event availability

The catalog contains 74 event types, of which 61 have implemented delivery paths (including existing verification and password reset). The following 13 are reserved and must not be presented as working notification triggers:

| Event | Dependency |
| --- | --- |
| BANDWIDTH_RESET, BANDWIDTH_ADDED | Explicit quota reset or adjustment operation |
| PLAN_RENEWED, PLAN_CHANGED | Explicit renewal or plan-change semantics |
| PLAN_CANCELLED, PLAN_SUSPENDED, PLAN_REACTIVATED | Active subscription lifecycle operations |
| EMAIL_CHANGED | Email change workflow |
| NETWORK_ROUTE_CHANGED, NETWORK_CONFIGURATION_ACTION_REQUIRED | Reliable user-specific network event attribution |
| REFERRAL_REGISTERED, REFERRAL_REWARD_GRANTED, LOYALTY_REWARD_GRANTED | Referral or loyalty business events |

A cancelled unpaid order uses ORDER_CANCELLED; activation of a queued paid plan uses PLAN_ACTIVATED. Do not infer renewal or cancellation of an active plan from these events.

## Delivery semantics

Sent means accepted by the SMTP relay, not delivered to the inbox. Failed means the worker exhausted retries or encountered a permanent error. Suppressed means the notification was disabled or no longer applicable. SMTP acceptance followed by a failed QUIT does not trigger a retry; ambiguous DATA acceptance can still cause duplicates.

Promotional emails require explicit marketing consent and applicable notification preferences. Manual discount emails also enforce marketing consent even when the optional notification feature is disabled.


## Automated marketing reminders

Both events are disabled by default and independently controlled under **Events** in /admin/email-notifications.

| Event | Default threshold | Frequency |
| --- | --- | --- |
| USER_INACTIVE | 30 days since last login (registration if never logged in) | Once per login inactivity period |
| USER_NO_PLAN_PURCHASED | 7 days since registration without a paid plan purchase | Once per customer |

The Marketing automation section configures inactivity (7–365 days), purchase waiting period (1–365 days), and cooldown (7–365 days, default 7). The backend scans hourly, starting at startup, and retries failed scans after five minutes. No additional environment variables are required.

Eligibility requires an active verified account, global and event switches enabled, explicit customer event opt-in, and recorded marketing consent without a recorded refusal. Eligibility is checked again before sending. Password and Google logins both update last login. DNS traffic and persistent session activity do not reset this timestamp. Free and starter plans do not count as paid purchases; successful and refunded positive payments linked to subscriptions count as purchase history.

The cooldown applies between these two automated reminders, not manual campaigns. A queued reminder is deduplicated even if later suppressed or permanently failed. Existing eligible customers may qualify immediately when enabled; review consent and audience size before enabling. Templates are Persian or English and link to the market for Gaming and Developer plans.

Admin API: GET and PUT /api/v1/admin/email-notifications/marketing-settings. PUT requires all three integer fields: inactivityDays, purchaseDays, cooldownDays. The settings table is initialized by the backend at startup.

Before production enablement, test both events using a consented test account, verify opt-out and stale reminder suppression, and inspect delivery history. Disable either event independently to stop its optional deliveries.
