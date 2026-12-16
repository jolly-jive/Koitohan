#!/bin/bash
#
# Puts back from a backup what a Koitohan is missing after a new SD
# card, a new NVMe, or both (section 8 of the basic design).
#
#   bootstrap.sh [DIRECTORY]
#
# Runs on the Docker host, in place of make for a repository with no
# .env. DIRECTORY holds the archives of bin/backup.sh, and is
# /var/backups/koitohan, the default of bin/backup.sh, if not given.
# The state is told by whether the settings (.env) are there and
# whether the LDAP directory is there:
#
#   settings  LDAP   what is put back
#   yes       yes    1  nothing; the settings are only compared
#   yes       none   2  the LDAP directory, from DIRECTORY/bootstrap/
#   none      yes    3  the settings, from the newest archive in DIRECTORY
#   none      none   4  the settings, from DIRECTORY/bootstrap/; then run
#                       make, and this again for the LDAP directory
#
# The settings are .env, freeradius/config/clients.conf and
# openssh/hostkeys/. Each is compared with the archive: one that is
# missing is put back, one that differs only when the Koitohan
# administrator says so, and the file it replaces is kept as
# <name>.bootstrap-<date>-<time>. In 3 the LDAP directory on the NVMe is
# newer than any archive, so it is left alone. In 2 and 4 the archives on
# the NVMe may be gone as well: the administrator brings a copy from off
# the host into DIRECTORY/bootstrap/, and putting it there says that it
# may be restored. There has to be exactly one.
#
# Nothing is changed before the administrator types yes. This stops
# when a filesystem of /etc/fstab is not mounted, or when there is an
# LVM physical volume on the host and openldap/data is not a mount
# point: the LDAP directory would look empty and be put back on the SD
# card. In 3 and 4 it also stops at the containers of the old SD card,
# and at the empty directories that Docker made for them in place of
# missing files, and tells how to remove them. A host of a pair does not
# restore the LDAP directory in 2: it
# receives it from the other host (section 12.1). The LDAP directory is
# loaded by bin/restore_ldap.sh.
#
# COMPOSE_PROJECT_NAME and COMPOSE_FILE select another stack, as
# tests/smoke.sh does. KOITOHAN_BOOTSTRAP_ROOT is where the settings go
# and, with no openldap container, where the LDAP directory is looked
# for (the repository if not given). The mounts are those of the host
# whatever it is.

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="${SCRIPT_DIR%/*}"
TARGET="${KOITOHAN_BOOTSTRAP_ROOT:-${ROOT_DIR}}"
DEFAULT_DIR=/var/backups/koitohan

CONF_DIR=/etc/openldap/slapd.d
DATA_DIR=/var/lib/openldap/openldap-data
SETTINGS=(.env freeradius/config/clients.conf openssh/hostkeys)

function die() {
  echo "$*" >&2
  exit 1
}

