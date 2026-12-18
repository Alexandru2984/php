# Production operations

These files are reviewed templates, not an unattended installer. Validate every path
against the target host and take a database/config snapshot before changing services.

## Current production boundary

The hardened layout uses `/srv/canary/php.micutu.com/current` as an atomic symlink to
an immutable release. PHP runs as `php-guestbook`; its `.env` is a link to a shared
`root:php-guestbook` mode `0640` file. Storage, sessions and backups are private to the
runtime identity. The shared nginx identity must be denied direct access:

```bash
sudo -u www-data test ! -r /srv/canary/php.micutu.com/shared/.env
sudo -u www-data test ! -r /srv/canary/php.micutu.com/php_micutu_app_storage/database.sqlite
sudo -u php-guestbook test ! -w /srv/canary/php.micutu.com/current/index.php
```

The nginx socket remains accessible to `www-data` because nginx workers must connect
to FPM. `clear_env`, `open_basedir`, the single executable front controller and the
non-writable release boundary limit what can be reached through that socket.

## Legacy immediate mitigation

`ops/scripts/harden-current-permissions.sh` removes the shared `www-data` group's
ability to create or replace code in the current document root while preserving its
read access and SQLite write access. This is only an emergency intermediate state
before the dedicated-pool rollout, not the desired final boundary. Verify afterward:

```bash
sudo -u www-data test ! -w /srv/canary/php.micutu.com/php_micutu_app
sudo -u www-data test -r /srv/canary/php.micutu.com/php_micutu_app/.env
sudo -u www-data test -w /srv/canary/php.micutu.com/php_micutu_app_storage/database.sqlite
curl -fsS https://php.micutu.com/ >/dev/null
```

Do not roll back by making the webroot writable. If a deployment currently depends on
that, fix the deployment process and keep runtime writes in storage.

## Dedicated pool rollout

1. Create a locked system user/group named `php-guestbook` with no login shell.
2. Create `/srv/canary/php.micutu.com/releases`, `current`, and `sessions`. Releases
   are owned by the deploy user and never writable by `php-guestbook`; sessions and
   `php_micutu_app_storage` are owned by `php-guestbook`.
3. Install `.env` as `root:php-guestbook` mode `0640`; do not put it in a release.
   Supply it via a protected shared link or the process environment.
4. Install the FPM template, run `php-fpm8.5 -tt`, start the pool and confirm its
   socket identity/mode.
5. Apply migrations against a restored disposable copy, snapshot production, apply
   production migrations with `APP_STORAGE_DIR` explicitly set, and atomically
   repoint `current` to the tested release. Release-directory auto-detection must not
   be used for the shared database path.
6. Install the nginx template, run `nginx -t`, reload, and probe HTML, API, protected
   paths, unsupported methods, direct-origin denial and CSP in a browser.
7. Install/enable the systemd units only after `systemd-analyze security` and manual
   one-shot backup/maintenance runs pass.

Rollback is an atomic `current` symlink switch plus nginx/FPM reload if configuration
changed. Database migrations must remain backward compatible or ship with an explicit,
tested down migration; never restore over the live database while PHP-FPM is writing.

## December 2026 PHP security release

PHP 8.5.14 was released on 17 December 2026. Until the installed runtime includes
the fix for CVE-2026-150690, the guestbook pool disables OPcache to avoid the affected
shared script cache. The JIT should remain disabled. This pool-level mitigation
leaves the PHP binary and other pools dependent on the vendor security update.
Restore OPcache after confirming that the installed distribution package includes
the fix, then validate the FPM
configuration and reload the service. File uploads and session upload progress are
disabled permanently because the guestbook accepts text only.

