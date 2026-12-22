#!/bin/sh
# Install or remove a Homebrew-managed OpenSSH sshd LaunchDaemon on macOS (port 2222).
# Decoupled from Apple's OpenSSH release schedule and macOS Remote Login SACL.
#
# Run live installs/uninstalls from a root shell (`sudo -i`); `--dry-run` runs unprivileged.
set -eu

LABEL="local.homebrew.sshd"
PORT="2222"
MIN_RSA_BITS="3072"
PAM_SERVICE="sshd-homebrew"
PLIST_PATH="/Library/LaunchDaemons/${LABEL}.plist"
PAM_PATH="/etc/pam.d/${PAM_SERVICE}"

DRY_RUN=0
UNINSTALL=0
PREFIX_ARG=""
TMP_DIR=""
STAGED_FILE=""

usage() {
  cat << 'EOF'
Usage: homebrew-sshd.sh [-n|--dry-run] [--uninstall] [--prefix <dir>] [-h|--help]

Install and bootstrap a socket-activated Homebrew OpenSSH LaunchDaemon on macOS
(port 2222, PQ-only KEX, ML-DSA-44 + >=3072-bit RSA host keys, pubkey-only auth,
and dedicated /etc/pam.d/sshd-homebrew policy).

Run live installs/uninstalls as root (`sudo -i`); `--dry-run` validates without root.

Options:
  -n, --dry-run       Validate staged files and preview actions without making changes
      --uninstall     Unload LaunchDaemon and remove plist, PAM policy, and sshd_config.local
      --prefix <dir>  Override Homebrew prefix (default: /opt/homebrew)
  -h, --help          Show this help message
EOF
}

info() { printf '==> %s\n' "$*"; }
dry()  { printf '[dry-run] %s\n' "$*"; }
die()  { printf 'Error: %s\n' "$*" >&2; exit 1; }

cleanup() {
  [ -n "${STAGED_FILE}" ] && [ -e "${STAGED_FILE}" ] && rm -f "${STAGED_FILE}"
  [ -n "${TMP_DIR}" ]     && [ -d "${TMP_DIR}" ]     && rm -rf "${TMP_DIR}"
  return 0
}
trap cleanup EXIT HUP INT TERM

parse_args() {
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -n|--dry-run) DRY_RUN=1 ;;
      --uninstall)  UNINSTALL=1 ;;
      --prefix)
        [ "$#" -ge 2 ] && [ -n "$2" ] || die "--prefix requires a directory argument."
        PREFIX_ARG="$2"
        shift
        ;;
      --prefix=*)
        PREFIX_ARG="${1#--prefix=}"
        [ -n "${PREFIX_ARG}" ] || die "--prefix requires a directory argument."
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      *)
        printf 'Error: unknown option: %s\n' "$1" >&2
        usage >&2
        exit 2
        ;;
    esac
    shift
  done
}

preflight() {
  [ "$(uname -s)" = "Darwin" ] || die "this script is only supported on macOS (Darwin)."

  if [ "${DRY_RUN}" -eq 0 ] && [ "$(id -u)" -ne 0 ]; then
    die "root privileges required (run inside 'sudo -i', pass --dry-run to preview, or -h/--help for usage)."
  fi

  for _cmd in launchctl plutil stat awk mktemp; do
    command -v "${_cmd}" >/dev/null 2>&1 || die "required command '${_cmd}' not found on PATH."
  done

  _prefix="${PREFIX_ARG:-/opt/homebrew}"
  [ -d "${_prefix}" ] || die "Homebrew prefix '${_prefix}' not found; install Homebrew or specify --prefix <dir>."
  BREW_PREFIX="$(cd "${_prefix}" && pwd -P)"
  BREW_PREFIX="${BREW_PREFIX%/}"

  SSHD_BIN="${BREW_PREFIX}/opt/openssh/sbin/sshd"
  SFTP_BIN="${BREW_PREFIX}/opt/openssh/libexec/sftp-server"
  KEYGEN_BIN="${BREW_PREFIX}/opt/openssh/bin/ssh-keygen"
  SSH_ETC_DIR="${BREW_PREFIX}/etc/ssh"
  CONFIG_PATH="${SSH_ETC_DIR}/sshd_config.local"
  HOST_KEY_PQ="${SSH_ETC_DIR}/ssh_host_mldsa44_ed25519_key"
  HOST_KEY_RSA="${SSH_ETC_DIR}/ssh_host_rsa_key"

  if [ "${UNINSTALL}" -eq 1 ]; then
    return 0
  fi

  [ -x "${SSHD_BIN}" ]         || die "Homebrew sshd not found at ${SSHD_BIN} (run: brew install openssh)."
  [ -x "${SFTP_BIN}" ]         || die "Homebrew sftp-server not found at ${SFTP_BIN}."
  [ -x "${KEYGEN_BIN}" ]       || die "Homebrew ssh-keygen not found at ${KEYGEN_BIN}."
  [ -d "${SSH_ETC_DIR}" ]      || die "SSH config directory ${SSH_ETC_DIR} not found."
  [ -f "${HOST_KEY_PQ}" ]      || die "missing PQ host key ${HOST_KEY_PQ} (run: ${KEYGEN_BIN} -A)."
  [ -f "${HOST_KEY_RSA}" ]     || die "missing RSA host key ${HOST_KEY_RSA} (run: ${KEYGEN_BIN} -A)."
  [ -f "${HOST_KEY_RSA}.pub" ] || die "missing RSA public host key ${HOST_KEY_RSA}.pub."

  # RequiredRSASize checks auth keys only; verify the server's own RSA host key meets >2048-bit policy.
  _rsa_bits="$("${KEYGEN_BIN}" -lf "${HOST_KEY_RSA}.pub" | awk 'NR == 1 { print $1 }')"
  case "${_rsa_bits}" in
    ""|*[!0-9]*) die "could not determine bit length of ${HOST_KEY_RSA}.pub." ;;
  esac
  if [ "${_rsa_bits}" -lt "${MIN_RSA_BITS}" ]; then
    die "${HOST_KEY_RSA} is ${_rsa_bits} bits (minimum: ${MIN_RSA_BITS}); regenerate with: ${KEYGEN_BIN} -t rsa -b 4096 -N '' -f ${HOST_KEY_RSA}"
  fi
}

