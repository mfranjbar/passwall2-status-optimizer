# Passwall2 Status Optimizer

[![Platform](https://img.shields.io/badge/platform-OpenWrt%20%7C%20ImmortalWrt-2563eb?logo=openwrt&logoColor=white)](https://openwrt.org/)
[![Shell](https://img.shields.io/badge/shell-BusyBox%20ash-555555)](https://www.busybox.net/)

A focused patch for the **Passwall2 LuCI status page**. It staggers the Arvan, YouTube, and X connectivity checks and routes the YouTube/X controller checks through the existing SOCKS5 listener at `127.0.0.1:1070`.

## Behavior

- Arvan check starts after **3000 ms**.
- YouTube check starts **1000 ms** later (at **4000 ms**).
- X (Twitter) check starts **1000 ms** after YouTube (at **5000 ms**).
- Only `status.htm` and `passwall2.lua` are modified.
- `urltest_node()` retains Passwall2's original `/usr/share/passwall2/test.sh url_test_node` flow.
- No service, UCI, DNS, firewall, routing, package, or proxy settings are changed, and no service is restarted.

## Transactional installation and backup cleanup

The installer:

1. Checks the OpenWrt/ImmortalWrt environment, required commands, target files, and expected Passwall2 controller functions.
2. Creates a temporary backup of the two currently installed Passwall2 files and verifies both copies.
3. Builds and validates both replacement files in staging paths before touching either live file.
4. Activates the two files and verifies the live results.
5. After successful verification, removes the current temporary backup and recognized older backups created by this project.

Legacy cleanup is deliberately restricted to timestamp-named directories inside `/root/backup/passwall2-status-optimizer` that contain both expected backup files, plus the legacy `active-backup` marker. Unrelated files and directories are left untouched; the backup root itself is never recursively deleted.

If installation fails after activation begins, the installer attempts to restore both original files from the current temporary backup. If restoration succeeds, that temporary backup is removed. If automatic restoration is incomplete, the recovery backup is deliberately retained for manual recovery; do not delete it until the original files have been restored. Older backups are not cleaned up on a failed installation.

There is no uninstaller and no permanent backup/restore workflow. A Passwall2 package upgrade replaces the patched files with the package's own files; run the installer again after upgrading Passwall2.

## Requirements

- OpenWrt or ImmortalWrt with Passwall2 installed.
- Root access.
- `curl` for the installation command below.
- `wget`, `sed`, `grep`, `cp`, `cmp`, `mkdir`, `date`, `mv`, `rm`, and `awk` for the installer.
- These standard Passwall2 files:
  - `/usr/lib/lua/luci/view/passwall2/global/status.htm`
  - `/usr/lib/lua/luci/controller/passwall2.lua`
- An existing SOCKS5 listener at `127.0.0.1:1070` for proxied YouTube/X checks.

The installer stops without changing live files if the expected Passwall2 controller structure is not found.

## Install

Run this command as root over SSH. It downloads the installer with `curl` and runs it with the normal shell mode:

```sh
curl -fsSL --retry 3 -o /tmp/pwso-install.sh https://raw.githubusercontent.com/mfranjbar/passwall2-status-optimizer/main/install.sh && sh /tmp/pwso-install.sh
```

Do not add `-x` to the shell command; `sh -x` enables verbose execution tracing and is only intended for debugging. Using `curl` for the download also avoids the HSTS database warning that can appear when GNU `wget` is used to fetch the installer.

The installer itself uses `wget` quietly to retrieve the upstream status template. This is separate from the `curl` command used above to download the installer.

After successful installation, refresh the Passwall2 page in LuCI.

## Verify

Check the staggered status checks:

```sh
F='/usr/lib/lua/luci/view/passwall2/global/status.htm'
grep -n -A 10 -B 2 "check_connect('arvan','https://www.arvancloud.ir/fa')" "$F"
```

Check the controller's SOCKS5 routing and preserved Passwall2 URL-test flow:

```sh
grep -nE 'youtube.com|x.com|twitter.com|127.0.0.1:1070|/usr/share/passwall2/test.sh url_test_node' /usr/lib/lua/luci/controller/passwall2.lua
```

The installer prints `[OK] Current temporary backup removed after successful verification.` when the current temporary backup cleanup completes. It may also print a separate message when older recognized optimizer backups are removed.

## Compatibility and limitations

- Uses the standard Passwall2 LuCI file paths.
- The controller patch requires the expected `connect_status()` and `urltest_node()` functions; an incompatible upstream layout causes a safe stop.
- The upstream status template is downloaded from [iranopenwrt/auto](https://github.com/iranopenwrt/auto). Changes to that template may affect future installations.
- YouTube and X checks require the existing SOCKS5 listener. This project does not create or configure it.

## Project

- **Repository:** [mfranjbar/passwall2-status-optimizer](https://github.com/mfranjbar/passwall2-status-optimizer)
- **Upstream status template:** [iranopenwrt/auto](https://github.com/iranopenwrt/auto)
- **Related project:** [Passwall2](https://github.com/Openwrt-Passwall/openwrt-passwall2)
