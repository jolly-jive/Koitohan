# Configuration

[日本語](configuration.ja.md)

## `.env`

`.env` is the single source of configuration. The scripts and `compose.yaml` all read it.

| Variable                    | Meaning                                                                                                                                                                                              |
| --------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `LDAP_DOMAIN`               | Domain of the LDAP directory. `example.com` becomes the suffix `dc=example,dc=com`.                                                                                                                  |
| `LDAP_ORGANISATION`         | Organization name stored in the LDAP directory.                                                                                                                                                      |
| `OPENLDAP_CONTAINER_NAME`   | Container name of OpenLDAP.                                                                                                                                                                          |
| `OPENLDAP_ALLOWED_NETWORKS` | Networks outside the Docker host that LDAPS is accepted from: `none`, or addresses. See [Sources of LDAPS](#sources-of-ldaps).                                                                       |
| `OPENLDAP_HOST_ADDRESS`     | The address of this host, for the other host of a [redundant pair](pair.md). `none` for a single host.                                                                                               |
| `OPENLDAP_PEER_ADDRESS`     | The address of the other host of a [redundant pair](pair.md). `none` for a single host.                                                                                                              |
| `FREERADIUS_CONTAINER_NAME` | Container name of FreeRADIUS.                                                                                                                                                                        |
| `SYSLOG_CONTAINER_NAME`     | Container name of syslog-ng.                                                                                                                                                                         |
| `TFTP_CONTAINER_NAME`       | Container name of tftpd-hpa.                                                                                                                                                                         |
| `TFTP_UPLOAD_MAX_BYTES`     | Size limit, in bytes, for one file uploaded over TFTP. See [TFTP](tftp.md).                                                                                                                          |
| `OPENSSH_CONTAINER_NAME`    | Container name of OpenSSH.                                                                                                                                                                           |
| `OPENSSH_HOSTNAME`          | Host name of the OpenSSH container. It appears in the prompt of the shell.                                                                                                                           |
| `OPENSSH_PORT`              | Port of the Docker host that publishes SSH. Keep it apart from the host's own sshd.                                                                                                                  |
| `OPENSSH_SUBNET`            | Subnet of the Docker network that connects only OpenSSH and OpenLDAP, in CIDR notation.                                                                                                              |
| `OPENSSH_ALLOWED_NETWORKS`  | Networks that SSH connections are accepted from. See [Sources of SSH](ssh.md#sources-of-ssh).                                                                                                        |
| `OPENSSH_EGRESS`            | Where the users can connect to from the OpenSSH container: `none`, `any`, or `ssh` and `icmp` separated by a space. See [Connections out of the container](ssh.md#connections-out-of-the-container). |
| `NTP_CONTAINER_NAME`        | Container name of chrony, the NTP server. `chrony` when not set.                                                                                                                                     |
| `PASSWDQC_MIN`              | Minimum lengths of the passwords `passwd` accepts. See [Password rules](ssh.md#password-rules).                                                                                                      |
| `PPOLICY_MIN_LENGTH`        | Minimum length of the passwords OpenLDAP accepts. See [Password policy](#password-policy).                                                                                                           |
| `PPOLICY_MAX_FAILURE`       | Number of failed logins that locks a user.                                                                                                                                                           |
| `PPOLICY_FAILURE_WINDOW`    | Time in which the failures are counted, in seconds.                                                                                                                                                  |
| `PPOLICY_LOCKOUT_DURATION`  | Time a lock lasts, in seconds.                                                                                                                                                                       |
| `DOCKER_SUBNET`             | Subnet of the Docker network that connects the containers, in CIDR notation.                                                                                                                         |
| `DEVICE_NETWORKS`           | Networks that RADIUS, syslog, TFTP and NTP are accepted from. See [Device networks](#device-networks).                                                                                               |
| `TZ`                        | Time zone of every container, as a tz database name such as `Asia/Tokyo`.                                                                                                                            |
| `COMPOSE_PROFILES`          | Optional services to start. `ntp` starts the NTP server. See [Serving the time](#serving-the-time).                                                                                                  |

The container name of OpenLDAP is also the host name in its server certificate, and FreeRADIUS and OpenSSH connect to OpenLDAP by that name. If you change it, regenerate the certificates with `make clean && make`. The container names of FreeRADIUS and OpenSSH are not in their certificates (see [Identities of FreeRADIUS and OpenSSH](#identities-of-freeradius-and-openssh)).

Set `DOCKER_SUBNET` and `OPENSSH_SUBNET` to ranges that do not overlap the networks your devices are on, any network the host reaches, or each other. Apply a change with `make down && make up`.

## Device networks

FreeRADIUS, syslog-ng, the TFTP server and the NTP server accept traffic only from the networks listed in `DEVICE_NETWORKS`. List IPv4 addresses or prefixes, separated by spaces.

```sh
DEVICE_NETWORKS='10.0.0.0/8 172.16.0.0/12 192.168.0.0/16'
```

The default is all the private address ranges. If your devices are managed from known networks, list only those. Anything that arrives from elsewhere is dropped without a reply.

- RADIUS is open only to the devices that are in these networks and also registered in `clients.conf` (see [RADIUS clients](#radius-clients)).
- For TFTP, include the addresses that the devices use when they fetch firmware from their boot loader.
- The containers see what the Docker host itself sends as coming from the gateway of `DOCKER_SUBNET`. Include `DOCKER_SUBNET` if you want to try the services from the host.
- The sources of SSH (the workspace container) have a variable of their own (see [Sources of SSH](ssh.md#sources-of-ssh)).

Apply a change with `make down && make up`.

### Sources of LDAPS

OpenLDAP publishes LDAPS (636/tcp) on the Docker host, but nothing outside the host needs it: FreeRADIUS and the OpenSSH container reach it over the Docker networks, which are always let in. `OPENLDAP_ALLOWED_NETWORKS` names who else may connect.

```sh
OPENLDAP_ALLOWED_NETWORKS='none'
```

`none` (the default) lets in nothing from outside the host. In a [redundant pair](pair.md), each host lists the address of the other. Otherwise it is written like `DEVICE_NETWORKS`. OpenLDAP does not start when the value is empty or malformed, or mixes `none` with addresses.

Manage users with `bin/manage_users.sh` (see [Users and roles](#users-and-roles)), not with an LDAP tool from outside: the script keeps the rules of Koitohan, such as the numbers and the single role of each user.

Apply a change with `make up`.

`OPENSSH_HOSTNAME` is the name that tells the users which server they are logged in to. The prompt looks like `alice@koitohan:/logs/Hosts$`. When you run more than one Koitohan, give each a different name. Apply a change with `make up`.

`TZ` sets the time zone of the timestamps in the logs each container writes. Apply a change with `make up`.

## Serving the time

Koitohan can serve the clock of the Docker host to the devices over NTP (123/udp). The containers share the clock of the host, so the times in the device logs and in the logs of Koitohan line up. The host keeps its clock in sync with its own NTP client (`systemd-timesyncd` by default on Raspberry Pi OS). The NTP server of Koitohan has no upstream servers of its own.

It is optional and off by default. Turn it on in `.env`:

```sh
COMPOSE_PROFILES='ntp'
```

Apply it with `make up`. To turn it off again, comment the line out and run `make down && make up`: `make up` alone leaves the running container as it is.

If the host already serves the time (with chrony or another NTP server), leave this off and let the host serve. The two cannot share 123/udp. Then limit the sources in the configuration of the host yourself: `DEVICE_NETWORKS` does not reach it.

The server answers only the networks in `DEVICE_NETWORKS` (see [Device networks](#device-networks)). The server reports stratum 10.

The server stops serving when the host clock goes out of sync. It watches the maximum error that the kernel keeps for the clock. The error goes back to near zero each time the host syncs, and grows by 0.5 ms a second in between. Once it is over 3.6 seconds, which is two hours without a sync under `systemd-timesyncd`, the server answers that it is not synchronized, and the devices stop taking its time. A device with a second NTP server, such as the other Koitohan of a redundant pair, moves to that one. The server serves again after the host syncs. It looks once a minute and says what it does in its log:

```sh
docker compose logs chrony
```

```text
koitohan: serving the host clock, maxerror 128500us
koitohan: stopped serving, maxerror 3600500us is over 3600000us
```

`make host_check` checks that the host clock is in sync, whether or not the NTP server is on.

## RADIUS clients

Describe the network devices in `freeradius/config/clients.conf`. `ipaddr` takes the address of one device, or a range of addresses such as `192.168.10.0/24`. The devices in a range share the shared secret and the `nas_type`. The `nas_type` of a client selects the reply attributes for that device.

```
client core-switch {
	ipaddr = 192.168.1.1
	secret = changeme
	nas_type = cisco
}

client access-switches {
	ipaddr = 192.168.10.0/24
	secret = changeme
	nas_type = aruba-cx
}
```

Give each client a shared secret of its own, and the same on the device. Anyone who knows the secret can read the passwords that the device sends. `changeme` of the sample is an NG of `bin/check_services.sh` and `make host_check`, except for the loopback. Their addresses have to be in `DEVICE_NETWORKS` as well (see [Device networks](#device-networks)), which the two commands also check.

`nas_type` is matched case-insensitively by prefix.

| `nas_type`                | Attribute                    | admin                 | operator           | readonly           |
| ------------------------- | ---------------------------- | --------------------- | ------------------ | ------------------ |
| `cisco`                   | `Cisco-AVPair`               | `shell:priv-lvl=15`   | `shell:priv-lvl=7` | `shell:priv-lvl=1` |
| `aruba-cx`                | `Aruba-Priv-Admin-User`      | 15                    | 7                  | 1                  |
| `aruba-ap`                | none                         | accept                | reject             | reject             |
| `fortinet`, `fortigate`   | `Fortinet-Group-Name`        | `super_admin`         | `readonly`         | `readonly`         |
| `juniper`                 | `Juniper-Local-User-Name`    | `superuser`           | `operator`         | `read-only`        |
| `palo-alto`               | `PaloAlto-Admin-Role`        | `superuser`           | `readonly`         | `readonly`         |
| `vyos`                    | `Cisco-AVPair`               | `shell:priv-lvl=15`   | `shell:priv-lvl=7` | `shell:priv-lvl=1` |
| `service-type`, `rfc2865` | `Service-Type`               | `Administrative-User` | `NAS-Prompt-User`  | `Login-User`       |
| `ietf-mpl`, `allied`      | `Management-Privilege-Level` | 15                    | 7                  | 1                  |
| `nothing`, `no`, `none`   | none                         | accept                | accept             | accept             |

Any other value falls back to `Management-Privilege-Level`.

The values for Fortinet, Juniper and Palo Alto are names of profiles or users on the device. Define matching ones on the device.

VyOS has two levels only. `shell:priv-lvl=15` and above can change the configuration, and anything lower gives the operational mode only, so `operator` and `readonly` are the same on VyOS. The reply is the same as for `cisco`, and `vyos` is there so that `clients.conf` names the device.

[Device configuration examples](devices/README.md) collects what contributors set on their devices.

FreeRADIUS accepts requests only from the networks in `DEVICE_NETWORKS` (see [Device networks](#device-networks)) and loopback.

### Local authentication on the devices

How a network device configured for RADIUS chooses between RADIUS and its local authentication depends on the device and its configuration. In what we have checked so far, some devices fall back to local authentication only when the RADIUS server does not reply, and do not try local authentication when the RADIUS server rejects the user (or accepts them). Not every device necessarily behaves this way, though. Some devices probably let you set the order of authentication and try local authentication first. Check the manual and the actual behavior of your devices.

On devices that behave as described above, keep the following in mind.

- Keep a local emergency account on each device. Use it to log in while Koitohan is down.
- Locked users and users without a role are rejected, so they do not fall back to the local authentication of the device.
- While OpenLDAP is down and FreeRADIUS is up, FreeRADIUS does not reply to logins (it waits for OpenLDAP for up to 30 seconds, then drops the request). The device falls back to local authentication, as it does when all of Koitohan is down. A login that arrives while OpenLDAP is restarting gets its reply once OpenLDAP is back.
- FreeRADIUS does not reply to requests from devices that are not in `clients.conf`, or from outside `DEVICE_NETWORKS`. The device then falls back to local authentication, so local passwords still work, and it is easy to miss that RADIUS is not in use. After you register a device, make sure that you can log in to it with a Koitohan account and that a record appears under `freeradius/log/radacct/<device address>/`.

On devices set to try local authentication first, users who have a local account on the device can log in regardless of their lock or role in Koitohan.

## Users and roles

Add and delete users, change a role, set a new password, unlock a user and list the users with `bin/manage_users.sh` on the Docker host. Run it while the stack is up.

```sh
bin/manage_users.sh add alice operator            # add. A third argument gives the full name
bin/manage_users.sh role alice admin              # change the role
bin/manage_users.sh passwd alice                  # set a new password
bin/manage_users.sh unlock alice                  # unlock
bin/manage_users.sh delete alice                  # delete
bin/manage_users.sh list                          # list the users
```

- A user has one role: `admin`, `operator` or `readonly`. A user who belongs to no role is rejected on every device. A user put into more than one role without the script is treated as the weakest of them (`readonly`, then `operator`, then `admin`), both on the devices and over SSH.
- `add` and `passwd` ask for the password on the terminal. It is checked by the same rules as when a user changes it with `passwd` (see [Password rules](ssh.md#password-rules)). Ask the user to log in over SSH and change the password you set.
- A user name takes lowercase letters, digits, `_` and `-`, up to 32 characters.
- `uidNumber` is handed out in order from 10000. A number is never reused, even after its user is deleted. The files a user leaves behind keep the number as their owner. The next number to hand out is kept in `cn=nextUidNumber` in the LDAP directory.
- A change reaches SSH logins at once. With `delete` and `role`, the sessions of that user are closed (see [Applying changes to users and roles](ssh.md#applying-changes-to-users-and-roles)).
- `unlock` lifts the lock of a user who failed to log in too many times, without waiting for it to end (see [Password policy](#password-policy)). Setting a new password with `passwd` lifts the lock as well.
- `list` shows every user under `ou=People`, one line each:

  ```text
  USER             UID     ROLE                           LOCKED                    FAILURES PASSWORD   NAME
  alice            10004   operator                       -                         0        ARGON2     Alice Example
  bob              10005   readonly (also admin)          until 2026-11-29 18:39:19 10       ARGON2     bob
  carol            10006   -                              -                         0        none       carol
  ```

  - `ROLE` is the role that counts on the devices and over SSH. When a user is in more than one role, the others follow in parentheses. `-` means no role (groups that are not roles do not count).
  - `LOCKED` is `until` and the time the lock ends by itself, `yes` for a lock that only `unlock` ends, or `-`.
  - `FAILURES` counts the failed logins that still count toward the lock.
  - `PASSWORD` is the scheme of the stored hash (the hash itself is not shown):
    - `ARGON2`: the current one.
    - `SSHA`: a hash from before Koitohan used Argon2. It changes with the next new password (see [Password hashes](#password-hashes)).
    - `none`: the user has no password and cannot log in anywhere. This happens when `add` stopped halfway, or for a user added by hand. Set one with `passwd`, or delete the user.

In the LDAP directory, users live under `ou=People`, and roles are `groupOfUniqueNames` entries under `ou=Roles`. A user belongs to a role when the role's `uniqueMember` holds the user's DN.

`delete`, `role`, `passwd`, `unlock` and `list` also work on users who were added without the script. To let such a user log in over SSH:

- Give the user `posixAccount`.
- Give a `uidNumber` from 10000 to 59999 that no other user has and that was never used before.
- Set `gidNumber` to 10000.

The first `add` starts the numbers after the highest one in use at that time.

An example that adds it to an existing user:

```sh
docker compose exec -T openldap ldapmodify -Q -Y EXTERNAL -H ldapi:/// <<'EOF'
dn: uid=alice,ou=People,dc=example,dc=com
changetype: modify
add: objectClass
objectClass: posixAccount
-
add: uidNumber
uidNumber: 10000
-
add: gidNumber
gidNumber: 10000
-
add: homeDirectory
homeDirectory: /home/alice
-
add: loginShell
loginShell: /bin/sh
EOF
```

## Password policy

The rules for passwords are enforced in two places.

| Place                                | What it enforces                                                    |
| ------------------------------------ | ------------------------------------------------------------------- |
| `passwd` and `bin/manage_users.sh`   | Minimum lengths by character classes (`PASSWDQC_MIN`, see [Password rules](ssh.md#password-rules)) |
| OpenLDAP (the ppolicy overlay)       | A minimum length (`PPOLICY_MIN_LENGTH`) and the lock                |

OpenLDAP refuses a password that is written as a hash, as it cannot check its length. Set the passwords of the users with `bin/manage_users.sh` or `passwd`.

A user who keeps failing to log in is locked for a while. With the values in `.env.sample`, 10 failures (`PPOLICY_MAX_FAILURE`) within 5 minutes (`PPOLICY_FAILURE_WINDOW`) lock the user for 5 minutes (`PPOLICY_LOCKOUT_DURATION`).

- Logins on the network devices and logins over SSH share one count of failures. A successful login sets it back to 0.
- While a user is locked, the right password is rejected too. The reply is the same as for a wrong password, so it does not tell that the user is locked.
- A lock ends by itself when its time is over. To lift it at once, use `bin/manage_users.sh unlock <user>`.
- FreeRADIUS and OpenSSH bind with their certificates, not with a password (see [Identities of FreeRADIUS and OpenSSH](#identities-of-freeradius-and-openssh)), so no lock stops them.

After you change a `PPOLICY_*` value, generate the LDIF files again and apply the policy to the running OpenLDAP. The data in the LDAP directory stays.

```sh
make ldap_dir
docker compose exec -T openldap ldapmodify -c -Q -Y EXTERNAL -H ldapi:/// < openldap/ldif/400-PPolicy.ldif
```

It reports `Already exists` for the entries that are already there, which is fine. Only the values are replaced.

### Password hashes

OpenLDAP stores the passwords as Argon2id hashes (`{ARGON2}`), so that a hash that leaks, from a backup archive for example, is hard to turn back into the password. There is nothing to set. The OpenLDAP container sets this scheme again on every start.

Koitohan used to store them as salted SHA-1 (`{SSHA}`). Switch an LDAP directory that was made back then as follows. The data in the LDAP directory stays.

```sh
docker compose build openldap
make up
```

The OpenLDAP container is recreated, and no login gets through until it is up again.

- The hashes that are already there stay as they are, and keep working for logins. A hash becomes Argon2id the next time its password is changed (with `passwd` or `bin/manage_users.sh passwd`).
- To list the entries that still have an old hash:

  ```sh
  docker compose exec -T openldap slapcat -n 1 -o ldif-wrap=no | awk '/^dn: /{dn=$0} /^userPassword:: e1NTSEF9/{print dn}'
  ```

- After the switch, the LDAP directory does not start with an earlier image, which lacks the Argon2 module. The same goes for a backup that was taken after the switch.

## Identities of FreeRADIUS and OpenSSH

FreeRADIUS and the OpenSSH container bind to OpenLDAP with their client certificates alone. There is no account and no password for them. OpenLDAP maps the subject of each certificate to an identity, which may read the LDAP directory except the passwords.

| Certificate                | Subject                                       | Identity                    |
| -------------------------- | --------------------------------------------- | --------------------------- |
| `CA/freeradius_client.crt` | `CN=freeradius, OU=<host name>, O=koitohan`   | `cn=freeradius,cn=koitohan` |
| `CA/openssh_client.crt`    | `CN=openssh, OU=<host name>, O=koitohan`      | `cn=openssh,cn=koitohan`    |

- `make` (`make certs`) makes the certificates. `OU` is the short host name of the Docker host. It only tells in the logs of OpenLDAP which host a connection comes from.
- The OpenLDAP container writes the mapping and the access control again on every start. A change made in the LDAP directory goes back on the next start.
- A certificate cannot be revoked alone. If a private key in `CA/` leaks, make all the certificates again with `make certs`, then run `make down && make up`.

## OpenLDAP administrators

OpenLDAP has two administrators: the one of the data (`cn=admin,<suffix>`) and the one of the configuration (`cn=admin,cn=config`). Neither is subject to the access control or to the password policy. Neither has a password, so nobody can log in as them over the network.

Work as an administrator on the Docker host, through `ldapi:///` inside the container, which makes you an administrator without a password (`docker compose exec openldap ldapsearch -Q -Y EXTERNAL -H ldapi:/// ...`). The scripts of this stack do the same.

The OpenLDAP container removes the passwords of the administrators on every start, also one that you set in the LDAP directory. Earlier versions of Koitohan kept these passwords in `secrets/`. The files there are no longer used, and you can delete them.

## Changing the seed of the LDAP directory

OpenLDAP loads the generated LDIF files only on its first start with an empty database. To apply changes to `.env` or the LDIF files afterwards, you have to delete `openldap/data/` and `openldap/config/` and start again. This deletes every user and role in the LDAP directory. A change of `PPOLICY_*` is the exception and needs no deletion (see [Password policy](#password-policy)).

OpenLDAP does not start when it fails to load an LDIF file. Look at `docker compose logs openldap` for the cause, correct the LDIF file and start again.