install_file() {
  _src="$1" _dst="$2" _owner="$3" _mode="$4"
  if [ "${DRY_RUN}" -eq 1 ]; then
    dry "install ${_dst} (${_owner}, mode ${_mode})"
    return 0
  fi
  info "Installing ${_dst} (${_owner}, mode ${_mode})"
  STAGED_FILE="$(mktemp "$(dirname "${_dst}")/.$(basename "${_dst}").XXXXXX")"
  cat "${_src}" > "${STAGED_FILE}"
  chown "${_owner}" "${STAGED_FILE}"
  chmod "${_mode}" "${STAGED_FILE}"
  mv -f "${STAGED_FILE}" "${_dst}"
  STAGED_FILE=""
}

remove_file() {
  _path="$1"
  [ -e "${_path}" ] || return 0
  if [ "${DRY_RUN}" -eq 1 ]; then
    dry "remove ${_path}"
    return 0
  fi
  info "Removing ${_path}"
  rm -f "${_path}"
}

bootout_if_loaded() {
  if [ "${DRY_RUN}" -eq 1 ]; then
    dry "launchctl bootout system/${LABEL} (if loaded)"
    return 0
  fi
  launchctl print "system/${LABEL}" >/dev/null 2>&1 || return 0

  info "Unloading existing LaunchDaemon system/${LABEL}"
  launchctl bootout "system/${LABEL}"
  _tries=0
  while launchctl print "system/${LABEL}" >/dev/null 2>&1; do
    _tries=$((_tries + 1))
    [ "${_tries}" -lt 5 ] || die "timed out waiting for system/${LABEL} to unload."
    sleep 1
  done
}

