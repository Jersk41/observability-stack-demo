#!/bin/sh
# Alertmanager does not expand environment variables in its config, so the
# webhook URL is written to a file and referenced through url_file.
set -eu

: "${ALERT_WEBHOOK_URL:?ALERT_WEBHOOK_URL must be set}"

umask 077
printf '%s' "$ALERT_WEBHOOK_URL" > /tmp/webhook_url

exec /bin/alertmanager "$@"
