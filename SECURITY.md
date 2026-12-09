# Security policy

## Supported versions

Security fixes ship as a patch release of the versions marked supported. The app updates itself through Sparkle,
so users normally run the latest version.

| Version | Supported |
| --- | --- |
| 1.4.x | Yes, from its release |
| 1.3.x | Yes, the latest patch, until 1.4.0 is released |
| Earlier | No |

## Reporting a vulnerability

Please do not open a public issue for a security problem. Use GitHub's private
vulnerability reporting: **Security → Report a vulnerability** on this repository.

Include the affected version, macOS version, reproduction steps and the impact you
expect. You will get an acknowledgement within a few days. Fixes ship as a patch
release, and the changelog credits the reporter unless they prefer otherwise.

## Scope

In scope: the privileged helper and its XPC interface, the administrator prompts, the network extension,
credential handling for AI usage tracking, file removal and uninstall logic (including the check that repeats a
Disk Cleaner verdict right before removal), reading git repositories (`SafeGit`, which refuses a repository whose
configuration would make git run a program), the settings of other tools that developer storage location changes,
and the update and signing pipeline. See [Security and privacy](docs/architecture/security-and-privacy.md) for
the design.
