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
