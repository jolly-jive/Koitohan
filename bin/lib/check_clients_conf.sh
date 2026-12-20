# Sourced by bin/check_host.sh and bin/check_services.sh, which define
# ok, skip, warn and ng. Not a command of its own.
#
# The clients of the clients.conf that the freeradius container reads,
# against the DEVICE_NETWORKS that it was started with:
#
#   - each address or prefix of a client is in DEVICE_NETWORKS, which
#     may cover a prefix with more than one network. The filter drops
#     the requests from outside, and the device falls back to local
#     authentication without a word. A client of IPv6 is never in it,
#     as the ports are published on IPv4 only. A WARN, not an NG: only
#     that device is affected.
#   - no client has the secret of clients.conf.sample. Anyone who knows
#     it can read the passwords in the requests of that device. An NG.
#
# The loopback (127.0.0.0/8, ::1) is left out of both: the filter
# always takes it, nothing outside the container reaches it, and
# clients.conf.sample has the sample secret there. A client given by a
# host name is not checked against DEVICE_NETWORKS: FreeRADIUS looks
# the name up inside the container.
#
# The file is read as FreeRADIUS writes it: one item on a line, "{" at
# the end of the line that opens a section, and "}" on a line of its
# own. A client has one section in it, limit, which has none (the
# clients that freeradius -XC prints, FreeRADIUS 4). A section deeper
# than that stops the check with a WARN, rather than read it wrong: see
# it again when the image of FreeRADIUS is updated. $INCLUDE is not
# followed.

# the secret of clients.conf.sample
CLIENTS_SAMPLE_SECRET='changeme'

