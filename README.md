# Passwall2 Status Optimizer

[![Platform](https://img.shields.io/badge/platform-OpenWrt%20%7C%20ImmortalWrt-2563eb?logo=openwrt&logoColor=white)](https://openwrt.org/)
[![Shell](https://img.shields.io/badge/shell-BusyBox%20ash-555555)](https://www.busybox.net/)
[![Language](https://img.shields.io/badge/language-shell%20%2B%20JavaScript-f1e05a)](https://github.com/mfranjbar/passwall2-status-optimizer)

A small, reversible patch installer for the **Passwall2 LuCI status page**. It restores the upstream status-page template, adds a staggered sequence of connectivity checks, and routes the YouTube and X/Twitter controller checks through an already-running local SOCKS5 proxy.

The installer backs up both target files before changing them, verifies the resulting files, and attempts automatic rollback if installation fails.

> **Default schedule:** Arvan at +3 seconds, YouTube at +4 seconds, and X at +5 seconds.

---

## Contents

- [What it changes](#what-it-changes)
- [Check schedule](#check-schedule)
- [Requirements](#requirements)
- [Install](#install)
- [Uninstall and restore](#uninstall-and-restore)
- [Backups and recovery](#backups-and-recovery)
- [Verify the installation](#verify-the-installation)
- [Change scope](#change-scope)
- [Compatibility and limitations](#compatibility-and-limitations)
- [Troubleshooting](#troubleshooting)

## What it changes

### 1. Staggers the status-page connectivity checks

The status page runs these checks in sequence rather than starting all three at once:

- **Arvan** — direct connectivity check.
- **YouTube** — connectivity check through the configured local SOCKS5 proxy.
- **X (Twitter)** — connectivity check through the configured local SOCKS5 proxy.

### 2. Uses the existing SOCKS5 listener

The controller uses:

`127.0.0.1:1070`

Only the status-page `connect_status()` check uses curl. For URLs matching `youtube.com`, `x.com`, or `twitter.com`, it adds curl's `--socks5-hostname 127.0.0.1:1070` option. Other status-page URLs are checked directly. The separate `urltest_node()` function is preserved in its original Passwall2 form and continues to call `/usr/share/passwall2/test.sh url_test_node`; it is not replaced with curl.

The optimizer does **not** create, configure, or start a proxy. The SOCKS5 listener must already be provided by the router's existing Passwall2 setup.

### 3. Keeps the change focused and reversible

- Backs up both original Passwall2 files before editing.
- Verifies each backup before proceeding.
- Builds and validates both replacement files in staging files before changing either live file.
- Preserves the original curl User-Agent and shell-quotes the URL passed to curl.
- Attempts to restore both originals if installation fails or receives a handled termination signal after activation begins. If automatic rollback is incomplete, it retains the verified backup and creates an `active-backup` recovery record when possible, so the uninstaller can retry restoring both originals.
- Validates any previous active-backup record and retains its timestamped backup. After a Passwall2 package upgrade has restored the upstream files, a new installation may safely supersede the old record only after the new installation succeeds; the old backup directory is never overwritten.
- Provides a separate uninstaller that restores the exact files from the last successful installation.
- Retains timestamped backup directories.

## Check schedule

The default nested timer delays are **3000 / 1000 / 1000 milliseconds**:

| Check | Timer delay | Scheduled start |
| --- | ---: | ---: |
| Arvan | 3000 ms | +3 seconds |
| YouTube | 1000 ms after Arvan is scheduled | +4 seconds |
| X (Twitter) | 1000 ms after YouTube is scheduled | +5 seconds |

The equivalent JavaScript structure is:

```javascript
setTimeout(function() {
    check_connect('arvan','https://www.arvancloud.ir/fa');
    setTimeout(function() {
        check_connect('youtube','https://www.youtube.com/');
        setTimeout(function() {
            check_connect('twitter','https://x.com/');
        }, 1000);
    }, 1000);
}, 3000);
```

These values are **start delays**, not curl timeouts or maximum test durations. The installer applies the defaults automatically; no timing input is required.

## Requirements

- OpenWrt or ImmortalWrt with Passwall2 installed.
- Root access.
- The standard Passwall2 target files must exist:
  - `/usr/lib/lua/luci/view/passwall2/global/status.htm`
  - `/usr/lib/lua/luci/controller/passwall2.lua`
- A local SOCKS5 service listening at `127.0.0.1:1070` if you want the YouTube and X/Twitter checks to use the proxy.
- The installer requires `wget`, `sed`, `grep`, `cp`, `cmp`, `mkdir`, `date`, `mv`, `rm`, and `awk`.
- The README quick-install and quick-uninstall commands use `curl` to download the scripts. `curl` is not a substitute for the installer's internal `wget` requirement.

The installer checks for both known controller functions, patches the curl assignment only inside `connect_status()`, and restores `urltest_node()` to Passwall2's original `test.sh` flow. It stops before modifying the live files if the expected function structure is not found.

## Install

Run as root over SSH (using `curl`):

```sh
curl -fsSL --retry 3 -o /tmp/pwso-install.sh https://raw.githubusercontent.com/mfranjbar/passwall2-status-optimizer/main/install.sh && sh /tmp/pwso-install.sh
```

The command downloads the installer to `/tmp` and runs it only if the download succeeds. The installer itself still requires `wget` to retrieve the upstream Passwall2 status template; `curl` is used here to fetch the installer, not as a replacement for that internal `wget` dependency.

### Installation procedure

The installer:

1. Checks root access, the OpenWrt environment, required commands, and both Passwall2 files.
2. Confirms that `connect_status()` and `urltest_node()` exist in the controller.
3. Creates a timestamped backup of both original files and verifies the copies.
4. Downloads the upstream `status.htm` template from [iranopenwrt/auto](https://github.com/iranopenwrt/auto) into a staging file.
5. Patches only the curl command inside `connect_status()`, retaining the original User-Agent and safely quoting the URL argument.
6. Restores `urltest_node()` to the original Passwall2 `test.sh url_test_node` implementation.
7. Inserts the Arvan → YouTube → X sequential check block using the default delays.
8. Validates both staged files before replacing either live file, then verifies the live results.
9. Records the original backup used by the successful installation in `active-backup`.

After a successful installation, refresh the Passwall2 page in LuCI.

**No service restart is performed.**

> **Important:** The installer stages the upstream template and both changes before replacing the existing files. Any unrelated local customization in that file is therefore replaced; the original file is preserved in the timestamped backup.

## Uninstall and restore

Run as root over SSH (using `curl`):

```sh
curl -fsSL --retry 3 -o /tmp/pwso-uninstall.sh https://raw.githubusercontent.com/mfranjbar/passwall2-status-optimizer/main/uninstall.sh && sh /tmp/pwso-uninstall.sh
```

The command runs the uninstaller only after the script has downloaded successfully.

The uninstaller:

- Reads and validates the single-line backup path recorded by the last successful installation, rejecting paths outside the expected timestamped backup directory.
- Refuses to guess if the backup record or either original file is missing.
- Restores the original `status.htm` and `passwall2.lua`.
- Verifies both restored files against the backup copies.
- Keeps copies of the currently installed files and rolls back the restore attempt if a command fails or a handled termination signal arrives before verification completes. If automatic rollback itself fails, it retains the recovery copies in the backup directory.
- Removes the active-backup record after a successful restore.
- Retains the timestamped backup directory.

No service restart is performed. Refresh LuCI after restoration.

## Backups and recovery

Backups are stored under:

```text
/root/backup/passwall2-status-optimizer/
```

Each installation creates a timestamped directory containing:

```text
status.htm.before
passwall2.lua.before
```

The file `active-backup` points to the backup associated with the most recent successful installation.

Do not delete the active backup directory while the optimizer is installed if you may want to use the uninstaller.

## Verify the installation

Check the inserted status-page block:

```sh
F='/usr/lib/lua/luci/view/passwall2/global/status.htm'
grep -n -A 10 -B 2 "check_connect('arvan','https://www.arvancloud.ir/fa')" "$F"
```

The nested timers should be present in this order:

```javascript
}, 1000);  // X starts 1 second after YouTube
}, 1000);  // YouTube starts 1 second after Arvan
}, 3000);  // Arvan starts after the initial 3-second delay
```

Check the controller's SOCKS5 routing:

```sh
grep -nE 'youtube.com|x.com|twitter.com|127.0.0.1:1070' /usr/lib/lua/luci/controller/passwall2.lua
```

## Change scope

The installer modifies only these two files:

| File | Purpose |
| --- | --- |
| `/usr/lib/lua/luci/view/passwall2/global/status.htm` | Upstream status template and staggered connectivity checks |
| `/usr/lib/lua/luci/controller/passwall2.lua` | SOCKS5 routing in `connect_status()`; original `urltest_node()` behavior retained |

It does **not**:

- Change UCI configuration.
- Modify DNS, firewall, routing, or network settings.
- Install, upgrade, or remove packages.
- Create or change the SOCKS5 service.
- Add controller imports, helper functions, markers, or a new routing subsystem.
- Restart Passwall2, LuCI, or other services.

## Compatibility and limitations

- Designed for OpenWrt and ImmortalWrt systems using the standard Passwall2 LuCI file paths.
- The controller edit depends on the expected `connect_status()` and `urltest_node()` function structure. A materially different Passwall2 version may cause the installer to stop safely rather than patch an unknown layout.
- The SOCKS5 checks require an existing listener at `127.0.0.1:1070`.
- The installer retrieves the status-page template from the upstream `iranopenwrt/auto` repository. Changes to that upstream file can affect future installations.
- If `active-backup` points to a previous installation but the live files have returned to their upstream form (for example, after a Passwall2 package upgrade), the installer validates the old record, creates a fresh backup of the current files, and replaces the record only after successful installation. The older timestamped backup remains untouched. If the optimizer is still active, the installer refuses to reinstall.
- The project changes the Passwall2 LuCI status checks; it is not a DNS optimizer, proxy installer, or general network-speed optimizer.

## Troubleshooting

**Installer reports that the status page or controller is missing**

Confirm that Passwall2 is installed and that the two standard file paths listed under [Requirements](#requirements) exist.

**Installer reports that a controller function was not found or could not be restored**

The installed Passwall2 controller may differ from the structure this patch expects. The installer stops before replacing either live file.

**YouTube or X does not use the proxy**

Confirm that Passwall2's SOCKS5 listener is running at `127.0.0.1:1070`. This project does not start or configure that listener.

**The status page does not show the updated checks**

Refresh the LuCI page and run the [verification commands](#verify-the-installation). If you want to return to the exact pre-install files, run the [uninstaller](#uninstall-and-restore).

---

## Project

- **Repository:** [mfranjbar/passwall2-status-optimizer](https://github.com/mfranjbar/passwall2-status-optimizer)
- **Upstream status template:** [iranopenwrt/auto](https://github.com/iranopenwrt/auto)
- **Related project:** [Passwall2](https://github.com/Openwrt-Passwall/openwrt-passwall2)

