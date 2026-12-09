"""
gunicorn.conf.py
================
Zero-downtime Gunicorn configuration for Smart HRMS (AWS EC2 / Render).

Key zero-downtime provisions:
1. preload_app = False:
   Required for zero-downtime `kill -HUP <master_pid>` reloads. New workers
   spawn and import the updated codebase while old workers finish active
   requests cleanly before exiting.
2. graceful_timeout = 30:
   Allows up to 30 seconds for in-flight requests (check-ins, exports, payroll)
   to complete during worker rotation or shutdown.
3. post_fork DB pool disposal:
   Ensures each forked worker initializes its own PostgreSQL connection pool
   instead of sharing file descriptors across processes.
"""

import multiprocessing
import os

bind = f"0.0.0.0:{os.environ.get('PORT', '8000')}"
workers = int(os.environ.get("WEB_CONCURRENCY", max(2, min(4, multiprocessing.cpu_count() * 2))))
worker_class = "gthread"
threads = int(os.environ.get("GUNICORN_THREADS", 2))

timeout = int(os.environ.get("GUNICORN_TIMEOUT", 60))
graceful_timeout = int(os.environ.get("GUNICORN_GRACEFUL_TIMEOUT", 30))
keepalive = int(os.environ.get("GUNICORN_KEEPALIVE", 5))

# Recycle workers periodically to prevent long-term memory bloat
max_requests = int(os.environ.get("GUNICORN_MAX_REQUESTS", 1000))
max_requests_jitter = int(os.environ.get("GUNICORN_MAX_REQUESTS_JITTER", 100))

# CRITICAL: Must be False so SIGHUP reloads pick up new code on disk
preload_app = False

pidfile = os.environ.get("GUNICORN_PIDFILE", "/tmp/smart-hrms-gunicorn.pid")
accesslog = "-"
errorlog = "-"
loglevel = os.environ.get("GUNICORN_LOG_LEVEL", "warning")


def post_fork(server, worker):
    """Dispose inherited SQLAlchemy pools cleanly after fork."""
    try:
        from wsgi import app
        from app.extensions.database import db
        with app.app_context():
            db.engine.dispose()
    except Exception:
        pass