# clients_conf_entries FILE: a line "NAME<tab>ADDRESS<tab>SECRET" for
# each client, the address of ipaddr, ipv4addr or ipv6addr as written.
# The secret comes last, as it may have a tab when quoted. Exits with 3
# on a section deeper than limit.
function clients_conf_entries() {
  awk '
    function value(line) {
      sub(/^[^=]*=[ \t]*/, "", line)
      if (line ~ /^"/) {
        sub(/^"/, "", line)
        sub(/".*/, "", line)
      } else {
        sub(/[ \t#].*/, "", line)
      }
      return line
    }
    # 0: outside the clients, 1: in a client, 2: in a section of it
    /^[ \t]*(#|$)/ { next }
    state == 0 && /^[ \t]*client[ \t]/ {
      name = $2
      sub(/\{.*/, "", name)
      state = 1; address = ""; secret = ""
      next
    }
    state == 1 && /^[ \t]*(ipaddr|ipv4addr|ipv6addr)[ \t]*=/ { address = value($0); next }
    state == 1 && /^[ \t]*secret[ \t]*=/ { secret = value($0); next }
    /\{[ \t]*(#.*)?$/ {
      if (state == 2) exit 3
      if (state == 1) state = 2
      next
    }
    /^[ \t]*\}[ \t]*(#.*)?$/ {
      if (state == 2) {
        state = 1
      } else if (state == 1) {
        if (address != "") printf "%s\t%s\t%s\n", name, address, secret
        state = 0
      }
    }' "$1"
}

# IPv4 as an integer, from a.b.c.d; fails on anything else
function ipv4_to_int() {
  local A B C D
  [[ "$1" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || return 1
  IFS=. read -r A B C D <<< "$1"
  (( 10#${A} < 256 && 10#${B} < 256 && 10#${C} < 256 && 10#${D} < 256 )) || return 1
  echo $(( (10#${A} << 24) | (10#${B} << 16) | (10#${C} << 8) | 10#${D} ))
}

# "START LENGTH" of a.b.c.d or a.b.c.d/n, START with the host bits
# cleared; fails on anything else
function ipv4_prefix() {
  local LENGTH=32 START
  if [[ "$1" == */* ]]; then
    LENGTH=${1#*/}
    [[ "${LENGTH}" =~ ^[0-9]{1,2}$ ]] && (( 10#${LENGTH} <= 32 )) || return 1
    LENGTH=$(( 10#${LENGTH} ))
  fi
  START=$(ipv4_to_int "${1%%/*}") || return 1
  echo "$(( START >> (32 - LENGTH) << (32 - LENGTH) )) ${LENGTH}"
}

# the networks of DEVICE_NETWORKS, filled by check_clients_conf
CLIENTS_NET_START=()
CLIENTS_NET_LENGTH=()

# ipv4_covered START LENGTH: the prefix is all in the union of the
# networks. Halves the prefix where it is not in one of them, but only
# while some network lies inside it, so it goes no deeper than the
# longest network.
function ipv4_covered() {
  local START=$1 LENGTH=$2 I NS NL INSIDE=''

  for I in "${!CLIENTS_NET_START[@]}"; do
    NS=${CLIENTS_NET_START[I]} NL=${CLIENTS_NET_LENGTH[I]}
    (( NL <= LENGTH && START >> (32 - NL) == NS >> (32 - NL) )) && return 0
    (( NL > LENGTH && NS >> (32 - LENGTH) == START >> (32 - LENGTH) )) && INSIDE=1
  done
  [[ -n "${INSIDE}" ]] || return 1
  ipv4_covered "${START}" $(( LENGTH + 1 )) \
    && ipv4_covered $(( START | 1 << (31 - LENGTH) )) $(( LENGTH + 1 ))
}

# the value of NAME in the environment of a container
function clients_env_of() {
  docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$1" 2> /dev/null \
    | sed -n "s/^${2}=//p"
}

# the file that a container has DESTINATION mounted from
function clients_source_of() {
  docker inspect -f "{{range .Mounts}}{{if eq .Destination \"${2}\"}}{{.Source}}{{end}}{{end}}" "${1}" 2> /dev/null
}

# check_clients_conf CONTAINER: the freeradius container, running. The
# caller checks that it is.
function check_clients_conf() {
  local CONTAINER=$1 FILE ENTRIES RC NETWORKS NETWORK PREFIX
  local NAME ADDRESS SECRET START LENGTH
  local -a NETWORK_LIST=() OUTSIDE=() HOSTS=() SAMPLE=()
  local DEVICES=0

  FILE=$(clients_source_of "${CONTAINER}" /etc/freeradius/clients.conf)
  if [[ -z "${FILE}" || ! -r "${FILE}" ]]; then
    warn "clients.conf: cannot read ${FILE:-the file that freeradius reads}, so the clients are not checked" \
      'Run this as the owner of the file.'
    return
  fi
  ENTRIES=$(clients_conf_entries "${FILE}")
  RC=$?
  if (( RC == 3 )); then
    warn "clients.conf: a section deeper than client and limit in ${FILE}, so the clients are not checked" \
      'bin/lib/check_clients_conf.sh reads only these two. See section 8 of the basic design.'
    return
  elif (( RC != 0 )); then
    warn "clients.conf: could not read the clients of ${FILE}" 'awk failed on it.'
    return
  fi

  NETWORKS=$(clients_env_of "${CONTAINER}" DEVICE_NETWORKS)
  CLIENTS_NET_START=()
  CLIENTS_NET_LENGTH=()
  read -r -a NETWORK_LIST <<< "${NETWORKS}"
  for NETWORK in "${NETWORK_LIST[@]}"; do
    if ! PREFIX=$(ipv4_prefix "${NETWORK}"); then
      warn "clients.conf: DEVICE_NETWORKS of freeradius has ${NETWORK}, so the clients are not checked" \
        'Write IPv4 addresses or prefixes there.'
      return
    fi
    read -r START LENGTH <<< "${PREFIX}"
    CLIENTS_NET_START+=("${START}")
    CLIENTS_NET_LENGTH+=("${LENGTH}")
  done

  while IFS=$'\t' read -r NAME ADDRESS SECRET; do
    [[ -n "${NAME}" ]] || continue
    if PREFIX=$(ipv4_prefix "${ADDRESS}"); then
      read -r START LENGTH <<< "${PREFIX}"
      # in 127.0.0.0/8
      (( LENGTH >= 8 && START >> 24 == 127 )) && continue
      ipv4_covered "${START}" "${LENGTH}" || OUTSIDE+=("${NAME} (${ADDRESS})")
    elif [[ "${ADDRESS}" == ::1 || "${ADDRESS}" == ::1/128 ]]; then
      continue
    elif [[ "${ADDRESS}" == *:* ]]; then
      OUTSIDE+=("${NAME} (${ADDRESS})")
    else
      HOSTS+=("${NAME} (${ADDRESS})")
    fi
    DEVICES=$(( DEVICES + 1 ))
    [[ "${SECRET}" == "${CLIENTS_SAMPLE_SECRET}" ]] && SAMPLE+=("${NAME}")
  done <<< "${ENTRIES}"

  if (( DEVICES == 0 )); then
    skip 'clients.conf: no client but the loopback'
    return
  fi

  if (( ${#SAMPLE[@]} > 0 )); then
    ng "clients.conf: the secret of the sample, ${CLIENTS_SAMPLE_SECRET}, in: ${SAMPLE[*]}" \
      'Anyone who knows it can read the passwords that these devices send.' \
      "Give each a secret of its own in ${FILE}, the same on the device, then docker compose restart freeradius."
  else
    ok 'clients.conf: no client has the secret of the sample'
  fi

  if (( ${#OUTSIDE[@]} > 0 )); then
    warn "clients.conf: not in DEVICE_NETWORKS (${NETWORKS}), all or in part: ${OUTSIDE[*]}" \
      'FreeRADIUS never sees the requests from outside, and the devices fall back to local authentication.' \
      'Add their networks, IPv4 only, to DEVICE_NETWORKS in .env, then make down && make up. See docs/configuration.md.'
  elif (( ${#HOSTS[@]} == 0 )); then
    ok "clients.conf: every client is in DEVICE_NETWORKS (${NETWORKS})"
  fi
  (( ${#HOSTS[@]} > 0 )) && skip "clients.conf: given by a host name, not checked against DEVICE_NETWORKS: ${HOSTS[*]}"
  return 0
}
