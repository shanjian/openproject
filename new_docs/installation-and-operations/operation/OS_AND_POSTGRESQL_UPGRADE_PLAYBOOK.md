# OS and PostgreSQL Upgrade Playbook (Packaged OpenProject, Rocky/RHEL 9)

This playbook upgrades everything underneath a package-based (RPM) OpenProject installation: the operating system packages, the PostgreSQL server, and the repository plumbing that goes with them. It does not change the OpenProject application version.

It is written for:
- Administrators of the production RPM installation (packaged installer, local PostgreSQL on port `45432`)
- Rocky Linux / RHEL / CentOS 9
- OpenProject built from the `shanjian/openproject` fork (see [Custom RPM Deployment Runbook](../../development/development-environment/linux/CUSTOM_RPM_DEPLOYMENT_RUNBOOK.md))

It was rehearsed end to end on 2026-11-28 on `opr2`, the dev clone of production: Rocky 9.8 → 9.9 and PostgreSQL 13.22 → 17.12, OpenProject 17.3.0 unchanged. Every command in the procedure was run there unless marked **not rehearsed**. Appendix E records the rehearsal and how it differs from the official OpenProject guide. It was then run on production (`opr`) on 2026-11-29 with the same result; Appendix G records that run, and the places where it changed this text are marked **prod**.

---

## 0) At a glance

| | |
|---|---|
| What changes | All OS packages (kernel, glibc, systemd, Apache, memcached, OpenSSL, ...), PostgreSQL 13 → 17 (dump and restore), the stray AppStream PostgreSQL 16 is removed, the dnf module `postgresql` is disabled |
| What does not change | OpenProject version, Apache vhost, `/etc/openproject` settings, attachments, DB host/port/name/user (`127.0.0.1:45432`, `openproject`) |
| Downtime | DB migration: about 3 to 4 minutes for a 484 MB database. OS update plus reboot: about 6 minutes (the update itself can run while OpenProject is up). Scale the DB part with your database size. **Prod** (1.4 GB data directory, 6.4 GB attachments): OpenProject was down 34 minutes from the stop in Step 4 to healthy at the end of Step 6, in checked stages that included a verified 6-minute backup |
| Risk | Medium. The DB step is a logical dump and restore, verified by an exact before/after fingerprint |
| Rollback | Until Step 8: switch back to PostgreSQL 13 in minutes. After Step 8: re-restore the backup into PostgreSQL 17 (section 5), or revert a VM snapshot if you took one |
| Decisions already taken (2026-11-28) | Target PostgreSQL 17, not 16. Remove the stray PostgreSQL 16 first. No soak period before removing PostgreSQL 13. Keep the plain (non-superuser) `openproject` database role (Appendix A). Prod was upgraded without a VM snapshot or console access (2026-11-29; section 1) |

---

## 1) Scope and safety rules

### Applies to
- Packaged installs whose installer created a local PostgreSQL (`/etc/openproject/installer.dat` has `postgres/autoinstall install`, `postgres/db_port 45432`).

### Does not cover
- Upgrading OpenProject itself: use the [Custom RPM Deployment Runbook](../../development/development-environment/linux/CUSTOM_RPM_DEPLOYMENT_RUNBOOK.md).
- A major OS jump to Rocky/RHEL 10. OpenProject's documentation lists only EL 9 for packages (no EL 10 repository) and describes packaged installs as being in maintenance mode, with EL 9 package support ending around 2027 Q2 (read from the official system requirements page, not independently verified). The long-term path is Docker.
- External or Docker databases (`postgres/autoinstall` = `reuse` or `skip`).

### Safety rules
1. Rehearse on a clone first. This was done on `opr2`; repeat it on a fresh clone if prod has drifted.
2. Take a fresh backup copied off the box and verified (Step 4). Do not rely on the nightly backup. A VM snapshot is **recommended if your platform offers one**: it is the only way back from a bad OS update, which no logical backup can undo. Prod was upgraded without one (decision, 2026-11-29): the database steps have rehearsed rollbacks, and the reboot (Step 5) comes before the database is touched.
3. Delete nothing until the verification in Step 7 passes. Step 8 is the point of no easy return.
4. Never use `--nogpgcheck`. Never pipe `dnf` output into `tail` alone (it hides failures); check exit codes.
5. Know how you would recover a VM that does not come back from the reboot (provider console or rescue mode, snapshot restore). Console access is recommended; prod was upgraded without it. Lower the risk with the reboot-readiness checks in section 3 and the `/boot` check before the reboot in Step 5.
6. The packaged `openproject run backup` can log a failed step and still exit 0. Always verify the backup files (Step 4), do not trust the exit code.

---

## 2) Inputs and prerequisites

Collect before the window:

