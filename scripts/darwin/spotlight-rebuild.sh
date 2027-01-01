#!/bin/sh
# Erase and rebuild the macOS Spotlight metadata index for a volume (default: /).
#
# Run live rebuilds from a root shell (`sudo -i`); `--dry-run` and `--status` run unprivileged.
set -eu

DRY_RUN=0
NUKE=0
STATUS_ONLY=0
VOLUME_ARG="/"
VOLUME=""

usage() {
  cat << 'EOF'
Usage: spotlight-rebuild.sh [-n|--dry-run] [--nuke] [-s|--status] [-h|--help] [volume]

Erase and rebuild the macOS Spotlight index for the given volume (default: /).
Run live rebuilds as root (`sudo -i`); `--dry-run` and `--status` run without root.

Options:
  -n, --dry-run   Preview mdutil commands without modifying Spotlight state
      --nuke      Remove the volume's .Spotlight-V100 store (`mdutil -X`) before
                  re-enabling indexing (use for stubborn index corruption)
  -s, --status    Print current Spotlight indexing status for the volume and exit
  -h, --help      Show this help message
EOF
}

info() { printf '==> %s\n' "$*"; }
dry()  { printf '[dry-run] %s\n' "$*"; }
die()  { printf 'Error: %s\n' "$*" >&2; exit 1; }

parse_args() {
  _got_vol=0
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -n|--dry-run) DRY_RUN=1 ;;
      --nuke)       NUKE=1 ;;
      -s|--status)  STATUS_ONLY=1 ;;
      -h|--help)
        usage
        exit 0
        ;;
      --)
        shift
        break
        ;;
      -*)
        printf 'Error: unknown option: %s\n' "$1" >&2
        usage >&2
        exit 2
        ;;
      *)
        [ "${_got_vol}" -eq 0 ] || die "expected at most one volume path."
        VOLUME_ARG="$1"
        _got_vol=1
        ;;
    esac
    shift
  done

  if [ "$#" -gt 0 ]; then
    [ "${_got_vol}" -eq 0 ] && [ "$#" -eq 1 ] || die "expected at most one volume path."
    VOLUME_ARG="$1"
  fi
}

preflight() {
  [ "$(uname -s)" = "Darwin" ] || die "this script is only supported on macOS (Darwin)."

  command -v mdutil >/dev/null 2>&1 || die "required command 'mdutil' not found on PATH."

  [ -n "${VOLUME_ARG}" ] || die "volume path must not be empty."
  [ -d "${VOLUME_ARG}" ] || die "volume path '${VOLUME_ARG}' does not exist or is not a directory."
  VOLUME="$(cd "${VOLUME_ARG}" && pwd -P)"

  if [ "${DRY_RUN}" -eq 0 ] && [ "${STATUS_ONLY}" -eq 0 ] && [ "$(id -u)" -ne 0 ]; then
    die "root privileges required (run inside 'sudo -i', pass --dry-run to preview, --status to inspect, or -h/--help for usage)."
  fi
}

run_mdutil() {
  if [ "${DRY_RUN}" -eq 1 ]; then
    dry "mdutil $*"
    return 0
  fi
  info "Running: mdutil $*"
  mdutil "$@"
}

main() {
  parse_args "$@"
  preflight

  if [ "${STATUS_ONLY}" -eq 1 ]; then
    mdutil -s "${VOLUME}"
    return 0
  fi

  if [ "${DRY_RUN}" -eq 0 ]; then
    info "Current Spotlight status for ${VOLUME}"
    mdutil -s "${VOLUME}" || true
  fi

  if [ "${NUKE}" -eq 1 ]; then
    # Stop indexing before removing .Spotlight-V100, then re-enable to trigger fresh creation.
    run_mdutil -i off "${VOLUME}"
    run_mdutil -X "${VOLUME}"
    run_mdutil -i on "${VOLUME}"
  else
    # Ensure indexing is enabled before requesting an erase-and-rebuild.
    run_mdutil -i on "${VOLUME}"
    run_mdutil -E "${VOLUME}"
  fi

  if [ "${DRY_RUN}" -eq 1 ]; then
    info "Dry run complete (no changes were made)."
  else
    info "Updated Spotlight status for ${VOLUME}"
    mdutil -s "${VOLUME}" || true
  fi
}

main "$@"
