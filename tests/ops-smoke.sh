#!/usr/bin/env bash
set -Eeuo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${repo_dir}"

health_service='ops/systemd/php-guestbook-health.service'
health_timer='ops/systemd/php-guestbook-health.timer'
restore_service='ops/systemd/php-guestbook-restore-drill.service'
restore_timer='ops/systemd/php-guestbook-restore-drill.timer'
offsite_service='ops/systemd/php-guestbook-offsite.service'
nginx_config='ops/nginx/php.micutu.com.conf'
fpm_config='ops/php-fpm/php-guestbook.conf'

grep --quiet '^User=php-guestbook$' "${health_service}"
grep --quiet '^NoNewPrivileges=yes$' "${health_service}"
grep --quiet '^ProtectSystem=strict$' "${health_service}"
grep --quiet '^ReadWritePaths=/srv/canary/php.micutu.com/php_micutu_app_storage$' "${health_service}"
grep --quiet '^MemoryDenyWriteExecute=yes$' "${health_service}"
grep --quiet '^OnFailure=swift-vapor-alert@%n.service$' "${health_service}"
grep --quiet '^OnSuccess=swift-vapor-resolved@%n.service$' "${health_service}"
grep --quiet '^Persistent=true$' "${health_timer}"
grep --quiet '^OnFailure=swift-vapor-alert@%n.service$' ops/systemd/php-guestbook-backup.service
grep --quiet '^OnFailure=swift-vapor-alert@%n.service$' ops/systemd/php-guestbook-maintenance.service
grep --quiet '^User=php-guestbook$' "${restore_service}"
grep --quiet '^PrivateNetwork=yes$' "${restore_service}"
grep --quiet '^ProtectSystem=strict$' "${restore_service}"
grep --quiet '^InaccessiblePaths=/srv/canary/php.micutu.com/php_micutu_app_storage$' "${restore_service}"
grep --quiet '^RestrictAddressFamilies=AF_UNIX$' "${restore_service}"
grep --quiet '^OnFailure=swift-vapor-alert@%n.service$' "${restore_service}"
grep --quiet '^Persistent=true$' "${restore_timer}"
grep --quiet '^User=php-guestbook$' "${offsite_service}"
grep --quiet '^ProtectSystem=strict$' "${offsite_service}"
grep --quiet '^LoadCredentialEncrypted=rclone.conf:/etc/credstore.encrypted/php-guestbook-rclone-config$' \
    "${offsite_service}"
grep --quiet '^IPAddressDeny=169.254.0.0/16 172.16.0.0/12 192.0.0.0/24 192.168.0.0/16$' \
    "${offsite_service}"
grep --quiet '^OnFailure=swift-vapor-alert@%n.service$' "${offsite_service}"
grep --quiet '^OnSuccess=php-guestbook-offsite.service$' ops/systemd/php-guestbook-backup.service
grep --fixed-strings --line-regexp --quiet 'php_admin_flag[opcache.enable] = off' "${fpm_config}"
grep --fixed-strings --line-regexp --quiet 'php_admin_flag[file_uploads] = off' "${fpm_config}"
grep --fixed-strings --line-regexp --quiet 'php_admin_flag[session.upload_progress.enabled] = off' "${fpm_config}"
grep --quiet 'try_files /robots.txt =404;' "${nginx_config}"
grep --fixed-strings --quiet "script-src 'self' 'nonce-\$request_id' https://static.cloudflareinsights.com" \
    "${nginx_config}"
grep --fixed-strings --quiet "connect-src 'self' https://analytics.micutu.com" "${nginx_config}"
if grep --quiet "script-src[^;]*analytics\.micutu\.com" "${nginx_config}"; then
    echo 'The analytics origin unexpectedly retains script execution permission.' >&2
    exit 1
fi
if grep --quiet '/srv/canary/shared/robots.txt' "${nginx_config}"; then
    echo 'Nginx still points at the unversioned shared robots file.' >&2
    exit 1
fi

if rg --ignore-case --glob '!tests/ops-smoke.sh' \
    'BOT_TOKEN|CHAT_ID|api\.telegram\.org|[0-9]{8,12}:[A-Za-z0-9_-]{30,}' \
    scripts tests ops docs .github; then
    echo 'Telegram credentials or a direct Bot API integration entered the repository.' >&2
    exit 1
fi

systemd-analyze calendar '*-*-* *:0/5:00' >/dev/null
systemd-analyze calendar 'Sun *-*-* 04:15:00 UTC' >/dev/null

echo 'Operations smoke tests passed.'
