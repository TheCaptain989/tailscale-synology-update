#!/bin/bash

# Shell script to cleanly update Tailscale on Synology DSM 7. Made to be called as a scheduled Task.
#  https://github.com/TheCaptain989/tailscale-synology-update

# Checks pkgs.tailscale.com for the latest Tailscale SPK for this Synology NAS, and if it is
# newer than the installed version: downloads it, verifies its SHA-256 checksum, installs it,
# re-runs "configure-host", and restarts the Tailscale package.

# Exit codes
#  0 - Success (updated, or already up to date)
#  1 - Invalid command-line argument or unmet prerequisite
#  2 - Update error (e.g. download failed, checksum mismatch, install failed)
#  3 - Package installed, but Tailscale did not report healthy after restart

set -o pipefail

# sudo and Task Scheduler may run with a minimal PATH lacking synopkg
export PATH="/usr/syno/bin:/usr/syno/sbin:/usr/local/bin:/usr/bin:/usr/sbin:/bin:/sbin:${PATH}"

### Defaults
PKG_NAME="Tailscale"
TAILSCALE_CLI="/var/packages/${PKG_NAME}/target/bin/tailscale"
LOCK_DIR="/tmp/tailscale-update.lock"
TRACK="stable"
SPK_ARCH=""
LOG_FILE="/var/log/tailscale-update.log"
LOG_MAX_SIZE=512000
LOG_MAX_FILES=4
FORCE=""
DRY_RUN=""
NOANSI=""
DEBUG=""
WORK_DIR=""

