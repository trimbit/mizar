#!/bin/bash
set -euo pipefail

# Standalone, isolated runtime smoke test for a packaged Mizar.app bundle.
# Copies Mizar.app to a temporary directory outside the repository, runs mizar-core
# with isolated HOME, ports, and Unix control socket, verifies bundled assets/API/covers,
# and verifies that removing bundled resources fails explicitly without dev/repo fallback.
# Never modifies /Applications/Mizar.app, host ~/Library/Application Support/Mizar, or build/.

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_PATH="${MIZAR_BUILD_DIR:-$REPO_DIR/build}/Mizar.app"

usage() {
    cat <<'EOF'
Usage: ./scripts/smoke-test-app.sh [options]

Copies a built Mizar.app bundle into an isolated temporary directory outside the
repository and verifies standalone runtime asset resolution and negative fallback guards.

Options:
  --app <path>    Path to Mizar.app bundle (default: build/Mizar.app)
  -h, --help      Show this help message
EOF
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --app)
            [ "$#" -ge 2 ] || { echo "error: --app requires a value" >&2; exit 1; }
            shift; APP_PATH="$1" ;;
        -h|--help) usage; exit 0 ;;
        *) usage >&2; echo "error: unknown option: $1" >&2; exit 1 ;;
    esac
    shift
done

[ -d "$APP_PATH" ] || { echo "error: Mizar.app bundle not found at $APP_PATH" >&2; exit 1; }
[ -x "$APP_PATH/Contents/MacOS/mizar-core" ] || { echo "error: missing mizar-core executable in $APP_PATH" >&2; exit 1; }

SMOKE_ROOT="$(mktemp -d /tmp/mizar-smoke.XXXXXX)"
cleanup() {
    rm -rf "$SMOKE_ROOT"
}
trap cleanup EXIT

case "$SMOKE_ROOT" in
    "$REPO_DIR"*)
        echo "error: temporary smoke directory ($SMOKE_ROOT) must be outside repository ($REPO_DIR)" >&2
        exit 1
        ;;
esac

for language in en zh-Hans; do
    for table in Localizable InfoPlist; do
        plutil -lint -s "$APP_PATH/Contents/Resources/$language.lproj/$table.strings"
    done
done

echo "[smoke] Copying $APP_PATH to isolated directory $SMOKE_ROOT ..."
STANDALONE_APP="$SMOKE_ROOT/standalone/Mizar.app"
BROKEN_APP="$SMOKE_ROOT/broken/Mizar.app"
mkdir -p "$(dirname "$STANDALONE_APP")" "$(dirname "$BROKEN_APP")"
ditto "$APP_PATH" "$STANDALONE_APP"
ditto "$APP_PATH" "$BROKEN_APP"
rm -rf "$BROKEN_APP/Contents/Resources/assets"

python3 - "$SMOKE_ROOT" "$STANDALONE_APP" "$BROKEN_APP" <<'PY'
import concurrent.futures
import http.client
import json
import os
import random
import re
import signal
import socket
import ssl
import subprocess
import sys
import time
from pathlib import Path

smoke_root = Path(sys.argv[1]).resolve()
standalone_app = Path(sys.argv[2]).resolve()
broken_app = Path(sys.argv[3]).resolve()

PNG_MAGIC = b"\x89PNG\r\n\x1a\n"


def can_bind_port_block(base_port: int) -> bool:
    sockets = []
    try:
        for port in range(base_port - 5, base_port + 23):
            s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
            s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            s.bind(("0.0.0.0", port))
            sockets.append(s)
        return True
    except OSError:
        return False
    finally:
        for s in sockets:
            try:
                s.close()
            except OSError:
                pass


def pick_free_base_port() -> int:
    for _ in range(120):
        candidate = random.randint(32000, 58000)
        if can_bind_port_block(candidate):
            return candidate
    raise RuntimeError("Unable to find a free contiguous port block for smoke test")


def tail_log(log_path: Path, lines: int = 50) -> str:
    if not log_path.exists():
        return "(no log file)"
    content = log_path.read_text(errors="replace").splitlines()
    return "\n".join(content[-lines:])


def query_control_socket(sock_path: Path, payload: dict) -> dict:
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
        s.settimeout(2.0)
        s.connect(str(sock_path))
        s.sendall((json.dumps(payload) + "\n").encode("utf-8"))
        chunks = []
        while True:
            data = s.recv(4096)
            if not data:
                break
            chunks.append(data)
            if b"\n" in data:
                break
    raw = b"".join(chunks).decode("utf-8").strip()
    return json.loads(raw)


