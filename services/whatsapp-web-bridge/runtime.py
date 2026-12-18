"""Explicit isolated bridge runtime selection; staging remains the default."""
import os
from pathlib import Path

ENVIRONMENT = os.environ.get("WHATSAPP_WEB_ENVIRONMENT", "staging")
if ENVIRONMENT not in ("staging", "production"):
    raise SystemExit("WHATSAPP_WEB_ENVIRONMENT must be staging or production")
ROOT = Path("/opt/openbsp/whatsapp-web-" + ENVIRONMENT)
PROJECT = "openbsp-whatsapp-web-" + ENVIRONMENT
PORT = "8097" if ENVIRONMENT == "production" else "8096"
ORIGIN = "https://socialbase.socialconnect.vastech.biz/whatsapp-web-" + ENVIRONMENT
