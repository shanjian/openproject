# Operations Recipes (Packaged OpenProject, Rocky/RHEL 9)

Short, copy-paste recipes for the things administrators of the production RPM installation do often, or must get right when they do them. It is a lookup sheet, not a tutorial.

Two long procedures have their own documents and are not repeated here:
- OS and PostgreSQL upgrade: [OS_AND_POSTGRESQL_UPGRADE_PLAYBOOK.md](OS_AND_POSTGRESQL_UPGRADE_PLAYBOOK.md)
- Upgrading OpenProject itself (custom RPM from the fork): [CUSTOM_RPM_DEPLOYMENT_RUNBOOK.md](../../development/development-environment/linux/CUSTOM_RPM_DEPLOYMENT_RUNBOOK.md)

**How far to trust a command.** Every recipe carries a tag.
- **[run]**: executed on `opr2` (the dev clone of production: Rocky 9.9, OpenProject 17.3.0, PostgreSQL 17.12) on 2026-11-29, with the result described. **[run on prod]** marks what was also executed on production (`opr`) during its upgrade the same day.
- **[not run]**: taken from the repo, the upstream docs or the `openproject` help text, with the reason it was not run. Rehearse these on the clone before using them on production.

Appendix B lists exactly what was run.

---

## 0) Set up your shell, and the rules

Paste once per SSH session. Nothing in this block changes anything.

```bash
HOST=$(sudo openproject config:get SERVER_HOSTNAME)
health() { curl -sk -o /dev/null -w '%{http_code}\n' --max-time 20 -H "Host: $HOST" https://127.0.0.1/health_checks/default; }
DBURL=$(sudo openproject config:get DATABASE_URL)     # contains the DB password
q() { psql "$DBURL" -X -At -F ' | ' -c "$1"; }        # one statement per call
```

Rules that have already cost something:
1. **Never print `DATABASE_URL`** or paste it into a ticket. Never run `select * from settings`: the SMTP password is stored there in plain text. Select column or setting **names** only, and mask inside the query.
2. `psql` takes one statement per `-c` and prints only the last result. Call `q` once per statement.
3. **Rails console and runner act on live data.** Prefer read-only probes (recipe 5).
4. On the dev clone `opr2`, `/backup` is **production's** backup share, mounted read-write. Do not install or run the backup pipeline there, and do not write into it.
5. Destructive commands (`rm -rf`, dropping a database, removing packages) are typed by a person, not pasted from a script. Look at the target first.

---

## 1) Is it healthy? (and what to check first when it is not)

```bash
for u in openproject openproject-web openproject-worker postgresql-17 memcached httpd; do
  printf '%-20s %s\n' "$u" "$(systemctl is-active $u)"; done
health                                                   # expect 200
curl -sk -H "Host: $HOST" https://127.0.0.1/health_checks/all   # per-check report
```
**[run]** Seen on opr2: all six units `active`; `200`; the report lists `database: PASSED` with the schema version, `default: PASSED`, `mail: PASSED`, `worker: PASSED 1 good_job processes are active`, and more.

| Result | Meaning |
|---|---|
| `200` | App is up |
| `503` for 30 to 45 s after a start | Normal warm-up. Wait |
| `000` or connection refused | Apache is down: `sudo systemctl status httpd` |
| `400` | Wrong or missing `Host` header. Use `-H "Host: $HOST"`; a plain `curl localhost` gets 400 |
| worker line not `PASSED` | Worker is down or stuck: recipe 7. Within about 35 s of a start it is normal: the worker registers after the web process already answers (prod: 34 s) |

Triage order when it is not 200: units (above) → PostgreSQL (`systemctl is-active postgresql-17`) → logs (recipe 3) → job queue (recipe 7). The app units have **no ordering dependency on PostgreSQL**: if the app came up before the database after a reboot, restart it once PostgreSQL is active. Two reboots on prod showed 0 connection failures in the app logs and the app healthy 42 s after boot (**[run on prod]**: `sudo journalctl -b -u openproject-web -u openproject-worker | grep -ciE 'could not connect|connection refused|PG::ConnectionBad'`). A failed nightly backup also shows up in `systemctl --failed` (recipe 10.2), and, since 2026-11-30, prod also mails the alert address through the SMTP relay (recipe 10.5).

---

## 2) Start, stop, restart

```bash
sudo service openproject stop          # web and worker, all instances   [run]
sudo service openproject start         # then wait for 200:             [run]
until [ "$(health)" = 200 ]; do sleep 5; done
sudo openproject restart               # restart everything, also starts a stopped app   [run on prod: 200 after 25 s]
sudo openproject restart worker        # one process: web or worker      [not run]
```
Units: `openproject` (umbrella), `openproject-web` / `openproject-web-1`, `openproject-worker` / `openproject-worker-1`. The `openproject restart [process]` form is from the CLI's own help text.

Notes:
- Stopping the app does not stop PostgreSQL, memcached or Apache.
- Changing the number of processes is `openproject scale TYPE=NUM` (from the help text; **not run with arguments**). Run without arguments it printed nothing, so it is not a way to read the current scale. Use `systemctl list-units 'openproject*'` for that.

---

## 3) Logs