def https_request(
    method: str,
    port: int,
    path: str,
    body: bytes | str | None = None,
    headers: dict[str, str] | None = None,
) -> tuple[int, list[tuple[str, str]], bytes]:
    ctx = ssl._create_unverified_context()
    conn = http.client.HTTPSConnection("127.0.0.1", port, timeout=5.0, context=ctx)
    try:
        payload = body.encode("utf-8") if isinstance(body, str) else body
        conn.request(method, path, body=payload, headers=headers or {})
        resp = conn.getresponse()
        resp_body = resp.read()
        return resp.status, resp.getheaders(), resp_body
    finally:
        conn.close()


def https_get(port: int, path: str, headers: dict[str, str] | None = None) -> tuple[int, dict[str, str], bytes]:
    status, raw_headers, body = https_request("GET", port, path, headers=headers)
    return status, {k.lower(): v for k, v in raw_headers}, body


def extract_session_cookie(raw_headers: list[tuple[str, str]]) -> str:
    for k, v in raw_headers:
        if k.lower() == "set-cookie":
            m = re.search(r"mizar_session=([A-Za-z0-9]+)", v)
            if m:
                return m.group(1)
    return ""


def write_isolated_conf(home_dir: Path, base_port: int) -> Path:
    cfg_dir = home_dir / "Library" / "Application Support" / "Mizar"
    cfg_dir.mkdir(parents=True, exist_ok=True)
    conf_path = cfg_dir / "mizar.conf"
    conf_path.write_text(
        f"port = {base_port}\n"
        "upnp = disabled\n"
        "system_tray = disabled\n"
        "clipboard_sync = disabled\n"
        "address_family = ipv4\n"
        "min_log_level = info\n",
        encoding="utf-8",
    )
    return cfg_dir


def start_core(app_bundle: Path, home_dir: Path, sock_path: Path, log_path: Path) -> subprocess.Popen:
    env = os.environ.copy()
    env["HOME"] = str(home_dir)
    env["MIZAR_HOST_MANAGED"] = "1"
    env["MIZAR_CONTROL_SOCKET"] = str(sock_path)
    env["MIZAR_CORE_GENERATION"] = "1"
    env["MIZAR_INSTANCE_ID"] = f"smoke-{home_dir.name}"
    # Remove any ambient MIZAR_* or SUNSHINE_* path overrides from the environment
    for key in list(env.keys()):
        if key.startswith("SUNSHINE_") or key in ("MIZAR_RUNTIME_ASSETS_DIR", "MIZAR_CONFIG_DIR"):
            del env[key]

    log_file = open(log_path, "wb")
    proc = subprocess.Popen(
        [str(app_bundle / "Contents" / "MacOS" / "mizar-core")],
        cwd=str(smoke_root),
        env=env,
        stdout=log_file,
        stderr=subprocess.STDOUT,
    )
    proc._smoke_log_file = log_file  # type: ignore[attr-defined]
    return proc


def stop_core(proc: subprocess.Popen, sock_path: Path | None = None) -> None:
    try:
        if proc.poll() is None and sock_path is not None and sock_path.exists():
            try:
                query_control_socket(sock_path, {"cmd": "shutdown"})
            except Exception:
                pass
            try:
                proc.wait(timeout=8.0)
            except subprocess.TimeoutExpired:
                pass
        if proc.poll() is None:
            proc.send_signal(signal.SIGTERM)
            try:
                proc.wait(timeout=8.0)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait(timeout=5.0)
    finally:
        log_file = getattr(proc, "_smoke_log_file", None)
        if log_file is not None:
            log_file.close()


def wait_for_ready(proc: subprocess.Popen, sock_path: Path, token_path: Path, web_port: int, log_path: Path, timeout: float = 25.0) -> str:
    deadline = time.monotonic() + timeout
    last_err = "not started"
    while time.monotonic() < deadline:
        if proc.poll() is not None:
            raise RuntimeError(
                f"mizar-core exited prematurely with code {proc.returncode}\n--- log tail ---\n{tail_log(log_path)}"
            )
        if sock_path.exists() and token_path.exists():
            token = token_path.read_text(encoding="utf-8").strip()
            if token:
                try:
                    status = query_control_socket(sock_path, {"cmd": "status"})
                    if status.get("ok") is True:
                        https_get(web_port, "/")
                        return token
                    last_err = f"control status not ok: {status}"
                except Exception as exc:
                    last_err = str(exc)
        time.sleep(0.2)
    raise RuntimeError(
        f"Timed out waiting for mizar-core readiness ({last_err})\n--- log tail ---\n{tail_log(log_path)}"
    )


