#!/usr/bin/env bash
# ==============================================================================
# scripts/zero_downtime_deploy.sh
# ==============================================================================
# Zero-downtime rolling reload script for Smart HRMS on AWS EC2.
#
# Usage:
#   bash scripts/zero_downtime_deploy.sh
# ==============================================================================
set -euo pipefail

APP_DIR="${APP_DIR:-/var/www/smart-hrms}"
VENV_DIR="${VENV_DIR:-$APP_DIR/venv}"
PID_FILE="${GUNICORN_PIDFILE:-/tmp/smart-hrms-gunicorn.pid}"
READY_URL="${READY_URL:-http://127.0.0.1:8000/ready}"

cd "$APP_DIR"
source "$VENV_DIR/bin/activate"

echo "[1/5] Pulling latest code..."
git pull origin main

echo "[2/5] Installing production dependencies..."
pip install -r requirements/production.txt --quiet

echo "[3/5] Running pre-flight DB & app boot check (before touching live workers)..."
FLASK_ENV=production python -c "from wsgi import app; print('Pre-flight OK:', app.name)"

echo "[4/5] Performing zero-downtime Gunicorn worker reload (SIGHUP)..."
if [ -f "$PID_FILE" ] && kill -0 "$(cat "$PID_FILE")" 2>/dev/null; then
    # New workers load updated code while old workers finish in-flight requests
    kill -HUP "$(cat "$PID_FILE")"
else
    echo "Gunicorn master PID not found — starting via systemd..."
    sudo systemctl restart smart-hrms
fi

echo "[5/5] Verifying readiness probe at $READY_URL..."
for i in $(seq 1 20); do
    STATUS=$(curl -s -o /dev/null -w "%{http_code}" "$READY_URL" || true)
    if [ "$STATUS" = "200" ]; then
        echo "Readiness check passed (HTTP 200)."
        break
    fi
    if [ "$i" -eq 20 ]; then
        echo "ERROR: Readiness check failed after reload (HTTP $STATUS)."
        exit 1
    fi
    sleep 1
done

echo "Restarting background scheduler worker..."
sudo systemctl restart smart-hrms-scheduler

echo "Zero-downtime deploy complete!"
