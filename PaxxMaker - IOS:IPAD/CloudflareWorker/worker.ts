/**
 * PaxxMaker Cloudflare Worker — APNs Push Relay
 *
 * Endpoints:
 *   POST /register-device    — iOS app registers APNs device token (alert notifications)
 *   POST /register-activity  — iOS app registers Live Activity push token (progress updates)
 *   POST /update             — Python script on printer sends status → Live Activity push
 *   POST /unregister-device  — iOS app removes device token on printer removal
 *   POST /cleanup            — iOS app removes all KV entries for a secret (printer deletion)
 *   GET  /install            — curl | sh installer (bash + Python bridge embedded)
 *
 * Required Cloudflare secrets (wrangler secret put):
 *   APNS_PRIVATE_KEY  — full .p8 file content including header/footer lines
 *
 * Required environment variables (wrangler.toml [vars]):
 *   APNS_KEY_ID       — 10-char key ID from Apple Developer portal
 *   APNS_TEAM_ID      — 10-char Team ID
 *   APNS_BUNDLE_ID    — e.g. com.paxxmaker.u1
 *
 * Required KV binding (wrangler.toml [[kv_namespaces]]):
 *   TOKENS_KV         — stores tokens per secret
 *
 * KV key format (secret is a 32-char random string, unique per user per printer):
 *   device:{secret}    → JSON array of APNs device tokens (alert push)
 *   activity:{secret}  → JSON array of Live Activity push tokens
 *   locale:{secret}    → preferred locale string (e.g. "de-DE")
 *
 * No secret validation stored in KV — wrong secret simply returns empty arrays,
 * so no pushes are sent. This prevents the "first-secret-wins" lock-out that
 * would occur when many users share the same printer name (e.g. "Snapmaker U1").
 */

export interface Env {
  TOKENS_KV: KVNamespace;
  APNS_PRIVATE_KEY: string;
  APNS_KEY_ID: string;
  APNS_TEAM_ID: string;
  APNS_BUNDLE_ID: string;
}

// ─── JWT cache (per isolate) ──────────────────────────────────────────────────
let _cachedJWT: string | null = null;
let _jwtCreatedAt = 0;
let _cachedKey: CryptoKey | null = null;

async function getJWT(env: Env): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  if (_cachedJWT && now - _jwtCreatedAt < 45 * 60) return _cachedJWT;
  // Das JWT ueber KV zwischen allen Isolates/Colos teilen: Cloudflare verteilt
  // Requests auf viele Instanzen, und wenn jede ihr eigenes JWT signiert,
  // drosselt APNs mit "429 TooManyProviderTokenUpdates" (Apple erwartet
  // Wiederverwendung fuer 20-60 min).
  try {
    const stored = await env.TOKENS_KV.get("jwt:apns");
    if (stored) {
      const { t, iat } = JSON.parse(stored) as { t: string; iat: number };
      if (t && now - iat < 45 * 60) {
        _cachedJWT = t;
        _jwtCreatedAt = iat;
        return t;
      }
    }
  } catch { /* KV-Lesefehler -> unten frisch signieren */ }
  if (!_cachedKey) _cachedKey = await importP8Key(env.APNS_PRIVATE_KEY);
  _cachedJWT = await signJWT(_cachedKey, env.APNS_KEY_ID, env.APNS_TEAM_ID);
  _jwtCreatedAt = now;
  try {
    await env.TOKENS_KV.put("jwt:apns", JSON.stringify({ t: _cachedJWT, iat: now }),
                            { expirationTtl: 45 * 60 });
  } catch { /* best effort */ }
  return _cachedJWT;
}

async function importP8Key(pem: string): Promise<CryptoKey> {
  const b64 = pem
    .replace(/-----BEGIN PRIVATE KEY-----/, "")
    .replace(/-----END PRIVATE KEY-----/, "")
    .replace(/\s+/g, "");
  const raw = Uint8Array.from(atob(b64), (c) => c.charCodeAt(0));
  return crypto.subtle.importKey(
    "pkcs8",
    raw.buffer,
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["sign"]
  );
}

function b64u(buf: ArrayBuffer | Uint8Array): string {
  const b = buf instanceof Uint8Array ? buf : new Uint8Array(buf);
  return btoa(Array.from(b, (x) => String.fromCharCode(x)).join(""))
    .replace(/\+/g, "-")
    .replace(/\//g, "_")
    .replace(/=/g, "");
}

async function signJWT(key: CryptoKey, kid: string, iss: string): Promise<string> {
  const enc = new TextEncoder();
  const hdr = b64u(enc.encode(JSON.stringify({ alg: "ES256", kid })));
  const pay = b64u(enc.encode(JSON.stringify({ iss, iat: Math.floor(Date.now() / 1000) })));
  const msg = `${hdr}.${pay}`;
  const sig = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, enc.encode(msg));
  return `${msg}.${b64u(sig)}`;
}

async function getReason(resp: Response): Promise<string | undefined> {
  try { return ((await resp.json()) as { reason?: string }).reason; } catch { return undefined; }
}

// ─── Live Activity push ───────────────────────────────────────────────────────
// contentState must match PaxxMakerWidgetAttributes.ContentState in the iOS app:
//   { printState, progress, progressFile?, extruderTemp, bedTemp, timeElapsed, filename? }
async function sendLiveActivityPush(
  env: Env,
  token: string,
  contentState: Record<string, unknown>,
  event: string,
  sandbox: boolean
): Promise<{ ok: boolean; status: number; reason?: string }> {
  const jwt = await getJWT(env);
  const isEnd = event === "complete" || event === "error" || event === "cancelled";
  const now = Math.floor(Date.now() / 1000);

  const payload: Record<string, unknown> = {
    aps: {
      timestamp: now,
      event: isEnd ? "end" : "update",
      "content-state": contentState,
      "stale-date": now + 300,
      ...(isEnd ? { "dismissal-date": now + 30 } : {}),
    },
  };

  const apnsHost = sandbox ? "api.sandbox.push.apple.com" : "api.push.apple.com";
  const resp = await fetch(`https://${apnsHost}/3/device/${token}`, {
    method: "POST",
    headers: {
      authorization: `bearer ${jwt}`,
      "apns-topic": `${env.APNS_BUNDLE_ID}.push-type.liveactivity`,
      "apns-push-type": "liveactivity",
      "apns-priority": "10",
      "content-type": "application/json",
    },
    body: JSON.stringify(payload),
  });

  if (resp.status === 200) return { ok: true, status: 200 };
  return { ok: false, status: resp.status, reason: await getReason(resp) };
}

// ─── Alert push (for complete/error when app is in background/killed) ─────────
async function sendAlertPush(
  env: Env,
  token: string,
  title: string,
  body: string,
  sandbox: boolean,
  printerId: string,
  event: string,
  urgent = false
): Promise<{ ok: boolean; status: number }> {
  const jwt = await getJWT(env);
  const payload = {
    aps: {
      alert: { title, body },
      sound: "default",
      // time-sensitive breaks through Focus (not the mute switch). Only for
      // events that need a person AND devices that opted in (urgent:<secret>).
      "interruption-level": urgent ? "time-sensitive" : "active",
      "content-available": 1,   // wakes app in background to end matching Live Activity
    },
    printer_id: printerId,
    event,
  };

  const apnsHost = sandbox ? "api.sandbox.push.apple.com" : "api.push.apple.com";
  const resp = await fetch(`https://${apnsHost}/3/device/${token}`, {
    method: "POST",
    headers: {
      authorization: `bearer ${jwt}`,
      "apns-topic": env.APNS_BUNDLE_ID,
      "apns-push-type": "alert",
      "apns-priority": "10",
      "apns-expiration": String(Math.floor(Date.now() / 1000) + 3600),
      "content-type": "application/json",
    },
    body: JSON.stringify(payload),
  });

  return { ok: resp.status === 200, status: resp.status };
}

// ─── Dead token filter ────────────────────────────────────────────────────────
const DEAD_REASONS = new Set(["BadDeviceToken", "Unregistered", "DeviceTokenNotForTopic", "ExpiredToken"]);