```bash
sudo openproject logs -n 200                                       # last lines, web + worker   [run]
sudo journalctl -u openproject-web -u openproject-worker -f        # follow                     [not run]
sudo openproject logs -n 2000 | grep -E 'openproject\[[0-9]+\]: [EF], \['    # error/fatal lines   [run: 0 matches on opr2]
sudo tail -n 50 /var/log/httpd/error_log                           # Apache                     [run]
```
- The application logs to **journald**. `/var/log/openproject/` is empty except for `delete.me`.
- `openproject logs` is a thin wrapper over `journalctl`; lines look like `openproject[<pid>]: I, [<timestamp> #<pid>] INFO -- : ...`, where the letter is the level (`I`, `W`, `E`, `F`).
- Apache's `access_log` and `error_log` are under `/var/log/httpd/`, with dated rotated copies beside them.
- Logs can contain user names, e-mail addresses and request paths. Redact before attaching them to a ticket.

---

## 4) Read and change configuration

```bash
sudo openproject config:get SERVER_HOSTNAME         # read one value                [run]
sudo ls /etc/openproject/conf.d/                    # 00_addon_postgres  memcached  other  server   [run]
sudo openproject run rails runner 'puts Setting.email_delivery_method.inspect'   # effective value, as the app sees it   [run]
```
- A setting can come from the DB (Administration UI) or from the environment, which includes everything exported in `/etc/openproject/conf.d/*`. An environment value **overrides the DB value**, so the matching field in the UI stops having any effect. Verified for the mail delivery method.
- Put your own overrides in `/etc/openproject/conf.d/other`, one per line:
  ```bash
  export OPENPROJECT_EMAIL__DELIVERY__METHOD="test"
  ```
  Naming: `OPENPROJECT_` + the setting name in capitals, with `__` for a dot or nesting. Restart afterwards (`sudo openproject restart`), then confirm with the runner line above. **[run]**: the override was written to `other`, the app started, and the runner reported `:test`.
- `00_addon_postgres`, `memcached` and `server` are written by the installer. Do not edit them by hand. `openproject configure` re-applies the installer state; see playbook Appendix B for what it does and does not touch. `openproject reconfigure` opens the installer wizard (from the help text, **[not run]**). `openproject config:set VAR=VALUE` / `config:unset VAR` also exist (**[not run]**; editing `other` is the path that was checked).
- Always run `openproject configure` after an RPM upgrade (per the deployment runbook), then re-check that your `other` override is still there.

---

## 5) Rails console and one-off commands

```bash
sudo openproject run console                          # interactive Rails console              [not run: interactive]
sudo openproject run rails runner 'puts OpenProject::VERSION'          #                         [run: 17.3.0]
```
Read-only probes **[run]**:
```bash
sudo openproject run rails runner '
puts "admins=#{User.admin.count} active=#{User.active.count} locked=#{User.locked.count}"
puts "cache=#{Rails.cache.class}  delivery=#{Setting.email_delivery_method.inspect}"
'
```
- A runner or console start takes roughly 10 s and prints `INFO -- : Increasing database pool size to ...`. That line is noise.
- The runner reads `conf.d` at start, so it shows what the app **will** use after a restart, even while the app is stopped.
- A console session with writes is live production. To try something without keeping it, wrap it in `ActiveRecord::Base.transaction { ...; raise ActiveRecord::Rollback }` (standard Rails; the account recipe in section 8 was dry-run exactly this way).

---

## 6) Database

```bash
q "select substring(version() from 'PostgreSQL [0-9.]+')"           # PostgreSQL 17.12                       [run]
q "select 'db size: ' || pg_size_pretty(pg_database_size(current_database()))"     # 609 MB on opr2         [run]
q "select 'connections: ' || count(*) || ' (active ' || count(*) filter (where state='active') || ')' from pg_stat_activity where datname = current_database()"   # [run]
q "select 'oldest open transaction (s): ' || coalesce(round(max(extract(epoch from now()-xact_start)))::text,'none') from pg_stat_activity where datname = current_database() and xact_start is not null and pid <> pg_backend_pid()"   # [run]
q "select 'largest tables: ' || string_agg(relname || ' ' || pg_size_pretty(pg_total_relation_size(c.oid)), ', ') from (select oid, relname from pg_class where relkind='r' and relnamespace='public'::regnamespace order by pg_total_relation_size(oid) desc limit 5) c"   # [run]
```
- The database is on `127.0.0.1:45432`, name and role `openproject` (a plain, non-superuser role by decision; playbook Appendix A). The server runs from `/var/lib/pgsql/17/data`.
- An open transaction older than a few minutes, or connections stacking up, is the first thing to look at when pages hang.
- Exact before/after comparison of a database (counts per table, sequences, extensions): [db_fingerprint.sh](db_fingerprint.sh), read-only.
- `ANALYZE` after a restore is part of the upgrade playbook (Step 6D, **[run]** during the rehearsal). Routine `VACUUM` is left to autovacuum; nothing here changes that.
- Admin-level SQL (create or drop a database): `sudo -u postgres psql -p 45432`, as used in the playbook's migration step.

---

## 7) Job queue and worker

Background work (notifications, reminder mails, date alerts, LDAP and storage syncs, full-text extraction) runs in the worker through GoodJob, in the table `good_jobs`.