### Functions
function main {
  # Main script execution

  setup_ansi_colors
  process_command_line "$@"
  check_prerequisites
  acquire_lock

  detect_platform
  local return_code=$?; [ $return_code -ne 0 ] && { exit $return_code; }

  get_latest_spk
  local return_code=$?; [ $return_code -ne 0 ] && { exit $return_code; }

  # Exit successfully if no update is needed
  check_update_needed || exit 0

  if [ "$DRY_RUN" = "true" ]; then
    log "Dry run: would download ${BASE_URL}/${SPK_FILE} and install it."
    exit 0
  fi

  log "-== Starting update of ${PKG_NAME} to ${LATEST_VER}... ==-"

  download_spk
  local return_code=$?; [ $return_code -ne 0 ] && { exit $return_code; }

  install_spk
  local return_code=$?; [ $return_code -ne 0 ] && { exit $return_code; }

  restart_tailscale
  local return_code=$?; [ $return_code -ne 0 ] && { exit $return_code; }

  log "-== Update to ${LATEST_VER} complete! ==-"
}
function usage {
  # Short usage

  usage="$0
Shell script to cleanly update Tailscale on Synology DSM 7.
Made to be called as a scheduled Task.

Source and full documentation:
  https://github.com/TheCaptain989/tailscale-synology-update/

Usage:
  tailscale-synology-update.sh [--force] [--dry-run] [--track {stable|unstable}]
    [--arch <arch>] [--log-file <path>] [--no-ansi] [--debug] [--help]

Options:
  --force              # Reinstall even if the installed version is current
  --dry-run            # Report what would happen, but don't download or install
  --track <track>      # Release track: stable (default) or unstable
  --arch <arch>        # Override the detected package architecture
                       # (e.g. x86_64, armv8, armv7, i686)
  --log-file <path>    # Log file path (default: /var/log/tailscale-update.log)
                       # Rotates at 512,000 bytes; keeps 4 numbered archives

Other:
  --no-ansi   # Force disable ANSI color codes in terminal output
  --debug     # Enable debug output for troubleshooting
  --help      # Display this help and exit

Examples:
  $0
        # Updates Tailscale if a newer stable version is available

  $0 --dry-run
        # Reports whether an update is available without installing it

  $0 --force --debug
        # Reinstalls the latest version with debug output
"
  echo "$usage" >&2
}
function process_command_line {
  # Process command line arguments

  while (( "$#" )); do
    case "$1" in
      --force)
        FORCE="true"
        shift
      ;;
      --dry-run)
        DRY_RUN="true"
        shift
      ;;
      --track)
        # Release track
        if [ -z "$2" ] || [ "${2:0:1}" = "-" ]; then
          echo_ansi "Error: Invalid option: $1 requires an argument." >&2
          usage
          exit 1
        fi
        if [ "$2" != "stable" ] && [ "$2" != "unstable" ]; then
          echo_ansi "Error: Invalid track: $2. Must be 'stable' or 'unstable'." >&2
          usage
          exit 1
        fi
        TRACK="$2"
        shift 2
      ;;
      --arch)
        # Package architecture override
        if [ -z "$2" ] || [ "${2:0:1}" = "-" ]; then
          echo_ansi "Error: Invalid option: $1 requires an argument." >&2
          usage
          exit 1
        fi
        if [[ ! "$2" =~ ^[A-Za-z0-9_]+$ ]]; then
          echo_ansi "Error: Invalid architecture: $2" >&2
          usage
          exit 1
        fi
        SPK_ARCH="$2"
        shift 2
      ;;
      --log-file)
        # Log file path
        if [ -z "$2" ] || [ "${2:0:1}" = "-" ]; then
          echo_ansi "Error: Invalid option: $1 requires an argument." >&2
          usage
          exit 1
        fi
        LOG_FILE="$2"
        shift 2
      ;;
      --no-ansi)
        NOANSI="true"
        shift
      ;;
      --debug)
        DEBUG="true"
        shift
      ;;
      --help)
        usage
        exit 0
      ;;
      *)
        echo_ansi "Error: Unknown option: $1" >&2
        usage
        exit 1
      ;;
    esac
  done

  BASE_URL="https://pkgs.tailscale.com/${TRACK}"
}
function setup_ansi_colors {
  # Setup ANSI color codes and determine when to use them.
  # Colors should only be used when the script is writing to an interactive terminal.

  export ANSI_RED='\033[1;31m'
  export ANSI_GREEN='\033[0;32m'
  export ANSI_YELLOW='\033[0;33m'
  export ANSI_CYAN='\033[0;36m'
  export ANSI_NC='\033[0m' # No Color
}
function echo_ansi {
  # Apply ANSI colors for terminal output only.
  # Colors are based on the message prefix (Error|, Warn|, Debug|).

  local msg="$*"

  local prefix="${msg%%: *}"
  local color=""
  case "$prefix" in
    Error) color="$ANSI_RED" ;;
    Warn)  color="$ANSI_YELLOW" ;;
    Debug) color="$ANSI_CYAN" ;;
  esac

  local use_color=false
  if [ -t 1 ] && [ -t 2 ] && [ -z "$NOANSI" ]; then
    use_color=true
  fi

  if $use_color && [ -n "$color" ]; then
    builtin echo -e "${color}${msg}${ANSI_NC}"
  else
    builtin echo "$msg"
  fi
}
function log {
  # Write a message to the terminal and append it, timestamped, to the log file.
  # Rotate the log when it exceeds LOG_MAX_SIZE, retaining LOG_MAX_FILES archives.
  # Error and Warn messages go to stderr. Debug messages are only shown with --debug.

  local msg="$*"
  local prefix="${msg%%: *}"

  [ "$prefix" = "Debug" ] && [ "$DEBUG" != "true" ] && return 0

  if ! printf '%s\n' "$(date '+%Y-%m-%d %H:%M:%S') [tailscale-update] ${msg}" >> "$LOG_FILE"; then
    echo_ansi "Error: Could not write to log file: ${LOG_FILE}" >&2
  else
    local filesize
    filesize=$(stat -c %s "$LOG_FILE")
    if [ $filesize -gt $LOG_MAX_SIZE ]; then
      for i in $(seq $((LOG_MAX_FILES-1)) -1 0); do
        if [ -f "${LOG_FILE}.${i}" ]; then
          mv -f "${LOG_FILE}.${i}" "${LOG_FILE}.$((i+1))" ||
            echo_ansi "Error: Could not rotate log archive: ${LOG_FILE}.${i}" >&2
        fi
      done
      if mv -f "$LOG_FILE" "${LOG_FILE}.0"; then
        touch "$LOG_FILE" || echo_ansi "Error: Could not recreate log file: ${LOG_FILE}" >&2
      else
        echo_ansi "Error: Could not rotate log file: ${LOG_FILE}" >&2
      fi
    fi
  fi

  case "$prefix" in
    Error|Warn) echo_ansi "$msg" >&2 ;;
    *)          echo_ansi "$msg" ;;
  esac
}
function check_prerequisites {
  # Verify the script can run on this system

  if [ "$(id -u)" -ne 0 ]; then
    log "Error: Must be run as root (set the Task Scheduler user to 'root')."
    exit 1
  fi
  if ! command -v synopkg >/dev/null 2>&1; then
    log "Error: synopkg not found. Is this a Synology DSM system?"
    exit 1
  fi
  if ! command -v curl >/dev/null 2>&1; then
    log "Error: curl not found."
    exit 1
  fi
}
function acquire_lock {
  # Ensure only a single instance runs at a time (mkdir is atomic), and set up cleanup

  if ! mkdir "$LOCK_DIR" 2>/dev/null; then
    log "Error: Another instance appears to be running. Remove ${LOCK_DIR} if stale."
    exit 1
  fi

  WORK_DIR="$(mktemp -d /tmp/tailscale-update.XXXXXX)"
  if [ -z "$WORK_DIR" ]; then
    rmdir "$LOCK_DIR" 2>/dev/null
    log "Error: Could not create temporary directory."
    exit 1
  fi
  trap cleanup EXIT
}
function cleanup {
  # Remove temporary files and the lock

  [ -n "$WORK_DIR" ] && rm -rf "$WORK_DIR"
  rmdir "$LOCK_DIR" 2>/dev/null
}
function detect_platform {
  # Determine DSM version tag and SPK architecture

  DSM_MAJOR="$(sed -n 's/^majorversion="\{0,1\}\([0-9]*\)"\{0,1\}$/\1/p' /etc.defaults/VERSION 2>/dev/null)"
  case "$DSM_MAJOR" in
    7) DSM_TAG="dsm7" ;;
    6) DSM_TAG="dsm6" ;;
    *)
      log "Error: Unsupported or undetected DSM major version: '${DSM_MAJOR}'."
      return 1
    ;;
  esac

  if [ -z "$SPK_ARCH" ]; then
    case "$(uname -m)" in
      x86_64)  SPK_ARCH="x86_64" ;;
      aarch64) SPK_ARCH="armv8" ;;
      i686)    SPK_ARCH="i686" ;;
      armv7l)  SPK_ARCH="armv7" ;;
      *)
        log "Error: Unrecognized CPU architecture '$(uname -m)'. Use --arch to set it manually."
        return 1
      ;;
    esac
  fi

  local model
  model="$(cat /proc/sys/kernel/syno_hw_version 2>/dev/null || echo unknown)"
  log "Host: $(hostname)  Model: ${model}  DSM: ${DSM_MAJOR}  Arch: ${SPK_ARCH}  Track: ${TRACK}"
}
function get_latest_spk {
  # Find the latest SPK filename and version from the package index

  local index_url="${BASE_URL}/?mode=json"
  log "Debug: Fetching package index from ${index_url}"

  local index_json
  index_json="$(curl -fsSL --retry 3 --max-time 60 "$index_url")"
  local return_code=$?
  if [ $return_code -ne 0 ]; then
    log "Error: Failed to fetch package index from ${index_url} (curl return code ${return_code})."
    return 2
  fi

  # Filenames look like: tailscale-x86_64-1.106.5-700106005-dsm7.spk
  SPK_FILE="$(printf '%s' "$index_json" \
    | grep -o "\"tailscale-${SPK_ARCH}-[0-9][0-9.]*-[0-9]*-${DSM_TAG}\.spk\"" \
    | head -n1 | tr -d '"')"
  log "Debug: SPK_FILE=${SPK_FILE}"

  if [ -z "$SPK_FILE" ]; then
    log "Error: No ${SPK_ARCH}/${DSM_TAG} SPK found in the package index."
    return 2
  fi

  # Extract "1.106.5-700106005" and the numeric build "700106005"
  LATEST_VER="$(printf '%s' "$SPK_FILE" | sed -n "s/^tailscale-${SPK_ARCH}-\(.*\)-${DSM_TAG}\.spk$/\1/p")"
  LATEST_BUILD="${LATEST_VER##*-}"
}
function check_update_needed {
  # Compare installed and latest versions
  # Returns 0 if an update should be installed, 1 if not

  local installed_ver
  installed_ver="$(synopkg version "$PKG_NAME" 2>/dev/null | tr -d '[:space:]')"
  local installed_build="${installed_ver##*-}"

  log "Installed: ${installed_ver:-<not installed>}   Latest: ${LATEST_VER}"

  if [ "$FORCE" = "true" ]; then
    log "Forced reinstall requested."
    return 0
  fi
  if [ -z "$installed_ver" ]; then
    return 0
  fi
  if [[ ! "$installed_build" =~ ^[0-9]+$ ]]; then
    log "Warn: Could not parse installed build number. Proceeding with install."
    return 0
  fi
  if [ "$installed_build" -ge "$LATEST_BUILD" ]; then
    log "Tailscale is up to date. Nothing to do."
    return 1
  fi
  return 0
}
function download_spk {
  # Download the SPK and verify its checksum

  SPK_PATH="${WORK_DIR}/${SPK_FILE}"
  log "Downloading ${BASE_URL}/${SPK_FILE}"
  if ! curl -fsSL --retry 3 --max-time 600 -o "$SPK_PATH" "${BASE_URL}/${SPK_FILE}"; then
    log "Error: Download failed."
    return 2
  fi

  local expected_sha
  expected_sha="$(curl -fsSL --retry 3 --max-time 60 "${BASE_URL}/${SPK_FILE}.sha256" | awk '{print $1}')"
  if [ -z "$expected_sha" ]; then
    log "Error: Could not fetch SHA-256 checksum."
    return 2
  fi

  local actual_sha
  actual_sha="$(sha256sum "$SPK_PATH" | awk '{print $1}')"
  if [ "$expected_sha" != "$actual_sha" ]; then
    log "Error: Checksum mismatch! expected=${expected_sha} actual=${actual_sha}"
    return 2
  fi
  log "Checksum OK (${actual_sha})"
}
function install_spk {
  # Install the downloaded SPK

  log "Installing ${SPK_FILE}..."
  local install_out
  install_out="$(synopkg install "$SPK_PATH" 2>&1)"
  local return_code=$?
  log "Debug: synopkg install output: ${install_out}"
  if [ $return_code -ne 0 ]; then
    log "Error: synopkg install failed (return code ${return_code}): ${install_out}"
    return 2
  fi

  local new_ver
  new_ver="$(synopkg version "$PKG_NAME" 2>/dev/null | tr -d '[:space:]')"
  if [ "$new_ver" != "$LATEST_VER" ]; then
    log "Warn: Installed version reports '${new_ver}', expected '${LATEST_VER}'."
  fi
}
function restart_tailscale {
  # Re-run configure-host and restart the package
  # On DSM 7 the package runs unprivileged; "configure-host" grants tailscaled the
  # capabilities/TUN access it needs. Upgrading replaces the binary, so it must be
  # re-run, followed by a package restart.

  if [ "$DSM_TAG" = "dsm7" ] && [ -x "$TAILSCALE_CLI" ]; then
    log "Running 'tailscale configure-host'..."
    local configure_out
    configure_out="$("$TAILSCALE_CLI" configure-host 2>&1)"
    local return_code=$?
    log "Debug: configure-host output: ${configure_out}"
    [ $return_code -ne 0 ] && log "Warn: configure-host returned ${return_code}: ${configure_out}"
  fi

  log "Restarting ${PKG_NAME} package..."
  synosystemctl restart pkgctl-"${PKG_NAME}".service
  if ! synopkg start "$PKG_NAME" >/dev/null 2>&1; then
    log "Error: Failed to start ${PKG_NAME} package."
    return 2
  fi

  # Wait up to 60 seconds for tailscaled to come back up
  local attempt
  for attempt in $(seq 1 12); do
    if "$TAILSCALE_CLI" status >/dev/null 2>&1; then
      log "Tailscale is running: $("$TAILSCALE_CLI" version 2>/dev/null | head -n1)"
      return 0
    fi
    log "Debug: Waiting for Tailscale to report healthy (attempt ${attempt}/12)"
    sleep 5
  done

  log "Warn: Package installed and started, but 'tailscale status' did not report healthy within 60 seconds."
  "$TAILSCALE_CLI" status >> "$LOG_FILE" 2>&1
  return 3
}

# Do not execute if this script is being sourced from a test script
if [[ ! "${BASH_SOURCE[1]}" =~ test_.*\.sh$ ]]; then
  main "$@"
fi