// ─── Python bridge script generator (v2 — stable) ────────────────────────────
// Design fixes vs v1:
//   - flock single-instance lock: duplicate starts exit immediately, so no
//     process pile-up can ever crash the printer again
//   - every error is logged (rotating, hard-capped 64 KB on tmpfs)
//   - startup connectivity check makes "nothing arrives" visible instantly
//   - exponential backoff; end events (complete/error/cancelled) are retried
//     for up to 1 h instead of being lost
// NOTE: keep in sync with the reference copy paxxmaker_bridge.py in the repo.
function generatePythonBridge(printerId: string, workerUrl: string, secret: string): string {
  return `#!/usr/bin/env python3
# PaxxMaker Push Bridge v2 (generiert vom Worker-Installer)
import fcntl
import json
import logging
import logging.handlers
import os
import signal
import ssl
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

MOONRAKER_URL = os.getenv("PAXX_MOONRAKER", "http://localhost:7125")
WORKER_URL    = os.getenv("PAXX_WORKER",    "${workerUrl}")
PRINTER_ID    = os.getenv("PAXX_PRINTER",   "${printerId}")
SECRET        = os.getenv("PAXX_SECRET",    "${secret}")
TLS_INSECURE  = os.getenv("PAXX_TLS_INSECURE", "0") == "1"

POLL_PRINTING_S   = 10
POLL_IDLE_S       = 30
HTTP_TIMEOUT_S    = 6
PROG_THRESHOLD    = 0.01
MAX_SILENT_S      = 240
LOCK_FILE         = "/tmp/paxxmaker_bridge.lock"
LOG_FILE          = "/tmp/paxxmaker_bridge.log"

END_EVENTS = ("complete", "error", "cancelled")

log = logging.getLogger("paxx")
log.setLevel(logging.INFO)
_fmt = logging.Formatter("%(asctime)s %(levelname)s %(message)s", "%m-%d %H:%M:%S")
_sh = logging.StreamHandler(sys.stdout)
_sh.setFormatter(_fmt)
log.addHandler(_sh)
try:
    _fh = logging.handlers.RotatingFileHandler(LOG_FILE, maxBytes=64 * 1024, backupCount=1)
    _fh.setFormatter(_fmt)
    log.addHandler(_fh)
except OSError:
    pass

def acquire_lock():
    fd = open(LOCK_FILE, "w")
    try:
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        print("PaxxMaker Bridge laeuft bereits — beende mich.")
        sys.exit(0)
    fd.write(str(os.getpid()))
    fd.flush()
    return fd

if TLS_INSECURE:
    _SSL_CTX = ssl._create_unverified_context()
else:
    _SSL_CTX = ssl.create_default_context()
_tls_hint_shown = False

def http_get_json(url):
    try:
        with urllib.request.urlopen(url, timeout=HTTP_TIMEOUT_S) as r:
            return json.loads(r.read())
    except Exception:
        return None

def post_update(payload):
    global _tls_hint_shown, _should_uninstall, PROG_THRESHOLD
    body = json.dumps(payload).encode()
    req = urllib.request.Request(
        WORKER_URL.rstrip("/") + "/update", data=body, method="POST",
        headers={"Content-Type": "application/json", "User-Agent": "paxxmaker-bridge/${BRIDGE_VERSION}"})
    try:
        with urllib.request.urlopen(req, timeout=HTTP_TIMEOUT_S, context=_SSL_CTX) as r:
            raw = r.read()
            if 200 <= r.status < 300:
                try:
                    resp = json.loads(raw)
                    if resp.get("stop"):
                        _should_uninstall = True
                    # Server-tunable progress threshold: the Worker can retune
                    # push/KV load for ALL printers via its response, no reinstall.
                    t = resp.get("prog_threshold")
                    if isinstance(t, (int, float)) and 0.005 <= t <= 0.5:
                        PROG_THRESHOLD = float(t)
                except Exception:
                    pass
                return True
            return False
    except ssl.SSLError as exc:
        if not _tls_hint_shown:
            _tls_hint_shown = True
            log.error("TLS-Fehler zum Worker: %s — fehlen CA-Zertifikate? "
                      "Notloesung: PAXX_TLS_INSECURE=1", exc)
        else:
            log.warning("TLS-Fehler: %s", exc)
    except urllib.error.HTTPError as exc:
        log.warning("Worker antwortete HTTP %d (%s)", exc.code, exc.reason)
    except Exception as exc:
        log.warning("Worker nicht erreichbar: %s", exc)
    return False

def check_worker():
    # 'ping' an /update (loest KEINE Pushes aus): liefert auch im Standby direkt
    # beim Start das stop-Signal, wenn kein Geraet mehr Push will.
    global _should_uninstall
    if post_update({"printer_id": PRINTER_ID, "secret": SECRET, "event": "ping"}):
        log.info("Worker erreichbar.")
        if _should_uninstall:
            # Gnadenfrist: Direkt nach der App-Installation kann der Geraete-
            # Token noch unterwegs sein. Erst nach 60 s erneut pruefen.
            log.info("Kein Geraet registriert — pruefe in 60 s erneut.")
            _should_uninstall = False
            time.sleep(60)
            post_update({"printer_id": PRINTER_ID, "secret": SECRET, "event": "ping"})
    else:
        log.error("Worker-Verbindungstest FEHLGESCHLAGEN — siehe Meldung oben.")


# gcode_start_byte / gcode_end_byte per file — fetched once per print.
_GCODE_RANGE_CACHE = {}

def gcode_range(filename):
    if not filename:
        return None
    if filename in _GCODE_RANGE_CACHE:
        return _GCODE_RANGE_CACHE[filename]
    r = http_get_json(MOONRAKER_URL.rstrip("/") + "/server/files/metadata?filename=" +
                      urllib.parse.quote(filename))
    rng = None
    if r:
        res = r.get("result", {}) or {}
        a, b = res.get("gcode_start_byte"), res.get("gcode_end_byte")
        if a is not None and b is not None:
            rng = (float(a), float(b))
    _GCODE_RANGE_CACHE[filename] = rng
    if len(_GCODE_RANGE_CACHE) > 20:
        _GCODE_RANGE_CACHE.clear()
    return rng
def task_config():
    """print_task_config as its own small query — folding it into the main
    status query risks the U1 truncating the response. Retried: the U1
    answers with an empty body every so often."""
    for attempt in range(3):
        if attempt:
            time.sleep(0.4)
        r = http_get_json(MOONRAKER_URL.rstrip("/") + "/printer/objects/query?print_task_config")
        if r:
            return ((r.get("result", {}) or {}).get("status", {}) or {}).get("print_task_config", {}) or {}
    return None

_EVER_OCCUPIED = [False, False, False, False]

def note_occupancy(c):
    """Remember channels that hold filament, for the whole print."""
    for i, present in enumerate(c.get("filament_exist") or []):
        if present and i < len(_EVER_OCCUPIED):
            _EVER_OCCUPIED[i] = True

def printer_fault():
    """U1 (Snapmaker's Klipper): the printer files its reason in
    exception_manager BEFORE it pauses — tangle (523/38), feed problem (525),
    spaghetti seen by the camera (532/2) … Returns (reason, message) for the
    most serious entry, e.g. ("fault:523:1:38", "detect filament tangled!"),
    or None. G-code errors (529) are an app's typo, not a reason to stop."""
    r = http_get_json(MOONRAKER_URL.rstrip("/") + "/printer/objects/query?exception_manager&print_stats")
    if not r:
        return None
    st = (r.get("result", {}) or {}).get("status", {}) or {}
    em = st.get("exception_manager") or {}
    entries = list(em.get("exceptions") or [])
    # Measured with a real tangle (head 4): the list stayed EMPTY and the
    # reason was only in print_stats.exception — counted while paused.
    ps = st.get("print_stats") or {}
    if ps.get("state") == "paused" and isinstance(ps.get("exception"), dict) and ps.get("exception"):
        entries.append(ps.get("exception"))
    best = None
    for e in entries:
        try:
            eid, idx, code, lvl = int(e.get("id")), int(e.get("index", 0)), int(e.get("code")), int(e.get("level", 2))
        except (TypeError, ValueError):
            continue
        if eid == 529 or lvl < 2:
            continue
        if best is None or lvl > best[3]:
            best = (eid, idx, code, lvl, str(e.get("message") or "")[:120])
    if not best:
        return None
    return ("fault:%d:%d:%d:%d" % (best[0], best[1], best[2], best[3]), best[4])

def pause_reason(multi_nozzle=False):
    """Why did Klipper pause? Returns e.g. "runout:2", or None when the cause is
    something else (M600, manual pause). A runout wipes EVERYTHING about that
    channel (type, vendor, spool id all go to NONE/0 — measured), so a single
    sample cannot tell it from a channel that was never loaded. What works is
    history: a channel seen holding filament earlier in this print and empty
    now. Accumulating also survives the sensor blip while loading, which made a
    snapshot taken at print start useless. extruders_used is not dependable
    either — it read [False]*4 throughout one measured print."""
    c = task_config()
    if not c:
        return None
    exist = c.get("filament_exist") or []
    for i, present in enumerate(exist):
        if not present and i < len(_EVER_OCCUPIED) and _EVER_OCCUPIED[i]:
            return ("runout:%d" % (i + 1)) if multi_nozzle else "runout"
    return None

# A head running dry does NOT necessarily need a person: the U1 first tries to
# refill it by itself (Snapmaker's filament_switch_sensor: PAUSE, then
# INNER_AUTO_REPLENISH_FILAMENT — same head from the feeder, or another head
# holding the same material and colour — then RESUME). Only when no
# replacement exists does it file the runout in exception_manager. So a
# runout pause is held back until it is clear which of the two happened.
REFILL_IDLE_S = 90      # paused, nothing going on, nothing filed: give up waiting
REFILL_MAX_S  = 600     # hard cap, whatever the printer says
_BUSY_ACTIONS = (130, 131, 132, 133, 134, 201)   # resuming, replenishing, switch check, feeding, preextruding, nozzle cooling

def runout_head(fault, reason):
    """0-based head a runout pause is about, or None for any other pause."""
    try:
        if fault:
            _, eid, idx, code, _ = fault[0].split(":")
            return int(idx) if int(eid) == 523 and int(code) == 0 else None
        if reason and reason.startswith("runout"):
            parts = reason.split(":")
            return int(parts[1]) - 1 if len(parts) > 1 else 0
    except ValueError:
        pass
    return None

def refill_check(head):
    """(gave_up, busy) while the U1 deals with an empty head. gave_up: the
    runout is filed in exception_manager — no replacement anywhere, someone has
    to load filament. busy: it is still swapping, heating or feeding."""
    r = http_get_json(MOONRAKER_URL.rstrip("/") + "/printer/objects/query?exception_manager&machine_state_manager")
    if not r:
        return (False, True)
    st = (r.get("result", {}) or {}).get("status", {}) or {}
    gave_up = False
    for e in (st.get("exception_manager") or {}).get("exceptions") or []:
        try:
            if int(e.get("id")) == 523 and int(e.get("code")) == 0 and int(e.get("index", 0)) == head:
                gave_up = True
        except (TypeError, ValueError):
            continue
    try:
        action = int((st.get("machine_state_manager") or {}).get("action_code") or 0)
    except (TypeError, ValueError):
        action = 0
    return (gave_up, action in _BUSY_ACTIONS)

def replenished_to(head):
    """Head (0-based) that took over from the empty one; the same head when it
    was refilled in place. The U1 records the swap in extruders_replenished."""
    c = task_config() or {}
    rep = c.get("extruders_replenished") or []
    try:
        return int(rep[head])
    except (IndexError, TypeError, ValueError):
        return head

def get_status():
    r = http_get_json(MOONRAKER_URL.rstrip("/") +
                      "/printer/objects/query?print_stats&display_status&virtual_sdcard&toolhead&extruder&extruder1&extruder2&extruder3&heater_bed")
    if not r:
        return None
    s  = r.get("result", {}).get("status", {})
    ps = s.get("print_stats", {}) or {}
    ds = s.get("display_status", {}) or {}
    vs = s.get("virtual_sdcard", {}) or {}
    hb = s.get("heater_bed", {}) or {}
    # Two definitions, both correct; the app lets the user pick, so send BOTH.
    # display_status.progress honours the slicer's M73 commands (what
    # Mainsail/Klipper show); virtual_sdcard.progress is the position in the
    # file (what the printer's own display shows).
    dispProg = ds.get("progress")
    progress = float(dispProg) if dispProg is not None else float(vs.get("progress") or 0.0)
    # The printer's own display measures progress across the PRINT gcode only,
    # between gcode_start_byte and gcode_end_byte — start gcode (heating,
    # levelling) and end gcode sit outside that range. Fall back to the plain
    # file position when the metadata is unavailable.
    progress_file = float(vs.get("progress") or 0.0)
    fname = ps.get("filename") or ""
    rng = gcode_range(fname)
    pos = vs.get("file_position")
    if rng and pos is not None and rng[1] > rng[0]:
        progress_file = max(0.0, min(1.0, (float(pos) - rng[0]) / (rng[1] - rng[0])))
    # Report the ACTIVE nozzle's temperature (toolhead.extruder) instead of
    # always extruder0 — matches the nozzle the app/widget highlight as in use.
    # If the active nozzle can't be determined, use the hottest one (same
    # fallback the app uses). Single-nozzle printers just report "extruder".
    active_name = (s.get("toolhead", {}) or {}).get("extruder")
    active = (s.get(active_name, {}) or {}) if active_name else {}
    if active.get("temperature") is not None:
        active_temp = float(active["temperature"])
    else:
        temps = [float((s.get(k) or {}).get("temperature"))
                 for k in ("extruder", "extruder1", "extruder2", "extruder3")
                 if (s.get(k) or {}).get("temperature") is not None]
        active_temp = max(temps) if temps else 0.0
    return {
        "multi_nozzle":   s.get("extruder1") is not None,
        "state":          ps.get("state", "standby"),
        "filename":       ps.get("filename", "") or "",
        "progress":       round(progress, 4),
        "progress_file":  round(progress_file, 4),
        "print_duration": ps.get("print_duration", 0) or 0,
        "hotend_temp":    round(float(active_temp), 1),
        "bed_temp":       round(float(hb.get("temperature") or 0.0), 1),
    }

running = True
_should_uninstall = False

def _stop(sig, frame):
    global running
    running = False

def interruptible_sleep(seconds):
    end = time.monotonic() + seconds
    while running and time.monotonic() < end:
        time.sleep(1)

def self_uninstall():
    import glob
    log.info("Kein Geraet mehr registriert — Bridge entfernt sich selbst.")
    script = os.path.abspath(__file__)
    base = os.path.dirname(script)
    targets = [script,
               os.path.join(base, "config/extended/moonraker/paxxmaker.cfg"),
               os.path.join(base, "config/paxxmaker-moonraker.conf"),
               "/etc/init.d/S99paxxmaker",
               "/tmp/paxxmaker_bridge.log", "/tmp/paxxmaker_bridge.lock"]
    # Autostart-Hooks in allen App-venvs — aber nur unsere eigenen (Marker)
    # The file is shared with PaxxMaker Auto-Shutdown: keep its block.
    for f in glob.glob("/oem/apps/*/venv/lib/python3*/site-packages/sitecustomize.py"):
        try:
            with open(f) as fh:
                cur = fh.read()
            if "PaxxMaker" not in cur:
                continue
            b_, e_ = "# PaxxMaker-AutoShutdown-BEGIN", "# PaxxMaker-AutoShutdown-END"
            keep = []
            while b_ in cur and e_ in cur[cur.index(b_):]:
                a = cur.index(b_); b = cur.index(e_, a) + len(e_)
                keep.append(cur[a:b]); cur = cur[b:]
            if keep:
                with open(f, "w") as fh:
                    fh.write("# PaxxMaker" + chr(10) + chr(10).join(keep) + chr(10))
            else:
                targets.append(f)
        except OSError:
            pass
    for f in targets:
        try: os.remove(f)
        except OSError: pass
    # systemd-Autostart entfernen (nur mit root-Rechten erfolgreich; laeuft die
    # Bridge als normaler User, genuegt das Loeschen des Scripts oben — der
    # anschliessende Prozess-Exit stoppt jegliche weitere Cloudflare-Requests).
    os.system("systemctl disable --now paxxmaker-bridge 2>/dev/null; "
              "rm -f /etc/systemd/system/paxxmaker-bridge.service 2>/dev/null; "
              "systemctl daemon-reload 2>/dev/null; "
              "crontab -l 2>/dev/null | grep -v paxxmaker_bridge | crontab - 2>/dev/null; "
              "sed -i '/paxxmaker_bridge/d' /etc/rc.local 2>/dev/null")
    os.system("sed -i '/paxxmaker-moonraker/d' \\"%s/config/moonraker.conf\\" 2>/dev/null" % base)
    # Not in the middle of a print or a pause: a Moonraker restart there made
    # energy tracking book the print as cancelled.
    st = get_status()
    if st and st.get("state") in ("printing", "paused"):
        return
    try:
        r = urllib.request.Request(MOONRAKER_URL.rstrip("/") + "/server/restart", method="POST")
        urllib.request.urlopen(r, timeout=HTTP_TIMEOUT_S)
    except Exception:
        pass

def main():
    try:
        signal.signal(signal.SIGTERM, _stop)
        signal.signal(signal.SIGINT, _stop)
        # SIGHUP ignorieren: beim Boot beendet init die rcS-Sitzung und schickt
        # HUP an deren Prozessgruppe — ohne das stirbt die Bridge nach Autostart.
        signal.signal(signal.SIGHUP, signal.SIG_IGN)
    except (ValueError, AttributeError):
        pass

    log.info("PaxxMaker Bridge v2 startet  printer=%s  worker=%s  secret=%s...",
             PRINTER_ID, WORKER_URL, SECRET[:4])
    check_worker()

    last_state    = None
    last_progress = -1.0
    last_sent_at  = 0.0
    fail_streak   = 0
    pending       = None
    refill        = None   # (head, since, status) while a runout pause is undecided

    def send(event, status, important):
        nonlocal fail_streak, pending
        ok = post_update({"printer_id": PRINTER_ID, "secret": SECRET,
                          "event": event, **status})
        if ok:
            fail_streak = 0
            if pending and pending[0] == event:
                pending = None
            log.info("Event '%s' gesendet (state=%s, %.0f%%).",
                     event, status["state"], status["progress"] * 100)
        else:
            fail_streak += 1
            if important:
                pending = (event, status, time.monotonic() + 3600)
                log.warning("Event '%s' nicht zugestellt — versuche es weiter.", event)
        return ok

    while running:
        try:
            s = get_status()
            if s is None:
                interruptible_sleep(POLL_IDLE_S)
                continue

            state = s["state"]
            prog  = s["progress"]
            now   = time.monotonic()

            if pending and now < pending[2]:
                backoff = min(600, 15 * (2 ** min(fail_streak, 6)))
                if now - last_sent_at >= backoff:
                    last_sent_at = now
                    send(pending[0], pending[1], True)
            elif pending:
                log.warning("Event '%s' nach 1 h aufgegeben.", pending[0])
                pending = None

            if state != last_state:
                event = None
                if state == "printing":
                    event = "resumed" if last_state == "paused" else "started"
                    last_progress = prog
                    if event == "started":
                        for k in range(4):
                            _EVER_OCCUPIED[k] = False
                elif state == "paused" and last_state in ("printing", None):
                    # Also when the bridge starts while the print is already
                    # paused (reinstall, restart) — otherwise that pause and
                    # its reason were never announced.
                    event = "paused"
                elif state in END_EVENTS:
                    event = state
                    last_progress = -1.0
                elif state == "standby" and last_state in ("printing", "paused"):
                    event = "cancelled"
                    last_progress = -1.0
                log.info("Statuswechsel: %s -> %s", last_state, state)
                if event:
                    last_sent_at = now
                    if event == "paused":
                        fault = printer_fault()
                        reason = fault[0] if fault else pause_reason(s.get("multi_nozzle", False))
                        if fault:
                            s = dict(s, pause_message=fault[1])
                        if reason:
                            s = dict(s, pause_reason=reason)
                        head = runout_head(fault, reason)
                        if head is not None and s.get("multi_nozzle") and not refill_check(head)[0]:
                            # The U1 may refill it by itself. The Live Activity
                            # shows the pause now; the push waits for the outcome.
                            refill = (head, now, s)
                            s = dict(s, alert="none")
                            log.info("Kopf %d leer — warte, ob der Drucker selbst nachlaedt.", head + 1)
                        else:
                            # A fault or an empty head nobody can refill needs a
                            # person; a pause without either (by hand, M600) not.
                            s = dict(s, urgent=bool(fault) or head is not None)
                    elif event == "resumed" and refill:
                        to = replenished_to(refill[0])
                        s = dict(s, replenish="%d:%d" % (refill[0] + 1, to + 1))
                        log.info("Nachgeladen: Kopf %d -> Kopf %d.", refill[0] + 1, to + 1)
                        # The empty head is out of this print now — without this
                        # every later pause was taken for its runout again.
                        if refill[0] < len(_EVER_OCCUPIED):
                            _EVER_OCCUPIED[refill[0]] = False
                        refill = None
                    elif event == "error":
                        s = dict(s, urgent=True)
                    if event != "paused" and event != "resumed":
                        refill = None
                    send(event, s, important=event in END_EVENTS or event in ("started", "paused"))
                last_state = state
                # Record occupancy on the very first printing poll too. Starting
                # the bridge mid-print resets the history one line above, and
                # without this it stayed empty until the next tick — a runout in
                # that window could not be recognised.
                if state == "printing":
                    c0 = task_config()
                    if c0:
                        note_occupancy(c0)

            elif state == "paused" and refill:
                gave_up, busy = refill_check(refill[0])
                waited = now - refill[1]
                if gave_up or waited >= REFILL_MAX_S or (not busy and waited >= REFILL_IDLE_S):
                    log.info("Kopf %d: kein Ersatz (%s) — Eingriff noetig.", refill[0] + 1,
                             "gemeldet" if gave_up else "%.0f s ohne Nachladen" % waited)
                    held = refill[2]
                    refill = None
                    last_sent_at = now
                    send("paused", dict(s, pause_reason=held.get("pause_reason", ""),
                                        pause_message=held.get("pause_message", ""), urgent=True),
                         important=True)

            elif state == "printing":
                c = task_config()
                if c:
                    note_occupancy(c)
                changed = abs(prog - last_progress) >= PROG_THRESHOLD
                stale   = (now - last_sent_at) >= MAX_SILENT_S
                if (changed or stale) and fail_streak < 8:
                    last_sent_at = now
                    if send("progress", s, important=False):
                        last_progress = prog

            if _should_uninstall:
                self_uninstall()
                return

            interruptible_sleep(POLL_PRINTING_S if state in ("printing", "paused")
                                else POLL_IDLE_S)

        except Exception:
            log.exception("Unerwarteter Fehler — mache weiter.")
            interruptible_sleep(POLL_IDLE_S)

    log.info("Beendet (Signal).")

if __name__ == "__main__":
    _lock_fd = acquire_lock()
    main()
`;
}

