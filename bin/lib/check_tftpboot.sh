# Sourced by bin/check_host.sh and bin/check_services.sh, which define
# ok and warn. Not a command of its own.
#
# What is under tftpd-hpa/tftpboot/: the directories made by hand for
# the devices (docs/tftp.md), and the files put in firmware/ and
# configs/ for the devices to fetch. The directories at the top are the
# business of check_host.sh.
#
# Looked at from inside the tftpd-hpa container: the directories are
# 2770, closed to a user of the Docker host who is not uid 1000. root
# lists what is there, and in.tftpd (setpriv to its user) tries each:
#
#   - a directory under configs/ or incoming/: in.tftpd enters it and
#     writes in it, and it has the group of the role admin with setgid,
#     so the uploads can be read over SSH
#   - a directory under firmware/: in.tftpd enters it
#   - a file under firmware/ or configs/: in.tftpd reads it. A file the
#     role admin put with mode 0600 cannot be fetched.
#
# A WARN, not an NG: only the devices that use that directory or file
# are affected. lost+found, at the top of a filesystem of its own, is
# left out.

# the role admin in the OpenSSH container
TFTPBOOT_ADMIN_GID=10001
# the paths shown in a line, at most
TFTPBOOT_SHOW_MAX=10

# Run in the container: a line "W|G|X|R path" for each problem, then
# "END". W: in.tftpd cannot enter or write the directory, G: not the
# group of admin or no setgid, X: in.tftpd cannot enter the directory,
# R: in.tftpd cannot read the file.
TFTPBOOT_SCRIPT="cd /tftpboot || exit 1
NO_LF='! -path */lost+found ! -path */lost+found/*'
set -f
find configs incoming -mindepth 1 -type d \${NO_LF} \\( ! -group ${TFTPBOOT_ADMIN_GID} -o ! -perm -2000 \\) 2> /dev/null | sed 's/^/G /'
{
  find configs incoming -mindepth 1 -type d \${NO_LF} 2> /dev/null | sed 's/^/W /'
  find firmware -mindepth 1 -type d \${NO_LF} 2> /dev/null | sed 's/^/X /'
  find firmware configs -type f \${NO_LF} ! -name .gitkeep 2> /dev/null | sed 's/^/R /'
} | setpriv --reuid tftpd --regid tftpd --init-groups sh -c '
  while IFS= read -r LINE; do
    P=\${LINE#? }
    case \${LINE} in
      W*) [ -w \"\${P}\" ] && [ -x \"\${P}\" ] || echo \"\${LINE}\" ;;
      X*) [ -x \"\${P}\" ] || echo \"\${LINE}\" ;;
      R*) [ -r \"\${P}\" ] || echo \"\${LINE}\" ;;
    esac
  done'
echo END"

# the paths of the lines of KIND in OUT, at most TFTPBOOT_SHOW_MAX
function tftpboot_paths() {
  local KIND=${1} OUT=${2}
  local -a PATHS=()
  local LINE

  while IFS= read -r LINE; do
    [[ "${LINE}" == "${KIND} "* ]] && PATHS+=("${LINE#? }")
  done <<< "${OUT}"
  (( ${#PATHS[@]} == 0 )) && return
  if (( ${#PATHS[@]} > TFTPBOOT_SHOW_MAX )); then
    echo "${PATHS[*]:0:TFTPBOOT_SHOW_MAX} and $(( ${#PATHS[@]} - TFTPBOOT_SHOW_MAX )) more"
  else
    echo "${PATHS[*]}"
  fi
}

# check_tftpboot COMMAND...: COMMAND runs a command in the tftpd-hpa
# container, as root, with no terminal, such as docker compose exec -T
# tftpd-hpa. The caller checks that the container is running.
function check_tftpboot() {
  local OUT DIRS GROUPS_BAD ENTER READ

  OUT=$("$@" sh -c "${TFTPBOOT_SCRIPT}" < /dev/null 2>&1)
  if [[ "${OUT}" != *END ]]; then
    warn 'tftpboot/: the directories and files under it could not be checked' \
      "${OUT//$'\n'/ }"
    return
  fi

  DIRS=$(tftpboot_paths W "${OUT}")
  GROUPS_BAD=$(tftpboot_paths G "${OUT}")
  if [[ -z "${DIRS}" && -z "${GROUPS_BAD}" ]]; then
    ok 'configs/, incoming/: in.tftpd writes in the directories under them'
  else
    [[ -n "${DIRS}" ]] && warn "in.tftpd cannot write in: ${DIRS}" \
      'Uploads to them fail. In each, from the Docker host:' \
      "docker compose exec tftpd-hpa chown 1000:${TFTPBOOT_ADMIN_GID} /tftpboot/DIR" \
      'docker compose exec tftpd-hpa chmod 2770 /tftpboot/DIR' \
      'See docs/tftp.md.'
    [[ -n "${GROUPS_BAD}" ]] && warn "not group ${TFTPBOOT_ADMIN_GID} with setgid: ${GROUPS_BAD}" \
      'The role admin may not read the uploads in them over SSH. In each, from the Docker host:' \
      "docker compose exec tftpd-hpa chgrp ${TFTPBOOT_ADMIN_GID} /tftpboot/DIR" \
      'docker compose exec tftpd-hpa chmod g+s /tftpboot/DIR' \
      'See docs/tftp.md.'
  fi

  ENTER=$(tftpboot_paths X "${OUT}")
  READ=$(tftpboot_paths R "${OUT}")
  if [[ -z "${ENTER}" && -z "${READ}" ]]; then
    ok 'firmware/, configs/: in.tftpd reads the files under them'
  else
    [[ -n "${ENTER}" ]] && warn "in.tftpd cannot enter: ${ENTER}" \
      'The devices cannot fetch the files in them. In each, from the Docker host, or as its owner over SSH:' \
      'docker compose exec tftpd-hpa chmod o+x /tftpboot/DIR'
    [[ -n "${READ}" ]] && warn "in.tftpd cannot read: ${READ}" \
      'The devices cannot fetch them. For each, from the Docker host, or as its owner over SSH:' \
      'docker compose exec tftpd-hpa chmod o+r /tftpboot/FILE'
  fi
}
