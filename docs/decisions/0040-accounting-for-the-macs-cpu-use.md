# 0040. Accounting for the Mac's CPU use

Status: Accepted

## Context

The Task Manager and the menu bar's CPU list showed a busy Mac (header 80-100 %) with rows of a few percent. Measured
on a developer's Mac, the missing part was:

- processes that started after the previous sample: listed without a value until the next one;
- other users' processes (WindowServer, fseventsd, Spotlight), 1-12 % of the Mac: `proc_pidinfo` refuses their
  counters to an app without privileges;
- processes that start and exit between two samples (compilers, linters, test runners), 40-60 % under a build;
- `kernel_task`, about 2 %, which no interface reports to an app.

For other users' processes there are two sources: the privileged helper (ADR 0003) and `/bin/ps`, which is part of
macOS, runs as root and prints the cumulative CPU time of every process without a password.

## Decision

- **Other users' CPU time comes from `/bin/ps -Axo pid=,time=`.** The helper is installed only by people who turn on fan
  control or MAC address scanning, and a list that names the cause only for them does not solve the problem. A new
  privileged method would also widen the helper for data macOS already hands out. `ps` is run by its absolute path
  in the C locale with a time limit, never twice at once, and its text is parsed strictly. A reading belongs to a
  process only when the kernel's process table shows the same start time for the PID.
- **Work of short-lived processes is shown on the process that waited for them.** `proc_pid_rusage` gives the CPU time of
  a process's exited children. That time also holds what a child used before the interval, and all of what the child
  itself had waited for, so what earlier samples counted is taken off. It only distributes the measured difference
  between the header and the listed processes: the shares never add up to more than that difference.
- **What is left is one row**, "kernel_task and others". It is the header minus the rows, never an estimate.
- **Only who names CPU users pays for this**, through `ProcessMonitor.snapshotAccountingForCPU`: the Task Manager and the
  menu bar's CPU popover while visible, and the CPU alert and the health text while they have something to explain.
  Those two take a pair of samples one refresh apart, once per alert and at most once a minute while the load is above
  the number of cores; never while the CPU is calm, monitoring is paused or a benchmark runs. The alert waits one
  refresh for the name and goes out without it if the measurement fails. Another open list (memory, disk) shows those
  two samples instead of plain ones, which would leave the pair nothing to measure from. A name needs a fifth of the CPU in use;
  processes of the same name count together, or ten compilers would hide each other. Every other reader, the forgotten-process guard among them, keeps the
  plain `snapshot()`, in which a process stands for its own work alone. Termination rules are unchanged: other users'
  processes cannot be ended.

## Consequences

- `ps` counts in hundredths of a second, so a system process's value moves in steps of half a percent of one core at a
  two-second refresh.
- Short-lived work whose parent has exited too, or belongs to another user, cannot be traced and stays in the last row.
  So does the time of a child that has exited but was not waited for yet. The row was 2-5 % in most samples, up to 15 %
  while many builds started and ended at once.
- A row names only short-lived programs a sample saw; most are too short for that, and then it says that there were some.
- Two samples of the header and the list are taken a few hundredths of a second apart; under a changing load the last
  row absorbs the difference.
- Memory and energy of other users' processes are still unreadable, and the energy list cannot include short-lived
  programs: the kernel keeps no energy counter for exited children.