```bash
q "select 'unfinished: ' || count(*) filter (where finished_at is null) || '  running now: ' || count(*) filter (where performed_at is not null and finished_at is null) || '  failed (error set, unfinished): ' || count(*) filter (where finished_at is null and error is not null) from good_jobs"   # [run]
q "select job_class || ' | ' || count(*) || ' | unfinished ' || count(*) filter (where finished_at is null) from good_jobs where error is not null and created_at > now() - interval '7 days' group by job_class order by count(*) desc limit 8"   # [run]
sudo systemctl restart openproject-worker               # [not run]
```
- Healthy on opr2: about 3 unfinished jobs, 0 running, 0 failing. The recurring jobs run every 15 minutes (reminder mails, date alerts).
- A row with an `error` is a failed attempt. `unfinished` plus an error means it is waiting to retry. A few old errors are normal: opr2's copy of production data showed 2 text-extraction, 2 reminder and 1 workflow job error from the previous week.
- A growing `unfinished` count with `running now: 0` means the worker is not processing: check `/health_checks/all` (recipe 1) and the worker logs (recipe 3).
- The GoodJob web dashboard is mounted only when `good_job_engine_basic_auth` is configured (from `config/routes.rb`; **[not run]**, not checked whether it is set in production).
- This recipe deliberately has no "delete stuck jobs". Look at the class and the error text first, and decide with someone who knows the job.

---

## 8) Accounts: unlock, reset a password, list admins

```bash
sudo openproject run rails runner 'puts User.admin.active.pluck(:login)'        # active admins   [run: count only checked, 7 on opr2]
```
**Reset a password and unlock an account.** Keeps the password out of the command line, the shell history and the process list:
```bash
read -rsp 'New password: ' NEWPW; echo; export NEWPW
sudo --preserve-env=NEWPW openproject run rails runner '
  u = User.find_by!(login: "THE-LOGIN")
  u.activate                                   # locked -> active (does not save by itself)
  u.failed_login_count = 0
  u.password = u.password_confirmation = ENV.fetch("NEWPW")
  u.save!                                      # raises with the reason if the password breaks the policy
  puts "ok: #{u.login} status=#{u.status}"
'
unset NEWPW
```
**[run]** as a dry run on an admin account inside a transaction that was rolled back: `save!` succeeded, the account was unchanged afterwards, an unknown login raises `RecordNotFound`, and the password reached the app through `--preserve-env`. The sequence is the same as upstream's documented admin-password reset. Add `u.force_password_change = true` if the user must choose their own password at next login.

Facts:
- **Brute-force lockout is automatic**: 20 failed logins block an account for 30 minutes (`brute_force_block_after_failed_logins` and `brute_force_block_minutes`, as read on opr2). Waiting is enough. Resetting `failed_login_count` to 0 lifts it at once.
- An account an administrator **locked** has status `locked` (16 on opr2) and stays so until `u.activate` plus `save!`.
- `find_by!` stops on a typo instead of silently doing nothing.

---

## 9) Mail

```bash
sudo openproject run rails runner 'puts Setting.email_delivery_method.inspect'                       # :smtp in production, :test on a clone   [run: :test]
curl -sk -H "Host: $HOST" https://127.0.0.1/health_checks/all | grep -i '^ *mail'                    # the health report's mail line          [run]
```
- Send a test message from the UI: **Administration → Emails and notifications → Send a test email** (**[not run]**: opr2 has mail disabled on purpose).
- On a **clone of production data**, switch delivery to `test` *before the first start*, or the worker mails real users at the next quarter-hour. How, and how it was verified: playbook Appendix F.
- The SMTP password sits in the `settings` table in plain text. See rule 1 in section 0.

---

## 10) Backups

A nightly systemd timer builds a dated, checksummed set on the NFS share, keeps 30 days of them and, by design, mails the administrator when a run fails. **On production that mail goes through the company SMTP relay since 2026-11-30 (10.5), but it only fires when the backup unit runs and fails, so a dead host or timer still needs the daily check (10.2).** Files: [extra/backup/](../../../extra/backup/). The original design spec and implementation plan (2026-08-09) were removed once this recipe covered them; they stay in git history, for example `git show b040c9cf649:new_docs/superpowers/specs/2026-08-09-prod-backup-design.md`.

### 10.1 What runs, and what a set holds

- `openproject-backup.timer` fires daily at **02:30** server time (UTC on prod), `Persistent=true`, and starts `openproject-backup.service`: a `Type=oneshot` unit that runs as root, reads overrides from `/etc/openproject-backup.env` and runs `/usr/local/bin/openproject-backup.sh`. Its `OnFailure=` starts `openproject-backup-alert.service` (10.5). Output goes to the journal. **[run on prod]**: read from the installed units.
- The script's steps, any failure exits non-zero:
  1. refuse unless `/backup` is a mount point (never write to the root disk by mistake);
  2. take an exclusive lock, so runs cannot overlap;
  3. build every artifact into a staging folder, `/backup/openproject/.tmp-<date>/`;
  4. check that the dump, attachments and conf archives exist, are non-empty and match their checksums;
  5. replace `/backup/openproject/<YYYY-MM-DD>/` with the staging folder (`rm -rf`, then `mv`). A run that fails earlier leaves the previous set untouched, and the staging folder is removed on exit;
  6. delete dated folders older than 30 days.
- A set, `/backup/openproject/<date>/`, is owner-only (the folder is `700 root`, the files `600`) **[run on prod]**:

