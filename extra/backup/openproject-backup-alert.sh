#!/usr/bin/env bash
set -euo pipefail

APP_NAME="${APP_NAME:-openproject}"
BACKUP_ALERT_EMAIL="${BACKUP_ALERT_EMAIL:-root}"

# Optional: send through an SMTP relay with curl, for hosts that have no local
# mail transport (no `mail`, no `sendmail`). When BACKUP_ALERT_SMTP_URL is set
# it is used in preference to `mail`/`sendmail`.
#   BACKUP_ALERT_SMTP_URL       smtp://host:587 (STARTTLS) or smtps://host:465; an optional
#                               path sets the EHLO name (smtp://host:587/mailer.example.com),
#                               default is this host's fully-qualified name
#   BACKUP_ALERT_FROM           envelope/header sender; defaults to the SMTP user
#   BACKUP_ALERT_SMTP_USER      optional; with BACKUP_ALERT_SMTP_PASSWORD, authenticates
#   BACKUP_ALERT_SMTP_PASSWORD  optional
#   BACKUP_ALERT_SMTP_TLS       "required" (default) or "none" (trusted local relay only)
BACKUP_ALERT_SMTP_URL="${BACKUP_ALERT_SMTP_URL:-}"
BACKUP_ALERT_SMTP_USER="${BACKUP_ALERT_SMTP_USER:-}"
BACKUP_ALERT_SMTP_PASSWORD="${BACKUP_ALERT_SMTP_PASSWORD:-}"
BACKUP_ALERT_SMTP_TLS="${BACKUP_ALERT_SMTP_TLS:-required}"
BACKUP_ALERT_FROM="${BACKUP_ALERT_FROM:-$BACKUP_ALERT_SMTP_USER}"

subject="[ALERT] ${APP_NAME} backup failed on $(hostname)"
body="The openproject-backup.service unit failed on $(hostname) at $(date -u +%Y-%m-%dT%H:%M:%SZ).

Check logs with: journalctl -u openproject-backup.service -n 200 --no-pager"

scratch=""
trap '[ -z "$scratch" ] || rm -rf "$scratch"' EXIT

send_via_smtp() {
  local recipients=() addr to_header tmp smtp_url
  for addr in ${BACKUP_ALERT_EMAIL//,/ }; do recipients+=("$addr"); done

  if [ "${#recipients[@]}" -eq 0 ]; then
    echo "BACKUP_ALERT_EMAIL is empty; cannot send backup-failure alert" >&2
    return 1
  fi
  if [ -z "$BACKUP_ALERT_FROM" ]; then
    echo "BACKUP_ALERT_FROM (or BACKUP_ALERT_SMTP_USER) is required with BACKUP_ALERT_SMTP_URL" >&2
    return 1
  fi
  if [ -n "$BACKUP_ALERT_SMTP_USER" ] && [ "$BACKUP_ALERT_SMTP_TLS" = "none" ]; then
    echo "refusing to send SMTP credentials without TLS (BACKUP_ALERT_SMTP_TLS=none)" >&2
    return 1
  fi

  # Name ourselves in EHLO. Without a path, curl 7.76 (RHEL 9) sent the bogus name "m",
  # which Postfix relays refuse at RCPT with "504 need fully-qualified hostname".
  smtp_url="$BACKUP_ALERT_SMTP_URL"
  case "${smtp_url#*://}" in
    */*) ;;
    *) smtp_url="${smtp_url%/}/$(hostname -f 2>/dev/null || hostname)" ;;
  esac

  to_header="${recipients[*]}"
  to_header="${to_header// /, }"

  # Private scratch dir: the message, and a curl config that holds the password
  # so it never appears on a command line (visible in `ps`).
  tmp="$(umask 077 && mktemp -d)"
  scratch="$tmp"

  printf 'From: %s\nTo: %s\nSubject: %s\nDate: %s\n\n%s\n' \
    "$BACKUP_ALERT_FROM" "$to_header" "$subject" "$(date -R)" "$body" > "$tmp/message"

  : > "$tmp/curl.conf"
  if [ -n "$BACKUP_ALERT_SMTP_USER" ]; then
    local cred="${BACKUP_ALERT_SMTP_USER}:${BACKUP_ALERT_SMTP_PASSWORD}"
    cred="${cred//\\/\\\\}"
    cred="${cred//\"/\\\"}"
    printf 'user = "%s"\n' "$cred" >> "$tmp/curl.conf"
  fi

  local args=(--silent --show-error --max-time 60 --crlf
              --mail-from "$BACKUP_ALERT_FROM" --upload-file "$tmp/message"
              --config "$tmp/curl.conf")
  [ "$BACKUP_ALERT_SMTP_TLS" = "none" ] || args+=(--ssl-reqd)
  for addr in "${recipients[@]}"; do args+=(--mail-rcpt "$addr"); done

  curl "${args[@]}" "$smtp_url"
}

# NOTE: this script is the single seam for alerting. When a monitoring/alert
# system is adopted, replace the body of this script (or the ExecStart line
# in openproject-backup-alert.service) — nothing else in the backup pipeline
# needs to change.
if [ -n "$BACKUP_ALERT_SMTP_URL" ]; then
  send_via_smtp
elif command -v mail >/dev/null 2>&1; then
  echo "$body" | mail -s "$subject" "$BACKUP_ALERT_EMAIL"
elif command -v sendmail >/dev/null 2>&1; then
  { printf 'Subject: %s\nTo: %s\n\n%s\n' "$subject" "$BACKUP_ALERT_EMAIL" "$body"; } | sendmail -t
else
  echo "no mail transport available (mail/sendmail/BACKUP_ALERT_SMTP_URL); cannot send backup-failure alert" >&2
  exit 1
fi
