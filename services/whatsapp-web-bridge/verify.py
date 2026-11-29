"""Read-only process/authentication verification; never pair or send a message."""

import argparse
import json
from pathlib import Path
import subprocess
from urllib.error import HTTPError
from urllib.request import HTTPRedirectHandler, ProxyHandler, Request, build_opener


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--https", action="store_true")
    args = parser.parse_args()
    root = Path("/opt/openbsp/whatsapp-web-staging")
    env = dict(
        line.split("=", 1)
        for line in (root / "runtime.env").read_text().splitlines()
        if line and not line.startswith("#")
    )
    token = env["BRIDGE_TOKEN"]
    container_id = subprocess.check_output(
        ["docker", "compose", "ps", "-q", "bridge"], cwd=root, text=True
    ).strip()
    if not container_id:
        raise SystemExit("Staging bridge container is not running")
    # Capture inspection privately: its environment contains the shared token.
    info = json.loads(subprocess.check_output(["docker", "inspect", container_id], text=True))[0]
    config = info["Config"]
    host = info["HostConfig"]
    settings = dict(value.split("=", 1) for value in config["Env"])
    checks = {
        "direct-chat-only ingress policy": config["Labels"].get("biz.vastech.openbsp.policy") == "direct-only-v1",
        "healthy process": info["State"]["Health"]["Status"] == "healthy",
        "non-root read-only runtime": config["User"] == "65532:65532" and host["ReadonlyRootfs"],
        "512 MiB and half-core limits": host["Memory"] == 536870912 and host["MemorySwap"] == 536870912 and host["NanoCpus"] == 500000000,
        "staging session storage only": settings.get("DATABASE_URL") == "file:/data/whatsmeow.db" and any(m["Source"] == str(root / "data") and m["Destination"] == "/data" for m in info["Mounts"]),
        "no default backend receiver": settings.get("OPENBSP_URL", "") == "",
        "no production service credentials": not any(key.startswith(("SUPABASE_", "META_", "INSTAGRAM_", "CLOUDAMQP_")) for key in settings),
        "dedicated token": settings.get("BRIDGE_TOKEN") == token and len(token) == 64,
        "loopback-only diagnostic port": host["PortBindings"] == {"8081/tcp": [{"HostIp": "127.0.0.1", "HostPort": "8096"}]},
        "no production database network": set(info["NetworkSettings"]["Networks"]) == {"proxy_default", "openbsp-whatsapp-web-staging_bridge-private"},
        "payload logging disabled": host["LogConfig"]["Type"] == "none",
    }
    for label, passed in checks.items():
        if not passed:
            raise SystemExit("FAIL isolation check: " + label)
        print("PASS " + label)
    origin = (
        "https://socialbase.socialconnect.vastech.biz/whatsapp-web-staging"
        if args.https
        else "http://127.0.0.1:8096"
    )
    opener = build_opener(NoRedirect(), ProxyHandler({}))
    checks = [
        ("missing bearer", None, "GET", 401),
        ("wrong bearer", "wrong-staging-probe-token", "GET", 401),
        ("authenticated nonexistent session", token, "GET", 404),
        ("unauthorized pairing blocked", None, "POST", 401),
    ]
    for label, credential, method, expected in checks:
        path = "/sessions" if method == "POST" else "/sessions/__openbsp_health_probe__"
        request = Request(origin + path, method=method)
        if credential:
            request.add_header("Authorization", "Bearer " + credential)
        try:
            with opener.open(request, timeout=10) as response:
                status = response.status
        except HTTPError as error:
            status = error.code
            error.close()
        if status != expected:
            raise SystemExit(f"FAIL {label}: HTTP {status}, expected {expected}")
        print(f"PASS {label}: HTTP {status}")
    print("No pairing or message-send operation was authorized")


if __name__ == "__main__":
    main()
