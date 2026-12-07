pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Ui

// Tinkerer Club feed popup. The member key stays in a file; bin/tinkerer
// is the only thing that reads it.
Panel {
  id: root
  moduleName: "dneighbors.tinkerer-club"
  ipcTarget: "dneighbors.tinkerer-club"
  manageIpc: false

  property var anchorItem: null
  property var hostWidget: null
  readonly property var barIdentity: hostWidget || root

  readonly property string script:
    Qt.resolvedUrl("bin/tinkerer").toString().replace(/^file:\/\//, "")

  readonly property string apiKeyFile: setting("apiKeyFile", "")
  readonly property string baseUrl: setting("baseUrl", "https://app.tinkerer.club")
  readonly property int feedLimit: setting("feedLimit", 20)
  readonly property int panelWidth: setting("panelWidth", 380)
  readonly property int refreshMinutes: setting("refreshMinutes", 5)

  readonly property color contentForeground: bar ? bar.foreground : Color.foreground
  readonly property color mutedForeground: Color.muted
  readonly property string contentFontFamily: bar ? bar.fontFamily : Style.font.family
  readonly property int listMaxHeight: Style.space(420)

  property var posts: []
  property bool configured: false
  property string statusHint: ""
  property string errorText: ""
  property string feedErrorText: ""
  property string feedStatusHint: ""
  property string notificationsErrorText: ""
  property string notificationsStatusHint: ""
  property string lockinErrorText: ""
  property string lockinStatusHint: ""
  property string latestId: ""
  property string seenId: ""
  property int unreadCount: 0
  property bool pendingUnread: false
  property string panelView: "feed"
  property var notifications: []
  property var lockinCurrent: null
  property var lockinParticipants: []
  property string lockinServerNow: ""
  property bool lockinOnboarded: false
  property var lockinLastEnd: null
  property int lockinSkewMs: 0
  property int lockinFetchedAt: 0
  property int lockinRemainingMs: 0
  property int lockinClockTick: 0
  property string lockinTitleDraft: ""
  property string lockinWatchdogSessionId: ""
  property string lockinWatchdogRestartTitle: ""
  property bool lockinWatchdogPending: false
  property bool lockinWatchdogNotice: false
  property var lockinTodos: []
  property string lockinTodoDraft: ""
  property var liveEvent: null
  property var events: []
  property string eventsErrorText: ""
  property string eventsStatusHint: ""
  property var coworkingMine: []
  property var coworkingOpen: []
  // The session of yours that is in progress or about to start, or null.
  property var coworkingCue: null
  readonly property bool coworkingSoon: coworkingCue !== null
  readonly property string coworkingCueText: {
    if (coworkingCue === null) return ""
    var stamp = Date.parse(coworkingCue.startsAt)
    var at = isFinite(stamp) ? Qt.formatDateTime(new Date(stamp), "h:mm AP") : ""
    var when = at === "" ? "" : (coworkingCue.isLive === true ? " \u00b7 started " : " \u00b7 starts ") + at
    return root.plain(root.snippet(coworkingCue.title || "Coworking session", 60) + when)
  }
  // Coworking sessions (id|startsAt) whose LockIn offer was answered with
  // Start or Not now, kept in memory for as long as the shell runs.
  property var lockinOfferAnswered: ({})
  // The coworking session (id|startsAt) whose offer Start is waiting on; it
  // counts as answered only once the club confirms the LockIn started.
  property string lockinOfferStartingKey: ""
  // True while the last lockIn.state read succeeded, so the offer never
  // shows over a LockIn this panel has not heard about.
  property bool lockinStateKnown: false
  // True from an offer Start until its start answer has been applied: the
  // start process can exit before its output is read.
  readonly property bool lockinOfferStarting: startProc.running || lockinOfferStartingKey !== ""
  // The booked coworking session in progress that the panel offers a LockIn
  // for, or null. Never with a LockIn live or starting.
  readonly property var lockinOffer: root.lockinOfferFor(root.coworkingCue, root.lockinStateKnown,
    root.lockinLive || root.lockinOfferStarting, root.lockinOfferAnswered)
  readonly property bool lockinOfferShown: lockinOffer !== null
  readonly property string lockinOfferText: "Coworking session in progress. Lock in too?"
  property string coworkingErrorText: ""
  property string coworkingStatusHint: ""
  property var jobs: []
  property string jobsErrorText: ""
  property string jobsStatusHint: ""
  // What the Jobs tab last showed, kept the way the feed keeps seenId: in
  // memory, for as long as the shell runs. jobsSeenKnown stays false until
  // the tab has loaded once, so nothing is new the first time.
  property bool jobsSeenKnown: false
  // The tab was opened, whether or not that load was still showing when it
  // finished: the first list to arrive after it is the one to remember.
  property bool jobsOpened: false
  property string jobsSeenAt: ""
  property int jobsNewCount: 0
  // One list for the Coworking tab: a heading row, then that group's sessions.
  readonly property var coworkingRows: {
    var rows = []
    if (coworkingMine.length > 0)
      rows = rows.concat([{ heading: "Your sessions" }], coworkingMine)
    if (coworkingOpen.length > 0)
      rows = rows.concat([{ heading: "Open sessions" }], coworkingOpen)
    return rows
  }
  // Drop a previously fetched live event once the key goes away, since
  // refreshLive() stops running while unconfigured.
  onConfiguredChanged: if (!configured) { liveEvent = null; events = []; coworkingMine = []; coworkingOpen = []; coworkingCue = null; lockinStateKnown = false; jobs = []; jobsNewCount = 0 }
  readonly property bool liveNow: liveEvent !== null && liveEvent.isLive === true
  readonly property string liveTitle: liveEvent ? String(liveEvent.title || "Live session") : ""
  readonly property bool lockinLive: lockinCurrent !== null
  readonly property bool lockinEarlyFinish: {
    var tick = root.lockinClockTick
    return root.lockinLive
      && root.lockinElapsedMs(root.lockinCurrent ? root.lockinCurrent.startedAt : "") < (30 * 60 * 1000)
  }
  readonly property int lockinSessionElapsedMs: {
    var tick = root.lockinClockTick
    return root.lockinElapsedMs(root.lockinCurrent ? root.lockinCurrent.startedAt : "")
  }
  readonly property bool hasNew: latestId !== "" && seenId !== "" && latestId !== seenId
  readonly property bool viewBusy: root.panelView === "notifications" ? listProc.running
    : root.panelView === "events" ? eventsProc.running
    : root.panelView === "coworking" ? coworkingProc.running
    : root.panelView === "jobs" ? jobsProc.running
    : (root.panelView === "lockin"
      ? (stateProc.running || startProc.running || finishProc.running || todosProc.running
        || todoAddProc.running || todoUpdateProc.running || todoDeleteProc.running)
      : feedProc.running)
  readonly property bool busy: liveProc.running || eventsProc.running || coworkingProc.running || jobsProc.running || statusProc.running || feedProc.running || unreadProc.running || listProc.running || markReadProc.running || markAllReadProc.running || stateProc.running || startProc.running || finishProc.running || todosProc.running || todoAddProc.running || todoUpdateProc.running || todoDeleteProc.running

  // One entry per view: `label` is what the tab shows, `name` is the longer
  // name read by screen readers and shown in the tooltip.
  readonly property var tabs: [
    { view: "feed", label: "Feed", name: "Feed: recent posts" },
    { view: "notifications", label: "Notifications", name: "Notifications: your unread and recent" },
    { view: "events", label: "Events", name: "Events: upcoming club events" },
    { view: "coworking", label: "Coworking", name: "Coworking: your booked and the open sessions" },
    { view: "jobs", label: root.jobsNewCount > 0 ? "Jobs \u00b7 " + root.jobsNewCount : "Jobs",
      name: "Jobs: open hiring posts" + (root.jobsNewCount > 0 ? ", " + root.jobsNewCount + " new" : "") },
    { view: "lockin", label: "LockIn", name: "LockIn: co-working session and checklist" }
  ]

  function selectView(view) {
    root.panelView = view
    if (view === "notifications") {
      root.refreshNotifications()
    } else if (view === "events") {
      root.refreshEvents()
    } else if (view === "coworking") {
      root.refreshCoworking()
    } else if (view === "jobs") {
      root.refreshJobs()
    } else if (view === "lockin") {
      root.refreshLockinState()
      root.refreshLockinTodos()
    }
  }

  // The tab row wraps onto another line when the tabs outgrow the panel, so
  // every view stays reachable at any panel width and labels stay whole.
  component TabRow: Flow {
    id: tabRow

    property var bar: null
    property var tabs: []
    property string current: ""

    signal selected(string view)

    spacing: Style.space(8)
    Accessible.role: Accessible.PageTabList
    Accessible.name: "Views"

    Repeater {
      model: tabRow.tabs

      WidgetButton {
        id: tab

        required property var modelData
        readonly property string view: String(modelData.view || "")
        readonly property string name:
          String(modelData.name || modelData.label || "").replace(/[<>]/g, "")

        bar: tabRow.bar
        text: String(modelData.label || "").replace(/[<>]/g, "")
        tooltipText: tab.name
        active: tabRow.current === tab.view
        activeColor: Color.accent
        Accessible.role: Accessible.PageTab
        Accessible.name: tab.name
        Accessible.selected: tab.active
        onPressed: function(buttonCode) {
          if (buttonCode === Qt.LeftButton) tabRow.selected(tab.view)
        }
      }
    }
  }

  function syncViewMessages() {
    if (root.panelView === "notifications") {
      errorText = notificationsErrorText
      statusHint = notificationsStatusHint
    } else if (root.panelView === "lockin") {
      errorText = lockinErrorText
      statusHint = lockinStatusHint
    } else if (root.panelView === "events") {
      errorText = eventsErrorText
      statusHint = eventsStatusHint
    } else if (root.panelView === "coworking") {
      errorText = coworkingErrorText
      statusHint = coworkingStatusHint
    } else if (root.panelView === "jobs") {
      errorText = jobsErrorText
      statusHint = jobsStatusHint
    } else {
      errorText = feedErrorText
      statusHint = feedStatusHint
    }
  }

  function formatDuration(ms) {
    if (!isFinite(ms) || ms < 0) return "0:00"
    var totalSec = Math.floor(ms / 1000)
    var m = Math.floor(totalSec / 60)
    var s = totalSec % 60
    return m + ":" + (s < 10 ? "0" : "") + s
  }

  function lockinElapsedMs(startedAt) {
    if (!lockinCurrent || !startedAt) return 0
    var start = Date.parse(startedAt)
    if (!isFinite(start)) return 0
    return Math.max(0, Date.now() + lockinSkewMs - start)
  }

  function recomputeLockinRemainingMs() {
    if (!lockinCurrent) {
      lockinRemainingMs = 0
      return
    }
    var expires = Date.parse(String(lockinCurrent.expiresAt || ""))
    if (!isFinite(expires)) {
      lockinRemainingMs = 0
      return
    }
    lockinRemainingMs = Math.max(0, expires - (Date.now() + lockinSkewMs))
  }

  function lockinPageUrl() {
    var base = String(root.baseUrl).replace(/\/$/, "")
    return base + "/lock-in"
  }

  function cmd(args) {
    var base = [root.script, "--base-url", String(root.baseUrl), "--limit", String(root.feedLimit)]
    if (root.apiKeyFile !== "")
      base = base.concat(["--key-file", String(root.apiKeyFile)])
    return base.concat(args)
  }

  function plain(s) {
    return String(s === undefined || s === null ? "" : s).replace(/[<>]/g, "")
  }

  function snippet(s, maxLen) {
    var text = String(s === undefined || s === null ? "" : s).replace(/\s+/g, " ").trim()
    if (text.length <= maxLen) return text
    return text.slice(0, maxLen - 1) + "\u2026"
  }

  function relativeTime(value) {
    var stamp = Date.parse(value)
    if (!isFinite(stamp)) return ""
    var seconds = Math.round((Date.now() - stamp) / 1000)
    if (seconds < 60) return "just now"
    var minutes = Math.round(seconds / 60)
    if (minutes < 60) return minutes + "m"
    var hours = Math.round(minutes / 60)
    if (hours < 24) return hours + "h"
    return Math.round(hours / 24) + "d"
  }

  function markSeen() {
    if (latestId !== "") seenId = latestId
  }

  function refreshFeed() {
    if (!feedProc.running) {
      feedProc.command = root.cmd(["feed"])
      feedProc.running = true
    }
  }

  function refreshNotifications() {
    if (!root.opened)
      return
    if (!listProc.running) {
      listProc.command = root.cmd(["notifications", "list"])
      listProc.running = true
    }
  }

  function refreshLockinState() {
    if (!stateProc.running) {
      stateProc.command = root.cmd(["lockin", "state"])
      stateProc.running = true
    }
  }

  function refreshLive() {
    if (!root.configured || liveProc.running)
      return
    liveProc.command = root.cmd(["events", "live"])
    liveProc.running = true
  }

  function applyLive(data) {
    // A failed liveBanner call keeps the last answer; the feed and
    // notifications views already report auth and network errors.
    if (data && data.ok === true)
      liveEvent = data.live && data.live.id ? data.live : null
  }

  function liveWhen(value) {
    var stamp = Date.parse(value)
    if (!isFinite(stamp)) return ""
    return Qt.formatDateTime(new Date(stamp), "ddd h:mm AP")
  }

  function refreshEvents() {
    if (!eventsProc.running) {
      eventsProc.command = root.cmd(["events", "upcoming"])
      eventsProc.running = true
    }
  }

  function applyEvents(data) {
    if (data && data.ok === true && Array.isArray(data.events)) {
      root.events = data.events
      eventsErrorText = ""
      eventsStatusHint = ""
    } else {
      eventsErrorText = (data && data.error) || "Could not load events."
      eventsStatusHint = (data && data.hint) || ""
    }
    if (root.panelView === "events") {
      errorText = eventsErrorText
      statusHint = eventsStatusHint
    }
  }

  // Absolute local time for an event, e.g. "Sat Nov 22 · 9:00 AM".
  function eventWhen(startsAt, isLive) {
    if (isLive) return "Live now"
    var stamp = Date.parse(startsAt)
    if (!isFinite(stamp)) return ""
    return Qt.formatDateTime(new Date(stamp), "ddd MMM d \u00b7 h:mm AP")
  }

  function refreshCoworking() {
    if (!coworkingProc.running) {
      coworkingProc.command = root.cmd(["coworking", "calendar"])
      coworkingProc.running = true
    }
  }

  function applyCoworking(data) {
    if (data && data.ok === true && Array.isArray(data.mine) && Array.isArray(data.open)) {
      root.coworkingMine = data.mine
      root.coworkingOpen = data.open
      root.coworkingCue = data.cue && data.cue.id ? data.cue : null
      coworkingErrorText = ""
      coworkingStatusHint = ""
      // A session of yours is in progress: check for a live LockIn (one
      // started on the web too) before offering one.
      var cue = root.coworkingCue
      if (cue !== null && cue.isLive === true && !root.lockinLive
          && root.lockinOfferAnswered[root.coworkingKey(cue)] !== true)
        root.refreshLockinState()
    } else {
      // No answer, no cue: the bar never shows a stale or failed state.
      root.coworkingCue = null
      coworkingErrorText = (data && data.error) || "Could not load coworking sessions."
      coworkingStatusHint = (data && data.hint) || ""
    }
    if (root.panelView === "coworking") {
      errorText = coworkingErrorText
      statusHint = coworkingStatusHint
    }
  }

  function coworkingKey(session) {
    return session ? String(session.id || "") + "|" + String(session.startsAt || "") : ""
  }

  // The offer rule: a booked session in progress, no LockIn live or
  // starting (as last read from the club), and not answered for that
  // session. tests/coworking-lockin.sh runs this function as shipped.
  function lockinOfferFor(cue, stateKnown, lockinBusy, answered) {
    if (!cue || cue.isLive !== true) return null
    if (stateKnown !== true || lockinBusy === true) return null
    var key = String(cue.id || "") + "|" + String(cue.startsAt || "")
    if (answered && answered[key] === true) return null
    return cue
  }

  function answerLockinOffer(session) {
    var answered = Object.assign({}, root.lockinOfferAnswered)
    answered[root.coworkingKey(session)] = true
    root.lockinOfferAnswered = answered
  }

  // Start on the offer: a LockIn through the usual start path, titled after
  // the coworking session, then the LockIn tab. Only ever from a click.
  function startLockinForCoworking() {
    var session = root.lockinOffer
    if (session === null) return
    root.lockinStart(root.snippet(root.plain(session.title || "Coworking session"), 160))
    // Answered only when the start succeeds: a start that never queued or
    // that the club refused leaves the offer up for this session.
    root.lockinOfferStartingKey = startProc.running ? root.coworkingKey(session) : ""
    root.selectView("lockin")
  }

  // Not now: this session is not offered again.
  function dismissLockinOffer() {
    if (root.lockinOffer !== null) root.answerLockinOffer(root.lockinOffer)
  }

  // Opens the panel straight on the Coworking tab (the bar cue's click).
  function openCoworkingTab() {
    root.panelView = "coworking"
    if (root.opened) root.refreshCoworking()
    else root.open()
  }

  function coworkingPageUrl() {
    var base = String(root.baseUrl).replace(/\/+$/, "")
    return base + "/coworking"
  }

  // A session link is opened only when it is http(s) on the configured
  // origin; anything else goes to the coworking page.
  function coworkingSafeUrl(url) {
    var base = String(root.baseUrl).replace(/\/+$/, "")
    var value = String(url === undefined || url === null ? "" : url)
    if (/^https?:\/\//i.test(base) && /^https?:\/\//i.test(value)
        && (value === base || value.indexOf(base + "/") === 0))
      return value
    return root.coworkingPageUrl()
  }

  function openCoworking(url) {
    root.openUrl(root.coworkingSafeUrl(url))
  }

  // Who is in a session, when the API says: "Hosted by Ada · with Sam, Lee".
  function coworkingWho(session) {
    if (!session) return ""
    var parts = []
    var host = String(session.host || "")
    if (host !== "") parts.push("Hosted by " + host)
    var people = Array.isArray(session.people) ? session.people.filter(function(name) { return name }) : []
    if (people.length > 0) parts.push("with " + people.join(", "))
    return parts.join(" \u00b7 ")
  }

  function refreshJobs() {
    if (root.opened && root.panelView === "jobs") root.jobsOpened = true
    if (!jobsProc.running) {
      jobsProc.command = root.cmd(["jobs", "browse"].concat(root.jobsSeenKnown ? ["--since", root.jobsSeenAt] : []))
      jobsProc.running = true
    }
  }

  function clearJobMarks() {
    if (root.jobs.some(function(job) { return job && job.isNew === true }))
      root.jobs = root.jobs.map(function(job) { return Object.assign({}, job, { isNew: false }) })
  }

  function applyJobs(data) {
    if (data && data.ok === true && Array.isArray(data.jobs)) {
      root.jobs = data.jobs
      if ((root.opened && root.panelView === "jobs") || (root.jobsOpened && !root.jobsSeenKnown)) {
        // Seen: the tab mark clears and the marker moves up. The rows keep
        // their "New" for this viewing; the next load drops it. A first
        // load that finishes after the member left the tab still sets the
        // marker, so later posts can be marked.
        root.jobsSeenAt = String(data.seenAt || "")
        root.jobsSeenKnown = true
        root.jobsNewCount = 0
      } else {
        var n = Number(data.newCount)
        root.jobsNewCount = root.jobsSeenKnown && isFinite(n) && n > 0 ? Math.floor(n) : 0
      }
      jobsErrorText = ""
      jobsStatusHint = ""
    } else {
      root.jobsNewCount = 0
      root.clearJobMarks()
      jobsErrorText = (data && data.error) || "Could not load jobs."
      jobsStatusHint = (data && data.hint) || ""
    }
    if (root.panelView === "jobs") {
      errorText = jobsErrorText
      statusHint = jobsStatusHint
    }
  }

  function jobsPageUrl() {
    var base = String(root.baseUrl).replace(/\/+$/, "")
    return base + "/jobs"
  }

  // A job link is opened only when it is http(s) on the configured origin;
  // anything else goes to the jobs page.
  function jobSafeUrl(url) {
    var base = String(root.baseUrl).replace(/\/+$/, "")
    var value = String(url === undefined || url === null ? "" : url)
    if (/^https?:\/\//i.test(base) && /^https?:\/\//i.test(value)
        && (value === base || value.indexOf(base + "/") === 0))
      return value
    return root.jobsPageUrl()
  }

  function openJob(url) {
    root.openUrl(root.jobSafeUrl(url))
  }

  // The second line of a job row: "Acme \u00b7 Remote \u00b7 Full time". The poster
  // stands in when no company is named, the location when no workplace is.
  function jobDetail(job) {
    if (!job) return ""
    return [
      String(job.company || job.poster || ""),
      String(job.workplace || job.location || ""),
      String(job.employmentType || "")
    ].filter(function(part) { return part }).join(" \u00b7 ")
  }

  function refreshLockinTodos() {
    if (!todosProc.running) {
      todosProc.command = root.cmd(["lockin", "todos"])
      todosProc.running = true
    }
  }

  function lockinTodoAddArgs(title) {
    var trimmed = String(title === undefined || title === null ? "" : title).replace(/^\s+|\s+$/g, "")
    if (trimmed === "")
      return []
    if (trimmed.length > 200)
      trimmed = trimmed.slice(0, 200)
    return ["lockin", "todo-add"].concat(trimmed.split(/\s+/))
  }

  function lockinTodoAdd(title) {
    var args = root.lockinTodoAddArgs(title)
    if (args.length === 0 || todoAddProc.running || todoUpdateProc.running || todoDeleteProc.running)
      return
    todoAddProc.command = root.cmd(args)
    todoAddProc.running = true
  }

  function lockinTodoToggle(id, completed) {
    var trimmed = String(id === undefined || id === null ? "" : id).replace(/^\s+|\s+$/g, "")
    if (trimmed === "" || todoAddProc.running || todoUpdateProc.running || todoDeleteProc.running)
      return
    if (completed === true)
      todoUpdateProc.command = root.cmd(["lockin", "todo-update", trimmed, "false"])
    else
      todoUpdateProc.command = root.cmd(["lockin", "todo-done", trimmed])
    todoUpdateProc.running = true
  }

  function lockinTodoDelete(id) {
    var trimmed = String(id === undefined || id === null ? "" : id).replace(/^\s+|\s+$/g, "")
    if (trimmed === "" || todoAddProc.running || todoUpdateProc.running || todoDeleteProc.running)
      return
    todoDeleteProc.command = root.cmd(["lockin", "todo-delete", trimmed])
    todoDeleteProc.running = true
  }

  function lockinStartArgs(title) {
    var trimmed = String(title === undefined || title === null ? "" : title).replace(/^\s+|\s+$/g, "")
    if (trimmed === "")
      return ["lockin", "start"]
    if (trimmed.length > 160)
      trimmed = trimmed.slice(0, 160)
    return ["lockin", "start"].concat(trimmed.split(/\s+/))
  }

  function lockinStart(title) {
    if (root.lockinCurrent !== null || startProc.running || finishProc.running)
      return
    startProc.command = root.cmd(root.lockinStartArgs(title))
    startProc.running = true
  }

  function lockinFinish() {
    if (!root.lockinCurrent || !root.lockinCurrent.id || finishProc.running || startProc.running)
      return
    finishProc.command = root.cmd(["lockin", "finish", String(root.lockinCurrent.id)])
    finishProc.running = true
  }

  function checkLockinWatchdog() {
    if (!root.configured || !root.lockinCurrent || !root.lockinCurrent.id)
      return
    if (root.lockinWatchdogPending || finishProc.running || startProc.running)
      return
    if (root.lockinRemainingMs > 30000 || root.lockinRemainingMs <= 0)
      return
    if (root.lockinWatchdogSessionId === String(root.lockinCurrent.id))
      return
    root.lockinWatchdogSessionId = String(root.lockinCurrent.id)
    root.lockinWatchdogRestartTitle = String(root.lockinCurrent.title || "")
    root.lockinWatchdogPending = true
    finishProc.command = root.cmd(["lockin", "finish", String(root.lockinCurrent.id)])
    finishProc.running = true
  }

  function applyLockinFinish(data) {
    if (data && data.ok === true) {
      lockinErrorText = ""
      if (root.lockinWatchdogPending) {
        if (!startProc.running) {
          startProc.command = root.cmd(root.lockinStartArgs(root.lockinWatchdogRestartTitle))
          startProc.running = true
        }
      } else {
        root.refreshLockinState()
      }
      return
    }
    root.lockinWatchdogPending = false
    if (data && data.ok !== true && root.panelView === "lockin" && root.opened) {
      lockinErrorText = data.error || "Could not finish LockIn."
      lockinStatusHint = data.hint || ""
      errorText = lockinErrorText
      statusHint = lockinStatusHint
    }
  }

  function applyLockinStart(data) {
    var offerKey = root.lockinOfferStartingKey
    root.lockinOfferStartingKey = ""
    if (data && data.ok === true) {
      if (offerKey !== "") {
        var answered = Object.assign({}, root.lockinOfferAnswered)
        answered[offerKey] = true
        root.lockinOfferAnswered = answered
      }
      lockinErrorText = ""
      if (root.lockinWatchdogPending) {
        root.lockinWatchdogNotice = true
        lockinStatusHint = "LockIn restarted automatically before the 60-minute cap."
        root.lockinWatchdogPending = false
        if (root.panelView === "lockin")
          statusHint = lockinStatusHint
      }
      root.refreshLockinState()
      return
    }
    root.lockinWatchdogPending = false
    if (data && data.ok !== true && root.panelView === "lockin" && root.opened) {
      lockinErrorText = data.error || "Could not start LockIn."
      lockinStatusHint = data.hint || ""
      errorText = lockinErrorText
      statusHint = lockinStatusHint
    }
  }

  function refresh() {
    root.refreshLive()
    if (root.opened && root.panelView === "notifications")
      root.refreshNotifications()
    else if (root.opened && root.panelView === "lockin") {
      root.refreshLockinState()
      root.refreshLockinTodos()
    } else if (root.opened && root.panelView === "events")
      root.refreshEvents()
    else if (root.opened && root.panelView === "coworking")
      root.refreshCoworking()
    else if (root.opened && root.panelView === "jobs")
      root.refreshJobs()
    else
      root.refreshFeed()
  }

  function refreshUnread() {
    if (unreadProc.running) {
      pendingUnread = true
      return
    }
    unreadProc.command = root.cmd(["notifications", "unread"])
    unreadProc.running = true
  }

  function checkStatus() {
    if (!statusProc.running) {
      statusProc.command = root.cmd(["status"])
      statusProc.running = true
    }
  }

  function openUrl(url) {
    if (!url) return
    browserProc.command = ["xdg-open", String(url)]
    browserProc.running = true
  }

  function markRead(id) {
    var trimmed = String(id === undefined || id === null ? "" : id).replace(/^\s+|\s+$/g, "")
    if (trimmed === "")
      return
    if (!root.opened || root.panelView !== "notifications")
      return
    if (markReadProc.running)
      return
    markReadProc.command = root.cmd(["notifications", "mark-read", trimmed])
    markReadProc.running = true
  }

  function markAllRead() {
    if (!root.opened || root.panelView !== "notifications")
      return
    if (markAllReadProc.running)
      return
    markAllReadProc.command = root.cmd(["notifications", "mark-all-read"])
    markAllReadProc.running = true
  }

  function applyMark(data) {
    if (data && data.ok === true) {
      if (root.panelView === "notifications") {
        notificationsErrorText = ""
        notificationsStatusHint = ""
        errorText = ""
        statusHint = ""
      }
      root.refreshUnread()
      return
    }
    if (data && data.ok !== true && root.panelView === "notifications" && root.opened) {
      notificationsErrorText = data.error || "Could not mark notifications read."
      notificationsStatusHint = data.hint || ""
      errorText = notificationsErrorText
      statusHint = notificationsStatusHint
    }
  }

  function applyStatus(data) {
    configured = data.configured === true
    statusHint = data.hint || ""
    feedStatusHint = statusHint
    notificationsStatusHint = statusHint
    if (data.configured !== true) {
      errorText = data.error || "Add your Tinkerer Club API key."
      feedErrorText = errorText
      notificationsErrorText = errorText
    } else if (errorText === "Add your Tinkerer Club API key.") {
      errorText = ""
      if (feedErrorText === "Add your Tinkerer Club API key.")
        feedErrorText = ""
      if (notificationsErrorText === "Add your Tinkerer Club API key.")
        notificationsErrorText = ""
    }
    if (root.configured && !root.opened)
      root.refreshUnread()
  }

  function applyFeed(data) {
    if (data.ok !== true) {
      feedErrorText = data.error || "Could not load the feed."
      feedStatusHint = data.hint || ""
      if (root.panelView === "feed") {
        errorText = feedErrorText
        statusHint = feedStatusHint
      }
      configured = data.error !== "Add your Tinkerer Club API key." ? configured : false
      return
    }
    configured = true
    feedErrorText = ""
    feedStatusHint = ""
    if (root.panelView === "feed") {
      errorText = ""
      statusHint = ""
    }
    posts = data.posts || []
    if (posts.length)
      latestId = String(posts[0].id || "")
    if (root.opened)
      markSeen()
    if (root.configured && root.opened)
      root.refreshUnread()
  }

  function applyUnread(data) {
    if (data && data.ok === true && typeof data.count === "number" && isFinite(data.count) && data.count >= 0)
      unreadCount = Math.floor(data.count)
    if (pendingUnread) {
      pendingUnread = false
      root.refreshUnread()
    }
  }

  function applyNotifications(data) {
    if (data && data.ok === true && Array.isArray(data.notifications)) {
      root.notifications = data.notifications
      notificationsErrorText = ""
      notificationsStatusHint = ""
      if (root.panelView === "notifications") {
        errorText = ""
        statusHint = ""
      }
      return
    }
    if (data && data.ok !== true && root.opened) {
      notificationsErrorText = data.error || "Could not load notifications."
      notificationsStatusHint = data.hint || ""
      if (root.panelView === "notifications") {
        errorText = notificationsErrorText
        statusHint = notificationsStatusHint
      }
    }
  }

  function applyLockinTodos(data) {
    if (data && data.ok === true && Array.isArray(data.todos)) {
      lockinTodos = data.todos.filter(function(item) {
        return item && item.deleted !== true
      })
      if (root.panelView === "lockin") {
        lockinErrorText = ""
        if (lockinStatusHint === "")
          statusHint = ""
      }
      return
    }
    if (data && data.ok !== true && root.panelView === "lockin" && root.opened) {
      lockinErrorText = data.error || "Could not load LockIn checklist."
      lockinStatusHint = data.hint || ""
      errorText = lockinErrorText
      statusHint = lockinStatusHint
    }
  }

  function applyLockinTodoMutation(data) {
    if (data && data.ok === true) {
      lockinErrorText = ""
      root.refreshLockinTodos()
      return
    }
    if (data && data.ok !== true && root.panelView === "lockin" && root.opened) {
      lockinErrorText = data.error || "Could not update LockIn checklist."
      lockinStatusHint = data.hint || ""
      errorText = lockinErrorText
      statusHint = lockinStatusHint
    }
  }

  function applyLockinState(data) {
    root.lockinStateKnown = data && data.ok === true
    if (data && data.ok === true) {
      lockinCurrent = data.current || null
      lockinParticipants = Array.isArray(data.participants) ? data.participants : []
      lockinServerNow = String(data.serverNow || "")
      lockinOnboarded = data.onboarded === true
      lockinLastEnd = data.lastEnd || null
      var serverStamp = Date.parse(lockinServerNow)
      lockinSkewMs = isFinite(serverStamp) ? serverStamp - Date.now() : 0
      lockinFetchedAt = Date.now()
      recomputeLockinRemainingMs()
      lockinErrorText = ""
      var keepWatchdogHint = root.lockinWatchdogNotice
      root.lockinWatchdogNotice = false
      if (!keepWatchdogHint)
        lockinStatusHint = ""
      if (root.panelView === "lockin") {
        errorText = ""
        statusHint = lockinStatusHint
      }
      return
    }
    if (data && data.ok !== true && root.panelView === "lockin" && root.opened) {
      lockinErrorText = data.error || "Could not load LockIn state."
      lockinStatusHint = data.hint || ""
      errorText = lockinErrorText
      statusHint = lockinStatusHint
    }
  }

  onPanelViewChanged: {
    root.syncViewMessages()
    // Rows already seen in the Jobs tab are not new the next time.
    if (root.panelView !== "jobs" && root.jobsNewCount === 0) root.clearJobMarks()
  }

  onOpenedChanged: {
    if (opened) {
      if (configured) refresh()
      else checkStatus()
      markSeen()
    } else {
      panelView = "feed"
    }
  }

  Process {
    id: statusProc
    command: root.cmd(["status"])
    stdout: StdioCollector {
      onStreamFinished: {
        var data
        try { data = JSON.parse(text) } catch (e) { return }
        root.applyStatus(data)
        if (root.configured && root.opened) root.refreshFeed()
        if (root.configured) root.refreshLive()
        if (root.configured) root.refreshCoworking()
      }
    }
  }

  Process {
    id: feedProc
    stdout: StdioCollector {
      onStreamFinished: {
        var data
        try { data = JSON.parse(text) } catch (e) { return }
        root.applyFeed(data)
      }
    }
  }

  Process { id: browserProc }

  Process {
    id: eventsProc
    stdout: StdioCollector {
      onStreamFinished: {
        var data
        try { data = JSON.parse(text) } catch (e) { return }
        root.applyEvents(data)
      }
    }
  }

  Process {
    id: coworkingProc
    stdout: StdioCollector {
      onStreamFinished: {
        var data
        try { data = JSON.parse(text) } catch (e) { return }
        root.applyCoworking(data)
      }
    }
  }

  Process {
    id: jobsProc
    stdout: StdioCollector {
      onStreamFinished: {
        var data
        try { data = JSON.parse(text) } catch (e) { return }
        root.applyJobs(data)
      }
    }
  }

  Process {
    id: liveProc
    stdout: StdioCollector {
      onStreamFinished: {
        var data
        try { data = JSON.parse(text) } catch (e) { return }
        root.applyLive(data)
      }
    }
  }

  Process {
    id: unreadProc
    stdout: StdioCollector {
      onStreamFinished: {
        var data
        try { data = JSON.parse(text) } catch (e) { return }
        root.applyUnread(data)
      }
    }
  }

  Process {
    id: listProc
    stdout: StdioCollector {
      onStreamFinished: {
        var data
        try { data = JSON.parse(text) } catch (e) { return }
        root.applyNotifications(data)
      }
    }
  }

  Process {
    id: markReadProc
    stdout: StdioCollector {
      onStreamFinished: {
        var data
        try { data = JSON.parse(text) } catch (e) { return }
        root.applyMark(data)
      }
    }
  }

  Process {
    id: markAllReadProc
    stdout: StdioCollector {
      onStreamFinished: {
        var data
        try { data = JSON.parse(text) } catch (e) { return }
        root.applyMark(data)
      }
    }
  }

  Process {
    id: stateProc
    stdout: StdioCollector {
      onStreamFinished: {
        var data
        try { data = JSON.parse(text) } catch (e) { return }
        root.applyLockinState(data)
      }
    }
  }

  Process {
    id: startProc
    stdout: StdioCollector {
      onStreamFinished: {
        var data
        try { data = JSON.parse(text) } catch (e) { data = null }
        root.applyLockinStart(data)
      }
    }
  }

  Process {
    id: finishProc
    stdout: StdioCollector {
      onStreamFinished: {
        var data
        try { data = JSON.parse(text) } catch (e) { return }
        root.applyLockinFinish(data)
      }
    }
  }

  Process {
    id: todosProc
    stdout: StdioCollector {
      onStreamFinished: {
        var data
        try { data = JSON.parse(text) } catch (e) { return }
        root.applyLockinTodos(data)
      }
    }
  }

  Process {
    id: todoAddProc
    stdout: StdioCollector {
      onStreamFinished: {
        var data
        try { data = JSON.parse(text) } catch (e) { return }
        if (data && data.ok === true)
          root.lockinTodoDraft = ""
        root.applyLockinTodoMutation(data)
      }
    }
  }

  Process {
    id: todoUpdateProc
    stdout: StdioCollector {
      onStreamFinished: {
        var data
        try { data = JSON.parse(text) } catch (e) { return }
        root.applyLockinTodoMutation(data)
      }
    }
  }

  Process {
    id: todoDeleteProc
    stdout: StdioCollector {
      onStreamFinished: {
        var data
        try { data = JSON.parse(text) } catch (e) { return }
        root.applyLockinTodoMutation(data)
      }
    }
  }

  Timer {
    interval: 1000
    running: root.lockinCurrent !== null
    repeat: true
    onTriggered: {
      root.lockinClockTick = (root.lockinClockTick + 1) % 1000000
      root.recomputeLockinRemainingMs()
      root.checkLockinWatchdog()
    }
  }

  Timer {
    interval: Math.max(1, root.refreshMinutes) * 60000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: {
      if (root.opened) root.refreshFeed()
      else root.checkStatus()
      if (root.configured && !root.opened && !feedProc.running) {
        feedProc.command = root.cmd(["feed"])
        feedProc.running = true
      }
      if (root.configured && !root.opened)
        root.refreshUnread()
      if (root.configured && root.lockinCurrent !== null)
        root.refreshLockinState()
      if (root.configured)
        root.refreshLive()
      if (root.configured)
        root.refreshCoworking()
      // Nothing can be new before the Jobs tab has been opened once. Opened
      // but not loaded yet (left early, or an error): keep trying.
      if (root.configured && (root.jobsSeenKnown || root.jobsOpened))
        root.refreshJobs()
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: root.anchorItem
    owner: root.barIdentity
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(root.panelWidth))
    contentHeight: panel.fittedContentHeight(body.implicitHeight)

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      onCloseRequested: root.close()
      onTabRequested: function(direction) {
        if (root.bar && typeof root.bar.switchPanelFrom === "function")
          root.bar.switchPanelFrom(root.barIdentity, direction)
      }

      Column {
        id: body
        width: parent.width
        spacing: Style.space(10)

        RowLayout {
          width: parent.width
          spacing: Style.space(8)

          Text {
            text: "Tinkerer Club"
            color: root.contentForeground
            font.family: root.contentFontFamily
            font.pixelSize: Style.font.subtitle
            font.bold: true
            Layout.fillWidth: true
            wrapMode: Text.WordWrap
          }

          WidgetButton {
            bar: root.bar
            text: root.viewBusy ? "\u2026" : "Refresh"
            enabled: !root.viewBusy
            onPressed: function(buttonCode) {
              if (buttonCode === Qt.LeftButton) root.refresh()
            }
          }
        }

        Item {
          id: liveBanner
          width: parent.width
          visible: root.configured && root.liveEvent !== null
          height: visible ? liveBannerRow.implicitHeight + Style.space(12) : 0

          Rectangle {
            anchors.fill: parent
            radius: Style.space(4)
            color: liveBannerMouse.containsMouse
              ? Style.hoverFillFor(root.contentForeground, Color.accent, Color.urgent)
              : "transparent"
            border.color: root.liveNow ? Color.urgent : root.mutedForeground
            border.width: 1
          }

          MouseArea {
            id: liveBannerMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: if (root.liveEvent) root.openUrl(root.liveEvent.url)
          }

          RowLayout {
            id: liveBannerRow
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.margins: Style.space(8)
            spacing: Style.space(8)

            Text {
              textFormat: Text.PlainText
              text: root.liveNow ? "\u25cf LIVE" : "Next live"
              color: root.liveNow ? Color.urgent : root.mutedForeground
              font.family: root.contentFontFamily
              font.pixelSize: Style.font.bodySmall
              font.bold: true
            }

            Text {
              Layout.fillWidth: true
              textFormat: Text.PlainText
              text: root.plain(root.snippet(root.liveTitle, 70))
              color: root.contentForeground
              font.family: root.contentFontFamily
              font.pixelSize: Style.font.body
              elide: Text.ElideRight
            }

            Text {
              textFormat: Text.PlainText
              text: root.liveNow
                ? "Join"
                : root.plain(root.liveWhen(root.liveEvent ? root.liveEvent.startsAt : ""))
              color: root.liveNow ? Color.accent : root.mutedForeground
              font.family: root.contentFontFamily
              font.pixelSize: Style.font.bodySmall
            }
          }
        }

        TabRow {
          width: parent.width
          bar: root.bar
          tabs: root.tabs
          current: root.panelView
          onSelected: function(view) { root.selectView(view) }
        }

        // The LockIn offer while a booked coworking session is in progress.
        RowLayout {
          width: parent.width
          spacing: Style.space(8)
          visible: root.lockinOfferShown && (root.panelView === "coworking" || root.panelView === "lockin")

          Text {
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: root.plain(root.lockinOfferText)
            color: root.contentForeground
            font.family: root.contentFontFamily
            font.pixelSize: Style.font.body
            elide: Text.ElideRight
          }

          WidgetButton {
            bar: root.bar
            text: "Start"
            enabled: !root.lockinOfferStarting && !finishProc.running
            onPressed: function(buttonCode) {
              if (buttonCode === Qt.LeftButton)
                root.startLockinForCoworking()
            }
          }

          WidgetButton {
            bar: root.bar
            text: "Not now"
            onPressed: function(buttonCode) {
              if (buttonCode === Qt.LeftButton)
                root.dismissLockinOffer()
            }
          }
        }

        RowLayout {
          width: parent.width
          spacing: Style.space(8)
          visible: root.panelView === "notifications" && root.unreadCount > 0

          WidgetButton {
            bar: root.bar
            text: "Mark all read"
            enabled: !markAllReadProc.running
            onPressed: function(buttonCode) {
              if (buttonCode === Qt.LeftButton)
                root.markAllRead()
            }
          }

          Item { Layout.fillWidth: true }
        }

        Text {
          width: parent.width
          visible: root.errorText !== ""
          text: root.plain(root.errorText)
          color: Color.urgent
          font.family: root.contentFontFamily
          font.pixelSize: Style.font.body
          wrapMode: Text.WordWrap
        }

        Text {
          width: parent.width
          visible: root.statusHint !== ""
          text: root.plain(root.statusHint)
          color: root.mutedForeground
          font.family: root.contentFontFamily
          font.pixelSize: Style.font.bodySmall
          wrapMode: Text.WordWrap
        }

        Flickable {
          id: feedFlick
          width: parent.width
          height: Math.min(feedColumn.implicitHeight, root.listMaxHeight)
          contentWidth: width
          contentHeight: feedColumn.implicitHeight
          clip: true
          boundsBehavior: Flickable.StopAtBounds
          flickableDirection: Flickable.VerticalFlick
          visible: root.panelView === "feed" && root.posts.length > 0

          Column {
            id: feedColumn
            width: feedFlick.width
            spacing: Style.space(6)

            Repeater {
              model: root.posts

              delegate: Item {
                required property var modelData
                width: feedColumn.width
                height: row.implicitHeight + Style.space(8)

                Rectangle {
                  anchors.fill: parent
                  radius: Style.space(4)
                  color: rowMouse.containsMouse
                    ? Style.hoverFillFor(root.contentForeground, Color.accent, Color.urgent)
                    : "transparent"
                }

                MouseArea {
                  id: rowMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.openUrl(modelData.url)
                }

                Column {
                  id: row
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  anchors.margins: Style.space(8)
                  spacing: Style.space(2)

                  Text {
                    width: parent.width
                    text: root.plain(modelData.author || "Tinkerer")
                    color: root.mutedForeground
                    font.family: root.contentFontFamily
                    font.pixelSize: Style.font.bodySmall
                    elide: Text.ElideRight
                  }

                  Text {
                    width: parent.width
                    text: root.plain(root.snippet(modelData.title || modelData.content || "Untitled", 90))
                    color: root.contentForeground
                    font.family: root.contentFontFamily
                    font.pixelSize: Style.font.body
                    wrapMode: Text.WordWrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                  }

                  Text {
                    width: parent.width
                    text: root.plain([
                      root.relativeTime(modelData.publishedAt),
                      modelData.commentCount ? (modelData.commentCount + " comments") : "",
                      modelData.reactionCount ? (modelData.reactionCount + " reactions") : ""
                    ].filter(function(part) { return part }).join(" \u00b7 "))
                    color: root.mutedForeground
                    font.family: root.contentFontFamily
                    font.pixelSize: Style.font.caption
                    elide: Text.ElideRight
                  }
                }
              }
            }
          }
        }

        Flickable {
          id: notificationsFlick
          width: parent.width
          height: Math.min(notificationsColumn.implicitHeight, root.listMaxHeight)
          contentWidth: width
          contentHeight: notificationsColumn.implicitHeight
          clip: true
          boundsBehavior: Flickable.StopAtBounds
          flickableDirection: Flickable.VerticalFlick
          visible: root.panelView === "notifications" && root.notifications.length > 0

          Column {
            id: notificationsColumn
            width: notificationsFlick.width
            spacing: Style.space(6)

            Repeater {
              model: root.notifications

              delegate: Item {
                required property var modelData
                width: notificationsColumn.width
                height: Math.max(noteRow.implicitHeight, markReadBtn.implicitHeight) + Style.space(8)

                Rectangle {
                  anchors.fill: parent
                  radius: Style.space(4)
                  color: noteMouse.containsMouse
                    ? Style.hoverFillFor(root.contentForeground, Color.accent, Color.urgent)
                    : "transparent"
                }

                MouseArea {
                  id: noteMouse
                  anchors.left: parent.left
                  anchors.top: parent.top
                  anchors.bottom: parent.bottom
                  anchors.right: markReadBtn.left
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.openUrl(modelData.url)
                }

                WidgetButton {
                  id: markReadBtn
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  anchors.rightMargin: Style.space(8)
                  bar: root.bar
                  text: "Mark read"
                  enabled: !markReadProc.running
                  onPressed: function(buttonCode) {
                    if (buttonCode === Qt.LeftButton)
                      root.markRead(String(modelData.id || ""))
                  }
                }

                Column {
                  id: noteRow
                  anchors.left: parent.left
                  anchors.right: markReadBtn.left
                  anchors.verticalCenter: parent.verticalCenter
                  anchors.leftMargin: Style.space(8)
                  anchors.rightMargin: Style.space(8)
                  spacing: Style.space(2)

                  Text {
                    width: parent.width
                    textFormat: Text.PlainText
                    text: root.plain(modelData.sender || "Tinkerer")
                    color: root.mutedForeground
                    font.family: root.contentFontFamily
                    font.pixelSize: Style.font.bodySmall
                    elide: Text.ElideRight
                  }

                  Text {
                    width: parent.width
                    textFormat: Text.PlainText
                    text: {
                      var title = root.plain(root.snippet(modelData.title, 90))
                      return title !== "" ? title : "Notification"
                    }
                    color: root.contentForeground
                    font.family: root.contentFontFamily
                    font.pixelSize: Style.font.body
                    wrapMode: Text.WordWrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                  }

                  Text {
                    width: parent.width
                    textFormat: Text.PlainText
                    text: root.plain(root.relativeTime(modelData.createdAt))
                    color: root.mutedForeground
                    font.family: root.contentFontFamily
                    font.pixelSize: Style.font.caption
                    elide: Text.ElideRight
                  }
                }
              }
            }
          }
        }

        Flickable {
          id: eventsFlick
          width: parent.width
          height: Math.min(eventsColumn.implicitHeight, root.listMaxHeight)
          contentWidth: width
          contentHeight: eventsColumn.implicitHeight
          clip: true
          boundsBehavior: Flickable.StopAtBounds
          flickableDirection: Flickable.VerticalFlick
          visible: root.panelView === "events" && root.events.length > 0

          Column {
            id: eventsColumn
            width: eventsFlick.width
            spacing: Style.space(6)

            Repeater {
              model: root.events

              delegate: Item {
                required property var modelData
                width: eventsColumn.width
                height: eventRow.implicitHeight + Style.space(8)

                Rectangle {
                  anchors.fill: parent
                  radius: Style.space(4)
                  color: eventMouse.containsMouse
                    ? Style.hoverFillFor(root.contentForeground, Color.accent, Color.urgent)
                    : "transparent"
                }

                MouseArea {
                  id: eventMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.openUrl(modelData.url)
                }

                Column {
                  id: eventRow
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  anchors.margins: Style.space(8)
                  spacing: Style.space(2)

                  Text {
                    width: parent.width
                    textFormat: Text.PlainText
                    text: root.plain(root.eventWhen(modelData.startsAt, modelData.isLive === true))
                    color: modelData.isLive === true ? Color.urgent : root.mutedForeground
                    font.family: root.contentFontFamily
                    font.pixelSize: Style.font.bodySmall
                    font.bold: modelData.isLive === true
                    elide: Text.ElideRight
                  }

                  Text {
                    width: parent.width
                    textFormat: Text.PlainText
                    text: root.plain(root.snippet(modelData.title || "Event", 90))
                    color: root.contentForeground
                    font.family: root.contentFontFamily
                    font.pixelSize: Style.font.body
                    wrapMode: Text.WordWrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                  }

                  Text {
                    width: parent.width
                    textFormat: Text.PlainText
                    text: root.plain(String(modelData.url || "").replace(/^https?:\/\//, ""))
                    color: root.mutedForeground
                    font.family: root.contentFontFamily
                    font.pixelSize: Style.font.caption
                    elide: Text.ElideMiddle
                  }
                }
              }
            }
          }
        }

        Flickable {
          id: coworkingFlick
          width: parent.width
          height: Math.min(coworkingColumn.implicitHeight, root.listMaxHeight)
          contentWidth: width
          contentHeight: coworkingColumn.implicitHeight
          clip: true
          boundsBehavior: Flickable.StopAtBounds
          flickableDirection: Flickable.VerticalFlick
          visible: root.panelView === "coworking" && root.coworkingRows.length > 0

          Column {
            id: coworkingColumn
            width: coworkingFlick.width
            spacing: Style.space(6)

            Repeater {
              model: root.coworkingRows

              delegate: Item {
                id: coworkingItem
                required property var modelData
                readonly property bool isHeading: modelData.heading !== undefined
                readonly property string who: root.plain(root.coworkingWho(modelData))
                width: coworkingColumn.width
                height: isHeading
                  ? coworkingHeading.implicitHeight + Style.space(4)
                  : coworkingRow.implicitHeight + Style.space(8)

                Text {
                  id: coworkingHeading
                  visible: coworkingItem.isHeading
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  textFormat: Text.PlainText
                  text: root.plain(coworkingItem.isHeading ? coworkingItem.modelData.heading : "")
                  color: root.mutedForeground
                  font.family: root.contentFontFamily
                  font.pixelSize: Style.font.bodySmall
                  font.bold: true
                  elide: Text.ElideRight
                }

                Rectangle {
                  anchors.fill: parent
                  visible: !coworkingItem.isHeading
                  radius: Style.space(4)
                  color: coworkingMouse.containsMouse
                    ? Style.hoverFillFor(root.contentForeground, Color.accent, Color.urgent)
                    : "transparent"
                }

                MouseArea {
                  id: coworkingMouse
                  anchors.fill: parent
                  enabled: !coworkingItem.isHeading
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.openCoworking(modelData.url)
                }

                Column {
                  id: coworkingRow
                  visible: !coworkingItem.isHeading
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  anchors.margins: Style.space(8)
                  spacing: Style.space(2)

                  Text {
                    width: parent.width
                    textFormat: Text.PlainText
                    text: root.plain(root.eventWhen(modelData.startsAt, modelData.isLive === true))
                    color: modelData.isLive === true ? Color.urgent : root.mutedForeground
                    font.family: root.contentFontFamily
                    font.pixelSize: Style.font.bodySmall
                    font.bold: modelData.isLive === true
                    elide: Text.ElideRight
                  }

                  Text {
                    width: parent.width
                    textFormat: Text.PlainText
                    text: root.plain(root.snippet(modelData.title || "Coworking session", 90))
                    color: root.contentForeground
                    font.family: root.contentFontFamily
                    font.pixelSize: Style.font.body
                    wrapMode: Text.WordWrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                  }

                  Text {
                    width: parent.width
                    visible: coworkingItem.who !== ""
                    textFormat: Text.PlainText
                    text: root.plain(root.coworkingWho(modelData))
                    color: root.mutedForeground
                    font.family: root.contentFontFamily
                    font.pixelSize: Style.font.caption
                    elide: Text.ElideRight
                  }
                }
              }
            }
          }
        }

        Text {
          width: parent.width
          visible: root.panelView === "coworking" && root.configured && root.coworkingRows.length === 0 && !root.viewBusy && root.errorText === ""
          text: "No coworking sessions scheduled."
          color: root.mutedForeground
          font.family: root.contentFontFamily
          font.pixelSize: Style.font.body
        }

        WidgetButton {
          width: parent.width
          visible: root.panelView === "coworking" && root.configured
          bar: root.bar
          text: "Open Coworking on web"
          tooltipText: "Book, join or cancel a session on the site"
          onPressed: function(buttonCode) {
            if (buttonCode === Qt.LeftButton)
              root.openUrl(root.coworkingPageUrl())
          }
        }

        Flickable {
          id: jobsFlick
          width: parent.width
          height: Math.min(jobsColumn.implicitHeight, root.listMaxHeight)
          contentWidth: width
          contentHeight: jobsColumn.implicitHeight
          clip: true
          boundsBehavior: Flickable.StopAtBounds
          flickableDirection: Flickable.VerticalFlick
          visible: root.panelView === "jobs" && root.jobs.length > 0

          Column {
            id: jobsColumn
            width: jobsFlick.width
            spacing: Style.space(6)

            Repeater {
              model: root.jobs

              delegate: Item {
                id: jobItem
                required property var modelData
                readonly property string detail: root.plain(root.jobDetail(modelData))
                readonly property string age: root.plain(root.relativeTime(modelData.postedAt))
                readonly property bool isNew: modelData.isNew === true
                width: jobsColumn.width
                height: jobRow.implicitHeight + Style.space(8)

                Rectangle {
                  anchors.fill: parent
                  radius: Style.space(4)
                  color: jobMouse.containsMouse
                    ? Style.hoverFillFor(root.contentForeground, Color.accent, Color.urgent)
                    : "transparent"
                }

                MouseArea {
                  id: jobMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.openJob(modelData.url)
                }

                Column {
                  id: jobRow
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  anchors.margins: Style.space(8)
                  spacing: Style.space(2)

                  Text {
                    width: parent.width
                    textFormat: Text.PlainText
                    text: root.plain(root.snippet(modelData.title || "Job post", 90))
                    color: root.contentForeground
                    font.family: root.contentFontFamily
                    font.pixelSize: Style.font.body
                    wrapMode: Text.WordWrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                  }

                  Text {
                    width: parent.width
                    visible: jobItem.detail !== ""
                    textFormat: Text.PlainText
                    text: root.plain(root.jobDetail(modelData))
                    color: root.mutedForeground
                    font.family: root.contentFontFamily
                    font.pixelSize: Style.font.bodySmall
                    elide: Text.ElideRight
                  }

                  Text {
                    width: parent.width
                    visible: jobItem.age !== "" || jobItem.isNew
                    textFormat: Text.PlainText
                    text: root.plain([jobItem.isNew ? "New" : "", jobItem.age].filter(function(part) { return part }).join(" \u00b7 "))
                    color: jobItem.isNew ? Color.accent : root.mutedForeground
                    font.family: root.contentFontFamily
                    font.pixelSize: Style.font.caption
                    elide: Text.ElideRight
                  }
                }
              }
            }
          }
        }

        Text {
          width: parent.width
          visible: root.panelView === "jobs" && root.configured && root.jobs.length === 0 && !root.viewBusy && root.errorText === ""
          text: "No open job posts."
          color: root.mutedForeground
          font.family: root.contentFontFamily
          font.pixelSize: Style.font.body
        }

        WidgetButton {
          width: parent.width
          visible: root.panelView === "jobs" && root.configured
          bar: root.bar
          text: "Open Jobs on web"
          tooltipText: "Post, apply or filter on the site"
          onPressed: function(buttonCode) {
            if (buttonCode === Qt.LeftButton)
              root.openUrl(root.jobsPageUrl())
          }
        }

        Text {
          width: parent.width
          visible: root.panelView === "events" && root.configured && root.events.length === 0 && !root.viewBusy && root.errorText === ""
          text: "No upcoming events."
          color: root.mutedForeground
          font.family: root.contentFontFamily
          font.pixelSize: Style.font.body
        }

        Text {
          width: parent.width
          visible: root.panelView === "feed" && root.configured && root.posts.length === 0 && !root.viewBusy && root.errorText === ""
          text: "No posts yet."
          color: root.mutedForeground
          font.family: root.contentFontFamily
          font.pixelSize: Style.font.body
        }

        Text {
          width: parent.width
          visible: root.panelView === "notifications" && root.configured && root.notifications.length === 0 && !root.viewBusy && root.errorText === ""
          text: "No notifications yet."
          color: root.mutedForeground
          font.family: root.contentFontFamily
          font.pixelSize: Style.font.body
        }

        Column {
          width: parent.width
          spacing: Style.space(8)
          visible: root.panelView === "lockin"

          Column {
            width: parent.width
            spacing: Style.space(6)
            visible: root.lockinCurrent === null && root.configured

            Text {
              width: parent.width
              text: "Session title (optional)"
              color: root.mutedForeground
              font.family: root.contentFontFamily
              font.pixelSize: Style.font.bodySmall
            }

            Rectangle {
              width: parent.width
              height: lockinTitleField.implicitHeight + Style.space(8)
              radius: Style.space(4)
              color: Style.hoverFillFor(root.contentForeground, Color.accent, Color.urgent)
              border.color: root.mutedForeground
              border.width: 1

              TextInput {
                id: lockinTitleField
                anchors.fill: parent
                anchors.margins: Style.space(4)
                text: root.lockinTitleDraft
                onTextChanged: root.lockinTitleDraft = text
                color: root.contentForeground
                font.family: root.contentFontFamily
                font.pixelSize: Style.font.body
                maximumLength: 160
                selectByMouse: true
                clip: true
              }
            }

            WidgetButton {
              width: parent.width
              bar: root.bar
              text: "Start"
              enabled: !startProc.running && !finishProc.running
              onPressed: function(buttonCode) {
                if (buttonCode === Qt.LeftButton)
                  root.lockinStart(root.lockinTitleDraft)
              }
            }
          }

          Column {
            width: parent.width
            spacing: Style.space(4)
            visible: root.lockinCurrent !== null

            Text {
              width: parent.width
              text: root.plain(root.lockinCurrent ? root.lockinCurrent.title || "LockIn" : "")
              color: root.contentForeground
              font.family: root.contentFontFamily
              font.pixelSize: Style.font.subtitle
              font.bold: true
              wrapMode: Text.WordWrap
            }

            RowLayout {
              width: parent.width
              spacing: Style.space(12)

              Text {
                text: "Elapsed " + root.formatDuration(root.lockinSessionElapsedMs)
                color: root.contentForeground
                font.family: root.contentFontFamily
                font.pixelSize: Style.font.body
              }

              Text {
                text: root.formatDuration(root.lockinRemainingMs) + " left"
                color: Color.accent
                font.family: root.contentFontFamily
                font.pixelSize: Style.font.body
                font.bold: true
              }
            }

            Text {
              width: parent.width
              text: "60 min cap"
              color: root.mutedForeground
              font.family: root.contentFontFamily
              font.pixelSize: Style.font.caption
            }

            Text {
              width: parent.width
              visible: root.lockinEarlyFinish
              text: "Finishing before 30 minutes does not earn Sparkles. The reward window is 30\u201360 minutes."
              color: root.mutedForeground
              font.family: root.contentFontFamily
              font.pixelSize: Style.font.bodySmall
              wrapMode: Text.WordWrap
            }

            WidgetButton {
              width: parent.width
              bar: root.bar
              text: "Finish"
              enabled: !startProc.running && !finishProc.running
              onPressed: function(buttonCode) {
                if (buttonCode === Qt.LeftButton)
                  root.lockinFinish()
              }
            }
          }

          Column {
            width: parent.width
            spacing: Style.space(6)
            visible: root.lockinCurrent !== null

            Text {
              width: parent.width
              text: "Locked in now \u00b7 " + root.lockinParticipants.length
              color: root.mutedForeground
              font.family: root.contentFontFamily
              font.pixelSize: Style.font.bodySmall
              font.bold: true
            }

            Repeater {
              model: root.lockinParticipants

              delegate: Column {
                required property var modelData
                width: parent.width
                spacing: Style.space(2)

                Text {
                  width: parent.width
                  text: root.plain(modelData.name || "Tinkerer")
                  color: root.contentForeground
                  font.family: root.contentFontFamily
                  font.pixelSize: Style.font.body
                  elide: Text.ElideRight
                }

                Text {
                  width: parent.width
                  text: root.plain(root.snippet(modelData.title || "", 60))
                  color: root.mutedForeground
                  font.family: root.contentFontFamily
                  font.pixelSize: Style.font.bodySmall
                  elide: Text.ElideRight
                }

                Text {
                  width: parent.width
                  readonly property int tick: root.lockinClockTick
                  text: root.formatDuration(root.lockinElapsedMs(modelData.startedAt)) + " elapsed"
                  color: root.mutedForeground
                  font.family: root.contentFontFamily
                  font.pixelSize: Style.font.caption
                }
              }
            }
          }

          Text {
            width: parent.width
            visible: root.lockinCurrent === null && root.configured && !root.viewBusy && root.errorText === ""
            text: "No LockIn session running."
            color: root.mutedForeground
            font.family: root.contentFontFamily
            font.pixelSize: Style.font.body
          }

          Text {
            width: parent.width
            visible: root.lockinCurrent === null && root.lockinLastEnd && root.lockinLastEnd.automaticallyEnded === true && root.errorText === ""
            text: "Your last session ended at the 60-minute cap."
            color: root.mutedForeground
            font.family: root.contentFontFamily
            font.pixelSize: Style.font.bodySmall
            wrapMode: Text.WordWrap
          }

          Text {
            width: parent.width
            visible: !root.lockinOnboarded && root.errorText === ""
            text: "Set up LockIn on the web to join co-working sessions."
            color: root.mutedForeground
            font.family: root.contentFontFamily
            font.pixelSize: Style.font.bodySmall
            wrapMode: Text.WordWrap
          }

          WidgetButton {
            width: parent.width
            visible: !root.lockinOnboarded
            bar: root.bar
            text: "Open LockIn on web"
            onPressed: function(buttonCode) {
              if (buttonCode === Qt.LeftButton)
                root.openUrl(root.lockinPageUrl())
            }
          }

          Column {
            width: parent.width
            spacing: Style.space(6)
            visible: root.configured

            Text {
              width: parent.width
              text: "Checklist"
              color: root.mutedForeground
              font.family: root.contentFontFamily
              font.pixelSize: Style.font.bodySmall
              font.bold: true
            }

            Rectangle {
              width: parent.width
              height: lockinTodoField.implicitHeight + Style.space(8)
              radius: Style.space(4)
              color: Style.hoverFillFor(root.contentForeground, Color.accent, Color.urgent)
              border.color: root.mutedForeground
              border.width: 1

              TextInput {
                id: lockinTodoField
                anchors.fill: parent
                anchors.margins: Style.space(4)
                text: root.lockinTodoDraft
                onTextChanged: root.lockinTodoDraft = text
                color: root.contentForeground
                font.family: root.contentFontFamily
                font.pixelSize: Style.font.body
                maximumLength: 200
                selectByMouse: true
                clip: true
              }
            }

            WidgetButton {
              width: parent.width
              bar: root.bar
              text: "Add todo"
              enabled: !todoAddProc.running && !todoUpdateProc.running && !todoDeleteProc.running
              onPressed: function(buttonCode) {
                if (buttonCode === Qt.LeftButton)
                  root.lockinTodoAdd(root.lockinTodoDraft)
              }
            }

            Repeater {
              model: root.lockinTodos

              delegate: RowLayout {
                required property var modelData
                width: parent.width
                spacing: Style.space(6)

                WidgetButton {
                  bar: root.bar
                  text: modelData.completed === true ? "\u2611" : "\u2610"
                  enabled: !todoAddProc.running && !todoUpdateProc.running && !todoDeleteProc.running
                  onPressed: function(buttonCode) {
                    if (buttonCode === Qt.LeftButton)
                      root.lockinTodoToggle(modelData.id, modelData.completed === true)
                  }
                }

                Text {
                  Layout.fillWidth: true
                  text: root.plain(modelData.title || "")
                  color: modelData.completed === true ? root.mutedForeground : root.contentForeground
                  font.family: root.contentFontFamily
                  font.pixelSize: Style.font.body
                  font.strikeout: modelData.completed === true
                  wrapMode: Text.WordWrap
                }

                WidgetButton {
                  bar: root.bar
                  text: "Delete"
                  enabled: !todoAddProc.running && !todoUpdateProc.running && !todoDeleteProc.running
                  onPressed: function(buttonCode) {
                    if (buttonCode === Qt.LeftButton)
                      root.lockinTodoDelete(modelData.id)
                  }
                }
              }
            }

            Text {
              width: parent.width
              visible: root.lockinTodos.length === 0 && !todosProc.running && root.errorText === ""
              text: "No checklist items yet."
              color: root.mutedForeground
              font.family: root.contentFontFamily
              font.pixelSize: Style.font.bodySmall
            }
          }
        }

        WidgetButton {
          width: parent.width
          bar: root.bar
          text: "Open Tinkerer Club"
          onPressed: function(buttonCode) {
            if (buttonCode === Qt.LeftButton) root.openUrl(root.baseUrl)
          }
        }
      }
    }
  }
}
