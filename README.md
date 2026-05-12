# call-me-when-cc-ready

> 中文文档见 [README.zh.md](./README.zh.md)。

Push a notification to your phone (and onward to a Huawei watch) every time a Claude Code
session finishes a turn — across machines, across sessions, one channel.

Architecture is deliberately tiny:

```
Claude Code Stop hook ──► notify.ps1 / notify.sh ──► ntfy.sh ──► phone app ──► Huawei watch (mirrored)
```

No backend. No account. The phone-side ntfy app receives the push, and Huawei Health
mirrors that phone notification to the watch like any other app notification.

---

## 1. Pick a topic name

A topic on `ntfy.sh` is just a URL path. Anyone who knows the name can read **and** send,
so the name IS the password. Use a long random string, e.g.

```
cc-ready-7f3a9b2e8c1d4a5e
```

Generate one however you like (`openssl rand -hex 8`, a password manager, etc).

## 2. Configure the script

```powershell
copy config.example.json config.json
# edit config.json and paste your topic
```

Or set `NTFY_TOPIC` as an environment variable instead — the script checks env first,
file second. Useful if you want different topics per machine.

## 3. Install the phone app and subscribe

1. Install **ntfy** on your phone — Android: prefer **F-Droid** or the GitHub APK
   (https://github.com/binwiederhier/ntfy-android/releases) over Play Store; iOS: App
   Store. The Play Store build delivers via Firebase Cloud Messaging, which adds seconds
   of latency and doesn't work at all without Google Play Services (Huawei phones).
2. Open the app, tap "Subscribe to topic", enter your topic name, leave server as `ntfy.sh`.
3. **Turn on "Instant delivery"** so pushes arrive in under a second instead of going
   through FCM:
   - Settings → General → enable **"Instant delivery in doze mode"**.
   - Long-press your subscribed topic → Settings → enable per-topic **"Instant delivery"**.
   - This adds a permanent "ntfy is running" notification — that's the foreground service
     keeping the WebSocket alive; don't dismiss it.
   - Force-stop and reopen ntfy once after toggling, so the connection rebuilds.
   - If the toggle isn't visible at all, you have the FCM build — switch to the F-Droid /
     GitHub APK.
4. Send a test push to confirm it arrives (see "Smoke test" below).

## 4. Mirror to the Huawei watch

1. Pair the watch via **华为运动健康 / Huawei Health** as usual.
2. In Huawei Health → Devices → your watch → **Notifications**, enable notifications and
   make sure **ntfy** is in the allowed-apps list.
3. On the phone, give ntfy notification permission and disable battery optimisation for
   it, otherwise Android may delay or drop pushes when the screen is off.

That's it — the watch will buzz whenever the phone gets an ntfy notification.

## 5. Wire up the Claude Code Stop hook

Open `~/.claude/settings.json` (create it if missing) and merge the relevant block from
`hooks.example.json`:

The same script handles both `Stop` (turn finished) and `Notification` (Claude is
waiting for permission/input) — it branches internally on `hook_event_name`.

**Windows (PowerShell):**

```json
{
  "hooks": {
    "Stop": [
      { "hooks": [ { "type": "command", "command": "powershell -NoProfile -ExecutionPolicy Bypass -File D:/Projects/call-me-when-cc-ready/notify.ps1" } ] }
    ],
    "Notification": [
      { "hooks": [ { "type": "command", "command": "powershell -NoProfile -ExecutionPolicy Bypass -File D:/Projects/call-me-when-cc-ready/notify.ps1" } ] }
    ]
  }
}
```

**macOS / Linux:**

```json
{
  "hooks": {
    "Stop": [
      { "hooks": [ { "type": "command", "command": "/absolute/path/to/call-me-when-cc-ready/notify.sh" } ] }
    ],
    "Notification": [
      { "hooks": [ { "type": "command", "command": "/absolute/path/to/call-me-when-cc-ready/notify.sh" } ] }
    ]
  }
}
```

Don't forget `chmod +x notify.sh` on Unix. `jq` is also required there
(`brew install jq` / `apt install jq`).

Restart any open Claude Code sessions so they pick up the new settings.

---

## Smoke test

Send a fake Stop-hook payload through the script:

**PowerShell:**

```powershell
'{}' | powershell -NoProfile -ExecutionPolicy Bypass -File .\notify.ps1
```

**Bash:**

```bash
echo '{}' | ./notify.sh
```

Or hit ntfy directly to confirm phone + watch delivery before touching Claude Code:

```bash
curl -d "hello from $(hostname)" https://ntfy.sh/<your-topic>
```

---

## What the notification looks like

- **Title:** `[HOSTNAME] project-folder-name`, prefixed by emoji tags rendered from the
  `tags` field — a per-session animal/object icon (deterministic from `session_id` so the
  same session always shows the same one), plus a ⚠️ when the event is `Notification`.
- **Body:**
  - `Stop` event — the last user prompt in that session, trimmed to ~240 chars.
  - `Notification` event — Claude's own message ("Claude needs your permission to use
    Bash" etc.), and the push is sent at priority 4 so the watch buzzes more urgently.
- **Click action:** opens the project folder (best-effort; depends on phone).

If the script can't read the transcript (e.g. it ran outside a real Claude turn), the body
falls back to `Task complete`.

---

## Privacy note

Whatever the script puts in the title/body travels through the public ntfy.sh server in
plaintext. The last user prompt is included by default — if your prompts contain anything
sensitive, either:

- self-host ntfy (`docker run -p 80:80 binwiederhier/ntfy serve`) and point `server` at it, or
- edit `notify.ps1` / `notify.sh` to drop the prompt and just send `Task complete`.
