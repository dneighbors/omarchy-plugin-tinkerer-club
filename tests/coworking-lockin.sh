#!/usr/bin/env bash
# The LockIn offer while a booked coworking session is in progress: the offer
# rule run as shipped (needs node; skipped without it) and QML contracts.
set -euo pipefail

root=$(cd "$(dirname -- "$0")/.." && pwd)
panel="$root/Panel.qml"
bar="$root/BarWidget.qml"
fail=0

pass() { printf 'ok  %s\n' "$1"; }
bad()  { printf 'not ok  %s\n' "$1"; fail=1; }

# --- The offer rule ----------------------------------------------------------

fn=$(awk '/^  function lockinOfferFor\(/ { on = 1 } on { print } on && /^  }$/ { exit }' "$panel")
[ -n "$fn" ] && pass "Panel has lockinOfferFor" || bad "Panel has lockinOfferFor"

if command -v node >/dev/null 2>&1 && [ -n "$fn" ]; then
  out=$(node -e "$fn"'
    const live = { id: "cw-mine", startsAt: "2026-11-23T19:10:00.000Z", isLive: true, title: "Deep work" }
    const soon = Object.assign({}, live, { isLive: false })
    const key = live.id + "|" + live.startsAt
    const cases = [
      ["in progress, no LockIn: offer", lockinOfferFor(live, true, false, {}) === live],
      ["LockIn live: no offer", lockinOfferFor(live, true, true, {}) === null],
      ["dismissed: no offer again", lockinOfferFor(live, true, false, { [key]: true }) === null],
      ["dismissing another session keeps this one", lockinOfferFor(live, true, false, { "cw-other|x": true }) === live],
      ["same id, later occurrence: offer", lockinOfferFor(Object.assign({}, live, { startsAt: "2026-11-30T19:10:00.000Z" }), true, false, { [key]: true }) !== null],
      ["session ended (no cue): no offer", lockinOfferFor(null, true, false, {}) === null],
      ["not started yet: no offer", lockinOfferFor(soon, true, false, {}) === null],
      ["LockIn state not read: no offer", lockinOfferFor(live, false, false, {}) === null],
    ]
    for (const [label, ok] of cases) console.log((ok ? "ok  " : "not ok  ") + label)
  ')
  printf '%s\n' "$out"
  printf '%s\n' "$out" | grep -q '^not ok' && fail=1
else
  printf 'skip  offer rule (needs node)\n'
fi

# --- QML contracts (source assertions) ---------------------------------------

grep -q 'readonly property string lockinOfferText: "Coworking session in progress. Lock in too?"' "$panel" && pass "Panel offer text" || bad "Panel offer text"
grep -q 'root.lockinOfferFor(root.coworkingCue, root.lockinStateKnown,' "$panel" && pass "Panel offer follows the coworking cue" || bad "Panel offer follows the coworking cue"
grep -q 'root.lockinLive || root.lockinOfferStarting, root.lockinOfferAnswered)' "$panel" && pass "Panel offer hidden with a LockIn live or starting" || bad "Panel offer hidden with a LockIn live or starting"
grep -q 'readonly property bool lockinOfferStarting: startProc.running || lockinOfferStartingKey !== ""' "$panel" && pass "Panel offer stays hidden until a start answer is applied" || bad "Panel offer stays hidden until a start answer is applied"
grep -q 'enabled: !root.lockinOfferStarting && !finishProc.running' "$panel" && pass "Panel offer Start disabled while a start is pending" || bad "Panel offer Start disabled while a start is pending"
grep -q 'root.lockinStateKnown = data && data.ok === true' "$panel" && pass "Panel offers only after a good LockIn state read" || bad "Panel offers only after a good LockIn state read"
grep -q 'visible: root.lockinOfferShown && (root.panelView === "coworking" || root.panelView === "lockin")' "$panel" && pass "Panel offer on the Coworking and LockIn tabs" || bad "Panel offer on the Coworking and LockIn tabs"
grep -q 'text: root.plain(root.lockinOfferText)' "$panel" && pass "Panel offer text through plain()" || bad "Panel offer text through plain()"
grep -q 'root.startLockinForCoworking()' "$panel" && pass "Panel Start button" || bad "Panel Start button"
grep -q 'root.dismissLockinOffer()' "$panel" && pass "Panel Not now button" || bad "Panel Not now button"
# Start goes through the usual start path, titled after the session, then
# switches to the LockIn tab.
if awk '/^  function startLockinForCoworking\(/ {t=1} t && /root.lockinStart\(root.snippet\(root.plain\(session.title/ {s=1} t && s && /root.selectView\("lockin"\)/ {found=1} t && /^  }$/ {t=0} END {exit !found}' "$panel"; then
  pass "Start begins a LockIn titled after the session and opens the LockIn tab"
else
  bad "Start begins a LockIn titled after the session and opens the LockIn tab"
fi
# Start marks the session answered only once the club confirms the start.
if awk '/^  function startLockinForCoworking\(/ {t=1} t && /answerLockinOffer|lockinOfferAnswered/ {found=1} t && /^  }$/ {t=0} END {exit found}' "$panel" \
    && grep -q 'root.lockinOfferStartingKey = startProc.running ? root.coworkingKey(session) : ""' "$panel" \
    && awk '/^  function applyLockinStart\(/ {t=1} t && /answered\[offerKey\] = true/ {found=1} t && /^  }$/ {t=0} END {exit !found}' "$panel"; then
  pass "Start answers the offer only after a successful start"
else
  bad "Start answers the offer only after a successful start"
fi
# Nothing starts a LockIn on its own: the only caller is the Start button.
[ "$(grep -c 'startLockinForCoworking()' "$panel")" -eq 2 ] && pass "LockIn for coworking starts only from the button" || bad "LockIn for coworking starts only from the button"
grep -q 'lockinStateKnown = false' "$panel" && pass "Panel forgets LockIn state without a key" || bad "Panel forgets LockIn state without a key"
[ "$(grep -c '^  Timer {' "$panel")" -eq 2 ] && pass "Panel adds no timer" || bad "Panel adds no timer"

grep -q 'panelItem.lockinOfferShown === true' "$bar" && pass "BarWidget reads the offer" || bad "BarWidget reads the offer"
grep -q '"Tinkerer Club · " + root.lockinOfferText + " · " + root.coworkingCueText' "$bar" && pass "BarWidget cue tooltip asks too" || bad "BarWidget cue tooltip asks too"
grep -q 'panelItem.openCoworkingTab()' "$bar" && pass "BarWidget click opens the Coworking tab, where the offer is" || bad "BarWidget click opens the Coworking tab, where the offer is"

[ "$fail" -eq 0 ]