def run_positive_smoke() -> list[str]:
    print("[smoke] 1/3 Verifying relocated intact Mizar.app bundle...")
    base_port = pick_free_base_port()
    web_port = base_port + 1
    home_dir = smoke_root / "home-ok"
    cfg_dir = write_isolated_conf(home_dir, base_port)
    sock_path = smoke_root / "ok.sock"
    log_path = smoke_root / "core-ok.log"
    token_path = cfg_dir / "local-auth.token"
    assets_root = standalone_app / "Contents" / "Resources" / "assets"

    proc = start_core(standalone_app, home_dir, sock_path, log_path)
    try:
        token = wait_for_ready(proc, sock_path, token_path, web_port, log_path)
        auth_headers = {"X-Mizar-Local-Token": token}

        # 1. Bundled admin index.html
        status, headers, body = https_get(web_port, "/")
        assert status == 200, f"GET / expected 200, got {status}"
        assert headers.get("content-type", "").startswith("text/html"), f"Unexpected GET / content-type: {headers}"
        expected_index = (assets_root / "web" / "index.html").read_bytes()
        assert body == expected_index, "GET / body did not match bundled Contents/Resources/assets/web/index.html"

        # 2. Bundled static JS/CSS assets referenced by index.html
        index_text = body.decode("utf-8", errors="replace")
        asset_paths = sorted(set(re.findall(r'(?:src|href)="\.?(/assets/[^"]+)"', index_text)))
        assert asset_paths, "No /assets/* static references found in bundled index.html"
        for asset_url in asset_paths[:6]:
            a_status, _, a_body = https_get(web_port, asset_url)
            assert a_status == 200, f"GET {asset_url} expected 200, got {a_status}"
            expected_asset = (assets_root / "web" / asset_url.lstrip("/")).read_bytes()
            assert a_body == expected_asset, f"GET {asset_url} body mismatch with bundled file"

        if (assets_root / "web" / "manifest.webmanifest").is_file():
            m_status, _, m_body = https_get(web_port, "/manifest.webmanifest")
            assert m_status == 200, f"GET /manifest.webmanifest expected 200, got {m_status}"
            assert m_body == (assets_root / "web" / "manifest.webmanifest").read_bytes()

        # 3. Unauthorized /play rejected, authorized /play served from bundle
        unauth_status, _, _ = https_get(web_port, "/play")
        assert unauth_status in (302, 307, 401, 403), f"Unauthenticated GET /play expected auth rejection, got {unauth_status}"

        play_status, play_headers, play_body = https_get(web_port, "/play", headers=auth_headers)
        assert play_status == 200, f"Authorized GET /play expected 200, got {play_status}"
        assert play_headers.get("content-type", "").startswith("text/html"), f"Unexpected /play content-type: {play_headers}"
        expected_play = (assets_root / "web" / "index.html").read_bytes()
        assert play_body == expected_play, "GET /play body did not match bundled index.html"

        # 4. First-run apps.json generation & /api/apps
        generated_apps = cfg_dir / "apps.json"
        assert generated_apps.is_file(), f"Expected first-run apps.json at {generated_apps}"
        assert generated_apps.read_bytes() == (assets_root / "apps.json").read_bytes(), (
            "Generated apps.json did not match bundled Contents/Resources/assets/apps.json"
        )
        apps_status, _, apps_body = https_get(web_port, "/api/apps", headers=auth_headers)
        assert apps_status == 200, f"GET /api/apps expected 200, got {apps_status}"
        apps_json = json.loads(apps_body.decode("utf-8"))
        app_names = [a.get("name") for a in apps_json.get("apps", [])]
        assert len(apps_json["appIds"]) == len(app_names)
        assert "Desktop" in app_names, f"Expected 'Desktop' in /api/apps, got {app_names}"

        # 5. Cover resolution from bundled assets (/api/covers/0 -> desktop.png)
        cover_status, cover_headers, cover_body = https_get(web_port, "/api/covers/0", headers=auth_headers)
        assert cover_status == 200, f"GET /api/covers/0 expected 200, got {cover_status}"
        assert cover_headers.get("content-type", "").startswith("image/png"), f"Unexpected cover content-type: {cover_headers}"
        assert cover_body.startswith(PNG_MAGIC), "Cover response is not a valid PNG"
        assert cover_body == (assets_root / "desktop.png").read_bytes(), (
            "GET /api/covers/0 did not match bundled Contents/Resources/assets/desktop.png"
        )

        # 6. Local control Unix socket responds cleanly with unified IPC contract fields (09)
        ipc_status = query_control_socket(sock_path, {"cmd": "status"})
        assert ipc_status.get("ok") is True, f"Unexpected IPC status response: {ipc_status}"
        ipc_data = ipc_status.get("data", {})
        assert ipc_data.get("instanceId") == f"smoke-{home_dir.name}", f"Unexpected IPC instanceId: {ipc_data}"
        assert ipc_data.get("pid") == proc.pid, f"Unexpected IPC pid: {ipc_data}"
        assert ipc_data["streamEvents"] == [] and not ipc_data["pairingPending"]
        assert ipc_data.get("generation") == 1, f"Unexpected IPC generation: {ipc_data}"
        assert ipc_data.get("readiness") == "ready", f"Unexpected IPC readiness: {ipc_data}"
        assert ipc_data.get("httpReady") is True, f"Unexpected IPC httpReady: {ipc_data}"
        assert ipc_data.get("localAuthTokenReady") is True, f"Unexpected IPC localAuthTokenReady: {ipc_data}"
        assert ipc_data.get("credentialsConfigured") is False, f"Expected unconfigured fresh host: {ipc_data}"

        # 7. Initial admin setup security (05a/05b): reject unauthenticated & bad-token HTTP setup,
        #    allow trusted loopback local-token setup, and reject duplicate initial setup.
        same_origin = f"https://127.0.0.1:{web_port}"
        csrf_json_headers = {
            "Content-Type": "application/json",
            "Origin": same_origin,
            "Sec-Fetch-Site": "same-origin",
        }
        setup_payload = json.dumps({
            "currentUsername": "",
            "currentPassword": "",
            "newUsername": "smokeadmin",
            "newPassword": "SmokePassword!123",
            "confirmNewPassword": "SmokePassword!123",
        })

        st_unauth, _, body_unauth = https_get(web_port, "/api/auth/status")
        assert st_unauth == 200, f"GET /api/auth/status expected 200, got {st_unauth}"
        auth_unauth = json.loads(body_unauth.decode("utf-8"))
        assert auth_unauth.get("authenticated") is False, f"Unexpected unauth status: {auth_unauth}"
        assert auth_unauth.get("credentialsConfigured") is False, f"Unexpected creds status: {auth_unauth}"
        assert auth_unauth.get("remoteAccessEnabled") is False, f"Unexpected remoteAccessEnabled: {auth_unauth}"

        st_local, _, body_local = https_get(web_port, "/api/auth/status", headers=auth_headers)
        assert st_local == 200, f"Local-token GET /api/auth/status expected 200, got {st_local}"
        auth_local = json.loads(body_local.decode("utf-8"))
        assert auth_local.get("authenticated") is True and auth_local.get("authMethod") == "local-token", (
            f"Unexpected local-token auth status: {auth_local}"
        )
        assert auth_local.get("credentialsConfigured") is False

        no_tok_status, _, _ = https_request("POST", web_port, "/api/password", setup_payload, headers=csrf_json_headers)
        assert no_tok_status == 401, f"Unauthenticated POST /api/password must return 401, got {no_tok_status}"

        bad_tok_headers = {**csrf_json_headers, "X-Mizar-Local-Token": "0" * 64}
        bad_tok_status, _, _ = https_request("POST", web_port, "/api/password", setup_payload, headers=bad_tok_headers)
        assert bad_tok_status == 401, f"Wrong-token POST /api/password must return 401, got {bad_tok_status}"

        good_tok_headers = {**csrf_json_headers, **auth_headers}
        ok_setup_status, _, ok_setup_body = https_request(
            "POST", web_port, "/api/password", setup_payload, headers=good_tok_headers
        )
        assert ok_setup_status == 200, (
            f"Authorized local-token POST /api/password expected 200, got {ok_setup_status}: {ok_setup_body!r}"
        )
        assert json.loads(ok_setup_body.decode("utf-8")).get("status") is True

        st_after, _, body_after = https_get(web_port, "/api/auth/status", headers=auth_headers)
        assert st_after == 200
        auth_after = json.loads(body_after.decode("utf-8"))
        assert auth_after.get("credentialsConfigured") is True
        assert auth_after.get("remoteAccessEnabled") is True
        assert auth_after["remoteAccessAllowed"] and auth_after["networkListening"]
        assert query_control_socket(sock_path, {"cmd": "status"})["data"]["remoteAccessEnabled"]

        # Exercise the same routes and optimistic edits as the admin console.
        def admin_json(method, path, data=None, etag=None):
            headers = dict(good_tok_headers)
            if etag:
                headers["If-Match"] = etag
            status, reply_headers, body = https_request(
                method, web_port, path, json.dumps(data) if data is not None else None, headers
            )
            assert status == 200, f"{method} {path} returned {status}"
            return json.loads(body), {k.lower(): v for k, v in reply_headers}

        devices, _ = admin_json("GET", "/api/clients/list")
        assert not devices["named_certs"] and isinstance(devices["browserSessions"], list)
        host, _ = admin_json("GET", "/api/status")
        assert not host["activeSessions"] and not host["pairingPending"]
        assert host["hostMetrics"]["memoryBytes"] > 0 and not host["runningAppId"]
        settings, _ = admin_json("GET", "/api/config")
        assert settings["schema"]["encoder"]["state"] in ("pending", "ready", "display", "failed")
        assert "webrtc_turn_secret" not in settings["schema"]["startupValues"]
        doctor, _ = admin_json("GET", "/api/doctor")
        web = next(item for item in doctor["network"]["listeners"] if item["service"] == "web")
        assert web["port"] == web_port and web["state"] == "bound"
        assert admin_json("GET", "/api/history")[0]["entries"] == []
        admin_json("POST", "/api/history", {"enabled": False, "retentionDays": 3})
        assert admin_json("GET", "/api/history")[0] == {"enabled": False, "retentionDays": 3, "entries": []}
        # A fresh instance has no pending pairing and cannot revoke a nonexistent client.
        assert admin_json("POST", "/api/pin", {"pin": "0000", "name": "Smoke"})[0]["status"] is False
        assert admin_json("POST", "/api/clients/unpair", {"uuid": "missing"})[0]["status"] is False

        def app_list():
            listing, headers = admin_json("GET", "/api/apps")
            return [entry["name"] for entry in listing["apps"]], headers["etag"]

        original, etag = app_list()
        admin_json("POST", "/api/apps", {"index": -1, "name": "Smoke"}, etag)
        added, etag = app_list()
        assert added == original + ["Smoke"]
        order = [len(original)] + list(range(len(original)))
        admin_json("POST", "/api/apps/reorder", {"order": order}, etag)
        added, etag = app_list()
        assert added == ["Smoke"] + original
        index = added.index("Smoke")
        admin_json("POST", "/api/apps", {"index": index, "name": "Edited"}, etag)
        edited, etag = app_list()
        assert edited == ["Edited"] + original
        admin_json("DELETE", f"/api/apps/{edited.index('Edited')}", etag=etag)
        assert app_list()[0] == original

        logs, _ = admin_json("GET", "/api/logs?format=json&tail=10")
        assert logs["redacted"] is True and isinstance(logs["lines"], list)
        diagnostics, _ = admin_json("GET", "/api/diagnostics")
        assert diagnostics["product"] == "Mizar"
        report = json.dumps(diagnostics)
        assert token not in report and json.loads(setup_payload)["newPassword"] not in report
        print("[smoke] Admin pairing guards, app edits, logs and diagnostics verified.")

        # Exercise the actual worker, not just the persisted preference.
        def capabilities():
            status, _, body = https_get(web_port, "/api/webrtc/config", headers=good_tok_headers)
            assert status == 200
            data = json.loads(body)
            caps = data["capabilities"]
            assert caps["clipboard"] == data["clipboardEnabled"]
            assert caps["fileTransfer"] == data["fileTransferEnabled"]
            return caps

        def observe_policy():
            for _ in range(8):
                capabilities()
                status, _, _ = https_get(web_port, "/api/files/list", headers=good_tok_headers)
                assert status in (200, 403), f"Unexpected file service result during toggle: {status}"

        assert not capabilities()["clipboard"]
        assert capabilities()["canConfigureUploadDir"]
        with concurrent.futures.ThreadPoolExecutor(max_workers=1) as pool:
            observer = pool.submit(observe_policy)
            for enabled in (True, False, True, False):
                changes = {
                    "port": str(base_port), "upnp": "disabled", "system_tray": "disabled",
                    "clipboard_sync": "enabled" if enabled else "disabled",
                    "web_file_transfer": "enabled" if enabled else "disabled",
                }
                status, _, _ = https_request("POST", web_port, "/api/config", json.dumps(changes), good_tok_headers)
                assert status == 200
                caps = capabilities()
                assert caps["clipboard"] is enabled and caps["fileTransfer"] is enabled
                assert proc.poll() is None, "Toggling features must not restart the core"
                expected = 200 if enabled else 403
                assert https_get(web_port, "/api/files/list", headers=good_tok_headers)[0] == expected
            observer.result(timeout=30)
        print("[smoke]   OK: clipboard and file transfer toggled under concurrent reads without restarting.")
        changes["web_file_transfer"] = "enabled"
        assert https_request("POST", web_port, "/api/config", json.dumps(changes), good_tok_headers)[0] == 200

        dup_setup_status, _, _ = https_request("POST", web_port, "/api/password", setup_payload, headers=good_tok_headers)
        assert dup_setup_status in (400, 401), f"Duplicate initial setup must be rejected, got {dup_setup_status}"

        # 8. /play session scope isolation & immediate revocation (10)
        import uuid
        browser_key = str(uuid.uuid4())
        login_payload = json.dumps({
            "browserKey": browser_key,
            "deviceName": "Smoke tablet",
            "username": "smokeadmin",
            "password": "SmokePassword!123",
            "rememberMe": True,
            "scope": "play",
        })
        play_login_status, play_login_headers, play_login_body = https_request(
            "POST", web_port, "/api/login", login_payload, headers=csrf_json_headers
        )
        assert play_login_status == 200, (
            f"POST /api/login (scope=play) expected 200, got {play_login_status}: {play_login_body!r}"
        )
        play_cookie = extract_session_cookie(play_login_headers)
        assert len(play_cookie) == 64, f"Expected 64-char mizar_session cookie, got {play_cookie!r}"
        play_cookie_headers = {**csrf_json_headers, "Cookie": f"mizar_session={play_cookie}"}

        st_play_auth, _, body_play_auth = https_get(web_port, "/api/auth/status", headers=play_cookie_headers)
        assert st_play_auth == 200
        play_auth = json.loads(body_play_auth.decode("utf-8"))
        assert play_auth.get("sessionScope") == "play", f"Unexpected play auth status: {play_auth}"
        assert play_auth.get("canAdmin") is False and play_auth.get("canStream") is True

        webrtc_cfg_status, _, play_cfg = https_get(web_port, "/api/webrtc/config", headers=play_cookie_headers)
        assert not json.loads(play_cfg)["capabilities"]["canConfigureUploadDir"]
        assert webrtc_cfg_status == 200, f"Play session GET /api/webrtc/config expected 200, got {webrtc_cfg_status}"

        admin_cfg_status, _, _ = https_get(web_port, "/api/config", headers=play_cookie_headers)
        assert admin_cfg_status == 403, f"Play session GET /api/config must be forbidden (403), got {admin_cfg_status}"

        play_restart_status, _, _ = https_request("POST", web_port, "/api/restart", "{}", headers=play_cookie_headers)
        assert play_restart_status == 403, f"Play session POST /api/restart must be forbidden (403), got {play_restart_status}"

        grants = admin_json("GET", "/api/clients/list")[0]["browserSessions"]
        assert len(grants) == 1 and grants[0]["name"] == "Smoke tablet"
        assert grants[0]["network"] == "loopback" and grants[0]["scope"] == "play"
        assert browser_key not in json.dumps(grants)
        device_id = grants[0]["deviceId"]
        assert admin_json("POST", "/api/auth/rename-browser", {"id": device_id, "name": "Desk"})[0]["status"]
        assert admin_json("GET", "/api/clients/list")[0]["browserSessions"][0]["alias"] == "Desk"

        revoke_status, _, _ = https_request("POST", web_port, "/api/auth/revoke-sessions", "{}", headers=good_tok_headers)
        assert revoke_status == 200, f"POST /api/auth/revoke-sessions expected 200, got {revoke_status}"

        post_revoke_status, _, _ = https_get(web_port, "/api/webrtc/config", headers=play_cookie_headers)
        assert post_revoke_status == 401, f"Revoked play session must return 401, got {post_revoke_status}"

        # 9. IPC restart lifecycle contract (03/09): cmd=restart returns structured metadata and exits with code 85
        restart_reply = query_control_socket(sock_path, {"cmd": "restart"})
        assert restart_reply.get("ok") is True, f"Unexpected IPC restart reply: {restart_reply}"
        restart_data = restart_reply.get("data", {})
        assert restart_data.get("restarting") is True, f"Unexpected IPC restart data: {restart_data}"
        assert restart_data.get("instanceId") == f"smoke-{home_dir.name}"
        assert restart_data.get("pid") == proc.pid
        assert restart_data.get("generation") == 1
        restart_rc = proc.wait(timeout=10.0)
        assert restart_rc == 85, f"IPC cmd=restart expected exit code 85, got {restart_rc}"

        print(
            f"[smoke]   OK: admin HTML, {min(len(asset_paths), 6)} static assets, authorized /play, "
            "first-run apps.json, PNG cover, initial-setup auth, /play session isolation & revocation, "
            "and IPC status/restart(exit 85) verified."
        )
        return asset_paths
    except Exception:
        print(f"[smoke] Positive test failed. Core log tail:\n{tail_log(log_path)}", file=sys.stderr)
        raise
    finally:
        stop_core(proc, sock_path)


