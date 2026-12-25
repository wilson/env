#!/bin/sh
# Symlink loose man pages shipped by mise-managed tools (e.g. ripgrep's doc/rg.1
# or shellcheck.1) into ${XDG_DATA_HOME}/man/man<section>/ so man(1) finds them.
# Invoked automatically by mise's global [hooks] postinstall in conf.d/00-tools.toml.
set -eu

DATA_DIR="${XDG_DATA_HOME:-${HOME}/.local/share}"
DATA_DIR="${DATA_DIR%/}"
INSTALLS_DIR="${MISE_DATA_DIR:-${DATA_DIR}/mise}/installs"
MAN_ROOT="${DATA_DIR}/man"

[ -d "${INSTALLS_DIR}" ] || exit 0

# Prune existing mise-owned symlinks under ${MAN_ROOT}/man[1-8] without touching user files.
for _sec_dir in "${MAN_ROOT}"/man[1-8]; do
  [ -d "${_sec_dir}" ] || continue
  for _link in "${_sec_dir}"/*; do
    [ -L "${_link}" ] || continue
    _target="$(readlink "${_link}" || true)"
    case "${_target}" in
      "${INSTALLS_DIR}/"*) rm -f "${_link}" ;;
    esac
  done
done

# Link loose man pages from active global mise installs (skip standard share/man trees,
# which man(1) already discovers automatically via PATH).
for _global in "${INSTALLS_DIR}"/*/global; do
  [ -d "${_global}" ] || continue
  _real_dir="$(cd "${_global}" && pwd -P)"

  find "${_real_dir}" -maxdepth 4 \
    \( -name node_modules -o -name gems -o -name .git \) -prune -o \
    -type f \( -name '*.[1-8]' -o -name '*.[1-8].gz' \) -print |
  while IFS= read -r _src; do
    case "${_src}" in
      */man/man[1-8]/*) continue ;;
    esac

    _base="$(basename "${_src}")"
    _no_gz="${_base%.gz}"
    _sec="${_no_gz##*.}"
    case "${_sec}" in
      [1-8]) ;;
      *) continue ;;
    esac

    _dst_dir="${MAN_ROOT}/man${_sec}"
    _dst="${_dst_dir}/${_base}"
    if [ -e "${_dst}" ] || [ -L "${_dst}" ]; then
      continue
    fi

    mkdir -p "${_dst_dir}"
    ln -s "${_src}" "${_dst}"
  done
done
