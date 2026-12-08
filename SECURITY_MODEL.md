# Security model — ChargeGarden

This is the threat model the security scans use to prioritize findings. Edit it when the product or your assumptions change.

## Overview

Native macOS battery-management app (Swift) plus a modified GPL `batt` helper daemon (Go) running as root.

## Components
- **CG-App:** menu bar app, widgets, App Intents — `NativeApp/*.swift`.
- **CG-DeepLinks:** the `chargegarden://` URL handler — `NativeApp/URLActionGate.swift`, `AutomationRequest`, `Intents.swift`.
- **CG-Helper:** root launch daemon and its Unix-socket HTTP API — `NativeApp/Backend/cmd/batt`, `NativeApp/Backend/pkg/daemon`, `pkg/client`, `pkg/config`.
- **CG-SMC:** SMC/hardware writes and calibration — `NativeApp/Backend/pkg/smc`, `pkg/calibration`, `pkg/powerinfo`.
- **CG-Install:** helper install/removal — `NativeApp/HelperRemoval.swift`, `scripts/`.

## Trust boundaries and entry points
- App (user) → helper (root) over a Unix socket. With `--always-allow-non-root-access` the daemon `chmod`s the socket to `0777` (`pkg/daemon/daemon.go`), so any local process can drive it. The README documents non-root access as intended.
- External apps/websites → `chargegarden://` links. `popover` links are UI-only; automation links go through an in-app confirmation (`URLActionGate.decide`).
- Helper → SMC keys (charging limits, adapter, MagSafe LED).

## Assets
- Battery health and safe charging state; system power settings.
- Root code execution through the helper (most critical).

## Attackers
- **Out of scope (user):** other local users and other local processes. Findings that need a local process to reach the socket, the config file or the helper only matter to this attacker.
- **In scope (user):** malicious websites/apps firing `chargegarden://` links.

## Existing controls
- Confirmation dialog for automation deep links.
- Helper is installed with administrator approval.