def verify_local_only_states() -> None:
    # Reuse only the credentials generated by the isolated positive case.
    home = smoke_root / "home-ok"
    cfg = home / "Library" / "Application Support" / "Mizar"
    sock = smoke_root / "local.sock"
    log = smoke_root / "local.log"
    for bind, policy, listening in (("127.0.0.1", "lan", False), ("0.0.0.0", "pc", True)):
        port = pick_free_base_port()
        (cfg / "mizar.conf").write_text(
            f"port = {port}\nbind_address = {bind}\norigin_web_ui_allowed = {policy}\n"
            "upnp = disabled\nsystem_tray = disabled\nclipboard_sync = disabled\n",
            encoding="utf-8",
        )
        proc = start_core(standalone_app, home, sock, log)
        try:
            token = wait_for_ready(proc, sock, cfg / "local-auth.token", port + 1, log)
            for path in ("/api/auth/status", "/api/status"):
                status, _, body = https_get(port + 1, path, {"X-Mizar-Local-Token": token})
                assert status == 200
                state = json.loads(body)
                assert state["credentialsConfigured"] and not state["remoteAccessEnabled"]
                assert state["networkListening"] is listening
                assert state["remoteAccessAllowed"] is (policy == "lan")
            assert not query_control_socket(sock, {"cmd": "status"})["data"]["remoteAccessEnabled"]
            # Exercise response-completion-driven HTTP exit paths (no fixed 150ms sleep)
            if bind == "127.0.0.1":
                r_status, _, r_body = https_request(
                    "POST",
                    port + 1,
                    "/api/restart",
                    "{}",
                    {"X-Mizar-Local-Token": token, "Content-Type": "application/json"},
                )
                assert r_status == 200, f"HTTP POST /api/restart expected 200, got {r_status}"
                r_json = json.loads(r_body)
                assert r_json.get("status") is True and r_json.get("restarting") is True, f"Unexpected HTTP restart reply: {r_json}"
                assert proc.wait(timeout=10.0) == 85, "HTTP POST /api/restart must exit with code 85"
            else:
                s_status, _, s_body = https_request(
                    "POST",
                    port + 1,
                    "/api/shutdown",
                    "",
                    {"X-Mizar-Local-Token": token},
                )
                assert s_status == 200, f"HTTP POST /api/shutdown expected 200, got {s_status}"
                s_json = json.loads(s_body)
                assert s_json.get("status") is True, f"Unexpected HTTP shutdown reply: {s_json}"
                assert proc.wait(timeout=10.0) == 0, "HTTP POST /api/shutdown must exit cleanly with code 0"
        finally:
            stop_core(proc, sock)
    print("[smoke]   OK: local-only listener, access policy, and HTTP restart(85)/shutdown(0) agree across HTTP and IPC.")