stage_and_validate() {
  TMP_DIR="$(mktemp -d)"

  cat << EOF > "${TMP_DIR}/sshd_config.local"
# Standalone config for Homebrew sshd (socket-activated on port ${PORT} by launchd)
Port ${PORT}

# Post-quantum hybrid host key + >=${MIN_RSA_BITS}-bit RSA fallback
HostKey ${HOST_KEY_PQ}
HostKey ${HOST_KEY_RSA}

# Require post-quantum key exchange (subtractive so future upstream PQ KEX stays enabled)
KexAlgorithms -curve25519-*,ecdh-*,diffie-hellman-*
RequiredRSASize ${MIN_RSA_BITS}

# Strict public-key authentication; admin group membership is enforced via
# pam_group.so in /etc/pam.d/${PAM_SERVICE} (upstream OpenSSH's AllowGroups
# calls getgrouplist() with macOS's NGROUPS_MAX=16 limit and fails when a user
# belongs to >16 groups).
PermitRootLogin no
PubkeyAuthentication yes
AuthenticationMethods publickey
PasswordAuthentication no
KbdInteractiveAuthentication no

# Dedicated PAM policy decoupled from macOS Remote Login SACL
UsePAM yes
PAMServiceName ${PAM_SERVICE}

# Session and connection hygiene
AcceptEnv LANG LC_*
AuthorizedKeysFile .ssh/authorized_keys
MaxAuthTries 3
LoginGraceTime 30
ClientAliveInterval 60
ClientAliveCountMax 3
Subsystem sftp ${SFTP_BIN}
EOF

  cat << 'EOF' > "${TMP_DIR}/${PAM_SERVICE}"
# sshd-homebrew: auth account password session
# Dedicated PAM policy for Homebrew sshd, decoupled from macOS Remote Login (pam_sacl).
auth       required       pam_opendirectory.so try_first_pass
account    required       pam_nologin.so
account    required       pam_group.so group=admin
account    required       pam_opendirectory.so
password   required       pam_deny.so
session    required       pam_launchd.so
session    optional       pam_mount.so
EOF

  cat << EOF > "${TMP_DIR}/${LABEL}.plist"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key>
	<string>${LABEL}</string>
	<key>Program</key>
	<string>${SSHD_BIN}</string>
	<key>ProgramArguments</key>
	<array>
		<string>${SSHD_BIN}</string>
		<string>-i</string>
		<string>-f</string>
		<string>${CONFIG_PATH}</string>
	</array>
	<key>Sockets</key>
	<dict>
		<key>Listeners</key>
		<dict>
			<key>SockServiceName</key>
			<integer>${PORT}</integer>
		</dict>
	</dict>
	<key>inetdCompatibility</key>
	<dict>
		<key>Wait</key>
		<false/>
		<key>Instances</key>
		<integer>42</integer>
	</dict>
	<key>StandardErrorPath</key>
	<string>/dev/null</string>
	<key>POSIXSpawnType</key>
	<string>Interactive</string>
	<key>MaterializeDatalessFiles</key>
	<true/>
	<key>EnablePressuredExit</key>
	<false/>
	<key>EnableTransactions</key>
	<false/>
</dict>
</plist>
EOF

  info "Validating staged sshd config and LaunchDaemon plist"
  "${SSHD_BIN}" -G -f "${TMP_DIR}/sshd_config.local" >/dev/null
  plutil -lint "${TMP_DIR}/${LABEL}.plist" >/dev/null

  if [ "${DRY_RUN}" -eq 0 ]; then
    "${SSHD_BIN}" -t -f "${TMP_DIR}/sshd_config.local"
  else
    dry "${SSHD_BIN} -t -f <staged-config>"
  fi
}

do_install() {
  stage_and_validate

  _brew_owner="$(stat -f '%u:%g' "${SSH_ETC_DIR}")"
  install_file "${TMP_DIR}/sshd_config.local" "${CONFIG_PATH}" "${_brew_owner}" 0644
  install_file "${TMP_DIR}/${PAM_SERVICE}"    "${PAM_PATH}"    root:wheel       0644
  install_file "${TMP_DIR}/${LABEL}.plist"    "${PLIST_PATH}"  root:wheel       0644

  bootout_if_loaded
  if [ "${DRY_RUN}" -eq 1 ]; then
    dry "launchctl enable system/${LABEL} && launchctl bootstrap system ${PLIST_PATH}"
    return 0
  fi

  info "Enabling and bootstrapping LaunchDaemon system/${LABEL}"
  launchctl enable "system/${LABEL}"
  launchctl bootstrap system "${PLIST_PATH}"

  cat << EOF

Homebrew sshd LaunchDaemon is listening on port ${PORT}.

Verify before disabling macOS Remote Login (if enabled):
  # As root:
  lsof -nP -iTCP:${PORT} -sTCP:LISTEN

  # After exiting the root shell (as member of the admin group):
  ssh -p ${PORT} -t -o HostKeyAlgorithms=^ssh-mldsa44-ed25519 localhost 'uname -n && id'
  printf 'ls\n' | sftp -P ${PORT} -o HostKeyAlgorithms=^ssh-mldsa44-ed25519 localhost
EOF
}

do_uninstall() {
  bootout_if_loaded
  for _path in "${PLIST_PATH}" "${PAM_PATH}" "${CONFIG_PATH}"; do
    remove_file "${_path}"
  done
  if [ "${DRY_RUN}" -eq 0 ]; then
    info "Homebrew sshd LaunchDaemon uninstalled."
  fi
}

main() {
  parse_args "$@"
  preflight
  if [ "${UNINSTALL}" -eq 1 ]; then
    do_uninstall
  else
    do_install
  fi
  if [ "${DRY_RUN}" -eq 1 ]; then
    info "Dry run complete (no changes were made)."
  fi
}

main "$@"