| File | Holds |
|---|---|
| `postgresql-dump-<timestamp>.pgdump` | the whole database, `pg_dump --format=custom --no-owner`, made by `openproject_db_backup_restore.sh backup` |
| `attachments-<date>.tar.gz` | the attachments directory |
| `conf-<date>.tar.gz` | `installer.dat` and `conf.d/` from `/etc/openproject`: the installer answers and the secrets (database password, your overrides in `conf.d/other`) |
| `git-repositories-<date>.tar.gz`, `svn-repositories-<date>.tar.gz` | only if the instance has repositories. Prod has none (the journal says "no git repositories directory found; skipping") |
| `*.sha256` | one checksum file per archive, with a relative path so the folder can be renamed |

- **Not in a set:** the Apache configuration and TLS certificates, `/etc/openproject-backup.env`, the package list and the yum repo files. A rebuild needs them from somewhere else. (Step 4 of the upgrade playbook saved the Apache config and the repo files once, in the pre-upgrade set.)
- The pipeline builds each artifact itself instead of calling `openproject run backup`, because that command logs a failed step and still exits 0 (playbook, safety rule 6; the design spec).
- **Observed on prod, 2026-11-29** (**[run on prod]**, from the journal and the share): the run took 4 min 11 s (dump 12 s, attachments 02:30:12 to 02:34:05, verification 5 s) and pruned exactly one folder (`2026-10-29`). 31 dated sets (2026-10-30 to 2026-11-29) were on the share and no staging folder was left over. One set is about 6.5 GB, so 30 sets are about 195 GB; the 1 TB share was 19% used.

### 10.2 Check last night's backup (the daily one-minute check)

```bash
systemctl list-timers openproject-backup.timer --no-pager          # NEXT = 02:30 tonight, LAST = last night
systemctl --failed --no-legend | grep -i backup                    # nothing. A failed run, and on prod the failed alert unit too, would be listed
sudo journalctl -u openproject-backup.service --since today --no-pager -o cat -q | tail -6     # healthy: "backup stored at ...", "pruning old backup ...", "backup completed successfully"
d=$(sudo ls -t /backup/openproject | head -1); echo "set: $d"
sudo sh -c "cd /backup/openproject/$d && sha256sum -c *.sha256"                  # all three must say OK
sudo sh -c "pg_restore -l /backup/openproject/$d/postgresql-dump-*.pgdump | grep -E 'Archive created|Dumped from|Dumped by|TOC Entries'"
```
**[run]** The last three lines were run against production's real set in 14 s. **[run on prod]** The timer listing and the journal read (with a fixed date instead of `today`), and `systemctl --failed` (0 units).

- The `sudo sh -c` is needed because the dated folders are `700 root` and a glob would expand in your own shell.
- The header on 2026-11-29, the last run on PostgreSQL 13, read `Dumped from database version: 13.22` and `Dumped by pg_dump version: 16.15`. **After the PostgreSQL 17 upgrade both must say 17.x**; a `pg_dump` older than the server is the sign the AppStream client is first in `PATH` (playbook, Step 6). On prod after the upgrade, both the packaged `openproject run backup` and the nightly's database step produced dumps with `Dumped from database version: 17.12` and `Dumped by pg_dump version: 17.12` (**[run on prod]**). The first real nightly on PostgreSQL 17 is the one at 02:30 UTC on 2026-11-30.
- A backup that exits 0 can still be incomplete: always check the `.sha256` lines (playbook, safety rule 6).

### 10.3 Run one now, or test a part of it

```bash
sudo systemctl start openproject-backup.service      # Type=oneshot: blocks until done; about 4 to 5 minutes on prod      [not run: it would replace today's set]
```
- **Test only the database step, without touching any dated set** (**[run on prod]**): `BACKUP_DIR=/var/tmp/pg-bk-test /usr/local/bin/openproject_db_backup_restore.sh backup` writes one `postgresql-dump-<timestamp>.pgdump` and its `.sha256` there. Check it with `pg_restore --list` and `sha256sum -c`, then delete the directory.
- **Be careful with the full service on a day whose dated folder already exists.** After verifying the new set, `openproject-backup.sh` runs `rm -rf` on that day's folder and moves the new set in, so the earlier set is replaced (read from the script; a failed run leaves it untouched).
- **Pause it for maintenance** (**[run on prod]** during the upgrade): `sudo systemctl stop openproject-backup.timer`. The timer stays *enabled*, so it comes back by itself at the next boot (it did, after the reboot). Use `sudo systemctl disable --now openproject-backup.timer` to keep it off, and `enable --now` to turn it back on.

### 10.4 Configuration, install and schedule

Overrides live in `/etc/openproject-backup.env`, which both services read with `EnvironmentFile=-` at each start. On prod the file exists and has **no active lines**, so everything runs on the defaults (**[run on prod]**, values were not displayed).

| Variable | Default | Meaning |
|---|---|---|
| `RETENTION_DAYS` | `30` | days of dated folders kept |
| `BACKUP_ALERT_EMAIL` | `root` | recipient(s) of the failure alert, comma-separated (10.5) |
| `BACKUP_ALERT_SMTP_URL`, `BACKUP_ALERT_FROM`, `BACKUP_ALERT_SMTP_USER`, `BACKUP_ALERT_SMTP_PASSWORD`, `BACKUP_ALERT_SMTP_TLS` | unset, unset, unset, unset, `required` | send the alert through an SMTP relay with `curl` (10.5) |
| `DEST_ROOT` | `/backup/openproject` | where dated folders are written |
| `BACKUP_MOUNT` | `/backup` | must be a mount point, or the run aborts |
| `APP_NAME` | `openproject` | the package and CLI name; `CONF_DIR` defaults to `/etc/<APP_NAME>` |
| `CONF_DIR`, `LOCK_FILE`, `DB_BACKUP_SCRIPT` | `/etc/openproject`, `/run/lock/openproject-backup.lock`, `openproject_db_backup_restore.sh` | rarely changed |