def run_negative_missing_assets_fresh() -> None:
    print("[smoke] 2/3 Verifying missing bundled assets fails explicitly on first run (no apps.json fallback)...")
    base_port = pick_free_base_port()
    home_dir = smoke_root / "home-missing-fresh"
    cfg_dir = write_isolated_conf(home_dir, base_port)
    sock_path = smoke_root / "mf.sock"
    log_path = smoke_root / "core-missing-fresh.log"

    proc = start_core(broken_app, home_dir, sock_path, log_path)
    try:
        try:
            rc = proc.wait(timeout=12.0)
        except subprocess.TimeoutExpired:
            raise RuntimeError(
                "mizar-core unexpectedly stayed running when bundled assets and apps.json were missing "
                f"(possible fallback to repo/dev assets)\n--- log tail ---\n{tail_log(log_path)}"
            )
        assert rc == 66, f"Missing bundled apps.json must exit 66, got {rc}"
        assert not (cfg_dir / "apps.json").exists(), (
            "apps.json was unexpectedly created despite Contents/Resources/assets being deleted (fallback leak!)"
        )
        assert not sock_path.exists(), (
            "Control socket was unexpectedly created despite missing bundled apps.json"
        )
        log_text = log_path.read_text(errors="replace")
        expected_missing_path = str(broken_app / "Contents" / "Resources" / "assets" / "apps.json")
        assert "Failed to apply config" in log_text and expected_missing_path in log_text, (
            f"Expected explicit missing bundled apps.json error for {expected_missing_path}\n--- log tail ---\n{tail_log(log_path)}"
        )
        print(
            f"[smoke]   OK: mizar-core aborted startup (exit {rc}) with explicit missing-asset error "
            "and did not fall back to repo/dev apps.json."
        )
    finally:
        stop_core(proc, sock_path)


