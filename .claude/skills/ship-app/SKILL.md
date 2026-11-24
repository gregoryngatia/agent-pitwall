---
name: ship-app
description: Build dist/AgentHuddle.app, restart the running widget, confirm /state answers, and warn about the Keychain prompt.
disable-model-invocation: true
---

Ship the current working tree as the user's running Agent Huddle app.

Run these one at a time. Never run two swift commands at once (SwiftPM lock). Stop at the first
failure and report its real output; do not restart the app on a failed step.

1. `swift run huddle-check` — must end `N passed, 0 failed`.
2. `scripts/make-app.sh` — must print `Built dist/AgentHuddle.app`.
3. Install over the user's copy (Launch at Login points at `/Applications`) and start it:
   `pkill -x AgentHuddle; sleep 1; rm -rf /Applications/AgentHuddle.app && cp -R dist/AgentHuddle.app /Applications/ && open /Applications/AgentHuddle.app`
4. `curl -s -m 3 http://127.0.0.1:47821/state` — must return JSON. If it does not answer yet,
   wait two seconds and try once more.

Then tell the user:
- the check count and that `/state` answered;
- the rebuild changed the app's signature, so macOS will ask for Keychain access again and they
  need to allow it;
- the app is in normal mode (no TEST tag). If `HUDDLE_DEBUG` was set anywhere, say so.

Do not commit.