// One place that defines which bridge version the Worker ships. It goes into
// the notifier config so the app can spot an outdated install, and into the
// bridge's User-Agent so it is visible in the logs too.
const BRIDGE_VERSION = "2.4.3";

// Progress delta (fraction) at which the bridge sends a new /update. It is
// returned to the bridge in every /update response, so changing it here + a
// Worker deploy retunes push/KV load for ALL printers on their next tick —
// NO bridge reinstall needed. Lower = smoother Live Activity but more load.
const BRIDGE_PROG_THRESHOLD = 0.01;

// ─── Router ───────────────────────────────────────────────────────────────────
// Localized push titles. Falls back to English for unknown languages — the app
// mirrors its chosen language into the "locale:<secret>" KV entry.
const PUSH_TITLES: Record<string, Record<string, string>> = {
  complete: {
    en: "Print done ✓", de: "Druck fertig ✓", fr: "Impression terminée ✓",
    es: "Impresión lista ✓", pt: "Impressão concluída ✓", it: "Stampa completata ✓",
    zh: "打印完成 ✓", tr: "Baskı bitti ✓", ru: "Печать завершена ✓", pl: "Druk gotowy ✓" },
  error: {
    en: "Print error", de: "Druckfehler", fr: "Erreur d'impression",
    es: "Error de impresión", pt: "Erro de impressão", it: "Errore di stampa",
    zh: "打印错误", tr: "Baskı hatası", ru: "Ошибка печати", pl: "Błąd druku" },
  cancelled: {
    en: "Print cancelled", de: "Druck abgebrochen", fr: "Impression annulée",
    es: "Impresión cancelada", pt: "Impressão cancelada", it: "Stampa annullata",
    zh: "打印已取消", tr: "Baskı iptal edildi", ru: "Печать отменена", pl: "Druk anulowany" },
  // Sent when the bridge could name the cause: a nozzle this print uses
  // reports no filament.
  runout: {
    en: "Filament runout", de: "Filament leer", fr: "Filament épuisé",
    es: "Filamento agotado", pt: "Filamento esgotado", it: "Filamento esaurito",
    zh: "耗材用尽", tr: "Filament bitti", ru: "Филамент закончился", pl: "Koniec filamentu" },
  // Same, with the nozzle named right after the material — %d is the 1-based
  // nozzle. Only used on multi-nozzle printers.
  runout_nozzle: {
    en: "Filament Nozzle %d empty", de: "Filament Nozzle %d leer",
    fr: "Filament buse %d épuisé", es: "Filamento boquilla %d agotado",
    pt: "Filamento bico %d esgotado", it: "Filamento ugello %d esaurito",
    zh: "喷嘴 %d 耗材用尽", tr: "Filament Nozul %d boş", ru: "Филамент: сопло %d пусто", pl: "Filament dysza %d pusta" },
  // The printer refilled an empty head by itself (bridge 2.4.3+): %d = empty
  // head, %s = the head it continues with. Normal push, nothing to do.
  replenish_other: {
    en: "Head %d empty – continuing with head %s", de: "Kopf %d leer – weiter mit Kopf %s",
    fr: "Tête %d vide – reprise avec la tête %s", es: "Cabezal %d vacío – sigue con el cabezal %s",
    pt: "Cabeça %d vazia – continua com a cabeça %s", it: "Testina %d vuota – continua con la testina %s",
    zh: "喷头 %d 耗材用尽 – 改用喷头 %s 继续", tr: "Kafa %d boş – kafa %s ile devam ediliyor", ru: "Головка %d пуста – продолжение с головкой %s", pl: "Głowica %d pusta – kontynuacja głowicą %s" },
  replenish_same: {
    en: "Head %d refilled – printing on", de: "Kopf %d nachgeladen – Druck läuft weiter",
    fr: "Tête %d réapprovisionnée – impression en cours", es: "Cabezal %d repuesto – la impresión sigue",
    pt: "Cabeça %d reabastecida – impressão continua", it: "Testina %d rifornita – la stampa continua",
    zh: "喷头 %d 已补料 – 继续打印", tr: "Kafa %d dolduruldu – baskı sürüyor", ru: "Головка %d дозаправлена – печать продолжается", pl: "Głowica %d uzupełniona – druk trwa dalej" },
  // Prefixed to the body of every time-sensitive push.
  needs_action: {
    en: "Action needed", de: "Eingriff nötig", fr: "Intervention requise",
    es: "Se requiere intervención", pt: "Intervenção necessária", it: "Intervento richiesto",
    zh: "需要处理", tr: "Müdahale gerekli", ru: "Требуется вмешательство", pl: "Wymagana interwencja" },
  // Fallback when the cause is unknown (M600, manual pause) — no guessing.
  paused: {
    en: "Print paused", de: "Druck pausiert", fr: "Impression en pause",
    es: "Impresión en pausa", pt: "Impressão pausada", it: "Stampa in pausa",
    zh: "打印已暂停", tr: "Baskı duraklatıldı", ru: "Печать приостановлена", pl: "Druk wstrzymany" },
};

