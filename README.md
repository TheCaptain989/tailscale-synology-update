# About
### `tailscale-synology-update.sh`  
Shell script for cleanly updating [Tailscale](https://tailscale.com/) on Synology NAS devices. Made to be called as a Scheduled Task to automatically update Tailscale when a new version is released.

The Tailscale package in Synology's Package Center is often many versions behind. This script checks [pkgs.tailscale.com](https://pkgs.tailscale.com/stable/#spks) for the latest SPK for your NAS, and if it is newer than the installed version it will:

1. Download the SPK and verify its SHA-256 checksum
2. Install it with `synopkg`
3. Re-run `tailscale configure-host` (required on DSM 7 after every upgrade)
4. Restart the Tailscale package and wait for it to report healthy

The DSM version and CPU architecture are detected automatically.

# Installation
1. Copy `tailscale-synology-update.sh` to your NAS, for example to `/volume1/scripts/`
2. Make it executable: `sudo chmod +x /volume1/scripts/tailscale-synology-update.sh`
3. Test it: `sudo /volume1/scripts/tailscale-synology-update.sh --dry-run`

## Scheduled update task
To create a scheduled task to automatically run the script:
1. In DSM, go to **Control Panel > Task Scheduler**
2. Create a new task by selecting **Create > Scheduled Task > User-defined script**:

    - **General**  
      - Task (name): `Tailscale Update` (or whatever you like)
      - User = `root`
    - **Schedule**  
      - "Run on the following date"  
      - **Repeat monthly** (Tailscale reportedly releases a new version about once a month)  
      - Choose a day and time  
    - **Task Settings**  
      - Run command = `bash /volume1/scripts/tailscale-synology-update.sh`

    <details>
    <summary>Synology DSM 7 Screenshot</summary>

    ![synology-create-task-scheduled](.assets/synology-create-task-scheduled.png "Synology scheduled task settings")

    </details>

## Boot-up task
Tailscale's [Synology documentation](https://tailscale.com/kb/1131/synology) recommends running `configure-host` at every boot on DSM 7. Without it, Tailscale falls back to a limited mode after a reboot.

1. If you don't already have this task, create one by going to **Control Panel > Task Scheduler**
2. Create a new task by selecting **Create > Triggered Task > User-defined script**:

    - **General**  
      - Task (name): `Tailscale configure-host` (or whatever you like)
      - User = `root`
      - Event = `Boot-up`
    - **Task Settings**
      - Run command

        ```shell
        /var/packages/Tailscale/target/bin/tailscale configure-host
        synopkg restart Tailscale
        ```

    <details>
    <summary>Synology DSM 7 Screenshot</summary>

    ![synology-create-task-boot](.assets/synology-create-task-boot.png "Synology boot task settings")

    </details>

# Usage Details

> [!IMPORTANT]
> The script **must** be run as `root`.

With no options, the script installs the latest stable version if it is newer than the installed one.

## Command-Line Syntax

### Options and Arguments
The syntax for the command-line is:

```shell
tailscale-synology-update.sh [--force] [--dry-run] [--track {stable|unstable}]
    [--arch <arch>] [--log-file <path>] [--no-ansi] [--debug] [--help]
```

<details open>
<summary>Table of Command-Line Arguments</summary>

Option|Argument|Description
---|---|---
`--force`||Reinstall even if the installed version is current
`--dry-run`||Report what would happen, but don't download or install
`--track`|`<track>`|Release track: `stable` (default) or `unstable`
`--arch`|`<arch>`|Override the detected package architecture (Ex: `x86_64`, `armv8`, `armv7`, `i686`)
`--log-file`|`<path>`|Log file path (default: `/var/log/tailscale-update.log`); automatically rotated at 512,000 bytes, retaining four numbered archives
`--no-ansi`||Force disable ANSI color codes in terminal output
`--debug`||Enable debug output
`--help`||Display usage and exit

</details>

## Examples

<details open>
<summary>Command-line Examples</summary>

```shell
  tailscale-synology-update.sh
                            # Updates Tailscale if a newer stable version is available
  tailscale-synology-update.sh --dry-run
                            # Reports whether an update is available without installing it
  tailscale-synology-update.sh --force --debug
                            # Reinstalls the latest version with debug output
```

</details>

## Logs
By default, a log file is created for the script activity called:

`/var/log/tailscale-update.log`

This is not viewable in the DSM GUI. The log filename and path can be modified with the `--log-file` command-line option.

Log rotation is performed with 5 log files of 512KB each being kept.

## Notes
- Restarting the package briefly disconnects the NAS from your tailnet. If you manage several NAS devices, scheduling them at different times is recommended.
- If `synopkg install` refuses the package, set **Package Center > Settings > Trust Level** to *Any publisher*.
- Tested on DSM 7.3 and 7.4 (DS918+, DS1525+), but it should work on DSM 6 as well.
