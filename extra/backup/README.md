# OpenProject production backup pipeline

Nightly disaster-recovery backups for a packaged (DEB/RPM) OpenProject
install. The database portion reuses the team's existing
`openproject_db_backup_restore.sh`; attachments, configuration, and
repositories are archived with the same tar + `sha256sum` convention.

## What it does

`openproject-backup.sh`:

1. Refuses to run unless `/backup` is actually mounted.
2. Backs up the database via `openproject_db_backup_restore.sh backup`.
3. Archives attachments, `/etc/openproject`, and any git/svn repositories,
   each with a `.sha256` checksum alongside it.
4. Verifies every required artifact (dump, attachments, config) is
   present, non-empty, and checksum-valid.
5. Atomically moves the result into `/backup/openproject/<YYYY-MM-DD>/`.
6. Prunes dated folders older than `RETENTION_DAYS` (default 30).

A systemd timer runs it nightly at 02:30; on failure,
`openproject-backup-alert.service` sends an email.

## Install

Requires the `/backup` volume to already be mounted on this host.

```bash
sudo extra/backup/install.sh
```

This installs the scripts (including a copy of
`script/migration/openproject_db_backup_restore.sh`) to `/usr/local/bin/`,
the units to `/etc/systemd/system/`, creates `/etc/openproject-backup.env`
for overrides, and enables + starts the timer.

## Configuration

Set these in `/etc/openproject-backup.env` (created empty/commented by
`install.sh`):

| Variable | Default | Meaning |
|---|---|---|
| `RETENTION_DAYS` | `30` | How many days of dated folders to keep on `/backup` |
| `BACKUP_ALERT_EMAIL` | `root` | Recipient(s) for failure alert emails; several addresses separated by commas |
| `BACKUP_ALERT_SMTP_URL` | unset | Send the alert through this SMTP relay with `curl`, instead of `mail`/`sendmail`: `smtp://host:587` (STARTTLS) or `smtps://host:465`. An optional path sets the EHLO name, e.g. `smtp://host:587/mail.example.com`; without one the script uses this host's fully-qualified name, because relays such as Postfix refuse short names with `504 ... need fully-qualified hostname` |
| `BACKUP_ALERT_FROM` | the SMTP user | Sender address; required if no SMTP user is set |
| `BACKUP_ALERT_SMTP_USER`, `BACKUP_ALERT_SMTP_PASSWORD` | unset | Optional credentials for the relay |
| `BACKUP_ALERT_SMTP_TLS` | `required` | `none` only for a trusted local relay without STARTTLS; credentials are refused in that mode |
| `DEST_ROOT` | `/backup/openproject` | Where dated backup folders are written |
| `APP_NAME` | `openproject` | The package/CLI name, if customized |

### Failure alert transport

The alert script uses, in this order: the SMTP relay when `BACKUP_ALERT_SMTP_URL`
is set, else `mail`, else `sendmail`. If none is available it exits 1 and the
alert unit shows as failed. The SMTP route needs only `curl`, so a host with no
mail transport package can still alert. If the env file holds a password it
must be mode `0600` (`install.sh` creates it that way; fix an older file with
`chmod 600 /etc/openproject-backup.env`), and the password should not contain
`'`, `"` or `\`, which systemd's `EnvironmentFile` parsing treats specially.
Test the route on its own, without touching a backup (this sends one real
email, so tell the recipient first):

```bash
sudo systemctl start openproject-backup-alert.service
journalctl -u openproject-backup-alert.service -n 20 --no-pager
```

The backup unit orders itself `After=postgresql.service`. On hosts where the
PostgreSQL unit has another name (PGDG packages: `postgresql-17.service`),
add a drop-in so a catch-up run after a reboot waits for it:
`sudo systemctl edit openproject-backup.service` with
`[Unit]` / `After=postgresql-17.service`.

## Verifying it works

```bash
sudo systemctl start openproject-backup.service
ls /backup/openproject/
journalctl -u openproject-backup.service -n 50 --no-pager
```

To test the failure alert without breaking a real backup, temporarily
unmount `/backup` (or bind-mount something else over it), run
`sudo systemctl start openproject-backup.service`, and confirm the alert
email arrives.

## Restoring

See [RESTORE.md](RESTORE.md).

## Future work

Alerting currently sends email only (via `mail`, `sendmail` or an SMTP relay). When a monitoring/alerting system is
adopted, swap `openproject-backup-alert.sh`'s implementation (or point
`openproject-backup-alert.service`'s `ExecStart` at a new script) — no other
part of this pipeline needs to change.