// U1 faults ("fault:<id>:<index>:<code>:<level>", from exception_manager).
// Same wording as the app (PrinterFault.swift). %d = head (1-based).
const FAULT_TITLES: Record<string, Record<string, string>> = {
  "523:38": { en: "Filament tangled – head %d", de: "Filament verheddert – Kopf %d", fr: "Filament emmêlé – tête %d", es: "Filamento enredado – cabezal %d", pt: "Filamento embaraçado – cabeça %d", it: "Filamento aggrovigliato – testina %d", zh: "耗材缠绕 – 喷头 %d", tr: "Filament dolaştı – kafa %d", ru: "Филамент запутался – головка %d", pl: "Filament splątany – głowica %d" },
  "523:0":  { en: "Filament runout – head %d", de: "Filament leer – Kopf %d", fr: "Filament épuisé – tête %d", es: "Filamento agotado – cabezal %d", pt: "Filamento esgotado – cabeça %d", it: "Filamento esaurito – testina %d", zh: "耗材用尽 – 喷头 %d", tr: "Filament bitti – kafa %d", ru: "Филамент закончился – головка %d", pl: "Koniec filamentu – głowica %d" },
  "523:48": { en: "Toolhead contact fault – clean the pogo pins", de: "Kontaktfehler am Kopf – Pogo-Pins reinigen", fr: "Défaut de contact de la tête – nettoyer les pogo pins", es: "Fallo de contacto del cabezal – limpia los pogo pins", pt: "Falha de contato da cabeça – limpe os pogo pins", it: "Errore di contatto della testina – pulisci i pogo pin", zh: "喷头接触故障 – 请清洁弹簧针", tr: "Kafa temas hatası – pogo pinlerini temizle", ru: "Ошибка контакта головки – очистите пого-пины", pl: "Błąd styku głowicy – wyczyść piny pogo" },
  "525:13": { en: "No filament at the feeder – head %d", de: "Kein Filament an der Zuführung – Kopf %d", fr: "Pas de filament à l'alimentation – tête %d", es: "Sin filamento en el alimentador – cabezal %d", pt: "Sem filamento no alimentador – cabeça %d", it: "Nessun filamento all'alimentatore – testina %d", zh: "送料器无耗材 – 喷头 %d", tr: "Besleyicide filament yok – kafa %d", ru: "Нет филамента в подающем узле – головка %d", pl: "Brak filamentu w podajniku – głowica %d" },
  "525:15": { en: "Filament residue in the feeder – head %d", de: "Filamentrest in der Zuführung – Kopf %d", fr: "Reste de filament dans l'alimentation – tête %d", es: "Restos de filamento en el alimentador – cabezal %d", pt: "Resto de filamento no alimentador – cabeça %d", it: "Residuo di filamento nell'alimentatore – testina %d", zh: "送料器内有残留耗材 – 喷头 %d", tr: "Besleyicide filament kalıntısı – kafa %d", ru: "Остатки филамента в подающем узле – головка %d", pl: "Resztki filamentu w podajniku – głowica %d" },
  "525:*":  { en: "Filament feed problem – head %d", de: "Problem bei der Filamentzuführung – Kopf %d", fr: "Problème d'alimentation du filament – tête %d", es: "Problema de alimentación de filamento – cabezal %d", pt: "Problema na alimentação do filamento – cabeça %d", it: "Problema di alimentazione del filamento – testina %d", zh: "送料异常 – 喷头 %d", tr: "Filament besleme sorunu – kafa %d", ru: "Проблема подачи филамента – головка %d", pl: "Problem z podawaniem filamentu – głowica %d" },
  "532:1":  { en: "Bed not clean", de: "Druckbett nicht sauber", fr: "Plateau pas propre", es: "Cama no limpia", pt: "Mesa não está limpa", it: "Piano non pulito", zh: "热床不干净", tr: "Tabla temiz değil", ru: "Стол загрязнён", pl: "Stół nie jest czysty" },
  "532:2":  { en: "Spaghetti detected", de: "Spaghetti erkannt", fr: "Spaghetti détecté", es: "Espaguetis detectados", pt: "Espaguete detectado", it: "Spaghetti rilevati", zh: "检测到炒面", tr: "Spagetti algılandı", ru: "Обнаружены «спагетти»", pl: "Wykryto spaghetti" },
  "532:3":  { en: "Residue on the bed detected", de: "Rückstände auf dem Bett erkannt", fr: "Résidus détectés sur le plateau", es: "Residuos detectados en la cama", pt: "Resíduos detectados na mesa", it: "Residui rilevati sul piano", zh: "检测到热床残留", tr: "Tablada kalıntı algılandı", ru: "Обнаружены остатки на столе", pl: "Wykryto resztki na stole" },
  "532:4":  { en: "Dirty nozzle detected", de: "Verschmutzte Düse erkannt", fr: "Buse sale détectée", es: "Boquilla sucia detectada", pt: "Bico sujo detectado", it: "Ugello sporco rilevato", zh: "检测到喷嘴脏污", tr: "Kirli nozul algılandı", ru: "Обнаружено загрязнённое сопло", pl: "Wykryto brudną dyszę" },
  "530:29": { en: "Manual bed levelling required", de: "Manuelles Bett-Leveling nötig", fr: "Mise à niveau manuelle du plateau requise", es: "Se requiere nivelación manual de la cama", pt: "Nivelamento manual da mesa necessário", it: "Livellamento manuale del piano necessario", zh: "需要手动调平热床", tr: "Elle tabla seviyeleme gerekli", ru: "Требуется ручное выравнивание стола", pl: "Wymagane ręczne poziomowanie stołu" },
  "531:*":  { en: "Print file could not be read", de: "Druckdatei nicht lesbar", fr: "Fichier d'impression illisible", es: "No se pudo leer el archivo", pt: "Arquivo de impressão ilegível", it: "File di stampa illeggibile", zh: "无法读取打印文件", tr: "Baskı dosyası okunamadı", ru: "Не удалось прочитать файл печати", pl: "Nie można odczytać pliku druku" },
  "*":      { en: "Printer fault: %s", de: "Druckerfehler: %s", fr: "Défaut imprimante : %s", es: "Fallo de la impresora: %s", pt: "Falha da impressora: %s", it: "Errore stampante: %s", zh: "打印机故障：%s", tr: "Yazıcı hatası: %s", ru: "Ошибка принтера: %s", pl: "Błąd drukarki: %s" },
};

