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

echo "[smoke] Copying $APP_PATH to isolated directory $SMOKE_ROOT ..."
STANDALONE_APP="$SMOKE_ROOT/standalone/Mizar.app"
BROKEN_APP="$SMOKE_ROOT/broken/Mizar.app"
mkdir -p "$(dirname "$STANDALONE_APP")" "$(dirname "$BROKEN_APP")"
ditto "$APP_PATH" "$STANDALONE_APP"
ditto "$APP_PATH" "$BROKEN_APP"
rm -rf "$BROKEN_APP/Contents/Resources/assets"

python3 - "$SMOKE_ROOT" "$STANDALONE_APP" "$BROKEN_APP" <<'PY'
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


def https_get(port: int, path: str, headers: dict | None = None) -> tuple[int, dict[str, str], bytes]:
    ctx = ssl._create_unverified_context()
    conn = http.client.HTTPSConnection("127.0.0.1", port, timeout=5.0, context=ctx)
    try:
        conn.request("GET", path, headers=headers or {})
        resp = conn.getresponse()
        body = resp.read()
        resp_headers = {k.lower(): v for k, v in resp.getheaders()}
        return resp.status, resp_headers, body
    finally:
        conn.close()


def write_isolated_conf(home_dir: Path, base_port: int) -> Path:
    cfg_dir = home_dir / "Library" / "Application Support" / "Mizar"
    cfg_dir.mkdir(parents=True, exist_ok=True)
    conf_path = cfg_dir / "mizar.conf"
    conf_path.write_text(
        f"port = {base_port}\n"
        "upnp = disabled\n"
        "system_tray = disabled\n"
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
        expected_play = (assets_root / "web" / "play.html").read_bytes()
        assert play_body == expected_play, "GET /play body did not match bundled play.html"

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
        assert "Desktop" in app_names, f"Expected 'Desktop' in /api/apps, got {app_names}"

        # 5. Cover resolution from bundled assets (/api/covers/0 -> desktop.png)
        cover_status, cover_headers, cover_body = https_get(web_port, "/api/covers/0", headers=auth_headers)
        assert cover_status == 200, f"GET /api/covers/0 expected 200, got {cover_status}"
        assert cover_headers.get("content-type", "").startswith("image/png"), f"Unexpected cover content-type: {cover_headers}"
        assert cover_body.startswith(PNG_MAGIC), "Cover response is not a valid PNG"
        assert cover_body == (assets_root / "desktop.png").read_bytes(), (
            "GET /api/covers/0 did not match bundled Contents/Resources/assets/desktop.png"
        )

        # 6. Local control Unix socket responds cleanly
        ipc_status = query_control_socket(sock_path, {"cmd": "status"})
        assert ipc_status.get("ok") is True, f"Unexpected IPC status response: {ipc_status}"

        print(
            f"[smoke]   OK: admin HTML, {min(len(asset_paths), 6)} static assets, authorized /play, "
            "first-run apps.json, PNG cover, and Unix IPC verified."
        )
        return asset_paths
    except Exception:
        print(f"[smoke] Positive test failed. Core log tail:\n{tail_log(log_path)}", file=sys.stderr)
        raise
    finally:
        stop_core(proc, sock_path)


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

        print("[smoke]   OK: missing bundled HTML, /play, static asset, and cover returned explicit 500/404 without fallback.")
    except Exception:
        print(f"[smoke] Negative seeded test failed. Core log tail:\n{tail_log(log_path)}", file=sys.stderr)
        raise
    finally:
        stop_core(proc, sock_path)


asset_paths = run_positive_smoke()
run_negative_missing_assets_fresh()
run_negative_missing_assets_seeded(asset_paths)
print("[smoke] All standalone Mizar.app smoke checks passed.")
PY
