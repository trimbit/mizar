# Security Policy

## Supported Versions

Security fixes are provided for the latest release and the active `main` branch
of Mizar on **Apple Silicon Macs running macOS 15.0 (Sequoia) or later**.

| Version | Supported |
|---------|-----------|
| `main` / latest release | Yes |
| Older tags / forks | No |

## Reporting a Vulnerability

**Please do not report security vulnerabilities through public GitHub issues,
discussions, or pull requests.**

Instead, report vulnerabilities privately through **GitHub Security Advisories**:

- https://github.com/trimbit/mizar/security/advisories/new

To help us reproduce and resolve the issue quickly, please include:
- Mizar version or exact Git commit SHA (`git rev-parse HEAD`)
- macOS version and Apple Silicon hardware model
- Affected component (e.g., Web UI `:47990`, WebRTC `/play`, `/api/files/*`,
  RTSP/Moonlight pairing, Unix control IPC, virtual display helper, or installer)
- Step-by-step reproduction instructions or minimal proof of concept
- Expected security impact and any suggested remediation

### Response Expectations

- **Acknowledgment:** Within **72 hours** of submission
- **Initial Triage & Severity Assessment:** Within **7 days**
- **Remediation & Coordinated Disclosure:** We aim to prepare a fix and publish
  a security advisory within **30 days** for confirmed vulnerabilities,
  coordinating disclosure timing with the reporter.

## Security Model & Core Trust Boundaries

Mizar is a single-user, local-first macOS streaming server. Its server-enforced
security model centers on three explicit boundaries:

### 1. Local Trusted Control vs. Remote Administrator Access
- **Local Trusted Control (`local-auth.token` & Unix Socket IPC):**
  - `mizar-core` publishes a per-process 256-bit random hex token (`local-auth.token`,
    `0600` owner-only, non-symlink) and a same-UID Unix domain socket
    (`/tmp/mizar-<uid>/control.sock`, `0700` dir / `0600` socket, `getpeereid()` check).
  - HTTP `X-Mizar-Local-Token` authentication is strictly limited to loopback peers
    (`127.0.0.1`, `::1`, `::ffff:127.0.0.1`), requires a single header match
    (never query parameters or cookies), and enforces same-origin CSRF checks on
    state-changing requests.
  - **Initial Administrator Setup (`POST /api/password` / IPC `setup_credentials`):**
    Initial setup over HTTP strictly requires trusted loopback `X-Mizar-Local-Token`
    authorization (or same-UID Unix socket IPC), serialized under a shared
    credential mutation lock. Remote, LAN, or unauthenticated initial setup
    requests are always rejected (`401 Unauthorized`), and duplicate setup attempts
    after credentials exist are rejected (`400 Bad Request`).
- **Optional Remote Browser Access (Local-Only by Default Until Configured):**
  - Remote browser login (`POST /api/login`) and remote `/play` access remain
    disabled until the host owner creates remote administrator credentials from
    the local macOS console.
  - Session cookies (`mizar_session`, `HttpOnly; Secure; SameSite=Lax`) are bound
    to the credential fingerprint and revoked **immediately** upon `POST /api/logout`,
    credential rotation (`POST /api/password`), or `POST /api/auth/revoke-sessions`.
    Revocation also ends the WebRTC streams started with the revoked logins.
  - New passwords are stored as a salted scrypt hash. A password set in an earlier
    version keeps its salted SHA-256 hash until it is changed.
  - After ten failed logins an address waits one minute, doubling with each
    further failure up to 15 minutes (`429` with `Retry-After`). Behind a reverse
    proxy or tunnel all visitors share the proxy's address.
  - HTML pages carry a Content Security Policy that allows scripts, requests and
    frames from the host itself only.

