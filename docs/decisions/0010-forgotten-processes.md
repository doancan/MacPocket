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

## Amendment: named presets

Developer leftovers that keep running after their tool is gone are common enough to deserve a name: Xcode's helpers
(SourceKitService, swift-frontend, XCBBuildService/SWBBuildService, IBAgent, lldb-rpc-server), Gradle and Kotlin
daemons, Jupyter kernels, local model servers (Ollama, LM Studio) and container VMs (Docker, OrbStack).

- **A preset names, it does not decide who counts.** It is a field of the finding (`ForgottenPreset`), not a new
  category: the category and its opt-in stay what the executable gives (a Gradle daemon is still `java`, a dev
  server). Everything above still applies first: an app's helper family, a simulator's daemons and Apple's code are
  never findings, so SourceKitService is reported only after Xcode has quit and left it running.
- **The root names the group.** The title must describe everything Stop ends, so a kernel under a running Jupyter
  server does not rename the server's tree. A named finding also shows the resident memory of its members.
- **Arguments are read, never kept.** Gradle, Kotlin and Jupyter run as `java` or `python`; only those executables,
  and only the person's own, are read with `sysctl(KERN_PROCARGS2)`: exactly `argc` strings, never the environment,
  matched against whole arguments (the daemon's main class, `ipykernel_launcher`). The process's start time is
  checked again after the read. Only the preset is kept, once per process run; the arguments are dropped at once and
  never stored, logged or shown. "Always ignore" on such a finding records the preset, not the shared `java`.
- **Container VMs are stopped only by the person.** A group with a process that runs a Docker or OrbStack VM
  (`com.docker.*` in Docker.app, OrbStack's helper; not their command line tools) anywhere in it is never stopped
  automatically, whatever its category's policy, and its notification offers no Stop. The app asks with a plain alert
  (no "Don't ask again") that names the data loss. The stopper refuses any stop not confirmed in the app whose live
  tree reaches such a process.
- **Work held in memory is stopped only by the person, wherever it sits.** A notebook kernel or a model server as any
  member of a group (a kernel under `jupyter lab` included) makes the whole group need the in-app confirmation, which
  names the loss. The kernel is recognised by `-m ipykernel_launcher`, `-m ipykernel`, the `ipykernel_launcher.py`
  path or the `jupyter-kernel` script. Arguments that cannot be read are read again next pass. Only the alert that
  names the loss counts as a confirmation: an automatic stop, Stop in a notification and the app's plain Stop all make
  the stopper read the live tree's `python` and `java` arguments again, and it refuses when one is a kernel or cannot
  be read; the app then says so, and the next pass offers the alert.

Consequences: the argument read costs one `sysctl` per new `java`/`python` run, inside the guard's measured pass.
Docker's and OrbStack's guests run in Apple's `com.apple.Virtualization.VirtualMachine` service under `/System`, which
stays outside the guard; a Docker finding counts and shows only Docker's own processes, not the guest's CPU or memory.

## Amendment: attended terminals and honest findings

A Claude Code session someone was working in was listed as "possibly forgotten", and the confirmation did not say
that Stop would end the work in their terminal tab. Busy CPU with no window in front of it is not enough to call work
forgotten.

- **Typing is attention.** macOS stamps a terminal device's access time when it is read (input) and its modification
  time when it is written (output), as `w` shows. The sampler reads each of the person's processes' controlling
  terminal (`e_tdev`, with `PROC_FLAG_CONTROLT`) and stats each device once per pass; only the access time is used, so
  a dev server that keeps printing logs is not attended. A group's terminals are its members' and its nearest
  ancestor's that has one: what an agent session starts runs without a terminal, the session does not. A tree
  reparented to launchd has none, since the device number it remembers may be a new tab's.
- **Attention holds the report back, it does not reset the measurement.** The attention window is the busy window, so
  a group is reported when it was busy for the window and nobody typed in its terminal for the window: the same moment
  a reset would report it, but with the busy stretch it really had.
- **The title names what is busy.** Rows and notifications show the executable with the most CPU summed over its
  processes ("swift-frontend" under "swift-build"); the finding's `title` still names the root, and the exemption, the
  history and the stop confirmation's title use it, since Stop ends the root's tree. Rows say where the work runs
  ("Ghostty içindeki Claude Code oturumunda") and when someone last typed in its terminal.
- **Stop says what ends.** The confirmation counts the processes of the last pass and names the most numerous (the
  stopper reads the tree again, so what started since stops too). Work in a terminal, an agent session or an app
  someone uses is confirmed with a plain alert, without "Don't ask again", and its notification offers no Stop; it is
  never stopped automatically.