- SSH access with `sudo`, and VM console access if available.
- Maintenance window (plan 60 minutes the first time; on opr2 the commands themselves took roughly 15 to 20 minutes, not counting verification and the wait for the worker's next quarter-hour check).
- Current database size and attachment size (`/var/db/openproject/files`), to scale the estimates in section 7.
- Free space: local `/var/db/openproject/backup` grows by about the attachment size per `openproject run backup` (3.1 GB on opr2); `/var/tmp` needs room for one plain SQL dump (270 MB on opr2); the NFS share needs about the same again.
- `/backup` mounted (the nightly backup service refuses to write to an unmounted share): `findmnt /backup`.
- A VM snapshot taken immediately before Step 1, if your platform offers one (section 1, rule 2).

Convenience definitions used by the commands below (paste once per shell):

```bash
HOST=$(sudo openproject config:get SERVER_HOSTNAME)
health() { curl -sk -o /dev/null -w '%{http_code}\n' --max-time 20 -H "Host: $HOST" https://127.0.0.1/health_checks/default; }
```

---

## 3) Pre-flight checks (read-only)

Purpose: confirm prod looks like the rehearsed machine before changing anything. Record the answers in the change ticket.

```bash
cat /etc/rocky-release; uname -r
rpm -qa | grep -i -E '^(postgresql|libpq)' | sort          # expect postgresql13* (PGDG), maybe postgresql* 16 (AppStream), libpq5
sudo ss -ltnp | grep postgres                               # expect 45432 (PG13) and probably 5432 (stray PG16)
sudo openproject config:get DATABASE_URL | sed -E 's#(://[^:/@]+:)[^@]+@#\1****@#'   # expect ...@127.0.0.1:45432/openproject
cd /tmp && sudo -u postgres /usr/pgsql-13/bin/psql -p 45432 -At -c "select version()" -c "select pg_encoding_to_char(encoding)||' '||datcollate||' '||datctype from pg_database where datname='openproject'"   # one -c per statement: a single -c with two statements prints only the last result
#   note the encoding/collation (opr2: UTF8 en_US.UTF-8 en_US.UTF-8); Step 6 must recreate the DB with the same values
dnf module list --enabled 2>/dev/null | grep -i postgresql # opr2: stream 16 [e] (this hides PGDG PG17, Step 3)
dnf repolist | grep -E 'pgdg(17|-common)'                   # both must be listed
df -h / /var/db/openproject /var/tmp; findmnt /backup
systemctl list-timers --no-pager | grep -i openproject-backup   # prod: nightly backup timer (see extra/backup/README.md)
sudo cat /etc/openproject/installer.dat | grep -E '^postgres/(autoinstall|db_host|db_port|addon_version)'
```

Go/no-go: the database is on port 45432 and PostgreSQL 13; `pgdg17` is enabled; `/backup` is mounted; there is enough free space.

**prod**: when scripting `dnf` over SSH, give it `</dev/null`. On prod, `dnf module list` stopped at the PGDG key prompt (`Is this ok [y/N]`); with stdin closed it answered no, exited 1 and changed nothing. That is the Step 2 problem showing up early.

**Reboot readiness** (read-only). Do this when the machine has not been rebooted for a long time (prod: 21 weeks): anything that was changed at runtime and never saved shows up only at the reboot.

```bash
uname -r; sudo grubby --default-kernel             # a newer default kernel than the running one: the next boot is a kernel that has not run here yet
getenforce; grep '^SELINUX=' /etc/selinux/config   # runtime and config must agree
systemctl is-active firewalld                      # if active, compare firewall-cmd --list-all with firewall-cmd --permanent --list-all
grep -v -E '^\s*(#|$)' /etc/fstab                  # every mount that matters is here; the NFS /backup line must not block boot (x-systemd.automount, soft, bg)
nmcli -t -f NAME,DEVICE,AUTOCONNECT con show       # the live connection is a saved one with autoconnect
systemctl --failed --no-legend                     # nothing
for u in $(systemctl list-units --type=service --state=running --no-legend | awk '{print $1}'); do systemctl is-enabled "$u" >/dev/null 2>&1 || echo "running but not enabled: $u"; done
df -h /boot                                        # room for one more kernel and initramfs
```

Prod's result: the default boot kernel (`687.65.1`) was newer than the running one (`687.17.1`) and everything else matched. The kernel it then booted (`741.28.1`) was the one opr2 had booted the day before.

---

## 4) Procedure

Pause the nightly backup for the whole window so it cannot fire while the database is stopped or being replaced (the timer is `Persistent=true`, so it can also fire right after a reboot):

```bash
sudo systemctl stop openproject-backup.timer      # prod only; skip if the unit does not exist
```

### Step 1: Remove the stray PostgreSQL 16 first

Purpose: PostgreSQL 16 (AppStream module) is not needed. It occupies port 5432, owns `/usr/bin/psql`/`pg_dump` (version 16 `pg_dump` refuses to dump a version 17 server) and its module hides the PGDG packages needed later.

1a. Prove it is the empty stray instance (all three must hold, otherwise **stop** and investigate):

```bash
cd /tmp
ps -eo args | grep -E '[p]ostgres.*-D'                       # lists the stray one running from /var/lib/pgsql/data
sudo cat /var/lib/pgsql/data/PG_VERSION                       # 16
sudo -u postgres psql -p 5432 -Atc "select datname from pg_database where not datistemplate"   # exactly one row: postgres
sudo -u postgres psql -p 5432 -Atc "select count(*) from pg_stat_activity where backend_type='client backend' and pid <> pg_backend_pid()"   # 0
```

1b. Remove it. Read the dnf transaction before confirming: it must list exactly `postgresql`, `postgresql-server`, `postgresql-contrib`, `postgresql-private-libs` and the unused dependency `uuid`. `openproject` must **not** appear (OpenProject only requires `libpq`, provided by PGDG `libpq5`).

```bash
sudo systemctl disable --now postgresql
sudo dnf --assumeno --disablerepo='*' remove postgresql postgresql-server postgresql-contrib postgresql-private-libs   # dry run
sudo dnf --disablerepo='*' remove postgresql postgresql-server postgresql-contrib postgresql-private-libs
sudo rm -rf /var/lib/pgsql/data /var/lib/pgsql/initdb_postgresql.log
```

1c. Check the client tools still resolve (they come from `alternatives`, PGDG 13 client):

```bash
command -v psql pg_dump pg_restore pg_dumpall
```

`--disablerepo='*'` is used because a removal needs no repository, and before Step 2 any repository refresh stops at the PGDG key prompt.

**prod: confirmed.** On opr2 the PG16 packages were removed later (during Step 6), so removing them **first** was tried only on prod. Result: removing the AppStream packages took **all four** client tools (`psql`, `pg_dump`, `pg_restore`, `pg_dumpall`) with them. `sudo alternatives --auto pgsql-psql` (and `pgsql-pg_dump`, `pgsql-pg_restore`, `pgsql-pg_dumpall`) put them back, pointing at the PGDG 13 client. `pg_dump` therefore changed from 16.15 to 13.22, which matches the 13.22 server, so the Step 4 backup and the next nightly run were fine. The fallback to the rehearsed order (skip 1b/1c now, run the `dnf remove` and `rm -rf` inside Step 6 right before `dnf install postgresql17-server`) was not needed; keep it for a machine where `alternatives --auto` does not restore the links. Step 4's backup needs `pg_dump` in `PATH`, so settle this before Step 4.

Two more things the removal printed on prod. rpm renamed the `postgres` user's `/var/lib/pgsql/.bash_profile` to `.bash_profile.rpmsave` (it was PostgreSQL 13's profile, `PGDATA=/var/lib/pgsql/13/data`). That is harmless: leave it absent, because the PostgreSQL 17 package installs a fresh `.bash_profile` (confirmed at the Step 6B install). The leftover `.bash_profile.rpmnew` and `.rpmsave` can be deleted at the end.

### Step 2: Fix the PGDG repository key

Purpose: `dnf` cannot answer the "Importing GPG key 0x08B40D20" prompt without a terminal, and fails with `Failed to download metadata for repo 'pgdg-common' ... Bad GPG signature`. (Skip this step if `sudo dnf makecache` already succeeds.)

2a. Verify the key on disk against a fresh copy from postgresql.org. Both must show the fingerprint `D4BF 08AE 67A0 B4C7 A1DB CCD2 40BC A2B4 08B4 0D20`:

```bash
w=$(mktemp -d)
curl -fsSL -o "$w/key" https://download.postgresql.org/pub/repos/yum/keys/PGDG-RPM-GPG-KEY-RHEL
gpg --show-keys --with-fingerprint "$w/key"
gpg --show-keys --with-fingerprint /etc/pki/rpm-gpg/PGDG-RPM-GPG-KEY-RHEL
sha256sum "$w/key" /etc/pki/rpm-gpg/PGDG-RPM-GPG-KEY-RHEL      # identical on opr2
rm -rf "$w"
```

2b. Import non-interactively and refresh. Check each command's exit status:

```bash
sudo dnf -y --refresh makecache --repo=pgdg-common; echo "rc=$?"
sudo dnf -y --refresh makecache;                     echo "rc=$?"
```

