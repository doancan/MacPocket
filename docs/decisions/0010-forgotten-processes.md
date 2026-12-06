# 0010. A guard for forgotten processes

Status: Accepted

## Context

Work that nobody looks at can keep a core busy for days. In the case that started this, three iOS simulators had
been booted for six to eight days: Simulator.app was not running, but the simulator runtime daemons (`locationd`,
`diagnosticd`, `pairedsyncd` under the runtime's `RuntimeRoot`) used 19–49 % of a core each, and a Playwright
`chrome-headless-shell` used 93 %. None had a window. Two more simulators found on the same Mac belonged to Xcode
Previews' device set, which `simctl list` does not show at all.

Stopping processes is dangerous: a PID can belong to another process by the time a notification is clicked, a
process tree can contain the person's shell or MacPocket itself, and something a login item keeps alive comes back
however often it is stopped.

## Decision

MacPocket watches for forgotten work and tells the person; it stops work only when they asked for that.

- **On by default, notify only.** Automatic stopping is opt-in per category (simulator, headless browser, dev
  server, build tool, other) and only for work nothing supervises: no living terminal, IDE, other app, tmux, screen,
  ssh session or test runner above it. Every automatic stop is announced first with a grace notification (60 s by
  default) offering "Keep running", and every stop, automatic or manual, is recorded in a visible history.
- **Judged per group, from CPU time.** A group is a booted simulator (its `launchd_sim` and every runtime daemon
  below it) or a process tree cut below whatever a person works in; members below the limit add up. CPU is the
  CPU-time delta since the previous snapshot, taken every 60 s by a sampler of its own. A group counts when it is
  at or above the limit (25 % of one core) in at least 80 % of the samples across the whole window (30 minutes,
  half of it on battery if the person keeps that option). A gap of more than two intervals (sleep) starts the window
  again; the unmeasured time is never counted.
- **Never a finding or a target:** other users' and root's processes, PID 0/1, Apple's code (`/System`,
  `/usr/libexec`, `/usr/sbin`, `/sbin`, `/Library/Apple`) outside a simulator runtime, MacPocket (release and
  development) and its ancestors, regular apps and their helper families (`AppProcessFamily`), the interactive shell
  a person types in (a shell that leads a job on a terminal, whatever hosts it), and anything the person exempted (by
  executable, app bundle or simulator device).
- **Simulators are found through launchd, not simctl.** Each booted device runs as
  `com.apple.CoreSimulator.SimDevice.<UDID>`; its name and runtime come from the `device.plist` in the standard,
  Previews or testing device set. A simulator is shut down with `simctl --set <set> shutdown <udid>`, never by
  signalling its daemons. One that cannot be identified is shown without a stop action. Xcode supervises Previews and
  testing devices; Simulator.app supervises the standard ones.
- **Stopping re-checks everything at the moment it acts.** The root must still have its recorded start time; the
  group is read again from the live table; a child that claims to have started before its parent is a reused PID and
  is left alone; foreign, Apple and MacPocket processes are refused. The walk down the tree stops at places a person
  works in (an interactive shell, a multiplexer, ssh, a test runner) and at an app the finding did not record; none
  of them is signalled. SIGTERM goes to the leaves first and the root
  last; after 5 s SIGKILL goes only to processes that still have their identity. Each member is reported as stopped,
  already gone, refused or still running.
- **The person stays in control.** The guard can be paused (1 h, 4 h, until tomorrow), one run can be snoozed
  ("Keep running"; a restart is a new run), and work that is stopped automatically three times in a row, each time
  coming back within one window plus the grace, is no longer stopped automatically while MacPocket runs: the finding
  says it restarts itself and points to Startup Items.
- **Nothing private leaves the process table.** Findings carry executable paths, never command lines.

## Consequences

- The guard costs one process-table read a minute, plus `launchctl list` only while a `launchd_sim` is running and
  its devices are not known yet; its own CPU time is measured and logged in development builds.
- A forgotten process inside a living terminal is reported, but never stopped automatically; the person decides.
- Work that is busy in bursts below 80 % of a window, or under the limit in total, is not reported. The threshold and
  the window are settings.
- `simctl` comes with Xcode; without it a simulator finding still appears, and stopping it reports that the tool is
  missing.