def run_negative_missing_assets_seeded(known_asset_paths: list[str]) -> None:
    print("[smoke] 3/3 Verifying missing bundled web/cover assets return explicit errors (no dev fallback)...")
    base_port = pick_free_base_port()
    web_port = base_port + 1
    home_dir = smoke_root / "home-missing-seeded"
    cfg_dir = write_isolated_conf(home_dir, base_port)
    (cfg_dir / "apps.json").write_text(
        json.dumps({"apps": [{"name": "Desktop", "image-path": "desktop.png"}]}),
        encoding="utf-8",
    )
    sock_path = smoke_root / "ms.sock"
    log_path = smoke_root / "core-missing-seeded.log"
    token_path = cfg_dir / "local-auth.token"

    proc = start_core(broken_app, home_dir, sock_path, log_path)
    try:
        token = wait_for_ready(proc, sock_path, token_path, web_port, log_path)
        auth_headers = {"X-Mizar-Local-Token": token}

        idx_status, _, idx_body = https_get(web_port, "/")
        assert idx_status == 500, f"Expected GET / to fail with 500 when bundled web assets removed, got {idx_status}"
        assert b"Web UI asset missing" in idx_body, f"Unexpected GET / error body: {idx_body!r}"

        play_status, _, play_body = https_get(web_port, "/play", headers=auth_headers)
        assert play_status == 500, f"Expected GET /play to fail with 500 when bundled web assets removed, got {play_status}"
        assert b"Web UI asset missing" in play_body, f"Unexpected GET /play error body: {play_body!r}"

        cover_status, _, _ = https_get(web_port, "/api/covers/0", headers=auth_headers)
        assert cover_status == 404, f"Expected GET /api/covers/0 to fail with 404 when bundled cover removed, got {cover_status}"

        if known_asset_paths:
            asset_status, _, _ = https_get(web_port, known_asset_paths[0])
            assert asset_status == 404, (
                f"Expected GET {known_asset_paths[0]} to return 404 when bundled web assets removed, got {asset_status}"
            )

        # Verify IPC cmd=shutdown returns structured metadata and exits cleanly with code 0 (distinct from restart=85)
        shutdown_reply = query_control_socket(sock_path, {"cmd": "shutdown"})
        assert shutdown_reply.get("ok") is True and shutdown_reply.get("data", {}).get("shuttingDown") is True, (
            f"Unexpected IPC shutdown reply: {shutdown_reply}"
        )
        shutdown_rc = proc.wait(timeout=10.0)
        assert shutdown_rc == 0, f"IPC cmd=shutdown expected exit code 0, got {shutdown_rc}"

        print(
            "[smoke]   OK: missing bundled HTML, /play, static asset, and cover returned explicit 500/404 "
            "without fallback, and IPC shutdown exited cleanly (0)."
        )
    except Exception:
        print(f"[smoke] Negative seeded test failed. Core log tail:\n{tail_log(log_path)}", file=sys.stderr)
        raise
    finally:
        stop_core(proc, sock_path)


asset_paths = run_positive_smoke()
verify_local_only_states()
run_negative_missing_assets_fresh()
run_negative_missing_assets_seeded(asset_paths)
print("[smoke] All standalone Mizar.app smoke checks passed.")
PY
