#!/bin/bash
#
# Writes the user that syslog-ng runs as, for compose.yaml (env_file):
#
#   syslog-ng/owner.env    PUID and PGID of the linuxserver image
#
# They are the owner of syslog-ng/log, the directory that syslog-ng
# writes to, and not the user who runs make: the values stay the same
# under sudo make, or when another administrator runs make.
# scripts/generate_logrotate.sh reads the file as well.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="${SCRIPT_DIR%/*}"

# tests/smoke.sh keeps its own generated files apart, and its own logs
GENERATED_ROOT="${KOITOHAN_GENERATED_ROOT:-${ROOT_DIR}}"

LOG_DIR="${GENERATED_ROOT}/syslog-ng/log"
OWNER_ENV="${GENERATED_ROOT}/syslog-ng/owner.env"

if [[ ! -d "${LOG_DIR}" ]]; then
  echo "${LOG_DIR} is missing. Make it as the user that owns the repository, not with sudo." >&2
  exit 1
fi

OWNER=$(stat -c '%u %g' "${LOG_DIR}")
read -r OWNER_UID OWNER_GID <<< "${OWNER}"

# syslog-ng of the linuxserver image would run as root
if [[ "${OWNER_UID}" == 0 ]]; then
  echo "${LOG_DIR} is owned by root. Give it to the user that owns the repository (sudo chown <user>: ${LOG_DIR})." >&2
  exit 1
fi

CONTENT="# the owner of syslog-ng/log, by scripts/generate_syslog_owner.sh
PUID=${OWNER_UID}
PGID=${OWNER_GID}"

# make runs this every time, since a chown does not touch any
# prerequisite. The file is written only when the owner has changed, so
# that what depends on it (logrotate/koitohan) is not made again.
if [[ -f "${OWNER_ENV}" && "$(< "${OWNER_ENV}")" == "${CONTENT}" ]]; then
  exit 0
fi
echo "${CONTENT}" > "${OWNER_ENV}"
