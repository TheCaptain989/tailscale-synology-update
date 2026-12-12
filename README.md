# tailscale-synology-update.sh
Shell script for cleanly updating [Tailscale](https://tailscale.com/) on Synology DSM 7. Made to be called as a Scheduled Task.

The Tailscale package in Synology's Package Center is often many versions behind. This script checks [pkgs.tailscale.com](https://pkgs.tailscale.com/stable/#spks) for the latest SPK for your NAS, and if it is newer than the installed version it will:

1. Download the SPK and verify its SHA-256 checksum
2. Install it with `synopkg`
3. Re-run `tailscale configure-host` (required on DSM 7 after every upgrade)
4. Restart the Tailscale package and wait for it to report healthy

The DSM version and CPU architecture are detected automatically.

## Usage
The script must be run as root.

The syntax for the command-line is:

```shell
tailscale-synology-update.sh [--force] [--dry-run] [--track {stable|unstable}]
    [--arch <arch>] [--log-file <path>] [--no-ansi] [--debug] [--help]
```

With no options, the script installs the latest stable version if it is newer than the installed one.

Option|Argument|Description
---|---|---
`--force`||Reinstall even if the installed version is current
`--dry-run`||Report what would happen, but don't download or install
`--track`|`<track>`|Release track: `stable` (default) or `unstable`
`--arch`|`<arch>`|Override the detected package architecture (Ex: `x86_64`, `armv8`, `armv7`, `i686`)
`--log-file`|`<path>`|Log file path (default: `/var/log/tailscale-update.log`)
`--no-ansi`||Force disable ANSI color codes in terminal output
`--debug`||Enable debug output
`--help`||Display usage and exit

### Exit codes

Code|Meaning
---|---
0|Success (updated, or already up to date)
1|Invalid command-line argument or unmet prerequisite
2|Update error (Ex: download failed, checksum mismatch, install failed)
3|Package installed, but Tailscale did not report healthy after restart

## Examples

```shell
  tailscale-synology-update.sh
                            # Updates Tailscale if a newer stable version is available
  tailscale-synology-update.sh --dry-run
                            # Reports whether an update is available without installing it
  tailscale-synology-update.sh --force --debug
                            # Reinstalls the latest version with debug output
```

## Installation
1. Copy `tailscale-synology-update.sh` to your NAS, for example to `/volume1/scripts/`
2. Make it executable: `sudo chmod +x /volume1/scripts/tailscale-synology-update.sh`
3. Test it: `sudo /volume1/scripts/tailscale-synology-update.sh --dry-run`

### Scheduled update task
In DSM, go to **Control Panel > Task Scheduler > Create > Scheduled Task > User-defined script**:

- **General**: User = `root`
- **Schedule**: Run on the following date, Repeat **Monthly**
- **Task Settings**: Run command = `bash /volume1/scripts/tailscale-synology-update.sh`

Enabling *Send run details only when the script terminates abnormally* will email you if an update fails.

### Boot-up task
Tailscale's [Synology documentation](https://tailscale.com/kb/1131/synology) recommends running `configure-host` at every boot on DSM 7. Without it, Tailscale falls back to a limited mode after a reboot. If you don't already have this task, create one under **Task Scheduler > Create > Triggered Task > User-defined script**:

- **General**: User = `root`, Event = `Boot-up`
- **Task Settings**: Run command = `/var/packages/Tailscale/target/bin/tailscale configure-host; synopkg restart Tailscale`

## Notes
- Restarting the package briefly disconnects the NAS from your tailnet. If you manage several NAS devices, schedule them at different times.
- If `synopkg install` refuses the package, set **Package Center > Settings > Trust Level** to *Any publisher*.
- Tested on DSM 7.3 and 7.4 (DS918+, DS1525+).