[[ $# -le 1 ]] || { echo "usage: ${0##*/} [DIRECTORY]" >&2; exit 2; }
DIR=$(cd "${1:-${DEFAULT_DIR}}" 2> /dev/null && pwd) || die "${1:-${DEFAULT_DIR}}: no such directory"
GIVEN=${TARGET}
TARGET=$(cd "${GIVEN}" 2> /dev/null && pwd) || die "${GIVEN}: no such directory"

cd "${ROOT_DIR}"

### the mounts
# An unmounted volume shows the directory under it, empty, on the SD card.
UNMOUNTED=''
while read -r MOUNT_POINT OPTIONS; do
  [[ "${MOUNT_POINT}" == /* && ",${OPTIONS}," != *,noauto,* ]] || continue
  findmnt -n -M "${MOUNT_POINT}" > /dev/null 2>&1 || UNMOUNTED="${UNMOUNTED}"$'\n'"  ${MOUNT_POINT}"
done < <(findmnt --fstab -n -o TARGET,OPTIONS 2> /dev/null)
if [[ -z "${UNMOUNTED}" ]] && lsblk -n -o FSTYPE 2> /dev/null | grep -q -x LVM2_member; then
  # a new SD card has none of the lines for the volumes in /etc/fstab
  for MOUNT_POINT in "${ROOT_DIR}/openldap/data" "${ROOT_DIR}/openldap/config"; do
    findmnt -n -M "${MOUNT_POINT}" > /dev/null 2>&1 || UNMOUNTED="${UNMOUNTED}"$'\n'"  ${MOUNT_POINT}"
  done
fi
[[ -z "${UNMOUNTED}" ]] || die "Not mounted:${UNMOUNTED}
Mount the volumes first (docs/storage.md), so that nothing is put back on the SD card."

### the state
HAS_SETTINGS=no
[[ -f "${TARGET}/.env" ]] && HAS_SETTINGS=yes

# Through the volumes of the openldap container when there is one, as
# bin/restore_ldap.sh does, so that the anonymous volumes of the test
# stack are seen as well. Otherwise the directories of the repository.
HAS_LDAP=''
CONTAINER=$(docker compose ps -a -q openldap 2> /dev/null)
if [[ -n "${CONTAINER}" ]]; then
  IMAGE=$(docker inspect -f '{{.Image}}' "${CONTAINER}" 2> /dev/null) || die 'could not find the image of openldap'
  OUT=$(docker run --rm --network none --volumes-from "${CONTAINER}" --entrypoint sh "${IMAGE}" -c \
          "if test -e '${CONF_DIR}/cn=config.ldif' || test -e '${DATA_DIR}/data.mdb'; then echo yes; else echo no; fi" \
          < /dev/null 2> /dev/null)
  [[ "${OUT}" == yes || "${OUT}" == no ]] || die 'could not look into the volumes of the openldap container'
  HAS_LDAP=${OUT}
else
  HAS_LDAP=no
  for SUB in openldap/config openldap/data; do
    [[ ! -e "${TARGET}/${SUB}" || ( -r "${TARGET}/${SUB}" && -x "${TARGET}/${SUB}" ) ]] \
      || die "${TARGET}/${SUB}: cannot look into it"
  done
  [[ -e "${TARGET}/openldap/config/cn=config.ldif" || -e "${TARGET}/openldap/data/data.mdb" ]] && HAS_LDAP=yes
fi

case "${HAS_SETTINGS}${HAS_LDAP}" in
  yesyes) STATE=1; WHAT='the settings and the LDAP directory are here' ;;
  yesno)  STATE=2; WHAT='the settings are here, the LDAP directory is empty (a new NVMe?)' ;;
  noyes)  STATE=3; WHAT='the LDAP directory is here, the settings are not (a new SD card?)' ;;
  nono)   STATE=4; WHAT='neither the settings nor the LDAP directory is here (a new host?)' ;;
esac
echo "State ${STATE}: ${WHAT}."

### what Docker left on the NVMe
# With no .env, the containers that Docker has are those of the old SD
# card: /var/lib/docker is on the NVMe. Docker starts them again with
# the host (restart: unless-stopped), and makes each missing source of a
# bind mount an empty directory owned by root, also where make or this
# script writes a file. make down cannot remove them with no .env. With
# Docker stopped, none is seen, and none is a harm: once make has run,
# they find what they mount. configs/ and incoming/ are meant to be owned
# by root when nothing is mounted, and OpenLDAP takes openldap/data and
# config at every start.
if [[ ${STATE} == 3 || ${STATE} == 4 ]]; then
  STALE=$(docker ps -a --filter "label=com.docker.compose.project.working_dir=${TARGET}" \
            --format '{{.Names}}' 2> /dev/null | sort)
  MADE=()
  SOURCES=$(docker compose --project-directory "${TARGET}" -f "${ROOT_DIR}/compose.yaml" --env-file /dev/null \
              config --no-interpolate --no-env-resolution 2> /dev/null | sed -n 's|^ *source: \(/.*\)$|\1|p' | sort -u)
  while read -r SOURCE; do
    case "${SOURCE#${TARGET}/}" in
      ''|tftpd-hpa/tftpboot/configs|tftpd-hpa/tftpboot/incoming|openldap/data|openldap/config) continue ;;
    esac
    findmnt -M "${SOURCE}" > /dev/null 2>&1 && continue
    [[ -d "${SOURCE}" && $(stat -c '%u' "${SOURCE}") == 0 && -r "${SOURCE}" && -z "$(ls -A "${SOURCE}")" ]] \
      && MADE+=("${SOURCE#${TARGET}/}")
  done <<< "${SOURCES}"
  if [[ -n "${STALE}" || ${#MADE[@]} -gt 0 ]]; then
    MESSAGE="Docker has what the old stack left (/var/lib/docker on the NVMe?).
Nothing was changed. Remove them in ${TARGET}, then run this again:"
    [[ -n "${STALE}" ]] && MESSAGE="${MESSAGE}
  docker rm -f ${STALE//$'\n'/ }"
    (( ${#MADE[@]} > 0 )) && MESSAGE="${MESSAGE}
  sudo rmdir ${MADE[*]}"
    die "${MESSAGE}
The containers come back with make up. The directories are empty, and
owned by root: Docker made them in place of files that were not there."
  fi
fi

# the other host of a pair, as compose would have it: the environment
# first, then .env, which in 3 and 4 is not there until it is put back
function find_peer() {
  PEER=${OPENLDAP_PEER_ADDRESS-}
  if [[ -z "${PEER}" && -f "${TARGET}/.env" ]]; then
    PEER=$(sed -n "s/^OPENLDAP_PEER_ADDRESS=//p" "${TARGET}/.env" | tail -n 1)
    PEER=${PEER//[\'\"]/}
  fi
  IN_PAIR=no
  [[ -n "${PEER}" && "${PEER}" != none ]] && IN_PAIR=yes
}
find_peer

if [[ ${STATE} == 2 && ${IN_PAIR} == yes ]]; then
  die "This host is one of a pair (OPENLDAP_PEER_ADDRESS=${PEER}), so the LDAP directory is not
put back from a backup: run 'make up', and it receives everything from the
other host (\"Restoring a pair\" in docs/backup.md). If the other host has
lost its LDAP directory as well, restore one host with bin/restore_ldap.sh."
fi

### the archive
# the date in it, as seconds; empty if it is not an archive of backup.sh
function date_of() {
  local LINE

  LINE=$(tar -x -O -z -f "${1}" koitohan-backup.txt 2> /dev/null | sed -n 's/^date: *//p')
  [[ -n "${LINE}" ]] && date -d "${LINE}" '+%s' 2> /dev/null
}

ARCHIVE=''
case ${STATE} in
  1|3)
    # by the date written in it, whatever the host in its name
    NEWEST=0
    for FILE in "${DIR}"/koitohan-*.tar.gz; do
      [[ -f "${FILE}" ]] || continue
      SECONDS_OF=$(date_of "${FILE}") || { echo "not a backup, left out: ${FILE}"; continue; }
      (( SECONDS_OF > NEWEST )) && { NEWEST=${SECONDS_OF}; ARCHIVE=${FILE}; }
    done
    if [[ -z "${ARCHIVE}" ]]; then
      [[ ${STATE} == 1 ]] && { echo "Nothing to do, and no backup in ${DIR} to compare the settings with."; exit 0; }
      die "No backup in ${DIR}. Give the directory that bin/backup.sh writes to."
    fi
    ;;
  2|4)
    FOUND=()
    for FILE in "${DIR}/bootstrap"/*; do
      [[ -e "${FILE}" ]] && FOUND+=("${FILE}")
    done
    [[ ${#FOUND[@]} -eq 1 ]] || die "Put exactly one archive of bin/backup.sh into ${DIR}/bootstrap/ (${#FOUND[@]} there now).
Take it from the copy off this host. Putting it there says that it may be restored."
    ARCHIVE=${FOUND[0]}
    date_of "${ARCHIVE}" > /dev/null || die "${ARCHIVE}: not a backup of bin/backup.sh"
    ;;
esac

umask 077
WORK=$(mktemp -d) || die 'could not make a temporary directory'
trap 'rm -rf "${WORK}"' EXIT
tar -x -p -z -f "${ARCHIVE}" -C "${WORK}" 2> /dev/null || die "${ARCHIVE}: could not unpack it"
[[ -f "${WORK}/.env" && -f "${WORK}/freeradius/config/clients.conf" ]] \
  || die "${ARCHIVE}: the settings are not in it"

BACKUP_DATE=$(sed -n 's/^date: *//p' "${WORK}/koitohan-backup.txt")
BACKUP_HOST=$(sed -n 's/^host: *//p' "${WORK}/koitohan-backup.txt")
BACKUP_COMMIT=$(sed -n 's/^commit: *//p' "${WORK}/koitohan-backup.txt")
HOST=${HOSTNAME%%.*}
echo
echo "Archive: ${ARCHIVE}"
echo "  taken ${BACKUP_DATE} on ${BACKUP_HOST}, at commit ${BACKUP_COMMIT}"
[[ "${BACKUP_HOST}" == "${HOST}" ]] || echo "  NOTE: taken on another host than this one (${HOST})"
HEAD=$(git rev-parse HEAD 2> /dev/null)
[[ ${STATE} == 1 || -z "${HEAD}" || "${BACKUP_COMMIT%% *}" == "${HEAD}" ]] \
  || echo "  NOTE: this repository is at another commit (${HEAD:0:12}). See \"Restoring onto a new host\" in docs/backup.md."

### the settings
# Each is the same as the archive, missing, or different; a hint says
# where a different one may have come from.
function host_keys_in() {
  local FILE

  for FILE in "${1}"/ssh_host_*; do
    [[ -f "${FILE}" ]] && echo "${FILE##*/}"
  done
}

function compare() {
  local ITEM=${1} FILE NAME

  HINT=''
  if [[ "${ITEM}" == openssh/hostkeys ]]; then
    [[ -n "$(host_keys_in "${TARGET}/${ITEM}")" ]] || { STATUS=missing; return; }
    STATUS=same
    [[ "$(host_keys_in "${TARGET}/${ITEM}")" == "$(host_keys_in "${WORK}/${ITEM}")" ]] || STATUS=different
    while read -r NAME; do
      cmp -s "${TARGET}/${ITEM}/${NAME}" "${WORK}/${ITEM}/${NAME}" || STATUS=different
    done < <(host_keys_in "${WORK}/${ITEM}")
    if [[ ${STATUS} == different ]]; then
      for FILE in "${TARGET}/${ITEM}"/ssh_host_*; do
        [[ "${FILE}" -nt "${WORK}/koitohan-backup.txt" ]] && HINT=' (made after the backup: by make?)'
      done
    fi
    return
  fi
  [[ -f "${TARGET}/${ITEM}" ]] || { STATUS=missing; return; }
  STATUS=same
  cmp -s "${TARGET}/${ITEM}" "${WORK}/${ITEM}" && return
  STATUS=different
  case "${ITEM}" in
    .env) cmp -s "${TARGET}/${ITEM}" .env.sample && HINT=' (the same as .env.sample)' ;;
    freeradius/config/clients.conf)
      cmp -s "${TARGET}/${ITEM}" freeradius/config/clients.conf.sample && HINT=' (the same as clients.conf.sample: by make?)' ;;
  esac
  [[ -z "${HINT}" && "${TARGET}/${ITEM}" -nt "${WORK}/koitohan-backup.txt" ]] && HINT=' (changed after the backup)'
}