function faultTitle(reason: string, message: string, lang: string): string {
  const [, id, index, code, level] = reason.split(":").map((x) => Number(x));
  const row = FAULT_TITLES[`${id}:${code}`] ?? FAULT_TITLES[`${id}:*`] ?? FAULT_TITLES["*"];
  const pad = (n: number) => String(n || 0).padStart(4, "0");
  const display = `${pad(level || 2)}-${pad(id)}-${pad(index)}-${pad(code)}`;
  const what = message ? `${message} (${display})` : display;
  return "⚠️ " + (row[lang] ?? row.en).replace("%d", String((index || 0) + 1)).replace("%s", what);
}

// Device tokens (of one printer secret) that want time-sensitive pushes.
async function setUrgent(env: Env, secret: string, token: string, want: boolean): Promise<void> {
  const key = `urgent:${secret}`;
  const list: string[] = JSON.parse((await env.TOKENS_KV.get(key)) ?? "[]");
  const has = list.includes(token);
  if (want === has) return;
  const next = want ? [...list, token] : list.filter((t) => t !== token);
  if (next.length) await env.TOKENS_KV.put(key, JSON.stringify(next));
  else await env.TOKENS_KV.delete(key);
}

function pushTitle(event: string, lang: string): string {
  const row = PUSH_TITLES[event] ?? PUSH_TITLES.cancelled;
  return row[lang] ?? row.en;
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const { pathname } = new URL(request.url);
    const method = request.method;

    // Ein kompakter Log pro Aufruf (Pfad + Absender): der User-Agent verraet,
    // ob Widget-Extension, Watch-App, iOS-App oder die Drucker-Bridge anfragt —
    // unverzichtbar, um unerklaerliche Request-Bursts zuzuordnen.
    console.log(`req ${method} ${pathname} ua=${(request.headers.get("user-agent") ?? "?").slice(0, 60)}`);

    // POST /register-device — iOS app stores APNs device token
    if (pathname === "/register-device" && method === "POST") {
      const body = await request.json() as Record<string, string>;
      const { device_token, secret } = body;
      if (!device_token || !secret) return new Response("Missing fields", { status: 400 });
      if (!/^[0-9a-f]{64}$/i.test(device_token)) return new Response("Invalid token", { status: 400 });

      const key = `device:${secret}`;
      const tokens: string[] = JSON.parse((await env.TOKENS_KV.get(key)) ?? "[]");
      const norm = device_token.toLowerCase();
      if (!tokens.includes(norm)) tokens.push(norm);
      await env.TOKENS_KV.put(key, JSON.stringify(tokens));
      if (body.locale) {
        await env.TOKENS_KV.put(`locale:${secret}`, (body.locale as string).substring(0, 10));
      }
      if (body.sandbox !== undefined) {
        await env.TOKENS_KV.put(`sandbox:${secret}`, String(body.sandbox === "true" || body.sandbox === true));
      }
      // App 1.x+: the device's choice for time-sensitive pushes. Absent (older
      // app) = leave as it is. Stored as the list of opted-in tokens, read only
      // when an urgent alert actually goes out.
      if (body.time_sensitive !== undefined) {
        const want = body.time_sensitive === "true" || (body.time_sensitive as unknown) === true;
        await setUrgent(env, secret, norm, want);
      }
      return json({ ok: true, registered: tokens.length });
    }

    // POST /register-activity — iOS app stores Live Activity push token
    if (pathname === "/register-activity" && method === "POST") {
      const body = await request.json() as Record<string, string>;
      const { activity_token, secret } = body;
      if (!activity_token || !secret) return new Response("Missing fields", { status: 400 });

      const key = `activity:${secret}`;
      const tokens: string[] = JSON.parse((await env.TOKENS_KV.get(key)) ?? "[]");
      if (!tokens.includes(activity_token)) tokens.push(activity_token);
      await env.TOKENS_KV.put(key, JSON.stringify(tokens));
      return json({ ok: true, registered: tokens.length });
    }

    // POST /update — Python script on printer sends status updates
    if (pathname === "/update" && method === "POST") {
      const body = await request.json() as Record<string, unknown>;
      const secret    = body.secret as string;
      const printerId = (body.printer_id as string) ?? "";
      const event     = (body.event as string) ?? "progress";
      const state     = (body.state as string) ?? "standby";
      const progress  = (body.progress as number) ?? 0;
      // Sent by bridge v2.1+; older bridges omit it and the app falls back.
      const progressFile = body.progress_file as number | undefined;
      // e.g. "runout:2" — only present when the bridge could name the cause.
      const pauseReason = (body.pause_reason as string) ?? "";
      // Bridge 2.3+: the printer's own text for a fault ("detect filament tangled!").
      const pauseMessage = ((body.pause_message as string) ?? "").substring(0, 120);
      // Bridge 2.4.3+: "none" = Live Activity only, the alert follows once the
      // bridge knows whether the printer refills an empty head by itself.
      const quiet = body.alert === "none";
      // Bridge 2.4.3+: "4:3" — head 4 ran dry, the printer goes on with head 3.
      const replenish = typeof body.replenish === "string" ? (body.replenish as string) : "";
      // Bridge 2.4.3+ says whether a person is needed. Older bridges announce a
      // runout before the printer tried to refill it, so their runouts stay normal.
      const urgent = typeof body.urgent === "boolean"
        ? (body.urgent as boolean)
        : event === "error" ||
          (event === "paused" && pauseReason.startsWith("fault:") && !/^fault:523:\d+:0:/.test(pauseReason));
      const hotend    = (body.hotend_temp as number) ?? 0;
      const bed       = (body.bed_temp as number) ?? 0;
      const duration  = (body.print_duration as number) ?? 0;
      const filename  = (body.filename as string) ?? "";

      if (!secret) return new Response("Missing fields", { status: 400 });

      const sandbox = (await env.TOKENS_KV.get(`sandbox:${secret}`)) === "true";

      // Klipper holds print_duration at 0 through levelling/calibration, while
      // the file pointer has already read the start gcode. Report 0 for that
      // phase so the Live Activity agrees with the app and the printer display.
      // Klipper KEEPS display_status.progress after a print ends, so a fresh
      // job reports the previous one's last M73 value until its own first M73
      // (which only arrives after calibration). A file position still at the
      // very start proves nothing has been printed yet.
      const inPreamble = duration <= 0 || (progressFile !== undefined && progressFile <= 0);
      const contentState = {
        printState:   state,
        progress:     inPreamble ? 0 : progress,
        progressFile: progressFile === undefined ? undefined : (inPreamble ? 0 : progressFile),
        extruderTemp: hotend,
        bedTemp:      bed,
        timeElapsed:  Math.floor(duration),
        // The app shows the print's name from here (the activity may have been
        // started in the background before the name was known).
        filename:     filename || undefined,
      };

      const isEnd = event === "complete" || event === "error" || event === "cancelled";
      // A pause deserves a notification (filament runout, M600, manual stop),
      // but the print is still live: the Live Activity stays up, only the
      // alert push is sent.
      const isAlert = !quiet && (isEnd || event === "paused" || (event === "resumed" && replenish !== ""));

      // ── Send Live Activity push to all registered activity tokens ──────────
      const actKey = `activity:${secret}`;
      const actTokens: string[] = JSON.parse((await env.TOKENS_KV.get(actKey)) ?? "[]");
      let activitySent = 0;

      // "ping" ist nur ein Erreichbarkeits-/stop-Check der Bridge (z. B. beim
      // Start) — nie Pushes ausloesen, sonst wuerde ein Bridge-Neustart mitten
      // im Druck die Live Activity mit standby/0% ueberschreiben.
      if (actTokens.length > 0 && event !== "ping") {
        const results = await Promise.all(
          actTokens.map((t) => sendLiveActivityPush(env, t, contentState, event, sandbox))
        );
        activitySent = results.filter((r) => r.ok).length;
        // Diagnose via `wrangler tail`: jede APNs-Antwort pro Token sichtbar.
        console.log(`LA-push event=${event} state=${state} prog=${progress} sandbox=${sandbox} ` +
          results.map((r, i) => `[${i}] ${r.ok ? "OK" : `FAIL ${r.status} ${r.reason ?? ""}`}`).join(" "));

        const liveTokens = actTokens.filter(
          (_, i) => results[i].ok || !DEAD_REASONS.has(results[i].reason ?? "")
        );
        if (liveTokens.length !== actTokens.length) {
          await env.TOKENS_KV.put(actKey, JSON.stringify(liveTokens));
        }
        // Nach dem Ende-Event sind ALLE Activity-Tokens nutzlos (die Live
        // Activity ist beendet) — immer loeschen. Sonst bleiben sie liegen und
        // kassieren beim naechsten Druck 410 ExpiredToken.
        if (isEnd) {
          await env.TOKENS_KV.delete(actKey);
        }
      }

      // ── For completion/error/pause: send alert push to device tokens ───────
      // Dedup against the Moonraker-notifier path (/apprise) — whichever
      // arrives first sends the alert, the other is skipped.
      let alertSent = 0;
      let alertDuplicate = false;
      // A runout and a manual pause both arrive as "paused". Keyed on the event
      // alone, the runout's entry swallowed any hand-made pause for the next two
      // minutes — so the cause is part of the key, and pauses expire sooner
      // (pausing twice in a row is normal; a print finishes only once).
      // pauseReason carries the nozzle ("runout:2"), so two nozzles running dry
      // shortly after one another are announced separately.
      const isRunout = event === "paused" && pauseReason.startsWith("runout");
      if (isAlert) {
        const kind = event === "paused" ? (pauseReason || "manual") : event === "resumed" ? replenish : "";
        const dedupKey = `dedup:${secret}:${event}${kind ? ":" + kind : ""}`;
        if (await env.TOKENS_KV.get(dedupKey)) {
          alertDuplicate = true;
        } else {
          // 60 s is Cloudflare's MINIMUM expirationTtl — anything lower makes
          // the PUT fail with 400 and takes the whole request down with it.
          await env.TOKENS_KV.put(dedupKey, "1",
                                  { expirationTtl: event === "paused" ? 60 : 120 });
        }
      }
      if (isAlert && !alertDuplicate) {
        const devKey = `device:${secret}`;
        const devTokens: string[] = JSON.parse((await env.TOKENS_KV.get(devKey)) ?? "[]");

        if (devTokens.length > 0) {
          const cleanName = filename.replace(/\.(gcode|gco|g)$/i, "").split("/").pop() ?? filename;
          const locale = (await env.TOKENS_KV.get(`locale:${secret}`)) ?? "en";
          const lang = locale.substring(0, 2).toLowerCase();
          // A pause with a known cause gets the precise wording; otherwise the
          // neutral one. The nozzle only matters on multi-nozzle printers.
          // The bridge sends an index only on multi-nozzle printers; naming
          // "Nozzle 1" on a single-nozzle machine would be noise.
          const nozzle = isRunout ? Number(pauseReason.split(":")[1] ?? 0) : 0;
          const titleKey = isRunout ? (nozzle > 0 ? "runout_nozzle" : "runout") : event;
          const isFault = event === "paused" && pauseReason.startsWith("fault:");
          let title: string;
          if (replenish) {
            const [from, to] = replenish.split(":");
            title = pushTitle(from === to ? "replenish_same" : "replenish_other", lang)
              .replace("%d", from).replace("%s", to);
          } else {
            title = isFault
              ? faultTitle(pauseReason, pauseMessage, lang)
              : pushTitle(titleKey, lang).replace("%d", String(nozzle));
          }
          const body2 = urgent ? `${pushTitle("needs_action", lang)} · ${cleanName}` : cleanName;
          // Only read when it matters: urgent alerts are rare.
          const urgentTokens: string[] = urgent
            ? JSON.parse((await env.TOKENS_KV.get(`urgent:${secret}`)) ?? "[]") : [];
          const alertResults = await Promise.all(
            devTokens.map((t) => sendAlertPush(env, t, title, body2, sandbox, printerId, event,
                                               urgentTokens.includes(t)))
          );
          alertSent = alertResults.filter((r) => r.ok).length;
        }
      }

      // Self-shutdown signal: if NO device and NO activity tokens remain for
      // this secret, nobody wants push anymore (user switched to Local) — tell
      // the bridge to uninstall itself. Only computed on ping / end events, NOT
      // on every 1% progress tick: doing the device:/activity: KV reads each
      // tick was the main consumer of the free 100k-reads/day quota. On progress
      // ticks stop stays false (we never want to uninstall mid-print anyway);
      // the bridge learns to stop on its next ping (restart) or end event.
      // Reuses actTokens already read above instead of re-reading activity:.
      let devCount = -1;
      let stop = false;
      if (event === "ping" || event === "started" || isEnd) {
        devCount = JSON.parse((await env.TOKENS_KV.get(`device:${secret}`)) ?? "[]").length;
        const actCount = isEnd ? 0 : actTokens.length;
        stop = devCount === 0 && actCount === 0;
      }

      // NOTE: We no longer persist a per-print `laststatus` snapshot here.
      // Nothing reads it anymore — the Apple Watch and the iOS widget are both
      // Cloudflare-free (they use the app's cache + the mirrored Live Activity).
      // That removes the hot-path KV write (was ~1 per progress tick, i.e. the
      // main consumer of the free 1000-writes/day KV quota) so the Worker scales
      // to a published app on the free tier.

      // reason= shows whether the bridge could name the pause cause. Without it
      // a missing "filament empty" is indistinguishable from a suppressed one.
      console.log(`update event=${event}${event === "paused" ? ` reason=${pauseReason || "-"}` : ""}` +
                  `${replenish ? ` replenish=${replenish}` : ""}${quiet ? " quiet" : ""}${urgent && isAlert ? " urgent" : ""}` +
                  ` act=${actTokens.length}/sent=${activitySent} alert=${alertSent}` +
                  `${alertDuplicate ? " (dup)" : ""} dev=${devCount} stop=${stop}`);
      return json({ ok: true, activitySent, alertSent, stop, prog_threshold: BRIDGE_PROG_THRESHOLD });
    }

    // GET /status?secret=X — last-known printer status, for clients that
    // can't reach the printer's LAN directly (widget away from home WiFi,
    // Apple Watch on cellular). Cheap KV read, no APNs calls.
    if (pathname === "/status" && method === "GET") {
      const secret = new URL(request.url).searchParams.get("secret");
      if (!secret) return new Response("Missing secret", { status: 400 });
      const raw = await env.TOKENS_KV.get(`laststatus:${secret}`);
      if (!raw) return new Response("Not found", { status: 404 });
      return new Response(raw, { headers: { "content-type": "application/json" } });
    }

    // POST /unregister-device — iOS app removes device token
    if (pathname === "/unregister-device" && method === "POST") {
      const body = await request.json() as Record<string, string>;
      const { secret, device_token } = body;
      if (!secret || !device_token) return new Response("Missing fields", { status: 400 });
      const key = `device:${secret}`;
      const tokens: string[] = JSON.parse((await env.TOKENS_KV.get(key)) ?? "[]");
      await env.TOKENS_KV.put(key, JSON.stringify(tokens.filter((t) => t !== device_token.toLowerCase())));
      await setUrgent(env, secret, device_token.toLowerCase(), false);
      return json({ ok: true });
    }

    // POST /cleanup — iOS app removes all KV entries for a secret (on printer deletion)
    if (pathname === "/cleanup" && method === "POST") {
      const body = await request.json() as Record<string, string>;
      const { secret } = body;
      if (!secret) return new Response("Missing fields", { status: 400 });
      await Promise.all([
        env.TOKENS_KV.delete(`device:${secret}`),
        env.TOKENS_KV.delete(`activity:${secret}`),
        env.TOKENS_KV.delete(`locale:${secret}`),
        env.TOKENS_KV.delete(`sandbox:${secret}`),
        env.TOKENS_KV.delete(`urgent:${secret}`),
        env.TOKENS_KV.delete(`laststatus:${secret}`),
      ]);
      return json({ ok: true });
    }

    // GET /health — connectivity check for the bridge (and for debugging)
    if (pathname === "/health" && method === "GET") {
      return json({ ok: true });
    }

    // POST /setup-complete — one-time confirmation alert after a successful
    // install. Fired by the installer script at the very end; proves the whole
    // chain works (printer → worker → APNs → phone). No-op if the app hasn't
    // registered a device token yet.
    if (pathname === "/setup-complete" && method === "POST") {
      let secret = "";
      try { secret = ((await request.json()) as Record<string, string>).secret ?? ""; } catch { /* empty body */ }
      if (!secret) return new Response("Missing fields", { status: 400 });
      const devTokens: string[] = JSON.parse((await env.TOKENS_KV.get(`device:${secret}`)) ?? "[]");
      if (devTokens.length === 0) return json({ ok: true, alertSent: 0, note: "no device tokens registered" });
      const sandbox = (await env.TOKENS_KV.get(`sandbox:${secret}`)) === "true";
      const results = await Promise.all(
        devTokens.map((t) => sendAlertPush(env, t, "Push setup complete ✓", "Notifications are ready.", sandbox, "", "setup"))
      );
      return json({ ok: true, alertSent: results.filter((r) => r.ok).length });
    }

    // POST /apprise/<secret>/<event> — Moonraker [notifier] endpoint.
    // Moonraker's built-in notifier (apprise jsons:// scheme) POSTs
    // {version,title,message,type} on print events. Config lives in the
    // printer's persistent extended/moonraker dir and is loaded by Moonraker
    // itself on every boot — end-event pushes survive reboots with NO process
    // running on the printer. The bridge (when alive) adds Live Activity
    // progress on top; duplicate end-event alerts are filtered via KV dedup.
    if (pathname.startsWith("/apprise/") && method === "POST") {
      const parts = pathname.split("/").filter(Boolean); // [apprise, secret, event]
      const secret = parts[1];
      const event  = parts[2];
      if (!secret || !event) return new Response("Missing fields", { status: 400 });
      if (!["complete", "error", "cancelled"].includes(event)) return json({ ok: true, skipped: "event" });

      // Dedup with the bridge's /update alert (whichever arrives first wins)
      const dedupKey = `dedup:${secret}:${event}`;
      if (await env.TOKENS_KV.get(dedupKey)) return json({ ok: true, skipped: "duplicate" });
      await env.TOKENS_KV.put(dedupKey, "1", { expirationTtl: 120 });

      let filename = "";
      try {
        const body = await request.json() as Record<string, string>;
        filename = (body.message ?? "").toString();
      } catch { /* empty body is fine */ }

      const devTokens: string[] = JSON.parse((await env.TOKENS_KV.get(`device:${secret}`)) ?? "[]");
      if (devTokens.length === 0) return json({ ok: true, alertSent: 0 });

      const sandbox = (await env.TOKENS_KV.get(`sandbox:${secret}`)) === "true";
      const cleanName = filename.replace(/\.(gcode|gco|g)$/i, "").split("/").pop() ?? filename;
      const locale = (await env.TOKENS_KV.get(`locale:${secret}`)) ?? "en";
      const lang = locale.substring(0, 2).toLowerCase();
      const title = pushTitle(event, lang);
      // The printer stopping on an error needs a person — time-sensitive for
      // the devices that opted in.
      const urgent = event === "error";
      const urgentTokens: string[] = urgent
        ? JSON.parse((await env.TOKENS_KV.get(`urgent:${secret}`)) ?? "[]") : [];
      const alertBody = urgent ? `${pushTitle("needs_action", lang)} · ${cleanName}` : cleanName;
      const results = await Promise.all(
        devTokens.map((t) => sendAlertPush(env, t, title, alertBody, sandbox, "", event, urgentTokens.includes(t)))
      );

      // (No laststatus snapshot write here anymore — nothing reads it; see the
      // note in /update. Keeps KV writes near zero for a published app.)

      return json({ ok: true, alertSent: results.filter((r) => r.ok).length });
    }

    // GET /install — one-shot POSIX-sh installer (curl | sh)
    // v2: persistent install dir, single-instance-safe start, autostart via
    // systemd → cron watchdog → rc.local (in that order), full cleanup of
    // every mechanism previous installer versions ever created.
    if (pathname === "/install" && method === "GET") {
      const params = new URL(request.url).searchParams;
      const printerId = params.get("id");
      const secret    = params.get("secret");
      if (!printerId || !secret) return new Response("Missing fields", { status: 400 });

      const origin = new URL(request.url).origin;
      const wHost = new URL(request.url).host;
      const py = generatePythonBridge(printerId, origin, secret);
      const installer = `#!/bin/sh
# PaxxMaker Bridge Installer v2
set -u

# --- Persistentes Zielverzeichnis finden (printer_data ueberlebt Neustarts) ---
# /home/*/printer_data deckt Standard-Klipper-Hosts (MainsailOS etc.) ab, auch
# wenn der Installer via sudo als root laeuft (dann ist $HOME=/root).
BASE=""
for d in /home/lava/printer_data "$HOME/printer_data" /home/*/printer_data "$HOME"; do
  if [ -d "$d" ]; then BASE="$d"; break; fi
done
if [ -z "$BASE" ]; then BASE="$HOME"; fi
SCRIPT="$BASE/paxxmaker_bridge.py"
PY="$(command -v python3 || echo /usr/bin/python3)"
# Besitzer des Zielverzeichnisses — die systemd-Unit laeuft als dieser User,
# damit die Bridge (chmod 600) sie auch lesen darf.
OWNER="$(stat -c '%U' "$BASE" 2>/dev/null || echo root)"
echo "[PaxxMaker] Installiere nach $SCRIPT (User: $OWNER)"

# --- Alte Instanzen stoppen, ALLE alten Mechanismen restlos entfernen ---
pkill -f paxxmaker_bridge.py 2>/dev/null || true
rm -f "$BASE/paxxmaker_start.sh" 2>/dev/null || true
rm -f "$BASE/config/extended/moonraker/paxxmaker.cfg" 2>/dev/null || true
sed -i '/paxxmaker\\.cfg/d' "$BASE/config/printer.cfg" 2>/dev/null || true
rm -f "$BASE/config/paxxmaker.cfg" 2>/dev/null || true
rm -f /home/lava/klipper/klippy/extras/paxxmaker_autostart.py 2>/dev/null || true
rm -f /home/lava/moonraker/moonraker/components/paxxmaker.py 2>/dev/null || true
rm -f /home/lava/moonraker/moonraker/components/__pycache__/paxxmaker*.pyc 2>/dev/null || true
rm -f /etc/init.d/S99paxxmaker 2>/dev/null || true
rm -f /oem/.debug 2>/dev/null || true
# Only the bridge's own part goes: the file is shared with PaxxMaker
# Auto-Shutdown (energy tracking), whose block between its markers stays.
for SP_F in /oem/apps/*/venv/lib/python3*/site-packages/sitecustomize.py; do
  grep -q PaxxMaker "$SP_F" 2>/dev/null || continue
  python3 - "$SP_F" << 'PYX' 2>/dev/null || true
import os, sys
f = sys.argv[1]
s = open(f).read()
B, E = "# PaxxMaker-AutoShutdown-BEGIN", "# PaxxMaker-AutoShutdown-END"
keep = []
while B in s and E in s[s.index(B):]:
    a = s.index(B); b = s.index(E, a) + len(E)
    keep.append(s[a:b]); s = s[b:]
if keep:
    open(f, "w").write("# PaxxMaker" + chr(10) + chr(10).join(keep) + chr(10))
else:
    os.remove(f)
PYX
done
rm -f /tmp/paxxmaker.log /tmp/paxxmaker_bridge.log 2>/dev/null || true
if command -v crontab >/dev/null 2>&1; then
  crontab -l 2>/dev/null | grep -v paxxmaker_bridge | crontab - 2>/dev/null || true
fi

# --- Bridge-Script schreiben (600: enthaelt das Secret) ---
cat > "$SCRIPT" << 'PYEOF'
${py}
PYEOF
chmod 600 "$SCRIPT"
# Dem Verzeichnis-Besitzer geben, damit die als $OWNER laufende systemd-Unit
# das (600er) Script lesen kann — wichtig wenn wir via sudo als root schreiben.
chown "$OWNER" "$SCRIPT" 2>/dev/null || true

# --- Autostart: systemd -> SysV-init.d -> cron-Watchdog -> rc.local ---
# Der flock im Script macht jeden Mechanismus doppelstart-sicher.
METHOD=none
if command -v systemctl >/dev/null 2>&1 && [ -w /etc/systemd/system ]; then
  cat > /etc/systemd/system/paxxmaker-bridge.service << UNITEOF
[Unit]
Description=PaxxMaker Push Bridge
After=network-online.target moonraker.service
Wants=network-online.target
# Wenn die Bridge sich selbst deinstalliert hat (ohne root kann sie diese Unit
# nicht entfernen), bleibt die Unit einfach stumm statt ins Leere zu starten.
ConditionPathExists=$SCRIPT

[Service]
User=$OWNER
ExecStart=$PY $SCRIPT
# on-failure statt always: die Bridge beendet sich absichtlich mit Exit 0,
# wenn kein Geraet mehr registriert ist (Selbst-Deinstallation) — dann darf
# systemd sie nicht wieder hochziehen.
Restart=on-failure
RestartSec=10

[Install]
WantedBy=multi-user.target
UNITEOF
  if systemctl daemon-reload && systemctl enable --now paxxmaker-bridge; then
    METHOD=systemd
  fi
fi
if [ "$METHOD" = "none" ] && grep -q "/oem/.debug" /etc/init.d/S01aoverlayfs 2>/dev/null; then
  # Snapmaker U1 (paxx12-Firmware): das rootfs-Overlay wird bei jedem Boot
  # geleert — /etc ist NICHT persistent, ein init.d-Autostart ist hier zwecklos.
  # (Das /oem/.debug-Persistenz-Flag setzen wir bewusst NICHT: es friert auch
  # Systemdateien wie die WLAN-Konfiguration ein und stoert deren Neuaufbau.)
  # Persistent sind /oem und printer_data. Wenn OctoEverywhere aktiv ist,
  # startet dessen Daemon bei jedem Boot aus /oem — ein sitecustomize.py in
  # seinem venv (Python laedt das automatisch beim Interpreter-Start) zieht
  # die Bridge mit hoch.
  # Hook in JEDE Boot-gestartete App unter /oem/apps (aktuell nur
  # OctoEverywhere via S99cloud, aber zukunftssicher falls paxx12 weitere
  # Apps mit venv hinzufuegt). Fremde sitecustomize.py werden NIE angefasst.
  for SP in /oem/apps/*/venv/lib/python3*/site-packages; do
    [ -d "$SP" ] || continue
    if [ -f "$SP/sitecustomize.py" ] && ! grep -q PaxxMaker "$SP/sitecustomize.py" 2>/dev/null; then
      continue  # gehoert einer anderen App — nicht ueberschreiben
    fi
    # Shared with PaxxMaker Auto-Shutdown: APPEND our own marked block, never
    # overwrite (that silently stopped energy tracking after a reinstall).
    [ -f "$SP/sitecustomize.py" ] || echo "# PaxxMaker" > "$SP/sitecustomize.py"
    cat >> "$SP/sitecustomize.py" << 'SCEOF'
# PaxxMaker-Bridge-BEGIN
# PaxxMaker: startet die Push-Bridge mit, wenn die Host-App bootet.
# Die Bridge verhindert Doppelstarts selbst per flock.
try:
    import subprocess
    subprocess.Popen(
        ["/usr/bin/python3", "SCRIPT_PATH_PLACEHOLDER"],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        start_new_session=True)
except Exception:
    pass
# PaxxMaker-Bridge-END
SCEOF
    sed -i "s#SCRIPT_PATH_PLACEHOLDER#$SCRIPT#" "$SP/sitecustomize.py"
    METHOD="app-hook: $SP"
  done
fi
if [ "$METHOD" = "none" ] && [ -d /etc/init.d ] && [ -w /etc/init.d ] \\
   && ! grep -q "/oem/.debug" /etc/init.d/S01aoverlayfs 2>/dev/null; then
  # BusyBox/Buildroot SysV-Init mit persistentem /etc: rcS startet S??-Skripte
  cat > /etc/init.d/S99paxxmaker << INITEOF
#!/bin/sh
#
# Start/stop PaxxMaker push bridge
#
SCRIPT=$SCRIPT
PY=$PY

case "\\$1" in
  start)
    [ -f "\\$SCRIPT" ] || exit 0
    # In einer Subshell + abgekoppeltem stdin starten. (Kein start-stop-daemon:
    # dessen -x /usr/bin/python3 wuerde Klipper/Moonraker als "laeuft schon"
    # fehl-erkennen und den Start verweigern.) Doppelstarts verhindert der flock.
    ( "\\$PY" "\\$SCRIPT" </dev/null >/dev/null 2>&1 & )
    ;;
  stop)
    pkill -f paxxmaker_bridge.py 2>/dev/null
    ;;
  restart)
    "\\$0" stop
    sleep 1
    "\\$0" start
    ;;
  *)
    echo "Usage: \\$0 {start|stop|restart}"
    ;;
esac
exit 0
INITEOF
  chmod 755 /etc/init.d/S99paxxmaker && METHOD=init.d
fi
if [ "$METHOD" = "none" ] && command -v crontab >/dev/null 2>&1 && [ -d /var/spool/cron ]; then
  if ( crontab -l 2>/dev/null | grep -v paxxmaker_bridge ; \\
       echo "*/5 * * * * $PY $SCRIPT >/dev/null 2>&1" ) | crontab - ; then
    METHOD=cron
  fi
fi
if [ "$METHOD" = "none" ] && [ -w /etc/rc.local ]; then
  sed -i '/paxxmaker_bridge/d' /etc/rc.local 2>/dev/null || true
  if grep -q '^exit 0' /etc/rc.local; then
    sed -i "s#^exit 0#$PY $SCRIPT >/dev/null 2>\\&1 \\&\\nexit 0#" /etc/rc.local && METHOD=rc.local
  else
    echo "$PY $SCRIPT >/dev/null 2>&1 &" >> /etc/rc.local && METHOD=rc.local
  fi
fi

# --- Reboot-feste Fertig/Fehler/Abbruch-Pushes via Moonrakers [notifier] ---
# Moonraker laedt diese Config bei jedem Boot selbst aus dem persistenten
# extended-Ordner — die wichtigsten Pushes funktionieren damit auch dann,
# wenn die Bridge (Live-Activity-Fortschritt) gerade nicht laeuft.
NOTIF=""
if grep -q "extended/moonraker" "$BASE/config/moonraker.conf" 2>/dev/null; then
  # paxx12 (Snapmaker U1): laedt extended/moonraker/*.cfg automatisch
  mkdir -p "$BASE/config/extended/moonraker"
  NOTIF="$BASE/config/extended/moonraker/paxxmaker.cfg"
elif [ -f "$BASE/config/moonraker.conf" ]; then
  # Standard-Klipper (MainsailOS etc.): eigene Datei + [include] in moonraker.conf
  NOTIF="$BASE/config/paxxmaker-moonraker.conf"
fi
if [ -n "$NOTIF" ]; then
  cat > "$NOTIF" << NOTIFEOF
# PaxxMaker: Push bei Druckende — von Moonraker selbst gesendet.
# paxxmaker-version: ${BRIDGE_VERSION}
#  Dateischnittstelle, um eine veraltete Installation zu erkennen.
[notifier paxxmaker_complete]
url: jsons://${wHost}/apprise/${secret}/complete
events: complete
body: {event_args[1].filename}

[notifier paxxmaker_error]
url: jsons://${wHost}/apprise/${secret}/error
events: error
body: {event_args[1].filename}

[notifier paxxmaker_cancelled]
url: jsons://${wHost}/apprise/${secret}/cancelled
events: cancelled
body: {event_args[1].filename}
NOTIFEOF
  chown "$OWNER" "$NOTIF" 2>/dev/null || true
  # Standard-Klipper: Include-Zeile in moonraker.conf ergaenzen (einmalig)
  if [ "$NOTIF" = "$BASE/config/paxxmaker-moonraker.conf" ] \\
     && ! grep -q "paxxmaker-moonraker" "$BASE/config/moonraker.conf"; then
    printf '\\n[include paxxmaker-moonraker.conf]\\n' >> "$BASE/config/moonraker.conf"
  fi
  # Sofort auf die Karte schreiben: ext4 haelt Aenderungen bis zu 30 s im
  # Cache, und ein Stromabriss in diesem Fenster laesst moonraker.conf mit
  # Nullbytes zurueck — dann startet Moonraker gar nicht mehr.
  sync
  MRC=""
  command -v curl >/dev/null 2>&1 && MRC=curl
  [ -z "$MRC" ] && [ -x /usr/local/bin/curl ] && MRC=/usr/local/bin/curl
  if [ -n "$MRC" ]; then
    if $MRC -s "http://localhost:7125/printer/objects/query?print_stats" 2>/dev/null | grep -Eq '"state": *"(printing|paused)"'; then
      echo "[PaxxMaker] Druck laeuft — Moonraker-Neustart uebersprungen; Notifier ab dem naechsten Moonraker-Start aktiv."
    else
      $MRC -s -X POST http://localhost:7125/server/restart >/dev/null 2>&1 || true
      echo "[PaxxMaker] Fertig/Fehler-Pushes via Moonraker-Notifier eingerichtet (reboot-fest)."
    fi
  fi
fi

# --- Sofort starten (Subshell + abgekoppeltes stdin; Lock verhindert Doppelstart) ---
# Bei systemd laeuft die Bridge bereits via "enable --now" — und zwar als
# $OWNER, nicht als root. Kein zweiter (root-)Start noetig.
if [ "$METHOD" != "systemd" ]; then
  ( "$PY" "$SCRIPT" </dev/null >/dev/null 2>&1 & )
fi
sleep 3

if pgrep -f paxxmaker_bridge.py >/dev/null 2>&1; then
  echo "[PaxxMaker] Bridge laeuft."
else
  echo "[PaxxMaker] WARNUNG: Bridge laeuft nicht! Log pruefen: cat /tmp/paxxmaker_bridge.log"
fi
echo "[PaxxMaker] Bridge-Autostart: $METHOD"
if [ "$METHOD" = "none" ]; then
  echo "[PaxxMaker] Hinweis: Kein Bridge-Autostart verfuegbar. Fertig/Fehler-Pushes"
  echo "[PaxxMaker] funktionieren trotzdem dauerhaft (Moonraker-Notifier). Fuer"
  echo "[PaxxMaker] Live-Activity-Fortschritt nach einem Drucker-Neustart diesen"
  echo "[PaxxMaker] Installer einfach erneut ausfuehren."
fi
echo "[PaxxMaker] Log ansehen:  cat /tmp/paxxmaker_bridge.log"

# --- Einmalige Bestaetigungs-Push (testet die ganze Kette) ---
CURL=""
command -v curl >/dev/null 2>&1 && CURL=curl
[ -z "$CURL" ] && [ -x /usr/local/bin/curl ] && CURL=/usr/local/bin/curl
if [ -n "$CURL" ]; then
  $CURL -s -X POST "${origin}/setup-complete" -H "Content-Type: application/json" -d '{"secret":"${secret}"}' >/dev/null 2>&1 || true
  echo "[PaxxMaker] Bestaetigungs-Push gesendet (sofern ein Geraet registriert ist)."
fi
`;
      return new Response(installer, { headers: { "content-type": "text/plain; charset=utf-8" } });
    }

    // GET /uninstall — one-shot POSIX-sh uninstaller (curl | sh). Removes every
    // artifact any installer version ever created. Uses a Moonraker restart
    // instead of `reboot` so it works when triggered over SSH from the app.
    if (pathname === "/uninstall" && method === "GET") {
      const uninstaller = `#!/bin/sh
BASE=""
for d in /home/lava/printer_data "$HOME/printer_data" /home/*/printer_data "$HOME"; do
  [ -d "$d" ] && { BASE="$d"; break; }
done
[ -z "$BASE" ] && BASE="$HOME"

# Laufende Bridge stoppen
pkill -f paxxmaker_bridge.py 2>/dev/null || true

# Autostart entfernen (alle Mechanismen)
systemctl disable --now paxxmaker-bridge 2>/dev/null || true
rm -f /etc/systemd/system/paxxmaker-bridge.service 2>/dev/null || true
systemctl daemon-reload 2>/dev/null || true
rm -f /etc/init.d/S99paxxmaker 2>/dev/null || true
rm -f /oem/.debug 2>/dev/null || true
# Only the bridge's own part goes: the file is shared with PaxxMaker
# Auto-Shutdown (energy tracking), whose block between its markers stays.
for SP_F in /oem/apps/*/venv/lib/python3*/site-packages/sitecustomize.py; do
  grep -q PaxxMaker "$SP_F" 2>/dev/null || continue
  python3 - "$SP_F" << 'PYX' 2>/dev/null || true
import os, sys
f = sys.argv[1]
s = open(f).read()
B, E = "# PaxxMaker-AutoShutdown-BEGIN", "# PaxxMaker-AutoShutdown-END"
keep = []
while B in s and E in s[s.index(B):]:
    a = s.index(B); b = s.index(E, a) + len(E)
    keep.append(s[a:b]); s = s[b:]
if keep:
    open(f, "w").write("# PaxxMaker" + chr(10) + chr(10).join(keep) + chr(10))
else:
    os.remove(f)
PYX
done
if command -v crontab >/dev/null 2>&1; then
  crontab -l 2>/dev/null | grep -v paxxmaker_bridge | crontab - 2>/dev/null || true
fi
sed -i '/paxxmaker_bridge/d' /etc/rc.local 2>/dev/null || true

# Bridge-Script + Moonraker-Notifier
rm -f "$BASE/paxxmaker_bridge.py" 2>/dev/null || true
rm -f "$BASE/config/extended/moonraker/paxxmaker.cfg" 2>/dev/null || true
rm -f "$BASE/config/paxxmaker-moonraker.conf" 2>/dev/null || true
sed -i '/paxxmaker-moonraker/d' "$BASE/config/moonraker.conf" 2>/dev/null || true

# Reste aelterer Versionen
rm -f "$BASE/paxxmaker_start.sh" 2>/dev/null || true
rm -f "$BASE/config/paxxmaker.cfg" 2>/dev/null || true
sed -i '/paxxmaker\\.cfg/d' "$BASE/config/printer.cfg" 2>/dev/null || true
rm -f /home/lava/klipper/klippy/extras/paxxmaker_autostart.py 2>/dev/null || true
rm -f /home/lava/moonraker/moonraker/components/paxxmaker.py 2>/dev/null || true

# Temporaere Dateien
rm -f /tmp/paxxmaker.log /tmp/paxxmaker_bridge.log /tmp/paxxmaker_bridge.lock 2>/dev/null || true

# Moonraker neu laden, damit der Notifier sofort verschwindet (kein reboot noetig)
# — aber nicht mitten in einem laufenden Druck (kurzer Verbindungsabriss der
# Web-UI moeglich); dann greift die Bereinigung erst beim naechsten
# Moonraker-Start von selbst.
CURL=""
command -v curl >/dev/null 2>&1 && CURL=curl
[ -z "$CURL" ] && [ -x /usr/local/bin/curl ] && CURL=/usr/local/bin/curl
if [ -n "$CURL" ]; then
  if $CURL -s "http://localhost:7125/printer/objects/query?print_stats" 2>/dev/null | grep -Eq '"state": *"(printing|paused)"'; then
    echo "[PaxxMaker] Druck laeuft — Moonraker-Neustart uebersprungen; Notifier-Entfernung greift ab dem naechsten Moonraker-Start."
  else
    $CURL -s -X POST http://localhost:7125/server/restart >/dev/null 2>&1 || true
  fi
fi

echo "[PaxxMaker] Deinstallation abgeschlossen."
`;
      return new Response(uninstaller, { headers: { "content-type": "text/plain; charset=utf-8" } });
    }

    return new Response("Not found", { status: 404 });
  },
};

function json(data: unknown): Response {
  return new Response(JSON.stringify(data), { headers: { "content-type": "application/json" } });
}
