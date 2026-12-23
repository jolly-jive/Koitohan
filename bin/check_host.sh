#!/bin/bash
#
# Checks the state of the Docker host that make does not make: the
# steps done by hand, mostly with sudo, in the quick start of the
# README and in docs/tftp.md, docs/logs.md and docs/ssh.md, the disks
# of the data and the order of their mounts and Docker (section 9.1 of
# the basic design), the sync of the host clock, and an LDAP server left
# by the slapd package that earlier versions needed. What is under
# tftpd-hpa/tftpboot/ is looked at from inside the tftpd-hpa container,
# and the clients of clients.conf against the DEVICE_NETWORKS of the
# freeradius container, when they are running.
#
#   check_host.sh
#
# Runs on the Docker host, without sudo, and changes nothing. Prints a
# line for each item, OK, NG, WARN or SKIP, with what to do for an NG
# or a WARN. Exits with 1 when there is an NG.
#
# Where a directory is closed to this user (freeradius/log/radacct/),
# only the directory itself is looked at.

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="${SCRIPT_DIR%/*}"

cd "${ROOT_DIR}"

source "${SCRIPT_DIR}/lib/check_tftpboot.sh"
source "${SCRIPT_DIR}/lib/check_clients_conf.sh"

[[ $# -eq 0 ]] || { echo "usage: ${0##*/}" >&2; exit 2; }

# freerad in the FreeRADIUS image
FREERAD_UID=101
# in.tftpd
TFTPD_UID=1000
# the role admin in the OpenSSH container
ADMIN_GID=10001

FREERADIUS_LOG=freeradius/log
FIRMWARE_DIR=tftpd-hpa/tftpboot/firmware
CONFIGS_DIR=tftpd-hpa/tftpboot/configs
INCOMING_DIR=tftpd-hpa/tftpboot/incoming
SYSLOG_LOG_DIR=syslog-ng/log
SYSLOG_HOSTS_DIR=syslog-ng/log/Hosts
LOGROTATE_CONF=logrotate/koitohan
LOGROTATE_INSTALLED=/etc/logrotate.d/koitohan

# Disks that take the data off the SD card, by their names in lsblk and
# /sys/block: an NVMe, or a disk on USB or SATA
DATA_DISK_PATTERN='^(nvme|sd)'
# The layout of section 9.1 of the basic design: what goes to the disk
# for the data, relative to the repository or absolute
STORAGE_PATHS=(
  /var/lib/docker /var/lib/containerd /var/log
  openldap/data openldap/config
  syslog-ng/log freeradius/log tftpd-hpa/log
  "${CONFIGS_DIR}" "${INCOMING_DIR}" "${FIRMWARE_DIR}"
  /var/backups/koitohan
)
# Where a lost mount lets the stack start on the directory under it:
# OpenLDAP seeds an empty LDAP directory, and the writes go to the
# disk below. Neither configs/ nor incoming/ (owned by root under the
# mount, so the uploads fail), nor /var/log, nor the backups. The
# images and the containers are in /var/lib/docker with overlay2, and
# in /var/lib/containerd with the image store of containerd, the
# default of a new install of Docker 29.
MOUNT_ORDER_PATHS=(
  openldap/data openldap/config
  syslog-ng/log freeradius/log tftpd-hpa/log
  "${FIRMWARE_DIR}"
  /var/lib/docker /var/lib/containerd
)
# containerd is a unit of its own, which has to wait for its directory
CONTAINERD_PATHS=(/var/lib/containerd)
STORAGE_DOC='docs/storage.md'

FAILED=0

function ok()   { echo "OK    $1"; }
function skip() { echo "SKIP  $1"; }
function warn() { echo "WARN  $1"; shift; printf '      %s\n' "$@"; }
function ng()   { echo "NG    $1"; shift; printf '      %s\n' "$@"; FAILED=1; }

# owner, group and mode of a directory for TFTP: in.tftpd writes, and
# the role admin reads and writes over SSH
function check_tftp_dir() {
  local DIR=${1} DOC=${2}
  local STATE

  STATE=$(stat -c '%u:%g %a' "${DIR}" 2> /dev/null)
  if [[ -z "${STATE}" ]]; then
    ng "${DIR}: missing" "See ${DOC}."
  elif [[ "${STATE}" == "${TFTPD_UID}:${ADMIN_GID} 2770" ]]; then
    ok "${DIR}: ${STATE}"
  else
    ng "${DIR}: ${STATE}, not ${TFTPD_UID}:${ADMIN_GID} 2770" \
      "sudo chown ${TFTPD_UID}:${ADMIN_GID} ${DIR}" \
      "sudo chmod 2770 ${DIR}" \
      "See ${DOC}."
  fi
}

function absolute_path() {
  if [[ "${1}" == /* ]]; then
    echo "${1}"
  else
    echo "${ROOT_DIR}/${1}"
  fi
}

# the device of what is mounted on a path, or of the filesystem a path
# is on (-T); a bind mount shows as DEVICE[/directory]
function device_of() {
  local SOURCE
  SOURCE=$(findmnt -n -o SOURCE "$@" 2> /dev/null | tail -n 1)
  echo "${SOURCE%%\[*}"
}

# the disk a block device sits on, through partitions, LVM or anything
# else lsblk knows of, when its name matches PATTERN; fails otherwise.
# lsblk -s lists the device first and the disk last.
function disk_of() {
  local DEVICE=${1} PATTERN=${2} NAME DISK=''
  [[ "${DEVICE}" == /dev/* ]] || return 1
  while read -r NAME; do
    [[ "${NAME}" =~ ${PATTERN} ]] && DISK=${NAME}
  done <<< "$(lsblk -n -r -s -o NAME "${DEVICE}" 2> /dev/null)"
  [[ -n "${DISK}" ]] && echo "${DISK}"
}

### freeradius/log/
# FreeRADIUS writes the detail logs after it drops to uid 101. Without
# the chown, it rejects every login.
if [[ ! -d "${FREERADIUS_LOG}" ]]; then
  ng "${FREERADIUS_LOG}: missing" "mkdir ${FREERADIUS_LOG} && sudo chown -R ${FREERAD_UID}:${FREERAD_UID} ${FREERADIUS_LOG}"
else
  # -maxdepth 1: radacct/ is closed to this user. lost+found is there
  # when a filesystem of its own is mounted (section 9.1 of the design).
  NOT_OWNED=$(find "${FREERADIUS_LOG}" -maxdepth 1 ! -name .gitkeep ! -name lost+found \( ! -uid ${FREERAD_UID} -o ! -gid ${FREERAD_UID} \) 2> /dev/null)
  if [[ -z "${NOT_OWNED}" ]]; then
    ok "${FREERADIUS_LOG}: owned by ${FREERAD_UID}:${FREERAD_UID}"
  else
    ng "${FREERADIUS_LOG}: not owned by ${FREERAD_UID}:${FREERAD_UID}: ${NOT_OWNED//$'\n'/ }" \
      "sudo chown -R ${FREERAD_UID}:${FREERAD_UID} ${FREERADIUS_LOG}"
  fi
fi

### freeradius/config/clients.conf
# Against the DEVICE_NETWORKS that freeradius was started with, so only
# when it runs (bin/lib/check_clients_conf.sh)
FREERADIUS_ID=$(docker compose ps -q --status running freeradius 2> /dev/null)
if [[ -z "${FREERADIUS_ID}" ]]; then
  skip 'freeradius: not running, so the clients of clients.conf are not checked'
else
  check_clients_conf "${FREERADIUS_ID}"
fi

### tftpd-hpa/tftpboot/
check_tftp_dir "${FIRMWARE_DIR}" 'the quick start in README.md'
check_tftp_dir "${CONFIGS_DIR}" 'docs/tftp.md'
check_tftp_dir "${INCOMING_DIR}" 'docs/tftp.md'

# A filesystem of its own, the image file of docs/tftp.md or a logical
# volume of section 9.1 of the design, bounds what uploads can use. A
# directory of another filesystem bound there does not. Strongly
# recommended, not required, hence WARN.
function check_upload_mount() {
  local DIR=${1}
  local IN_CONTAINER=/tftpboot/${1##*/}
  local MOUNT SOURCE FSROOT OPTIONS OPTION MISSING_OPTIONS
  local HOST_DEVICE SERVICE MOUNTINFO CONTAINER_DEVICE

  MOUNT=$(findmnt -n -o SOURCE,FSROOT,OPTIONS -M "${DIR}" 2> /dev/null | tail -n 1)
  if [[ -z "${MOUNT}" ]]; then
    warn "${DIR}: nothing is mounted. Uploads have no space limit." \
      "See \"Limit the space uploads can use\" in docs/tftp.md."
    skip "/etc/fstab: nothing is mounted on ${DIR}"
    skip "containers: nothing is mounted on ${DIR}"
    return
  fi

  read -r SOURCE FSROOT OPTIONS <<< "${MOUNT}"
  SOURCE=${SOURCE%%\[*}
  MISSING_OPTIONS=()
  for OPTION in nodev nosuid noexec; do
    [[ ",${OPTIONS}," == *",${OPTION},"* ]] || MISSING_OPTIONS+=("${OPTION}")
  done
  if [[ "${FSROOT}" != / ]]; then
    warn "${DIR}: ${FSROOT} of ${SOURCE} is bound there, not a filesystem of its own. Uploads share its space." \
      "See \"Limit the space uploads can use\" in docs/tftp.md."
  elif [[ ${#MISSING_OPTIONS[@]} -gt 0 ]]; then
    warn "${DIR}: mounted without ${MISSING_OPTIONS[*]}" \
      "See \"Limit the space uploads can use\" in docs/tftp.md."
  else
    ok "${DIR}: a filesystem of its own is mounted (${SOURCE})"
  fi

  if findmnt -n --fstab -M "${ROOT_DIR}/${DIR}" > /dev/null 2>&1; then
    ok "/etc/fstab: has ${DIR}"
  else
    warn "/etc/fstab: no line for ${DIR}. The mount goes away when the host reboots." \
      "See \"Limit the space uploads can use\" in docs/tftp.md."
  fi

  # A mount made after the stack started does not reach the containers
  # until they restart.
  HOST_DEVICE=$(findmnt -n -o MAJ:MIN -M "${DIR}")
  HOST_DEVICE=${HOST_DEVICE//[[:space:]]/}
  for SERVICE in tftpd-hpa openssh; do
    if [[ -z "$(docker compose ps -q --status running ${SERVICE} 2> /dev/null)" ]]; then
      skip "${SERVICE}: not running, so its view of ${IN_CONTAINER} is not checked"
      continue
    fi
    MOUNTINFO=$(docker compose exec -T ${SERVICE} cat /proc/self/mountinfo 2> /dev/null)
    CONTAINER_DEVICE=$(awk -v TARGET="${IN_CONTAINER}" '$5 == TARGET { print $3 }' <<< "${MOUNTINFO}")
    if [[ "${CONTAINER_DEVICE}" == "${HOST_DEVICE}" ]]; then
      ok "${SERVICE}: sees the mount on ${IN_CONTAINER}"
    else
      warn "${SERVICE}: does not see the mount on ${IN_CONTAINER}" \
        "docker compose restart ${SERVICE}"
    fi
  done
}

check_upload_mount "${CONFIGS_DIR}"
check_upload_mount "${INCOMING_DIR}"

# What is under them: the directories made for the devices, and the
# files for the devices to fetch (bin/lib/check_tftpboot.sh)
if [[ -z "$(docker compose ps -q --status running tftpd-hpa 2> /dev/null)" ]]; then
  skip 'tftpd-hpa: not running, so what is under tftpboot/ is not checked'
else
  check_tftpboot docker compose exec -T tftpd-hpa
fi

### logrotate
# logrotate skips a config that is not owned by root, or that the group
# or the others can write.
if [[ ! -f "${LOGROTATE_INSTALLED}" ]]; then
  ng "${LOGROTATE_INSTALLED}: missing" \
    "sudo install -m 644 -o root -g root ${LOGROTATE_CONF} ${LOGROTATE_INSTALLED}"
else
  STATE=$(stat -c '%u:%g %a' "${LOGROTATE_INSTALLED}")
  read -r OWNER MODE <<< "${STATE}"
  if [[ "${OWNER}" != 0:0 || $(( 8#${MODE} & 8#022 )) -ne 0 ]]; then
    ng "${LOGROTATE_INSTALLED}: ${STATE}. logrotate does not read it." \
      "sudo install -m 644 -o root -g root ${LOGROTATE_CONF} ${LOGROTATE_INSTALLED}"
  else
    ok "${LOGROTATE_INSTALLED}: ${STATE}"
  fi

  if [[ ! -f "${LOGROTATE_CONF}" ]]; then
    ng "${LOGROTATE_CONF}: missing, nothing to compare with" "make logrotate_conf"
  elif cmp -s "${LOGROTATE_CONF}" "${LOGROTATE_INSTALLED}"; then
    ok "${LOGROTATE_INSTALLED}: the same as ${LOGROTATE_CONF}"
  else
    ng "${LOGROTATE_INSTALLED}: differs from ${LOGROTATE_CONF}" \
      "sudo install -m 644 -o root -g root ${LOGROTATE_CONF} ${LOGROTATE_INSTALLED}"
  fi
fi

### syslog-ng/log/Hosts/
# make up creates it. Docker would create it owned by root, and
# syslog-ng could not write there. syslog-ng runs as the owner of
# syslog-ng/log (scripts/generate_syslog_owner.sh), which make checks.
if [[ ! -d "${SYSLOG_HOSTS_DIR}" ]]; then
  skip "${SYSLOG_HOSTS_DIR}: not there yet, make up creates it"
else
  SYSLOG_OWNER=$(stat -c '%u:%g' "${SYSLOG_LOG_DIR}")
  OWNER=$(stat -c '%u:%g' "${SYSLOG_HOSTS_DIR}")
  if [[ "${OWNER}" == "${SYSLOG_OWNER}" ]]; then
    ok "${SYSLOG_HOSTS_DIR}: owned by ${OWNER}, as ${SYSLOG_LOG_DIR}"
  else
    ng "${SYSLOG_HOSTS_DIR}: owned by ${OWNER}, not ${SYSLOG_OWNER} as ${SYSLOG_LOG_DIR}" \
      "sudo chown ${SYSLOG_OWNER} ${SYSLOG_HOSTS_DIR}"
  fi
fi

### sources of the bind mounts
# Docker creates a missing source as an empty directory owned by root,
# also where a file belongs. configs/ is checked above: when nothing is
# mounted, it is meant to be owned by root. A mount point was not made
# by Docker: a new filesystem is empty and owned by root until the
# stack or the steps of the design give it an owner. The env files are
# not read: syslog-ng/owner.env does not exist until make.
#
# Two may be missing before the first make up, right after a clone:
# make up makes syslog-ng/log/Hosts before Docker would, and
# openldap/data, which git does not keep, is given to OpenLDAP at every
# start, whoever made it. Once there, they are checked as the others.
# A .gitkeep in openldap/data would not do: git pull could not write
# it into the directory of OpenLDAP (uid 100) on a running host.
MADE_AT_START=("${SYSLOG_HOSTS_DIR}" openldap/data)
SOURCES=$(docker compose config --no-env-resolution 2> /dev/null | sed -n 's|^ *source: \(/.*\)$|\1|p' | sort -u)
if [[ -z "${SOURCES}" ]]; then
  ng "bind mounts: docker compose config failed" "docker compose config"
else
  BAD_SOURCES=()
  while read -r SOURCE; do
    [[ "${SOURCE}" == "${ROOT_DIR}/${CONFIGS_DIR}" ]] && continue
    findmnt -M "${SOURCE}" > /dev/null 2>&1 && continue
    if [[ ! -e "${SOURCE}" ]]; then
      [[ " ${MADE_AT_START[*]} " == *" ${SOURCE#${ROOT_DIR}/} "* ]] && continue
      BAD_SOURCES+=("${SOURCE#${ROOT_DIR}/} (missing)")
    elif [[ -d "${SOURCE}" && $(stat -c '%u' "${SOURCE}") == 0 && -r "${SOURCE}" && -z "$(ls -A "${SOURCE}")" ]]; then
      BAD_SOURCES+=("${SOURCE#${ROOT_DIR}/} (an empty directory owned by root)")
    fi
  done <<< "${SOURCES}"
  if [[ ${#BAD_SOURCES[@]} -eq 0 ]]; then
    ok 'bind mounts: every source is there'
  else
    ng 'bind mounts: sources that make did not make' "${BAD_SOURCES[@]}" \
      'Remove an empty directory owned by root with sudo rmdir, then run make.'
  fi
fi

### the disk for the data (section 9.1 of the basic design)
# Only when the repository is on the SD card: the logs and the LDAP
# directory write to it every day, and wear it. Elsewhere, nothing is
# printed. Data on the SD card is not broken, hence WARN.
REPO_DEVICE=$(device_of -T "${ROOT_DIR}")
if disk_of "${REPO_DEVICE}" '^mmcblk' > /dev/null; then
  HAS_DATA_DISK=0
  for BLOCK in /sys/block/*; do
    [[ "${BLOCK##*/}" =~ ${DATA_DISK_PATTERN} ]] && HAS_DATA_DISK=1
  done
  if [[ ${HAS_DATA_DISK} -eq 0 ]]; then
    warn 'storage: the repository is on the SD card, and this host has no NVMe nor USB disk' \
      'The logs and the LDAP directory write to the SD card every day, which wears it.' \
      "See ${STORAGE_DOC}."
  else
    DATA_DISKS=()
    NOT_ON_DATA_DISK=()
    for STORAGE_PATH in "${STORAGE_PATHS[@]}"; do
      if DISK=$(disk_of "$(device_of -M "$(absolute_path "${STORAGE_PATH}")")" "${DATA_DISK_PATTERN}"); then
        [[ " ${DATA_DISKS[*]} " == *" ${DISK} "* ]] || DATA_DISKS+=("${DISK}")
      else
        NOT_ON_DATA_DISK+=("${STORAGE_PATH}")
      fi
    done
    if [[ ${#DATA_DISKS[@]} -eq 0 ]]; then
      warn 'storage: the repository is on the SD card, and nothing on the NVMe or a USB disk is mounted for the data' \
        "Make the logical volumes of ${STORAGE_DOC}, and mount them on:" \
        "${NOT_ON_DATA_DISK[@]}"
    elif [[ ${#NOT_ON_DATA_DISK[@]} -gt 0 ]]; then
      warn "storage: some of the data is not on ${DATA_DISKS[*]}. Nothing from it is mounted on:" \
        "${NOT_ON_DATA_DISK[@]}" \
        "See ${STORAGE_DOC}."
    else
      ok "storage: the data is on ${DATA_DISKS[*]}"
    fi
  fi
fi

### lines of /etc/fstab for the same mount point
# systemd makes one unit for each mount point, from the first line, and
# drops the others with a word in the journal only. A line left behind,
# such as that of configs.img after the move of docs/storage.md, keeps
# the old filesystem mounted in place of the new one.
DUPLICATE_TARGETS=$(findmnt --fstab -n -o TARGET 2> /dev/null | sort | uniq -d)
if [[ -n "${DUPLICATE_TARGETS}" ]]; then
  while read -r TARGET; do
    FIRST=$(findmnt --fstab -n -o SOURCE -M "${TARGET}" 2> /dev/null | head -n 1)
    warn "/etc/fstab: more than one line for ${TARGET}. systemd mounts only the first one, ${FIRST}." \
      'Remove the lines that are not wanted (sudoedit /etc/fstab), then: sudo systemctl daemon-reload'
  done <<< "${DUPLICATE_TARGETS}"
fi

### the mounts, docker.service and containerd.service
# Whatever the disks: when one of these paths is a mount point, the unit
# has to wait for it. Without RequiresMountsFor=, the containers can
# start on the directory under it when the host boots, and OpenLDAP
# seeds an empty LDAP directory there. A mount with nofail is not
# ordered before local-fs.target, so nothing else makes them wait.
# Nothing is printed when none of them is a mount point.
# A mount of the same filesystem as its parent directory is left out:
# that filesystem is mounted already. dockerd binds its root onto
# itself, to make it shared, when the mount above it is private (as /
# of WSL2), and the unit makes that mount itself.
function check_unit_mounts() {
  local UNIT=${1} MOUNT_PATH DEVICE UNIT_STATE REQUIRED
  local MOUNTED=() NOT_REQUIRED=()
  shift
  for MOUNT_PATH in "$@"; do
    MOUNT_PATH=$(absolute_path "${MOUNT_PATH}")
    DEVICE=$(findmnt -n -o MAJ:MIN -M "${MOUNT_PATH}" 2> /dev/null) || continue
    [[ "${DEVICE}" == "$(findmnt -n -o MAJ:MIN -T "${MOUNT_PATH%/*}" 2> /dev/null)" ]] && continue
    MOUNTED+=("${MOUNT_PATH}")
  done
  [[ ${#MOUNTED[@]} -gt 0 ]] || return 0
  UNIT_STATE=$(systemctl show -p LoadState -p RequiresMountsFor "${UNIT}" 2> /dev/null)
  if [[ -z "${UNIT_STATE}" ]]; then
    warn "${UNIT}: systemctl failed, so the order of the mounts and the unit is not checked" \
      "Make sure that ${UNIT} starts after the mounts on: ${MOUNTED[*]}"
  elif [[ "${UNIT_STATE}" == *LoadState=not-found* ]]; then
    warn "${UNIT}: no such unit, so the order of the mounts and the unit is not checked" \
      "Make sure that the service starts after the mounts on: ${MOUNTED[*]}"
  else
    REQUIRED=$(sed -n 's/^RequiresMountsFor=//p' <<< "${UNIT_STATE}")
    for MOUNT_PATH in "${MOUNTED[@]}"; do
      [[ " ${REQUIRED} " == *" ${MOUNT_PATH} "* ]] || NOT_REQUIRED+=("${MOUNT_PATH}")
    done
    if [[ ${#NOT_REQUIRED[@]} -gt 0 ]]; then
      ng "${UNIT}: does not wait for the mounts on:" "${NOT_REQUIRED[@]}" \
        "sudo systemctl edit ${UNIT}, and add these lines:" \
        '[Unit]' \
        "RequiresMountsFor=${MOUNTED[*]}" \
        "See ${STORAGE_DOC}."
    elif [[ ${#MOUNTED[@]} -eq 1 ]]; then
      ok "${UNIT}: waits for the mount on ${MOUNTED[0]}"
    else
      ok "${UNIT}: waits for the mounts on ${#MOUNTED[@]} paths"
    fi
  fi
}
check_unit_mounts docker.service "${MOUNT_ORDER_PATHS[@]}"
check_unit_mounts containerd.service "${CONTAINERD_PATHS[@]}"

### the clock of the Docker host
# Every container shares this clock, and the NTP service serves it to
# the devices. NTPSynchronized is the kernel's flag, which turns off
# only hours after the last sync.
if ! TIME_STATE=$(timedatectl show -p NTP -p NTPSynchronized 2> /dev/null); then
  warn 'clock: timedatectl failed, so the sync with NTP is not checked' \
    'Make sure that an NTP client keeps the clock of this host in sync.'
elif [[ "${TIME_STATE}" == *NTPSynchronized=yes* ]]; then
  ok 'clock: synchronized with NTP'
elif [[ "${TIME_STATE}" == *NTP=yes* ]]; then
  ng 'clock: not synchronized, though the NTP client is on' \
    'timedatectl timesync-status' \
    'Check that this host reaches its NTP servers, then wait for the sync.'
else
  ng 'clock: not synchronized, and no NTP client is on' \
    'sudo timedatectl set-ntp true'
fi

### an LDAP server of the Docker host
# Earlier versions of Koitohan needed slappasswd on this host, and
# Debian ships it only with the slapd package, which also starts an
# LDAP server listening on 389 of every address. Koitohan does not use
# it. Asks systemd: the slapd in the OpenLDAP container shows up among
# the processes of this host, too.
SLAPD_STATE=$(systemctl show -p LoadState -p ActiveState -p UnitFileState slapd.service 2> /dev/null)
if [[ -z "${SLAPD_STATE}" ]]; then
  skip 'slapd: systemctl failed, so an LDAP server of this host is not checked'
elif [[ "${SLAPD_STATE}" == *LoadState=not-found* ]]; then
  ok 'slapd: not installed on this host'
elif [[ "${SLAPD_STATE}" == *ActiveState=active* || "${SLAPD_STATE}" == *UnitFileState=enabled* ]]; then
  warn 'slapd: an LDAP server runs on this host, or starts with it. Koitohan does not use it.' \
    'sudo systemctl disable --now slapd' \
    'or, when nothing else uses it: sudo apt purge slapd'
else
  ok 'slapd: installed on this host, but neither running nor enabled'
fi

### the memory controller of cgroup
# mem_limit of the OpenSSH container works only with it.
case $(docker info --format '{{.MemoryLimit}}' 2> /dev/null) in
  true)  ok 'cgroup: the memory controller is enabled' ;;
  false) warn 'cgroup: the memory controller is disabled. The memory limit of openssh does not work.' \
           'See docs/ssh.md.' ;;
  *)     ng 'cgroup: docker info failed' 'docker info' ;;
esac

exit ${FAILED}