Ubuntu LTS may ship security backports under an older upstream version number. Check
the [Ubuntu security notice](https://ubuntu.com/security/notices) and installed package
changelog against the [upstream advisories](https://github.com/php/php-src/security/advisories)
before treating an installed version as patched.

## Backup recovery objective

The tracked backup script uses SQLite's online `.backup`, validates integrity,
compresses atomically, applies mode `0600`, serializes overlapping runs and keeps 14
days by default. The weekly sandboxed restore drill independently decompresses the
newest production snapshot, verifies SQLite integrity/foreign keys and compiles reads
against the current schema. Its status becomes unhealthy after eight days. The
engineering targets are a 24-hour RPO and two-hour RTO; production still needs an
owner-approved recovery drill and acceptance of those targets. Every successful
daily backup chains to public-key encryption and immutable copy/check operations at
two off-host providers. Full recovery and key separation are documented in
[`docs/RECOVERY_DRILL.md`](../docs/RECOVERY_DRILL.md).

## Encrypted off-host copies

Only `.age` ciphertext leaves the VPS. The encryption recipients file contains
public keys only and is pinned by SHA-256 in `/etc/php-guestbook/offsite.env`. The age
private recovery key must remain off this server. Provision a second offline recovery
recipient before treating key-loss resilience as complete.

The rclone configuration is a systemd encrypted credential, copied into a private
runtime directory only while the unit runs. Create a provider credential restricted
to the two guestbook namespaces; do not reuse an operator's full rclone config. Install
the non-secret routing template only after replacing the recipient digest:

```bash
sudo install -d -o root -g root -m 0755 /etc/php-guestbook
sudo install -o root -g root -m 0644 backup-recipients /etc/php-guestbook/backup-recipients
sha256sum /etc/php-guestbook/backup-recipients
sudo install -o root -g root -m 0644 offsite.env /etc/php-guestbook/offsite.env
sudo install -o root -g root -m 0600 php-guestbook-rclone-config /etc/credstore.encrypted/php-guestbook-rclone-config
```

The service never sends plaintext, overwrites a different remote object or deletes
remote history. Configure and audit provider-side retention separately; a copy job
must not gain deletion authority merely for convenience. A healthy status requires a
post-upload check at both Google Drive and Cloudflare R2.

## Monitoring and Telegram pager

The health probe is intentionally independent of the application notification path.
It reuses the host's existing `swift-vapor-alert@.service` and
`swift-vapor-resolved@.service` pager templates, which own encrypted Telegram
credentials, deduplication and recovery state. Verify those templates and their helper
before enabling the guestbook timer; no Telegram secret belongs in this repository.

Install and validate the versioned units only after the matching immutable release is
live:

```bash
sudo install -o root -g root -m 0644 ops/systemd/php-guestbook-health.service /etc/systemd/system/
sudo install -o root -g root -m 0644 ops/systemd/php-guestbook-health.timer /etc/systemd/system/
sudo install -o root -g root -m 0644 ops/systemd/php-guestbook-backup.service /etc/systemd/system/
sudo install -o root -g root -m 0644 ops/systemd/php-guestbook-offsite.service /etc/systemd/system/
sudo install -o root -g root -m 0644 ops/systemd/php-guestbook-restore-drill.service /etc/systemd/system/
sudo install -o root -g root -m 0644 ops/systemd/php-guestbook-restore-drill.timer /etc/systemd/system/
sudo install -o root -g root -m 0644 ops/systemd/php-guestbook-maintenance.service /etc/systemd/system/
sudo systemd-analyze verify /etc/systemd/system/php-guestbook-{health,backup,offsite,restore-drill,maintenance}.service
sudo systemctl daemon-reload
sudo systemctl start php-guestbook-offsite.service
sudo systemctl start php-guestbook-restore-drill.service
sudo systemctl start php-guestbook-health.service
sudo systemctl enable --now php-guestbook-health.timer php-guestbook-restore-drill.timer
```

The manual health run must report a single privacy-minimal `ok` line. Inspect its
systemd sandbox score, timer schedule and journal. Test a synthetic alert and resolved
notification without damaging the live database or making the release writable.
Thresholds, payload constraints, CISO review and response steps are in
[`docs/MONITORING.md`](../docs/MONITORING.md) and
[`docs/INCIDENT_RESPONSE.md`](../docs/INCIDENT_RESPONSE.md).