On opr2 this fixed the repository. I did not isolate which of the two calls actually performed the import (the first run's output was hidden behind `tail`). Do not use `dnf --cacheonly` on this box: it still prints the import prompt and "no cache for 'pgdg-common'".

**prod**: same result. Both `makecache` calls returned 0 and the key `gpg-pubkey-08b40d20` was in the rpm keyring afterwards (the import output was again not isolated). When scripting 2a, compare the first `fpr` line of `gpg --show-keys --with-colons` for both files with `D4BF08AE67A0B4C7A1DBCCD240BCA2B408B40D20`, abort on any mismatch, and use a throwaway `GNUPGHOME` so nothing is written to the login user's home.

### Step 3: Disable the AppStream `postgresql` module

Purpose: with stream `postgresql:16` enabled, dnf hides PGDG's `postgresql17-server`, `postgresql17-contrib` and `postgresql17` (only libs/devel/odbc/... show up), so the official guide's `dnf install postgresql17-server` fails with "No match for argument". This is the same step the OpenProject installer runs itself on EL 9.

```bash
sudo dnf -qy module disable postgresql
sudo dnf -q list available postgresql17 postgresql17-server postgresql17-contrib      # all three must be listed
```

**prod**: the module list then shows the streams 15, 16 and 18 as `[x]` (disabled), and `postgresql17`, `postgresql17-server` and `postgresql17-contrib` 17.12 are listed from `pgdg17`.

### Step 4: Stop OpenProject and back up (and verify the backup)

Purpose: a consistent, verified, off-box copy. Create the destination on the NFS share **outside** `/backup/openproject`, so the nightly retention (30 days, only inside `/backup/openproject`) never prunes it, with owner-only permissions (the set contains a full copy of the data and a role password hash):

```bash
export DEST=/backup/preupgrade-pg17-$(date -u +%Y%m%dT%H%M%SZ)
sudo install -d -m 700 "$DEST"

sudo service openproject stop                 # about 30 s; PostgreSQL keeps running
./db_fingerprint.sh > fingerprint-before.txt  # Appendix C; run from this folder

sudo openproject run backup                   # about 2 min for 3 GB of attachments; writes /var/db/openproject/backup
STAMP=$(sudo ls -t /var/db/openproject/backup/postgresql-dump-*.pgdump | head -1 | sed -E 's/.*dump-([0-9]+)\.pgdump/\1/')
sudo cp -v /var/db/openproject/backup/*"$STAMP"* "$DEST"/

# extras: roles (incl. password hash), Apache config, repo files and keys, package list
sudo sh -c "cd /tmp && sudo -u postgres /usr/pgsql-13/bin/pg_dumpall -p 45432 --globals-only > $DEST/pg13-globals.sql"
sudo tar czf "$DEST/httpd-conf.tar.gz" -C / etc/httpd/conf.d etc/httpd/conf
sudo tar czf "$DEST/yum-repos.tar.gz"  -C / etc/yum.repos.d etc/pki/rpm-gpg
rpm -qa --qf '%{NAME}-%{VERSION}-%{RELEASE}.%{ARCH}\n' | sort | sudo tee "$DEST/rpm-qa-before.txt" >/dev/null
sudo sh -c "chmod 600 $DEST/*"
```

Verify (every line must pass; do not continue otherwise):

```bash
cd /var/db/openproject/backup
for f in attachments-$STAMP.tar.gz conf-$STAMP.tar.gz postgresql-dump-$STAMP.pgdump; do
  a=$(sudo sha256sum "$f" | cut -d' ' -f1); b=$(sudo sha256sum "$DEST/$f" | cut -d' ' -f1)
  [ "$a" = "$b" ] && echo "OK   $f" || echo "DIFF $f"
done
sudo pg_restore --list "$DEST"/postgresql-dump-$STAMP.pgdump | wc -l      # opr2: 1933 entries (pg_dump 16), prod: 1931 (pg_dump 13); must be far from 0
sudo gzip -t "$DEST"/attachments-$STAMP.tar.gz && echo "attachments gzip OK"
echo "attachment files on disk: $(sudo find /var/db/openproject/files -type f | wc -l)   in tar: $(sudo tar tzvf "$DEST"/attachments-$STAMP.tar.gz | grep -c '^-')"   # equal
sudo sh -c "cd $DEST && sha256sum * > SHA256SUMS"
```

Take the VM snapshot now if you use one and have not already. Leave OpenProject stopped.

Notes from prod:
1. `/var/db/openproject/backup` still holds the dumps of earlier manual runs. Make sure the `STAMP` you pick belongs to **this** run (its dump is newer than the start of the run), otherwise you copy and verify an old set.
2. For a long copy, run the backup, copy and verification as a detached root job (`sudo nohup bash job.sh > job.log 2>&1 &`) and poll the log, so a dropped SSH session cannot leave a half-copied set. When you generate such a launcher from a shell script, quote the here-document (`<<'EOF'`): an unquoted one expands `"$1"` and friends before the job ever runs.
3. The whole step (stop, backup, copy of 6.4 GB to the share, extras, verification) took about 6 minutes after the app stop.

### Step 5: Update the operating system and reboot

Purpose: Rocky 9.8 → 9.9 (kernel, glibc, systemd, Apache, OpenSSL, ...). Do this **before** the database migration: glibc changes in this update (`2.34-283.el9_8` → `-290.el9_9`), and a dump/restore afterwards rebuilds every index with the final glibc, avoiding any text-collation question.

Run the update as a detached systemd unit so a dropped SSH session cannot interrupt a dnf transaction:

```bash
sudo dnf --assumeno update </dev/null | grep -A5 '^Transaction Summary'    # preview: no openproject* or postgresql13* in it (opr2 and prod: 269 packages = 7 new, 262 upgraded, 4 removed = the oldest kernel)
date -u +%FT%TZ | sudo tee /var/tmp/os-update.start
sudo systemd-run --unit=os-update --property=StandardOutput=file:/var/tmp/os-update.log --property=StandardError=file:/var/tmp/os-update.log /usr/bin/dnf -y update
# wait for the dnf PROCESS, not for the unit (see the note below). opr2: 269 packages, 3 min 54 s
while pgrep -x dnf >/dev/null; do sleep 10; done
sudo tail -n 3 /var/tmp/os-update.log                         # ends with "Complete!"
systemctl show os-update -p ActiveState -p Result -p ExecMainStatus        # Result=success ExecMainStatus=0
```

**Do not wait with `while systemctl is-active --quiet os-update`** (the loop this playbook used before prod). The update replaces `systemd` itself, and `systemctl` then fails for a moment (`Failed to retrieve unit state: Remote peer disconnected`), which a `systemctl`-based loop reads as "finished". Right after that, `systemctl show` prints the default `Result=success ExecMainStatus=0` for a unit that is still running; those values mean something only once `dnf` has exited and `ActiveState` is `inactive`. On prod the update was unaffected and finished normally, but a reboot at that moment would have interrupted it.

Pre-reboot safety checks:

```bash
grep -n -i -E 'warning|error|scriptlet.*(fail|error)|failed|conflict|rpmnew|rpmsave' /var/tmp/os-update.log
sudo find /etc -newer /var/tmp/os-update.start \( -name '*.rpmnew' -o -name '*.rpmsave' \)
sudo grubby --default-kernel                                  # the new kernel
new=$(rpm -q kernel --qf '%{VERSION}-%{RELEASE}.%{ARCH}\n' | sort -V | tail -1); ls -l /boot/vmlinuz-$new /boot/initramfs-$new.img     # both present (prod: 14.6 MB and 78 MB)
sudo grubby --info=DEFAULT | grep -E '^(kernel|initrd|root)='   # root= is the UUID of / in /etc/fstab
grep -v -E '^\s*(#|$)' /etc/fstab | awk '{print $1,$2,$3,$4}' # the NFS /backup line must not block boot (x-systemd.automount, soft, bg on opr2)
sudo sshd -t && echo "sshd config OK"
sudo needs-restarting -r                                      # lists glibc, kernel, systemd, microcode_ctl: reboot required
sudo systemctl reboot
```

Notes from the rehearsal:
- The update leaves `/etc/yum.repos.d/pgdg-redhat-all.repo.rpmnew` (PGDG moved to per-minor repo URLs `rhel-$releasever_major.$releasever_minor`, added `pgdg19`, dropped `pgdg-rhel9-sysupdates`). The live repo file still worked, so it was left alone. Review it before the next PostgreSQL minor update.
- opr2 was back over SSH 22 seconds after the reboot command.
- **prod**: 269 packages in under 4 minutes after 21 weeks of uptime; SSH was back 22 seconds after the reboot command. `/boot` keeps three kernels (`installonly_limit=3`), so the update removed the oldest one and 371 MB stayed free.
- On every boot of this kernel with `SELINUX=disabled` in `/etc/selinux/config`, the journal has `SELinux: Runtime disable is not supported, use selinux=0 on the kernel cmdline.` at error priority. It is benign here (SELinux stays disabled, the application works) and was the only error-level line of the boot.

After the reboot:

```bash
uptime; uname -r; cat /etc/rocky-release          # 9.9, new kernel
systemctl --failed                                 # nothing listed
sudo needs-restarting -r                           # "Reboot should not be necessary"
health                                             # 503 for about 20 to 45 s, then 200
sudo service openproject stop                      # it auto-started against PostgreSQL 13; stop it again
sudo systemctl stop openproject-backup.timer       # prod only: it is Persistent=true and may have fired at boot
```

Checkpoint: the system booted cleanly on 9.9 and (before you stopped it) OpenProject answered 200 on PostgreSQL 13. This is a good place to stop for the night if needed: the system is healthy and fully rolled forward at the OS level.

### Step 6: Migrate PostgreSQL 13 → 17 (dump and restore)

OpenProject downtime starts when you stop it here (about 3 to 4 minutes in total on a 484 MB database).

**6A. Stop and dump** (same as the official guide, steps 1 and 2):

```bash
sudo service openproject stop
install -d -m 700 /var/tmp/pg17mig
pg_dump "$(sudo openproject config:get DATABASE_URL)" -x -O > /var/tmp/pg17mig/openproject.sql     # opr2: 270 MB, 4 s; prod: 386 MB, 4 s
tail -n 8 /var/tmp/pg17mig/openproject.sql | grep -c 'PostgreSQL database dump complete'     # 1 (look at 8 lines: current releases append \unrestrict lines after the marker)
sha256sum /var/tmp/pg17mig/openproject.sql | tee /var/tmp/pg17mig/openproject.sql.sha256
sudo cp /var/tmp/pg17mig/openproject.sql "$DEST/openproject-plain-premigration.sql" && sudo chmod 600 "$DEST/openproject-plain-premigration.sql"
./db_fingerprint.sh > fingerprint-before.txt        # re-take it now that OpenProject was running after the reboot
```

The dump begins with a `\restrict <token>` line and ends with a matching `\unrestrict <token>` line (added by the 2025 security releases of `pg_dump` and `psql`, present in the 13.22 client used on prod). Restore it with a current `psql` (17.12 here) and do not strip those lines. A completeness check that only looks at the last 3 lines misses the marker.

**6B. Stop PostgreSQL 13, keep a cold copy, install and configure PostgreSQL 17:**

```bash
sudo systemctl stop postgresql-13
sudo sh -c "cd /tmp && tar czf $DEST/pg13-data-cold.tar.gz -C /var/lib/pgsql/13 data && chmod 600 $DEST/pg13-data-cold.tar.gz && sha256sum $DEST/pg13-data-cold.tar.gz >> $DEST/SHA256SUMS"
sudo systemctl disable postgresql-13               # keep package and data until Step 8; disabled so it cannot race PG17 at boot

sudo dnf install -y postgresql17-server postgresql17-contrib
sudo /usr/pgsql-17/bin/postgresql-17-setup initdb

# Carry over PG13's settings. conf.d/custom.conf holds only "port = 45432", and postgresql.conf has the
# include_dir 'conf.d' line the installer added: this is what puts PostgreSQL 17 on port 45432.
sudo su - postgres -c "cp /var/lib/pgsql/13/data/pg_hba.conf /var/lib/pgsql/17/data/pg_hba.conf"
sudo su - postgres -c "cp -r /var/lib/pgsql/13/data/conf.d /var/lib/pgsql/17/data/"
sudo su - postgres -c "cp /var/lib/pgsql/13/data/postgresql.conf /var/lib/pgsql/17/data/postgresql.conf"

sudo systemctl enable --now postgresql-17
sudo ss -ltnp | grep postgres                       # expect 127.0.0.1:45432 and [::1]:45432 only
command -v psql pg_dump; psql --version             # 17.x via alternatives (priority 1700 beats 13's 1300)
```

If you skipped the removal in Step 1 (fallback order), run the `dnf remove` and `rm -rf` of Step 1b here, before `dnf install`.

**prod**: the cold tar took 46 seconds (1.4 GB data directory to about 300 MB) and was checked with `gzip -t`, `sha256sum -c` and an entry count equal to `find` on the data directory (2,954 = 2,954). The install, `initdb`, settings copy and start were done by hand without incident; PostgreSQL 17 came up on `127.0.0.1:45432` and `[::1]:45432` only, and `psql` and `pg_dump` moved to 17.12 through `alternatives`.

If PostgreSQL 17 does not start, `sudo journalctl -u postgresql-17 -n 50 --no-pager` names the offending setting copied from the PG13 `postgresql.conf`.

**6C. Create the role and database on port 45432, then restore:**

The password is read from `DATABASE_URL` into a shell variable and passed through a here-document (never on a command line). Use the encoding and collation recorded in section 3 (shown below as on opr2). Explicit `template0` plus encoding avoids depending on the new cluster's defaults.

```bash
cd /tmp
PW=$(sudo openproject config:get DATABASE_URL | sed -n 's|.*://[^:]*:\([^@]*\)@.*|\1|p')
[ -n "$PW" ] && [ -z "$(printf %s "$PW" | tr -d 'A-Za-z0-9_.~-')" ] && echo "plain password, OK" || echo "STOP: empty, or special characters (section 6)"   # prod: 32 plain characters
sudo -u postgres /usr/pgsql-17/bin/psql -p 45432 -X -v ON_ERROR_STOP=1 <<SQL
create user openproject with password '$PW';
create database openproject owner openproject encoding 'UTF8' lc_collate 'en_US.UTF-8' lc_ctype 'en_US.UTF-8' template template0;
SQL
unset PW

URL=$(sudo openproject config:get DATABASE_URL)
psql "$URL" -X -c "select current_user, version()"                       # connects as openproject to PostgreSQL 17
psql "$URL" -X < /var/tmp/pg17mig/openproject.sql > /var/tmp/pg17mig/restore.out 2> /var/tmp/pg17mig/restore.err    # opr2: 20 s
grep -c ERROR /var/tmp/pg17mig/restore.err                                # must print 0
```

The role is created as a plain login role, deliberately (Appendix A). Do **not** continue if the restore printed any `ERROR`: the official guide's restore does not stop on errors, so a partial restore looks fine. Drop and recreate the database and restore again (`sudo -u postgres /usr/pgsql-17/bin/psql -p 45432 -c 'drop database openproject'`).

**6D. Refresh planner statistics and start OpenProject:**

```bash
psql "$URL" -X -c "ANALYZE VERBOSE;" > /var/tmp/pg17mig/analyze.out 2>&1      # about 2 s (the word "error" in the output is just the table calculated_value_errors)
# prod: compare BEFORE starting the application. The diff is exact only while OpenProject is stopped (Step 7, check 1)
./db_fingerprint.sh > fingerprint-after.txt
diff fingerprint-before.txt fingerprint-after.txt      # only the version line and the openproject role line may differ; if anything else does, do not start the application

sudo openproject restart                              # also starts a stopped application
for i in $(seq 1 24); do c=$(health); echo "$c"; [ "$c" = 200 ] && break; sleep 5; done      # 503 for about 30 s, then 200
```

Right after the start, `/health_checks/all` can report `worker: FAILED No good_job processes are active` for about 35 seconds: the web process answers 200 before the worker has registered. It passes by itself. On prod: 200 after 25 seconds, worker passing 34 seconds after the start.

### Step 7: Verify

All of these passed on opr2.

```bash
# 1. The data is identical: only the server version line (and the role line, see Appendix A) may differ (prod did this at the end of 6D, with the application still stopped; repeat it here only if you did not)
./db_fingerprint.sh > fingerprint-after.txt
diff fingerprint-before.txt fingerprint-after.txt
#    opr2: 195 tables, 1,689,701 rows, 673 indexes, 330 constraints, 177 sequences, all equal
#    prod: 195 tables, 1,981,215 rows, 673 indexes, 330 constraints, 177 sequences, all equal (395 of 397 lines identical)

# 2. The app talks to PostgreSQL 17 on 45432
psql "$URL" -X -At -c "select split_part(version(),' ',2) || ' port=' || inet_server_port()"     # 17.x port=45432

# 3. Web, migrations and data through the real application stack
curl -sk -L -H "Host: $HOST" https://127.0.0.1/login | grep -o -i '<title>[^<]*</title>'          # Sign in | OpenProject
sudo openproject run rake db:migrate:status | grep -E '^\s+(up|down)' | awk '{print $1}' | sort | uniq -c   # all "up" (opr2: 178)
sudo openproject run rake db:migrate                                                              # clean no-op, exit 0
sudo openproject run rails runner 'puts({users: User.count, projects: Project.count, work_packages: WorkPackage.count}.inspect)'

# 4. The background worker runs jobs on PostgreSQL 17 (wait for the next quarter-hour; recurring jobs run at :00/:15/:30/:45)
psql "$URL" -X -At -c "select job_class || ' ' || finished_at from good_jobs where finished_at is not null order by finished_at desc limit 3"

# 5. Backups still work against the new server (client and server versions must match)
pg_dump --version                                   # 17.x
sudo openproject run backup                          # then: sudo pg_restore --list <newest postgresql-dump-*.pgdump> | wc -l
openproject_db_backup_restore.sh backup              # the nightly's database step (script/migration/..., deployed to /usr/local/bin by extra/backup/install.sh; on opr2 a copy lives in a home directory)
BACKUP_DIR=/var/tmp/pg17-bk-test /usr/local/bin/openproject_db_backup_restore.sh backup    # prod: test it into a temp dir so it cannot touch today's dated set; then pg_restore --list shows "Dumped by pg_dump version: 17.x" and sha256sum -c passes
sudo journalctl -u openproject-web -u openproject-worker --since -10min -p err --no-pager    # nothing

# 6. A cold reboot brings everything back unaided
sudo systemctl reboot
#    then: systemctl --failed (empty); health -> 200 about 45 s after boot; postgresql-17 enabled, postgresql-13 disabled
#    and: sudo journalctl -b -u openproject-web -u openproject-worker | grep -ciE 'could not connect|connection refused|PG::ConnectionBad'   # 0: the units are not ordered after PostgreSQL, so check the application did not race it (prod: 0, healthy 42 s after boot)
```

Go/no-go for Step 8: every check above passed and you accept that Step 8 removes the quick way back.

### Step 8: Remove PostgreSQL 13 (no soak, by decision)

Check the rollback artifacts are intact **first**; they are the only way back afterwards:

```bash
sudo sh -c "grep pg13-data-cold $DEST/SHA256SUMS | sha256sum -c -"                 # OK
sudo gzip -t "$DEST/pg13-data-cold.tar.gz" && echo "cold tar OK"
test "$(cut -d' ' -f1 /var/tmp/pg17mig/openproject.sql.sha256)" = "$(sudo sha256sum "$DEST/openproject-plain-premigration.sql" | cut -d' ' -f1)" && echo "plain SQL copy identical"
systemctl is-active postgresql-13                                                  # inactive (and disabled)
sudo dnf --assumeno remove postgresql13-server postgresql13-contrib postgresql13 postgresql13-libs   # exactly 4 packages, nothing else
```

Then remove (this is irreversible):

```bash
sudo dnf remove postgresql13-server postgresql13-contrib postgresql13 postgresql13-libs
sudo rm -rf /var/lib/pgsql/13 /usr/pgsql-13        # dnf leaves empty /usr/pgsql-13 directories and an initdb.log behind
rm -rf /var/tmp/pg17mig                            # the plain SQL working copy (the copy on the NFS share stays)
```

Verify the end state: `rpm -qa | grep -i -E '^(postgresql|libpq)'` shows only `libpq5` and `postgresql17*`; `sudo ls /var/lib/pgsql` shows only `17` (plus the dotfiles: `.bash_profile`, created by the PostgreSQL 17 package, and the leftover `.bash_profile.rpmnew` and `.bash_profile.rpmsave`, which can go); `health` returns 200.

Then clean up what the upgrade left behind: the working files in `/var/tmp` (`pg17mig`, `os-update.*`, any backup test directory, job scripts and logs) and the local `/var/db/openproject/backup`, which holds one full backup per `openproject run backup` (15 GB on prod after two runs and an older 2.1 GB). Decide how long to keep `$DEST` on the share: it never prunes itself and holds a full copy of the data.

### Step 9: Re-enable the nightly backup

```bash
sudo systemctl start openproject-backup.timer      # prod only
sudo systemctl start openproject-backup.service    # run once now
systemctl status openproject-backup.service --no-pager; ls -la /backup/openproject | tail -3
```

The service is `Type=oneshot` and takes minutes at this data size. It does **not** refuse when today's dated folder already exists: after it has verified the new set, the script runs `rm -rf` on that day's folder and moves the new set in (`extra/backup/openproject-backup.sh`), so the earlier set is **replaced**, not kept (a failed run leaves it untouched). To test only the database step without touching any dated set, use the `BACKUP_DIR` form in Step 7. Otherwise check the next 02:30 run (a new dated folder, no alert email). The retention logic only prunes inside `/backup/openproject`, so the `preupgrade-pg17-*` folder stays until you delete it. Decide when to delete it: it contains a full copy of the data.

The timer is enabled, so it also comes back by itself at the next boot. On prod the Step 7 cold reboot is what re-armed it: `systemctl list-timers` showed the next run at 02:30 with the service idle. The first nightly run on PostgreSQL 17 is the one to check (the dump header must say `Dumped by pg_dump version: 17.x`).

---

## 5) Rollback

**Before Step 8** (PostgreSQL 13 package and data still on disk):

```bash
sudo service openproject stop
sudo systemctl disable --now postgresql-17
sudo systemctl enable --now postgresql-13
sudo openproject restart
```

PostgreSQL 13's data directory was never modified, so this returns to the state of Step 6B. Anything written to PostgreSQL 17 after the cutover is lost. The OS update can be rolled back only through a VM snapshot, if you took one.

**After Step 8:** PostgreSQL 13 is deliberately gone, so the options are:
1. Revert the VM snapshot, if you took one (clean, loses everything since the snapshot).
2. Re-restore the logical backup into PostgreSQL 17: drop and recreate the database as in 6C and load `$DEST/postgresql-dump-*.pgdump` with `pg_restore` (or `openproject-plain-premigration.sql` with `psql`), using the repo's [restore procedure](../../../extra/backup/RESTORE.md) as reference. Data written after the cutover is lost.
3. Restore PostgreSQL 13 from `pg13-data-cold.tar.gz`: only if PostgreSQL 13 packages can still be installed (PostgreSQL 13 is end-of-life and the `pgdg13` repository is disabled on the machine). Not rehearsed; prefer options 1 or 2.

---

## 6) Troubleshooting

**`dnf`: "Bad GPG signature" for `pgdg-common`, or it asks to import key `0x08B40D20`.** Step 2.

**`dnf`: "No match for argument: postgresql17-server".** The AppStream `postgresql` module is still enabled: Step 3.

**PostgreSQL 17 starts on port 5432 instead of 45432.** The copied `conf.d` / `postgresql.conf` are missing. The installer's mechanism (`packaging/addons/addon-postgres/bin/preinstall`) is: set `include_dir = 'conf.d'` in `postgresql.conf` and write `port = 45432` into `conf.d/custom.conf`. Recreating those two lines and restarting should fix it (the fix itself was not exercised).

**PostgreSQL 17 does not start after copying `postgresql.conf`.** A parameter removed or renamed since 13. The journal names it; edit it out of the copied file.

**`pg_dump: aborting because of server version mismatch`, or `psql`/`pg_dump` report 16, or are missing.** The AppStream client is still first in `PATH`, or its removal took the `/usr/bin` links with it. `command -v pg_dump`, `pg_dump --version`, `alternatives --display pgsql-pg_dump`; after PostgreSQL 17 is installed the link targets `/usr/pgsql-17/bin`. If the tools are missing after Step 1, `sudo alternatives --auto pgsql-psql` (and `pgsql-pg_dump`, `pgsql-pg_restore`, `pgsql-pg_dumpall`) restores them (confirmed on prod). The nightly backup and `openproject_db_backup_restore.sh` both use the `pg_dump` in `PATH`.

**`FATAL: password authentication failed for user "openproject"` after the migration.** Check, in this order: (1) the password in `DATABASE_URL` may be percent-encoded (the installer URL-encodes it); the extraction in 6C copies it verbatim, so decode any `%xx` before `create user`, or run `alter user openproject with password '<decoded>'`; (2) the official guide's note: if `pg_hba.conf` or `postgresql.conf` contain `scram-sha-256`, replace with `md5` and `systemctl reload postgresql-17` (on opr2 this was not needed: PostgreSQL 17 stores the password as `scram-sha-256` and the copied `md5` lines in `pg_hba.conf` still authenticate it).

**Restore printed `ERROR` lines.** Do not continue. See 6C.

**`worker: FAILED No good_job processes are active` right after a start.** Wait about 35 seconds: the worker registers after the web process already answers. If it persists, `sudo journalctl -u openproject-worker -n 100 --no-pager`.

**`dnf` stops at "Is this ok [y/N]" for the PGDG key before Step 2 (even `dnf module list` does).** With a terminal, `y` imports the key (Step 2 explains why to verify it first). In a script, give `dnf` `</dev/null` so it answers no and changes nothing, and use `--disablerepo='*'` for removals (Step 1).

**A wait loop on `systemctl is-active` ended early during the OS update, and `systemctl show` says `Result=success` while `dnf` is still running.** The update replaces `systemd`; wait on the `dnf` process and check the log for `Complete!` (Step 5).

**A dump "completeness" check fails although `pg_dump` exited 0.** Look at the last 8 lines, not 3: `\unrestrict` lines now follow the "dump complete" marker (Step 6A).

**503 from Apache for 15 to 45 s after every start or reboot.** Normal: the app is warming up. Persistent 503: `sudo journalctl -u openproject-web -n 100 --no-pager`.

**A migration says "Could not find the `<ext>` extension ... install the postgresql-contrib module" although contrib is installed.** The extension helper (`db/migrate/extensions/base.rb`) prints that for any error mentioning the extension name, including `permission denied`. With the plain database role, an extension that is not marked *trusted* cannot be created. See Appendix A.

**Nightly backup fails after the migration.** Run `sudo systemctl start openproject-backup.service` and read `journalctl -u openproject-backup`. Typical causes: `/backup` not mounted, or a `pg_dump` older than the server (see above).

---

## 7) Observed timings

opr2: 484 MB database, 3.1 GB attachments, 10,187 files. Prod: 1.4 GB PostgreSQL 13 data directory (1,300 MB database), 6.4 GB attachments, 17,300 files.

| Step | opr2 | prod |
|---|---|---|
| `service openproject stop` | 30 s | a few seconds |
| `openproject run backup`, copy to NFS and verify | 123 s + 47 s | 356 s together (`openproject run backup` alone: 235 s, measured in Step 7) |
| `dnf -y update` (269 packages) | 3 min 54 s | under 4 min |
| Reboot to SSH | 22 s; app healthy about 45 s after boot | 22 s; app healthy 42 s after the cold-boot test |
| `pg_dump` (plain SQL) | 270 MB, 4 s | 386 MB, 4 s |
| Stop PG13, cold copy, install PG17, initdb, copy config, start | 34 s | cold tar 46 s (1.4 GB to about 300 MB); the rest was typed by hand and not timed |
| Create role/DB, restore | 20 s | 24 s |
| `ANALYZE VERBOSE` | about 2 s | not timed separately |
| `openproject restart` to healthy | 32 s | 25 s |

OpenProject downtime for the database migration on opr2 (stop to healthy): about 3 to 4 minutes. On prod the application was down 34 minutes in total (04:40:06Z to 05:14:29Z): about 7 minutes for the backup, 10 for the OS update and reboot, 7 for the migration itself, and the rest for checks and pauses between stages. Dump, restore and `ANALYZE` scale roughly with database size; the backup and the cold tar with data volume.

---

## Appendix A) The `openproject` database role

**Decision (2026-11-28): keep the plain role** (the official guide's `create user`), not a superuser.

- **Before (PostgreSQL 13, and any fresh install):** `SUPERUSER CREATEDB LOGIN`. This is deliberate in the installer: `createuser -p $PGPORT --createdb --login --superuser $PGUSER`, then `alter user ... with encrypted password`, then `createdb -O $PGUSER`, run as the `postgres` OS user.
- **After (this playbook):** a plain `LOGIN` role (no superuser, createdb, createrole, replication or bypassrls; member of no predefined role). It still **owns** the database, all tables/sequences/indexes, the `versions_name` ICU collation and the `btree_gist`, `pg_trgm`, `unaccent` extensions.

What superuser would add, none of it needed at runtime: skipping all permission checks; `COPY ... TO/FROM PROGRAM` and server file access (arbitrary commands as the `postgres` OS user, the real security cost of an application superuser); `ALTER SYSTEM`; creating roles and databases; reading other sessions' queries; installing untrusted extensions.

What the application needs, checked against the deployed code and the live database:

| Need | Where | Works without superuser |
|---|---|---|
| Create/alter its own tables, indexes, sequences (migrations) | `db/migrate`, `modules/*/db/migrate` | Yes. It owns them; CREATE on `public` comes from owning the database (PostgreSQL 15+: `public` is owned by `pg_database_owner`) |
| `CREATE EXTENSION IF NOT EXISTS <x> WITH SCHEMA pg_catalog` for `btree_gist`, `pg_trgm`, `unaccent` | `db/migrate/extensions/base.rb` | Yes. All three are *trusted* extensions (PostgreSQL 13+), so a database owner may install them. Verified: the extensions are owned by `openproject`, their 226 functions by `postgres` |
| `CREATE COLLATION IF NOT EXISTS versions_name (provider = icu, ...)` | `db/migrate/extensions/version_name_collation.rb` | Yes. Needs CREATE on `public`; exists on opr2, ICU, owned by `openproject` |
| `CREATEDB` (`db:create`, `db:drop`, `db:reset`) | only CI, dev and test scripts | Not used in production paths |
| Superuser-only SQL (`session_replication_role`, `DISABLE TRIGGER`, `ALTER SYSTEM`, server-side `COPY`, `pg_read_file`, `pg_terminate_backend`, `pg_stat_statements`, role/database creation) | searched `db app lib modules config` (specs excluded) at commit `d7fc8a2` | No hits |

Empirically with the plain role on PostgreSQL 17: whole-dump restore with 0 errors, 178 migrations `up`, `db:migrate` a clean no-op, worker jobs running, both backup tools working, cold reboot fine.

Where it can bite later:
1. A future release whose migration needs an **untrusted** extension (for example `pg_stat_statements`, PostGIS) or another superuser-only operation fails with `permission denied`, and the extension helper can print the misleading "install postgresql-contrib" message (section 6). Always rehearse OpenProject upgrades on the clone first.
2. Ad-hoc admin work through the app role (terminating sessions, `ALTER SYSTEM`, server-side `COPY`) must be done as `postgres`.
3. A fresh install gets the superuser role, so this machine differs from a clean install. That is a hardening, not a defect.

To get exact parity with the installer instead: `ALTER ROLE openproject SUPERUSER CREATEDB;` (undo with `NOSUPERUSER NOCREATEDB`). The role line in the fingerprint diff (Step 7) is the one expected difference while the role stays plain: `super=true createdb=true` before, `super=false createdb=false` after.

## Appendix B) What `openproject configure` does after this

The RPM post-install does not configure anything; it prints "run `sudo openproject configure`" (and the [RPM runbook](../../development/development-environment/linux/CUSTOM_RPM_DEPLOYMENT_RUNBOOK.md) says to always run it after an RPM install). Per the installer source at the deployed commit (`packaging/addons/addon-postgres/bin/preinstall`), with `postgres/autoinstall = install` it first checks for `/etc/openproject/conf.d/00_addon_postgres`. That file exists here, so it prints "existing installation found. Skipping to next step." and only runs `select 1` as the application role. It does **not** reinstall PostgreSQL and does **not** touch the role (`createuser --superuser` runs only on a fresh install). This is read from the source and was not run; do one real run on the clone before the next application upgrade on prod.

## Appendix C) `db_fingerprint.sh`

[`db_fingerprint.sh`](db_fingerprint.sh) is read-only. Run it with OpenProject stopped, before and after the migration, and `diff` the outputs. It prints, using the application's own `DATABASE_URL` (never displayed): server version, encoding/collation, latest migration, extensions, roles, counts of tables/views/indexes/constraints/triggers/functions/sequences, every sequence position, and the exact row count of every table. Against a running application a few live tables (`sessions`, `good_jobs`, `good_job_*`) change between runs; stop OpenProject first for a clean diff.

## Appendix D) Differences from the official OpenProject PostgreSQL 17 guide

The official guide is [Migrating your OpenProject installation to PostgreSQL 17](../../../docs/installation-and-operations/misc/migration-to-postgresql17/README.md) (package-based installation section). What this playbook adds or changes, and why:

| Guide | Here | Why |
|---|---|---|
| `dnf install postgresql17-server postgresql17-contrib` | Disable the AppStream `postgresql` module first | The module hides the PGDG packages on EL 9 (Step 3) |
| (nothing) | Fix the PGDG repo key | `dnf` cannot import it without a terminal (Step 2) |
| (nothing) | Remove the stray PG16 and keep PG17's client first in `PATH` | A version 16 `pg_dump` cannot dump a 17 server; port and package confusion (Step 1) |
| Step 6 removes PG13 before restoring | PG13 is only stopped and disabled until verification; a cold tar of its data dir is taken | Keeps a fast rollback (Steps 6B, 8) |
| Step 7 hard-codes port 45432, never explains it | The port comes from copying `conf.d` and `postgresql.conf` (Step 6B) | Otherwise PG17 listens on 5432 |
| `create database openproject owner openproject` | Explicit `encoding 'UTF8' lc_collate ... template template0` | Matches the original database regardless of the new cluster's defaults |
| Restore with `psql < openproject.sql`, no error handling | Restore errors captured and must be 0; exact before/after fingerprint | A partial restore otherwise looks fine |
| `ANALYZE VERBOSE` after starting | Before starting OpenProject | Same effect, no concurrent load |
| (nothing) | Pause and re-enable the nightly backup timer; test the backup against PG17 | `extra/backup` calls `pg_dump` from `PATH` |
| (nothing) | Verified off-box backup with checksums before any change | Section 1 rule 6 |
| (nothing) | Compare the before and after fingerprints with the application still stopped, then start | Exact diff; with a live application, sessions and jobs change (Step 6D) |

## Appendix E) Rehearsal record (opr2, 2026-11-28)

- Host: `opr2` (dev clone of prod), Rocky Linux 9.8 → 9.9, kernel `5.14.0-687.17.1.el9_8` → `5.14.0-741.28.1.el9_9`, glibc `2.34-283.el9_8` → `2.34-290.el9_9`; PostgreSQL 13.22 (PGDG, port 45432) → 17.12 (PGDG, port 45432, `/var/lib/pgsql/17/data`); OpenProject 17.3.0 (RPM `1795820124.d7fc8a2`) unchanged.
- Data parity: 195 tables, 1,689,701 rows, 673 indexes, 330 constraints, 177 sequences, extensions and latest migration (`20261127120100`) identical; the only differences were the server version and the role attributes (Appendix A). 178 migrations `up`. Application reads: 207 users, 40 projects, 9,353 work packages, 6,613 attachments.
- Dump TOC: 1,933 entries from PG13 versus 1,931 from PG17. The two missing entries are `SCHEMA public` and its ACL (PostgreSQL 15+ changed `public` ownership); benign.
- Backup set (on the NFS share): official backup (DB dump 52 MB, attachments 3.1 GB, conf), PG13 roles, plain SQL (270 MB), cold PG13 data tar (137 MB compressed), package lists before/after, Apache conf, repo files and keys, `SHA256SUMS`.
- Found and fixed along the way: PGDG key prompt (Step 2), AppStream module hiding PG17 (Step 3), my first backup script leaving a role-hash file world-readable (the directory is now created `700`; this playbook uses `install -d -m 700`).
- Not rehearsed on opr2: removing the stray PG16 first (Step 1 order; on opr2 it was removed in Step 6 and its data dir deleted afterwards; done first on prod, Appendix G), rollback paths, a real `openproject configure` run, and restoring a fresh prod dump into the clone (done afterwards, Appendix F).
- The prod backup share `/backup` is mounted read-write on the clone, so the clone's `preupgrade-pg17-*` set sits next to prod's own backups; keep that in mind when deleting.

## Appendix F) Refreshing the clone from a production dump

Purpose: keep the clone (opr2) as a current, upgraded copy of prod, for rehearsals or as a standby copy while prod is upgraded. Done on 2026-11-28 from prod's 02:30 nightly dump (80 MB custom format, made by `pg_dump` 16.15 from PostgreSQL 13.22) into opr2's PostgreSQL 17.12; the whole restore took 28 seconds for 1,976,520 rows.

1. **Pick and check the source.** Take the newest dated set under `/backup/openproject/`. The directories are `700 root`, so wildcards must expand under `sudo sh -c "ls -t /backup/openproject/<date>/postgresql-dump-*.pgdump"`. Check `sudo sha256sum` against the `.sha256` beside it and that `sudo pg_restore --list` reads it.
2. **Stop OpenProject on the clone** and take a safety dump of its current database: `pg_dump --format=custom --no-owner "$URL" > opr2-before-refresh.pgdump` (52 MB, 5 s). That is the rollback for the refresh.
3. **Compute the expected row counts from the dump itself** (to verify against later). `pg_restore` needs `-f -` to print data: `sudo pg_restore --data-only -f - DUMP | awk '/^COPY /{t=$2; sub(/^public\./,"",t); n[t]=0; c=1; next} c&&/^\\\.$/{c=0; next} c{n[t]++} END{for(t in n) print t"|"n[t]}' | sort > expected-counts.txt`
4. **Build a restore list without the PostgreSQL 13-era `public` schema entries:** `sudo pg_restore --list DUMP | grep -v -E '^[0-9]+; [0-9]+ [0-9]+ (SCHEMA - public |ACL - SCHEMA public )' > toc.restore`. Otherwise the restore raises a spurious "schema public already exists" error and re-grants `CREATE` on `public` to everyone, undoing PostgreSQL 15+'s hardened default.
5. **Drop and recreate the database as `postgres`** (the app role has no `CREATEDB`, by decision): `drop database openproject` and `create database openproject owner openproject encoding 'UTF8' lc_collate 'en_US.UTF-8' lc_ctype 'en_US.UTF-8' template template0`, one `-c` per statement.
6. **Restore as the app role:** `sudo pg_restore --no-owner --no-acl -L toc.restore --dbname "$URL" DUMP`, then `ANALYZE;`. Expect exit 0 and an empty stderr.
7. **Verify:** run [`db_fingerprint.sh`](db_fingerprint.sh) and `diff` its per-table section with `expected-counts.txt`: every table must be equal.

The attachments are **not** part of the database dump. After a refresh the clone's database references files that its `/var/db/openproject/files` does not have (the same dated folder holds `attachments-<date>.tar.gz`, 6.2 GB on 2026-11-28). Do not restore the `conf-<date>.tar.gz` onto the clone: it carries prod's hostname and secrets.

**Warning: a clone with prod's database is wired to prod's outside world.** The `settings` table holds the SMTP server, sender and **password in plain text** (so every nightly dump, every clone and the backup share contain it), and the database can also carry LDAP, storage-integration, webhook and GitHub/GitLab configuration (check with `select count(*)` on `ldap_auth_sources`, `ldap_groups_synchronized_groups`, `storages`, `webhooks_webhooks`; prod's data of 2026-11-28 had none of them, so mail was the only outbound path). The clone's worker runs `Notifications::ScheduleReminderMailsJob` and `ScheduleDateAlertsNotificationsJob` every 15 minutes. With fresh prod data that means real reminder emails to real users from the dev box (on 2026-11-28: 2,012 unread notifications not yet mail-reminded, for 109 users; the real count depends on each user's reminder settings). Also check what the restored job queue hands the worker (`good_jobs where finished_at is null`; it held 3 meeting jobs and no mail).

**Neutralize mail before starting OpenProject on the clone.** Add `export OPENPROJECT_EMAIL__DELIVERY__METHOD="test"` to `/etc/openproject/conf.d/other`. Verified with a throwaway `sudo env OPENPROJECT_EMAIL__DELIVERY__METHOD=test openproject run rails runner 'puts Setting.email_delivery_method.inspect'`: it prints `:test` instead of the restored database's `:smtp`, so the environment value wins. Rails' `test` delivery keeps mail in memory and sends nothing over the network. Re-check the line after any `openproject configure`, and remove it deliberately if the clone should ever send mail. Restart memcached (`sudo systemctl restart memcached`) after swapping the database so no cache entries from the old data survive (a precaution, effect not measured). Logins on the refreshed clone are prod's accounts: the clone's own dev-only users are gone (they are in the safety dump). Never print `settings` values when inspecting a dump: mask by name in the query itself (awk's `~` has no `/i` flag).

## Appendix G) Production record (opr, 2026-11-29)

- Host: `opr` (production), Rocky Linux 9.8 → 9.9, running kernel `5.14.0-687.17.1.el9_8` after 21 weeks of uptime (the default boot kernel, `687.65.1`, had never been booted) → `5.14.0-741.28.1.el9_9`; PostgreSQL 13.22 → 17.12 (port 45432, `/var/lib/pgsql/17/data`); OpenProject 17.3.0 (RPM `1795820124.d7fc8a2`) unchanged. No VM snapshot and no console access were used.
- Data parity (fingerprint with OpenProject stopped, taken before the application was started): 195 tables, 1,981,215 rows, 673 indexes, 330 constraints, 177 sequences, latest migration `20261127120100`; 395 of 397 lines identical, the two differences being the server version and the role attributes (Appendix A). 178 migrations `up`; application reads: 228 users, 41 projects, 12,545 work packages.
- Sizes: PostgreSQL 13 data directory 1.4 GB (the database 1,300 MB, against 609 MB for a fresh restore of the same data on opr2, so about half was dead space); plain SQL dump 386 MB; custom-format dump 80 MB; attachments 6,410 MB in 17,300 files.
- Timeline (UTC): 04:26 read-only pre-flight; 04:32 Step 1 (stray PostgreSQL 16 removed); Steps 2 and 3 with the application running; 04:40:06 OpenProject stopped (Step 4); 04:47 verified backup set on the share; 04:56 OS update; 05:05:47 reboot (SSH back after 22 s); 05:09:32 PostgreSQL 13 stopped and cold-copied; 05:12 PostgreSQL 17 installed; 05:13 restore, fingerprint identical; 05:14:29 OpenProject healthy on PostgreSQL 17; 05:28:09 cold reboot test passed (healthy 42 s after boot); 05:30 PostgreSQL 13 removed.
- Backup set on the share, `preupgrade-pg17-<timestamp>` (about 7 GB, owner-only): attachments, conf, custom-format dump, plain SQL, PostgreSQL 13 roles, cold PostgreSQL 13 data tar, Apache conf, repo files and keys, package list, `SHA256SUMS`.
- What differed from the opr2 rehearsal, and where this document now says so: Step 1 done first (the client tools vanish and `alternatives --auto` restores them), the PGDG key prompt already in the pre-flight, the OS-update wait loop, the `\unrestrict` lines in current dumps, the fingerprint comparison before the application is started, the worker's 35 seconds, and the timer being re-armed by the reboot.
- Still not exercised anywhere: the rollback paths and a real `openproject configure` run. The first nightly backup on PostgreSQL 17 (02:30 UTC on 2026-11-30) is the next thing to check. Day-to-day commands: [OPERATIONS_RECIPES.md](OPERATIONS_RECIPES.md).

## Appendix H) References

- [Migrating your OpenProject installation to PostgreSQL 17](../../../docs/installation-and-operations/misc/migration-to-postgresql17/README.md) (official, package-based section)
- [Upgrading](../../../docs/installation-and-operations/operation/upgrading/README.md) and [Restoring](../../../docs/installation-and-operations/operation/restoring/README.md) (official)
- [Custom RPM Deployment Runbook](../../development/development-environment/linux/CUSTOM_RPM_DEPLOYMENT_RUNBOOK.md)
- Nightly backup: [`extra/backup/README.md`](../../../extra/backup/README.md), [`RESTORE.md`](../../../extra/backup/RESTORE.md), [`openproject_db_backup_restore.sh`](../../../script/migration/openproject_db_backup_restore.sh)