- **Install or update** (**[not run]**: already installed on prod, and it must not be installed on opr2, which shares prod's `/backup`): `sudo extra/backup/install.sh` from a checkout of this repository. It copies the three scripts to `/usr/local/bin/` (including `script/migration/openproject_db_backup_restore.sh`, so the repository layout must be intact) and the three units to `/etc/systemd/system/`, creates the env file only if it is missing, runs `daemon-reload` and `enable --now` on the timer. Re-run it after changing a script or unit.
- **Change the time** (**[not run]**): `sudo systemctl edit openproject-backup.timer`, and in the drop-in clear the old value before setting the new one: `[Timer]`, `OnCalendar=`, `OnCalendar=*-*-* 03:00:00`.

### 10.5 Failure alerts: the design, the gap that was on prod, and how it was closed

**Design.** When a run fails, `OnFailure=` starts `openproject-backup-alert.service`, which runs `/usr/local/bin/openproject-backup-alert.sh`. That script mails `BACKUP_ALERT_EMAIL` (default `root`) through, in this order: the SMTP relay in `BACKUP_ALERT_SMTP_URL` (with `curl`, if set), else `mail`, else `sendmail`. If none exists it prints `no mail transport available (mail/sendmail/BACKUP_ALERT_SMTP_URL); cannot send backup-failure alert` and exits 1. The script is the one place to change when alerts should go somewhere else.

**Gap on prod (2026-11-29, [run on prod]); closed on 2026-11-30.** `mail`, `mailx` and `sendmail` are all absent, no mail transport package is installed (only `mailcap`, which is about MIME types) and `postfix` is not there. A failed backup would therefore **not be reported to anyone**: the alert script would fail too. The alert unit has never run: it has no entries anywhere in the journal, which reaches back to 2025-09-29 and is persistent. That fits the 31 consecutive good sets, and it means the gap has not mattered yet. A failure would be visible only in `systemctl --failed` (the backup unit and the alert unit) and as a missing dated folder. That was the state until 2026-11-30, when the SMTP route below was set up.

**Ways to close it.** (1) **Send through the SMTP relay with `curl`** (built, and in use on prod since 2026-11-30; below); (2) install a mail transport (Postfix, msmtp) that relays to your SMTP server; (3) replace the body of `openproject-backup-alert.sh` with a webhook or chat call; (4) an external check that complains when the newest dated folder is older than about 26 hours, which also catches a dead host or timer, and is worth adding next to any of the others.

**Closing it with the SMTP relay.** `curl` is already on prod, so no package is needed, and the alert does not depend on the application or the database (the app's own mailer reads its SMTP settings from the database, so it would fail together with a database outage).
- **What prod offers** (**[run on prod]**, read-only, nothing sent): the app sends mail through `smtp.epochtimes.com` port 587 with STARTTLS and plain authentication, as the account in the app's own mail settings in the Administration. From prod, `curl --ssl-reqd smtp://smtp.epochtimes.com:587 -X NOOP` connects, is greeted, and completes the TLS handshake.
- **Behaviour** (**[run]** on a workstation against a fake relay that speaks STARTTLS and AUTH PLAIN, not against the real relay): the message arrives over TLS with CRLF line endings, to every address in `BACKUP_ALERT_EMAIL`; a password containing `"`, `\`, a space and `$` arrives intact; credentials are refused if `BACKUP_ALERT_SMTP_TLS=none`; no sender configured, or an unreachable relay, exits non-zero so the alert unit shows as failed; with none of the variables set the old behaviour is unchanged. The password goes to `curl` through a private temporary config file, never on the command line, and the file is removed on exit.
- **Steps on prod** (**[run on prod]**, 2026-11-30, by an administrator). The script ships in the RPM, so install it from there:
  ```bash
  sudo install -m 0755 /opt/openproject/extra/backup/openproject-backup-alert.sh /usr/local/bin/openproject-backup-alert.sh
  sudo chmod 600 /etc/openproject-backup.env        # the file now holds a password (already 600 on prod)
  sudo -e /etc/openproject-backup.env               # add the lines below, type the password yourself
  ```
  ```
  BACKUP_ALERT_EMAIL=<ops mailbox>
  BACKUP_ALERT_SMTP_URL=smtp://smtp.epochtimes.com:587/epochtimes.com
  BACKUP_ALERT_SMTP_USER=<account>
  BACKUP_ALERT_SMTP_PASSWORD='<password without '  "  or \>'
  BACKUP_ALERT_FROM=<sender address the relay accepts>
  ```
  Use a password without `'`, `"` or `\` (systemd's `EnvironmentFile` parser treats them specially), preferably for a dedicated sender account instead of the application's. Then run the test below. The mail arrives only if the relay accepts that sender and recipient, so the test is the proof.
- **Where the password came from on prod.** Prod reuses the application's own SMTP account, so the password already exists: it is stored in the database, table `settings`, row `smtp_password`, and the Administration page never shows it (its field is always blank). It was copied into the env file without being displayed: `url=$(sudo openproject config:get DATABASE_URL)`, `pw=$(psql "$url" -Atc "select value from settings where name = 'smtp_password'")`, check that `${#pw}` is not 0, then append `BACKUP_ALERT_SMTP_PASSWORD='...'` with `printf ... | sudo tee -a`. **Check the length before writing**: the first attempt wrote an empty password without any warning, and the unit would only have failed at login. A dedicated sender account is still the cleaner setup, since the password now exists in two places.
- **The path in the URL is the EHLO name** (**[run on prod]**, 2026-11-30). The first real test on prod failed with `curl: (55) RCPT failed: 504`. Replaying the exchange (server replies only, login payload hidden) showed the cause: the login and `MAIL FROM` were accepted, but curl 7.76 on Rocky 9 had introduced itself as `EHLO m`, and the Postfix relay answers `504 5.5.2 <m>: Helo command rejected: need fully-qualified hostname` at `RCPT`. Postfix reports a bad HELO name only at `RCPT`, which is why it looked like a recipient problem. The `/epochtimes.com` path on the URL sets the name explicitly; it is what the application itself announces (its `smtp_domain` setting). Since this fix the script also adds `/<fully-qualified host name>` when the URL has no path, so the name is never left to curl.
- **Recovering from a failed test:** a wrong recipient, sender or EHLO name shows up in `journalctl -u openproject-backup-alert.service` as `curl: (55) RCPT failed: <code>`, and as `curl: (67)` when the login is refused. To see the server's exact words, replay the exchange with `curl -sv` and filter the output to lines starting `< ` and the plain commands (`> EHLO`, `> MAIL`, `> RCPT`); never show the lines after `> AUTH`, they carry the password in base64.
- **Also on prod:** the backup unit orders itself `After=postgresql.service`, a unit that no longer exists (it is `postgresql-17.service` since the upgrade, **[run on prod]**), so the ordering does nothing. It matters only when the VM is down across 02:30: `Persistent=true` then starts the backup at boot, possibly before PostgreSQL is up, and the run fails. Fixed with a drop-in (**[run on prod]**, 2026-11-30; `postgresql-17.service` is now in the unit's `After=` list): `sudo systemctl edit openproject-backup.service` and add `[Unit]` / `After=postgresql-17.service`. The `/backup` mount has the same boot race; the script's mount-point check turns it into a failed run, which will now be reported.

**Testing the alert path.** `sudo systemctl start openproject-backup-alert.service` (**[run on prod]**) exercises only the alert, without breaking a backup. On prod, 2026-11-30: the first try (00:10Z) failed with `curl: (55) RCPT failed: 504` (the EHLO name, above); after the URL got its path the second (00:35Z) ended `Finished Send alert for a failed OpenProject backup` / `Deactivated successfully`, so the relay accepted the message. Receipt in the mailbox was not confirmed in this work. A failed try leaves a failed unit (`systemctl reset-failed openproject-backup-alert.service` clears it); a successful one sends one real mail, so tell the recipient first, then read `journalctl -u openproject-backup-alert.service -n 20 --no-pager`. The design's other test, unmounting `/backup` and starting the backup, also works but disrupts everything else that uses the share; avoid it on prod.

### 10.6 Retention, space and what else is on the share

- **Retention:** after a successful run, only folders named `20*` directly under `DEST_ROOT` that are older than `RETENTION_DAYS` are removed. On prod that is one folder per night.
- **Outside the retention, never pruned** (**[run on prod]**):
  - `/backup/preupgrade-pg17-<timestamp>` sets, the upgrade's rollback sets (7.1 GB for prod's, 3.4 GB for the clone's), each a full copy of that machine's data. Decide how long to keep them.
  - `/backup/openpr_db_backup`: 12 older database dumps (24 files with their checksums), dated 2026-06-04 to 2026-08-09, from before the pipeline existed. **All 24 files are world-readable** (`644`, in a `755` folder), while pipeline sets are `700`/`600`. A dump holds the whole database, including the SMTP password in plain text. Keep them only if you need them, and at least `chmod` them. When you take a manual dump with the helper script, run it under `umask 077` or fix the mode afterwards; the pipeline sets `0600` itself.
- **Offsite:** `/backup` is an NFS share, so losing the VM does not lose the backups, but losing the share does. There is no offsite copy (the design lists one, for example restic to S3, as future work).

### 10.7 Restore

Follow [extra/backup/RESTORE.md](../../../extra/backup/RESTORE.md). In short: same-version OpenProject package on the replacement host; `sha256sum -c` the set; `openproject_db_backup_restore.sh restore <dump> --yes` (it stops the app, runs `pg_restore --clean --if-exists --no-owner`, and restarts it); restore `conf-*.tar.gz` into `/etc/openproject` and the attachments archive into the attachments directory; `openproject configure`; log in and spot-check a work package and an attachment.

- **What has been tested** (**[run]**): a nightly set was restored onto the dev clone on 2026-11-28, by the clone-refresh procedure (playbook, Appendix F), not by the RESTORE.md path: the database with `pg_restore` and 0 errors, all 195 tables and 1,976,520 rows equal to the dump, then the attachments, and the application started and served the data. **[not run]** The RESTORE.md path itself (`restore --yes`, the conf archive, `openproject configure`) has not been rehearsed in this work: do it on a scratch VM at least yearly and after any major upgrade.
- After the upgrade the server is PostgreSQL 17.12. A dump made by `pg_dump` 17 restores into it, and so do the older sets made by `pg_dump` 16 from a PostgreSQL 13 server (that is what the 2026-11-28 restore used).
- The attachments are **not** in the database dump. Do not restore `conf-*.tar.gz` onto a clone: it carries prod's hostname and secrets.

### 10.8 Where the original design stands

The original design (see the start of this section) was never marked approved, and its acceptance list had no recorded outcome. This table is that record, set against what was observed:

| Acceptance step | Evidence |
|---|---|
| Install, timer scheduled | In place on prod: 31 consecutive nightly sets, timer enabled |
| A real backup lands, non-empty and checksum-valid | Yes, every night; the 2026-11-29 set re-checked (10.2) |
| Retention prunes old folders | Yes: one folder pruned per night (2026-10-29 on 2026-11-29) |
| The alert fires on failure | **Partly**: the alert unit was started by hand on prod on 2026-11-30 and the relay accepted its message (10.5). An alert triggered by a genuinely failed backup has not been seen, and receipt in the mailbox was not confirmed here |
| Full restore rehearsal on a scratch VM | Partly: the nightly set restored onto the clone by another path (10.7); the RESTORE.md path itself not run |
| Outcome of the checklist recorded | Not before this table |

---

## 11) Disk space and attachments

```bash
df -h / /backup                                                                  # [run: / 28% used, /backup 18% on opr2]
sudo openproject config:get OPENPROJECT_ATTACHMENTS__STORAGE__PATH               # /var/db/openproject/files   [run]
sudo du -sh /var/db/openproject/files /var/db/openproject/backup                 # [run: 6.6 GB / 8.0 GB on opr2]
```
- On opr2 the database, the attachments, the PostgreSQL data and `/var/db/openproject/backup` all live on the one root filesystem (99 GB). Check production's layout with `df -h /var/db/openproject /var/lib/pgsql` before assuming the same.
- `/var/db/openproject/backup` is filled by the manual packaged `openproject run backup`, **not** by the nightly pipeline. Each run adds about the attachments' size, so it grows silently. Delete old sets there only after a newer verified copy exists elsewhere, and type that `rm` yourself. On prod after the upgrade it held 15 GB (an older 2.1 GB plus two full sets) with 62 GB free on `/` (**[run on prod]**).
- Free space on `/` also matters during the OS upgrade: the playbook's prerequisites give the numbers.

---

## 12) Cache and Apache

```bash
sudo systemctl restart memcached                         # flush the cache      [run: used when swapping the DB under the app]
sudo apachectl configtest                                # expect: Syntax OK   [run]
sudo systemctl reload httpd                              # apply a vhost change [not run]
```
- The cache store is memcached on `127.0.0.1:11211` (`Rails.cache.class` is `MemCacheStore`, **[run]**). Restart it whenever the database is replaced underneath a stopped app, before starting the app (playbook Appendix F).
- Flushing the cache does **not** log users out: sessions are stored in the database (`:active_record_store`, from `config/initializers/session_store.rb`; **[not run]** as a live test).
- `apachectl configtest` printed `AH01574: module ssl_module is already loaded, skipping` before `Syntax OK` on opr2. That warning was present and harmless.
- Apache proxies to the app on `127.0.0.1:6000`. Both URLs answer the health check when the `Host` header is set (**[run]**: 200 each).
- TLS certificate renewal, vhost design and log rotation are **not covered here**.

---

## 13) Versions and upgrades

```bash
rpm -q openproject                                                        # openproject-17.3.0-<build>.<commit>.el9.x86_64   [run]
sudo openproject run rails runner 'puts OpenProject::VERSION'            # 17.3.0                                           [run]
```
- The commit in the package name is the fork commit the RPM was built from (`d7fc8a2` on opr2 and on prod).
- **Who changed packages, and when** (**[run on prod]**): `sudo dnf history list | head -5`, then `sudo dnf history info <id>` for the user, time, command line and the packages. The OS update, the PostgreSQL 17 install and the removals of the 2026-11-29 upgrade are listed there with the login that ran them.
- **`openproject --version` does not exist**; it prints the usage text. Use `rpm -q openproject`.
- Upgrading OpenProject: the deployment runbook. Always finish with `openproject configure`, then check health (recipe 1) and the `other` override (recipe 4).
- Upgrading the OS and PostgreSQL: the upgrade playbook.
- After any reboot or upgrade, run recipe 1 end to end.

---

## Appendix A) Facts at a glance (verified on opr2, 2026-11-29)

Production (`opr`) matched on the points checked during its upgrade the same day: the units, PostgreSQL on port 45432, the versions, the attachment and local backup paths, `/backup` and the 02:30 timer. The web upstream port 6000 and the `conf.d` file names were checked on opr2 only.

| Item | Value |
|---|---|
| Application | OpenProject 17.3.0, RPM built from the fork |
| Process units | `openproject`, `openproject-web`(`-1`), `openproject-worker`(`-1`) |
| Web upstream | `127.0.0.1:6000`, behind Apache (`httpd`) on 80/443 |
| Database | PostgreSQL 17.12, `127.0.0.1:45432`, db and role `openproject`, data in `/var/lib/pgsql/17/data` |
| Cache | memcached `127.0.0.1:11211` |
| Config | `/etc/openproject/conf.d/` (`00_addon_postgres`, `memcached`, `server`, `other`) and `/etc/openproject/installer.dat` |
| Attachments | `/var/db/openproject/files` |
| Local packaged backups | `/var/db/openproject/backup` |
| Nightly backups | `/backup/openproject/<date>/` on an NFS share, 02:30, 30-day retention |
| Backup pipeline | `/usr/local/bin/openproject-backup.sh`, `openproject-backup-alert.sh` and `openproject_db_backup_restore.sh`; `openproject-backup.service`, `.timer` and `openproject-backup-alert.service` in `/etc/systemd/system/`; overrides in `/etc/openproject-backup.env` (no active lines on prod) |
| Mail transport on prod | no `mail`, `mailx`, `sendmail` or MTA package; the backup failure alert sends through `smtp.epochtimes.com:587` with `curl`, settings in `/etc/openproject-backup.env` (mode 600), see recipe 10.5 |
| App logs | journald (`openproject logs`); Apache logs in `/var/log/httpd/` |
| CLI | `openproject` with `run`, `scale`, `logs`, `config:get`, `config:set`, `config:unset`, `configure`, `reconfigure`, `restart` |

## Appendix B) What was run, and where

On `opr2`, 2026-11-29, read-only except the one rolled-back transaction below. Where a row says "prod", it was run on production during its upgrade the same day.

| Recipe | Evidence |
|---|---|
| 1 Health | Units, health codes (200 with `Host`, 400 without) and the `/health_checks/all` report on both the Apache and upstream ports. On prod: both cold-boot checks (healthy 42 s after boot, 0 connection failures) and the worker's 35 s start-up window |
| 2 Start/stop | `service openproject stop` and `start` were used on 2026-11-28. `openproject restart` was run on prod on 2026-11-29: it started a stopped application, healthy after 25 s. `openproject scale` was run once without arguments and printed nothing |
| 3 Logs | `openproject logs -n`, journald unit names, `/var/log/openproject` contents, Apache log file names, `tail` of `error_log` |
| 4 Config | `config:get`, `conf.d` file names, runner read of the effective setting, the `other` override applied and confirmed on 2026-11-28 |
| 5 Runner | Version and read-only counts |
| 6 Database | All five queries; `ANALYZE` was run in the upgrade rehearsal |
| 7 Jobs | Both queries, with the resulting numbers |
| 8 Accounts | A dry run of the reset and unlock sequence on an admin account inside a rolled-back transaction: `save!` succeeded and nothing persisted. Password passing via `--preserve-env` confirmed with a dummy value. The password change itself rests on the upstream documented recipe |
| 9 Mail | Effective delivery method and the health report's mail line |
| 10 Backups | The `sha256sum -c` and `pg_restore -l` recipe on production's real set (from opr2; the pipeline is not installed on opr2). On prod, read-only: the installed units and the timer and alert wiring, the env file's active lines (none), the mail-transport check (none present), the alert unit's journal (no entries since 2025-09-29), the 2026-11-29 run's journal, the share's layout, modes and sizes, the old manual dumps' modes, `systemctl --failed`. On prod, writing: the packaged `openproject run backup` and the nightly's database step in the `BACKUP_DIR` form (files in `/var/db/openproject/backup` and a temp directory), the timer stop and its return at boot. **Not run:** the full service, the alert unit, `install.sh`, `systemctl edit` of the timer, and a restore through RESTORE.md |
| 11 Disk | `df`, `du`, `config:get` |
| 12 Cache/Apache | `configtest`, cache class, memcached listening; reload not run |
| 13 Versions | `rpm -q`, runner version, `openproject --version` (prints usage); `dnf history list` and `info` on prod |

## Appendix C) Corrections found while checking

- [extra/backup/RESTORE.md](../../../extra/backup/RESTORE.md), step 1, said `openproject --version` on the old host shows which package version produced the backup. That command prints the CLI usage text and no version. **Fixed in the same change as this document**: the step now says `rpm -q openproject` (or `dpkg -s openproject` on DEB-based systems).
- [extra/backup/openproject-backup.service](../../../extra/backup/openproject-backup.service) in the repo orders itself `After=postgresql.service`. The PGDG server's unit is `postgresql-17.service` (it was `postgresql-13.service` before the upgrade), so that ordering does not apply to it. At 02:30 the database is simply already up. The case to watch is the timer's `Persistent=true` catch-up of a missed run right after a reboot: the backup could start before PostgreSQL is ready and send a failure alert. This is an observation from reading the unit, not something that was reproduced; the two reboots on prod (2026-11-29) were nowhere near 02:30, so they did not exercise it either.
- Production has **no mail transport** (no `mail`, `mailx`, `sendmail` or MTA package), so the stock `openproject-backup-alert.sh` could not send the failure alert the design promises: it would have printed "no mail transport available" and exited 1 until 2026-11-30, when the SMTP relay route was configured (recipe 10.5).
- `/backup/openpr_db_backup` holds 12 manual database dumps (2026-06-04 to 2026-08-09) that are world-readable (`644` in a `755` folder), unlike the pipeline's `700`/`600` sets. The helper script does not restrict permissions itself; the pipeline adds `umask 077` and `chmod 0600` around it (recipe 10.6).
- The original backup design spec and plan (now removed from the repository, see the start of recipe 10) were never marked approved, and the acceptance outcome the plan asks for was never recorded; recipe 10.8 is that record.

## Appendix D) Deliberately not covered

TLS certificate renewal, Apache vhost changes, log rotation, monitoring and alerting beyond the backup alert (which sends through the SMTP relay on prod, recipe 10.5), LDAP and SSO, the Docker installation, and anything on the production host that was not part of its 2026-11-29 upgrade (the recipes tagged **[run on prod]** are the only ones executed there).
