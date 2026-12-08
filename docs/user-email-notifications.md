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

The feature remains under development; do not enable in production until the backend, web and platform changes have been reviewed and tested together.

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

The catalog contains 72 event types, of which 59 have implemented delivery paths (including existing verification and password reset). The following 13 are reserved and must not be presented as working notification triggers:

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