function ask() {
  local ANSWER

  read -r -p "${1} " ANSWER || ANSWER=''
  [[ "${ANSWER}" == "${2}" ]]
}

echo
echo 'The settings, compared with the archive:'
PUT_BACK=()
DIFFERENT=()
for ITEM in "${SETTINGS[@]}"; do
  compare "${ITEM}"
  printf '  %-31s %s%s\n' "${ITEM}" "${STATUS}" "${HINT}"
  case ${STATUS} in
    missing) PUT_BACK+=("${ITEM}") ;;
    different) DIFFERENT+=("${ITEM}") ;;
  esac
done

if [[ ${STATE} == 1 ]]; then
  echo
  echo 'Nothing to do: nothing is changed in state 1.'
  exit 0
fi

if (( ${#DIFFERENT[@]} > 0 )); then
  echo
  for ITEM in "${DIFFERENT[@]}"; do
    ask "Put back ${ITEM} of the archive over the one here? [y/N]" y && PUT_BACK+=("${ITEM}")
  done
fi

echo
echo 'To be done:'
for ITEM in "${PUT_BACK[@]}"; do
  echo "  put back ${ITEM}"
done
[[ ${STATE} == 2 ]] && echo '  load the LDAP directory of the archive (bin/restore_ldap.sh)'
if [[ ${#PUT_BACK[@]} -eq 0 && ${STATE} != 2 ]]; then
  echo '  nothing'
else
  ask 'Type yes to go ahead:' yes || die 'Nothing was changed.'
fi

### putting back
STAMP=$(date '+%Y%m%d-%H%M%S')
for ITEM in "${PUT_BACK[@]}"; do
  if [[ "${ITEM}" == openssh/hostkeys ]]; then
    mkdir -p "${TARGET}/${ITEM}" && chmod 700 "${TARGET}/${ITEM}" || die "could not make ${TARGET}/${ITEM}"
    if [[ -n "$(host_keys_in "${TARGET}/${ITEM}")" ]]; then
      # beside the directory, not in it: sshd reads the keys by name
      KEPT="${TARGET}/${ITEM}.bootstrap-${STAMP}"
      mkdir -m 700 "${KEPT}" && mv "${TARGET}/${ITEM}"/ssh_host_* "${KEPT}/" || die "could not move the host keys to ${KEPT}"
      echo "kept the host keys that were here in ${KEPT}"
    fi
    cp -p "${WORK}/${ITEM}"/ssh_host_* "${TARGET}/${ITEM}/" || die "could not put back ${ITEM}"
  else
    PARENT=$(dirname "${TARGET}/${ITEM}")
    mkdir -p "${PARENT}" || die "could not make ${PARENT}"
    if [[ -e "${TARGET}/${ITEM}" ]]; then
      mv "${TARGET}/${ITEM}" "${TARGET}/${ITEM}.bootstrap-${STAMP}" || die "could not keep ${TARGET}/${ITEM}"
      echo "kept the ${ITEM} that was here as ${TARGET}/${ITEM}.bootstrap-${STAMP}"
    fi
    cp -p "${WORK}/${ITEM}" "${TARGET}/${ITEM}" || die "could not put back ${ITEM}"
  fi
  echo "put back ${ITEM}"
done

if [[ ${STATE} == 2 ]]; then
  "${ROOT_DIR}/bin/restore_ldap.sh" "${ARCHIVE}" || exit 1
fi

# .env may have been put back just now
find_peer

# An archive of an earlier version may lack variables added since.
if [[ -f "${TARGET}/.env" ]]; then
  MISSING=''
  while read -r NAME; do
    grep -q -E "^${NAME}=" "${TARGET}/.env" || MISSING="${MISSING} ${NAME}"
  done < <(sed -n -E 's/^([A-Z_][A-Z0-9_]*)=.*/\1/p' .env.sample)
  [[ -z "${MISSING}" ]] || echo "
NOTE: .env has none of${MISSING}, which .env.sample has.
Copy them from .env.sample, with the values for this host
(docs/configuration.md). Without some of them, make or a container stops."
fi

echo
case ${STATE} in
  2)
    echo "Next: make up" ;;
  3)
    echo "Next: make (new certificates), the steps with sudo (make host_check), then make up."
    [[ ${IN_PAIR} == yes ]] && echo "
This host is one of a pair, and make makes a new CA: put CA/default-ca.pem
of this host into openldap/peer/ca.pem of the other host, and the CA of the
other host into openldap/peer/ca.pem here, then make down && make up on
both (docs/pair.md). Until then the two hosts do not replicate." ;;
  4)
    echo "Next: make, then ${0##*/} again, to load the LDAP directory." ;;
esac
exit 0
