#!/usr/bin/env zsh
# Environment config for otherwise-unhandled utilities
# Loaded from .zshenv
#
# Do NOT put API keys in this file!
#

_zshenv_misctools() {
  emulate -L zsh
  setopt err_return no_unset pipe_fail

  # Prefer ADC to API keys with GCP
  unset GOOGLE_API_KEY
  unset GEMINI_API_KEY

  # Add gcloud extensions to path if present
  local google_cloud_bin_dir="/opt/homebrew/share/google-cloud-sdk/bin"
  if [[ -d "${google_cloud_bin_dir}" ]]; then
    path=($path "${google_cloud_bin_dir}")
  fi

  # LM Studio CLI (lms)
  # TODO - Investigate moving this to XDG_CONFIG_HOME
  local lmstudio_bin_dir="${HOME}/.lmstudio/bin"
  if [[ -d "${lmstudio_bin_dir}" ]]; then
    path=($path "${lmstudio_bin_dir}")
  fi

  # TODO - Investigate moving this to XDG_CONFIG_HOME
  local orbstack_bin_dir="${HOME}/.orbstack/bin"
  if [[ -d "${orbstack_bin_dir}" ]]; then
    path=($path "${orbstack_bin_dir}")
  fi
}

{
  _zshenv_misctools
} always {
  unfunction _zshenv_misctools 2>/dev/null
}