### 2. Browser `/play` Streaming Session Isolation from Admin Routes
- Port `47990` serves both `/play` WebRTC streaming and administrative APIs over
  HTTPS, with server-enforced session scoping (`scope: "play"` vs `scope: "admin"`):
  - Signing in via `/play` (`/login?next=/play`) issues a **`play`-scoped session**
    that can access `/play`, `/api/webrtc/*`, `/api/files/{list,download,upload/*}`,
    `/api/covers/*`, `/api/auth/status`, and `/api/logout`.
  - **`play`-scoped sessions are strictly blocked (`403 Forbidden`)** from all
    administrative endpoints, including configuration (`GET/POST /api/config`,
    `POST /api/files/config`), credential management (`POST /api/password`),
    Moonlight pairing (`POST /api/pin`, `/api/clients/*`), application editing
    (`/api/apps*`, `/api/covers/upload`), host lifecycle (`POST /api/restart`,
    `POST /api/shutdown`, `POST /api/sessions/disconnect-all`,
    `POST /api/auth/revoke-sessions`), and host diagnostics/logs (`/api/status`,
    `/api/doctor`, `/api/diagnostics`, `/api/logs`).
- **Do not expose `:47990` directly to the public internet.** Keep it restricted
  to a trusted LAN or private VPN (such as WireGuard or Tailscale). If remote
  browser access without VPN is required, place a reverse proxy in front of
  Mizar that strictly restricts public access to `/play` and `/api/webrtc/*`
  with independent strong authentication and rate limiting (see
  [docs/webrtc-public-direct.md](docs/webrtc-public-direct.md)).

### 3. Clipboard Sync & Sandboxed File Transfer Controls
- **Runtime-Enforced Feature Switches:**
  - `clipboard_sync` (default `enabled`): disabling stops the macOS worker, drops pending output
    and strips clipboard capabilities from `/api/webrtc/config`. It also disables
    clipboard negotiation in `/api/webrtc/offer` and rejects all clipboard blob
    and clipboard file-offer downloads (`403 Forbidden`, `clipboard_sync_disabled`).
  - `web_file_transfer` (default `enabled`): disabling immediately takes effect
    in-memory, hides file transfer capabilities in `/api/webrtc/config`, aborts
    active staging uploads, stops subsequent download chunks, and rejects all `/api/files/*` endpoints
    (`403 Forbidden`, `file_transfer_disabled`).
- **Sandboxed File Transfer (`web_files`):**
  - Confined by default to **`~/Downloads/Mizar`** (overridable within bounds
    via `web_file_transfer_dir`).
  - Full `$HOME` browsing (`web_files_allow_home`) is **disabled by default**.
  - Enforces canonical path resolution, rejects path traversal and symlink escapes
    outside the allowed root, blocks reserved filenames, and maintains a strict
    sensitive-path blacklist covering `.ssh`, `.gnupg`, `.aws`, `.kube`, `.docker`,
    `Library/Keychains`, `Library/LaunchAgents`, shell history files, active TLS
    keys/certs, `mizar.conf`, `mizar_state.json`, `web_sessions.json`, and
    `local-auth.token`.

### 4. WebRTC ICE/TURN & Optional Virtual Gamepad Boundary
- WebRTC media and data channels are encrypted end-to-end with DTLS-SRTP.
  When TURN is enabled with `webrtc_turn_secret`, Mizar issues short-lived
  HMAC-SHA1 ephemeral credentials and masks secrets in `GET /api/config` and
  diagnostics bundles. UPnP defaults to **`disabled`**.
- Keyboard, mouse, audio, video, HDR virtual displays, and WebRTC streaming all
  work with standard macOS security settings intact. Only the optional virtual
  HID gamepad (`IOHIDUserDevice`) requires the restricted
  `com.apple.developer.hid.virtual.device` entitlement (AMFI disabled).

### 5. Local Credentials & Pairing State
- Paired Moonlight client certificates, TLS keys, loopback auth token, and Web
  UI credential hashes are stored in `~/Library/Application Support/Mizar/`
  (`mizar_state.json`, `local-auth.token`, and `credentials/`). Protect
  `~/Library/Application Support/Mizar/` with user-only filesystem permissions
  and never include these files in bug reports or commits.
