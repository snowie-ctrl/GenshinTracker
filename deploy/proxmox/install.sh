#!/usr/bin/env bash
# Install Ad Astra as an always-on service on a fresh Debian 13 (trixie) LXC or VM. Run as root.
#
#   bash install.sh                 # clones main
#   ADASTRA_REF=some-branch bash install.sh
#
# Layout:
#   /opt/adastra            git checkout + .venv + frontend/build (owned by the adastra user)
#   /var/lib/adastra        GT_ROOT: data/ (database, backups, image cache) and .env (HoYoLAB cookies, mode 600)
#   adastra.service         uvicorn on 0.0.0.0:${ADASTRA_PORT:-8765}, restarts on failure, starts on boot
#   adastra-update          pull, back up the DB, reinstall, rebuild the frontend, restart
#   adastra-backup          consistent SQLite copy into /var/lib/adastra/data/backups/server (daily timer)
#
# Safe to re-run: it only (re)writes the scripts and units and leaves data/ and .env alone.
set -euo pipefail

REPO_URL="${ADASTRA_REPO:-https://github.com/snowie-ctrl/GenshinTracker.git}"
REF="${ADASTRA_REF:-main}"
PORT="${ADASTRA_PORT:-8765}"
APP=/opt/adastra
DATA=/var/lib/adastra

[ "$(id -u)" -eq 0 ] || { echo "run as root" >&2; exit 1; }

export DEBIAN_FRONTEND=noninteractive
apt-get update -q
apt-get install -y -q git python3 python3-venv python3-pip nodejs npm sqlite3 ca-certificates

id adastra >/dev/null 2>&1 || useradd --system --home-dir "$DATA" --shell /usr/sbin/nologin adastra
install -d -o adastra -g adastra -m 750 "$DATA" "$DATA/data"
install -d -o adastra -g adastra -m 755 "$APP"
if [ ! -f "$DATA/.env" ]; then
  install -o adastra -g adastra -m 600 /dev/null "$DATA/.env"
fi
echo "PORT=$PORT" > /etc/default/adastra

# ---- update script (also does the first checkout) ----
cat > /usr/local/sbin/adastra-update <<EOF
#!/usr/bin/env bash
# Update Ad Astra to the latest commit of its branch and restart it.  Usage: adastra-update [ref]
set -euo pipefail
REF="\${1:-\$(runuser -u adastra -- git -C $APP rev-parse --abbrev-ref HEAD 2>/dev/null || echo $REF)}"
[ "\$REF" = "HEAD" ] && REF=$REF
as_app() { runuser -u adastra -- "\$@"; }
if [ ! -d $APP/.git ]; then
  as_app git clone --quiet "$REPO_URL" $APP
fi
as_app git -C $APP fetch --quiet origin
as_app git -C $APP checkout --quiet "\$REF"
as_app git -C $APP reset --quiet --hard "origin/\$REF"
if [ -f $DATA/data/tracker.db ]; then /usr/local/sbin/adastra-backup pre-update; fi
[ -x $APP/.venv/bin/python ] || as_app python3 -m venv $APP/.venv
as_app $APP/.venv/bin/pip install --quiet --upgrade pip
as_app $APP/.venv/bin/pip install --quiet -e $APP/backend
cd $APP/frontend
as_app env HOME=$DATA npm ci --no-audit --no-fund --loglevel=error
as_app env HOME=$DATA npm run build --silent
if systemctl is-enabled --quiet adastra 2>/dev/null; then systemctl restart adastra; fi
echo "Ad Astra is at \$(runuser -u adastra -- git -C $APP log -1 --format='%h %s')"
EOF
chmod 755 /usr/local/sbin/adastra-update

# ---- backup script ----
cat > /usr/local/sbin/adastra-backup <<EOF
#!/usr/bin/env bash
# Consistent copy of the live database (safe while the app runs). Keeps the newest 14.  Usage: adastra-backup [label]
set -euo pipefail
DIR=$DATA/data/backups/server
install -d -o adastra -g adastra -m 750 "\$DIR"
OUT="\$DIR/tracker-\$(date +%Y%m%d-%H%M%S)\${1:+-\$1}.db"
runuser -u adastra -- sqlite3 $DATA/data/tracker.db ".backup '\$OUT'"
ls -1t "\$DIR"/tracker-*.db | tail -n +15 | xargs -r rm --
echo "\$OUT"
EOF
chmod 755 /usr/local/sbin/adastra-backup

# ---- systemd units ----
cat > /etc/systemd/system/adastra.service <<EOF
[Unit]
Description=Ad Astra (GenshinTracker)
After=network-online.target
Wants=network-online.target

[Service]
User=adastra
Group=adastra
EnvironmentFile=/etc/default/adastra
Environment=GT_ROOT=$DATA
Environment=PYTHONUNBUFFERED=1
WorkingDirectory=$APP/backend
ExecStart=$APP/.venv/bin/uvicorn app.main:create_app --factory --host 0.0.0.0 --port \${PORT}
Restart=always
RestartSec=5
NoNewPrivileges=yes
PrivateTmp=yes
ProtectSystem=strict
ReadWritePaths=$DATA
ProtectHome=yes

[Install]
WantedBy=multi-user.target
EOF

cat > /etc/systemd/system/adastra-backup.service <<EOF
[Unit]
Description=Back up the Ad Astra database

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/adastra-backup daily
EOF

cat > /etc/systemd/system/adastra-backup.timer <<EOF
[Unit]
Description=Daily Ad Astra database backup

[Timer]
OnCalendar=*-*-* 03:30
Persistent=true

[Install]
WantedBy=timers.target
EOF

systemctl daemon-reload
/usr/local/sbin/adastra-update "$REF"
systemctl enable --now adastra adastra-backup.timer
echo "Ad Astra installed. It listens on port $PORT. Put the HoYoLAB values in $DATA/.env or connect from Settings."
