# <img src="docs/images/koitohan.svg" alt="Koitohan icon" width="48" align="absmiddle"> Koitohan

A little and kawaii network backend server.

[日本語](README.ja.md)

Koitohan is a Docker Compose stack that gives network devices a login backend, a log collector and a file server. It is built for a Raspberry Pi 5 and small or lab networks.

- **OpenLDAP** holds the users and their roles.
- **FreeRADIUS** authenticates device logins against LDAP and returns the privilege attributes each vendor expects.
- **syslog-ng** collects syslog from the devices, one directory per host.
- **tftpd-hpa** distributes firmware to the devices and receives backups of their configurations.
- **OpenSSH** gives the users a shell to work in. They use it to read and fetch logs, to put and get the TFTP files, and to change their passwords.
- **chrony** serves the clock of the Docker host to the devices over NTP. It is optional.

You manage users and roles (`admin`, `operator`, `readonly`) in one place. Koitohan translates a role into what each device understands, such as `shell:priv-lvl=15` for Cisco or `Aruba-Priv-Admin-User = 15` for ArubaOS-CX.

For availability, two hosts can run as a redundant pair (see [Redundant pair](docs/pair.md)). It has been tried on two Raspberry Pi on one LAN, and on two machines of different architectures, a Raspberry Pi and a PC.

## About the name

*Koitohan* (こいとはん) is a word from the speech of Osaka. In Osaka merchant families, a daughter of the house is called *itohan*. The word is said to come from *itoshii* ("dear") or *itokenai* ("young and innocent"), and it means a daughter her parents cherish. When a family has two or more daughters, the youngest is *ko-itohan*, the "little itohan".

Full-featured management servers for large networks already exist. Koitohan does not aim to be one of those fat servers. It aims to be small enough to run on a Raspberry Pi, to offer management functions a little better than the bare minimum, and still to take availability into account. It is a small and dear server, so it is named Koitohan.

## Status

Koitohan aims to be fit for production use. The services authenticate each other with certificates, and there is no password to set. Requests from the devices are limited by their source network, and two hosts can run as a pair. What it lacks is a track record in real operation, which it is now building.

| Function                         | Component                                       | Status    |
| -------------------------------- | ----------------------------------------------- | --------- |
| LDAP directory                   | OpenLDAP 2.6 (built here from Alpine)           | Working   |
| Authentication and authorization | FreeRADIUS 4.x (`cayenneryo/freeradius-server`) | Working   |
| Log collection                   | syslog-ng (`linuxserver/syslog-ng`)             | Working   |
| File distribution                | tftpd-hpa (built here from Alpine)              | Working   |
| Workspace for the users          | OpenSSH (built here from Alpine)                | Working   |
| Time (NTP), optional             | chrony (built here from Alpine)                 | Working   |
| Log rotation                     | logrotate on the Docker host                    | Working   |
| Redundant pair (two hosts)       | OpenLDAP replication                            | Working   |
| DHCP and DNS                     | Kea, BIND9                                      | Undecided |

FreeRADIUS 4.x is a development version. Koitohan uses it ahead of its official release. The image is built from the development branch in [freeradius-server-image](https://github.com/jolly-jive/freeradius-server-image). Koitohan builds its own image on one build of it, pinned in `freeradius/build/Dockerfile`, and adds the packet filter that limits the sources of the requests.

## Requirements

- Docker with the Compose plugin. Docker Engine (`docker-ce`) from the [Docker repository](https://docs.docker.com/engine/install/debian/) is recommended: it keeps the versions of two hosts in step easily, and its containerd has no `LimitNOFILE=infinity`, unlike the `containerd` 1.7 of Debian 13.
- GNU Make 4.3 or later
- `openssl`
- `ssh-keygen`. `make test` also uses `ssh` from OpenSSH 8.4 or later and a `curl` that supports TFTP.
- `logrotate`, which rotates the logs
- The clock of the Docker host kept in sync with NTP (`systemd-timesyncd` does this by default on Raspberry Pi OS). The containers use the host clock, and so do the times in the logs.

Versions up to 1.0.0 also needed `slappasswd`, which Debian and Raspberry Pi OS ship in the `slapd` package. That package also runs an LDAP server on the Docker host, listening on port 389. Koitohan does not use it. If you installed the package for Koitohan, stop the server with `sudo systemctl disable --now slapd`, or remove the package with `sudo apt purge slapd`. `make host_check` warns while the server runs.

## Quick start

```sh
git clone https://github.com/jolly-jive/Koitohan.git koitohan
cd koitohan

cp .env.sample .env    # then edit .env
make                   # generate certificates, LDIF files, the FreeRADIUS LDAP config, the sshd host keys and the logrotate config
$EDITOR freeradius/config/clients.conf
sudo chown -R 101:101 freeradius/log
sudo chown 1000:10001 tftpd-hpa/tftpboot/firmware
sudo chmod 2770 tftpd-hpa/tftpboot/firmware
sudo install -m 644 -o root -g root logrotate/koitohan /etc/logrotate.d/koitohan
```

Then make an image file for `configs/` and another for `incoming/`, where TFTP uploads go, and mount them. This example makes images of 256 MB.

```sh
sudo fallocate -l 256M tftpd-hpa/configs.img
sudo mkfs.ext4 -m 0 tftpd-hpa/configs.img
sudo mkdir -p tftpd-hpa/tftpboot/configs
echo "$PWD/tftpd-hpa/configs.img $PWD/tftpd-hpa/tftpboot/configs ext4 loop,noatime,nodev,nosuid,noexec 0 2" | sudo tee -a /etc/fstab
sudo fallocate -l 256M tftpd-hpa/incoming.img
sudo mkfs.ext4 -m 0 tftpd-hpa/incoming.img
sudo mkdir -p tftpd-hpa/tftpboot/incoming
echo "$PWD/tftpd-hpa/incoming.img $PWD/tftpd-hpa/tftpboot/incoming ext4 loop,noatime,nodev,nosuid,noexec 0 2" | sudo tee -a /etc/fstab
sudo systemctl daemon-reload
sudo mount "$PWD/tftpd-hpa/tftpboot/configs"
sudo mount "$PWD/tftpd-hpa/tftpboot/incoming"
sudo chown 1000:10001 tftpd-hpa/tftpboot/configs tftpd-hpa/tftpboot/incoming
sudo chmod 2770 tftpd-hpa/tftpboot/configs tftpd-hpa/tftpboot/incoming
```

Check, and start the stack:

```sh
make host_check        # check the steps above
make up
```

On a Raspberry Pi with an NVMe or a USB SSD, the data can go on it. Then follow [On a new host](docs/storage.md#on-a-new-host) in place of this quick start: it goes from installing the OS to starting the stack.

There are no passwords to set. FreeRADIUS and OpenSSH bind to OpenLDAP with their client certificates (see [Identities of FreeRADIUS and OpenSSH](docs/configuration.md#identities-of-freeradius-and-openssh)), and the administrators of OpenLDAP work inside its container, without a password (see [OpenLDAP administrators](docs/configuration.md#openldap-administrators)).

`make` creates `freeradius/config/clients.conf` from `clients.conf.sample`. Replace the sample clients with your own devices before you run `make up`.

FreeRADIUS runs as uid 101 and writes its logs to `freeradius/log/`. Without the `chown`, it cannot record a login there and rejects every request.

The `install` hands the configuration of the log rotation to logrotate on the Docker host (see [Rotation](docs/logs.md#rotation)).

The `chown` and `chmod` on `firmware/`, `configs/` and `incoming/` open the directories to the users with the role `admin`, and to no other user who logs in over SSH (see the [user guide](docs/user-guide.md#handing-out-firmware-and-taking-out-configurations-admin-only)).

TFTP has no authentication, and anyone who reaches 69/udp can upload to `configs/` and `incoming/`. The image files bound what the uploads can use, so that they do not fill the disk of the host (see [Limit the space uploads can use](docs/tftp.md#limit-the-space-uploads-can-use-strongly-recommended)). Run the `chown` and `chmod` of `configs/` and `incoming/` after the `mount`: the directories under the images stay owned by root, and uploads fail, instead of landing on the disk of the host, while an image is not mounted.

`make host_check` checks the state of the Docker host that `make` does not make. It runs without `sudo` and changes nothing. It looks at:

- the steps above done with `sudo`
- the filesystems of `configs/` and `incoming/` of [TFTP](docs/tftp.md), and what is under `tftpboot/`
- the clients of `clients.conf`, against `DEVICE_NETWORKS`, and whether one still has the shared secret of the sample (while FreeRADIUS runs)
- the data disk and the order of its mounts (see [Data on the NVMe](docs/storage.md))
- the memory controller that [SSH](docs/ssh.md) needs
- the sync of the clock
- an LDAP server left by the `slapd` package (see above)

It prints `OK`, `NG`, `WARN` or `SKIP` for each item, with what to do for an `NG` or a `WARN`. It fails when there is an `NG`. A `WARN` is a recommended step that was left out. Run it again whenever you have changed the host or regenerated the logrotate config.

Use `make up` instead of calling `docker compose up` directly on a fresh checkout. It makes sure the generated files exist before Docker mounts them.

Once it is up, check with `bin/check_services.sh` that each service works. A service of Koitohan that stops is easy to miss, so we strongly recommend running it from cron (see [Checking the services](docs/monitoring.md)).

## Ports

| Port             | Service               |
| ---------------- | --------------------- |
| 2222/tcp         | SSH (the number is `OPENSSH_PORT`) |
| 1812/udp         | RADIUS authentication |
| 514/udp, 514/tcp | syslog                |
| 69/udp           | TFTP                  |
| 636/tcp          | LDAPS (from outside the host, only from `OPENLDAP_ALLOWED_NETWORKS`: nothing by default) |
| 123/udp          | NTP (only with `COMPOSE_PROFILES='ntp'`) |

Every port is published on IPv4 only. IPv6 is not supported.

RADIUS accounting (1813/udp) is not provided. The logins are recorded in the detail logs of FreeRADIUS, and the logouts and the operations in the syslog of the devices.

## Commands

```sh
make                    # private_dirs + certs + ldap_dir + freeradius_conf + device_networks + syslog_owner + ssh_hostkeys + logrotate_conf
make private_dirs       # close the directories of keys (CA/, openssh/hostkeys/) to everyone but their owner
make certs              # private CA, server and client certificates
make ldap_dir           # LDIF files for OUs, roles and the password policy
make freeradius_conf    # FreeRADIUS LDAP module config and clients.conf
make device_networks    # the device networks, in the config of syslog-ng
make syslog_owner       # the user syslog-ng runs as: the owner of syslog-ng/log
make ssh_hostkeys       # sshd host keys (kept if they already exist)
make logrotate_conf     # config for logrotate on the Docker host
make host_check         # check the state of the Docker host that make does not make
make test               # smoke test
make up                 # start the stack
make down               # stop the stack
make clean              # delete generated certificates, LDIF files and config
bin/manage_users.sh     # add, delete and list users, change a role, set a new password, unlock
bin/backup.sh           # take a backup of the running stack
bin/restore_ldap.sh     # load the LDAP directory of a backup into an empty OpenLDAP
bin/bootstrap.sh        # after a new SD card or NVMe, put back what is missing from a backup
bin/check_services.sh   # check that each service of the running stack works
```

Check the FreeRADIUS configuration without starting the stack:

```sh
docker compose run --rm --no-deps freeradius radiusd -XC
```

Check authentication and authorization end to end:

```sh
make test
```

`make test` starts every container as a separate project (`koitohan-test`) and checks the following.

- RADIUS
  - Authentication as test users added with `bin/manage_users.sh`, and the reply attributes for every combination of device type and role.
  - FreeRADIUS makes a detail log again after the rotation has moved it away.
- The sources: for RADIUS, syslog, TFTP and NTP, traffic from the networks in `DEVICE_NETWORKS` arrives, and traffic from elsewhere does not.
- TFTP: a transfer is recorded in the file.
- NTP: the server answers that it is not synchronized once the host clock goes out of sync.
- SSH, as a user of each role: the permissions on the directories, the reading of a compressed log, a password change.
- OpenLDAP
  - Each operation of `bin/manage_users.sh`.
  - The password policy: the minimum length, the lock and the unlock.
  - FreeRADIUS and OpenSSH bind with their certificates, and the OpenLDAP administrators have no password.
  - The container comes up again after a restart.
- `bin/check_services.sh` reports nothing wrong while all is well, and reports a wrong owner of `configs/`, a stopped syslog-ng and an NTP server that stopped serving.
- Backup and restore: a backup with `bin/backup.sh`, OpenLDAP made again with empty data, the backup put back with `bin/bootstrap.sh` (which calls `bin/restore_ldap.sh`), and the users back.
- [Redundant pair](docs/pair.md), with a second OpenLDAP as the other host: the replication both ways, a restore of the pair, and the warning of `bin/check_services.sh` when the two hosts differ.

It publishes no ports, keeps no data and generates certificates of its own (`tests/generated/`), so it does not affect a running stack. Run `make` beforehand. To look into a failed check, keep the test stack up with `KEEP=1 tests/smoke.sh`.

The OpenLDAP, FreeRADIUS, tftpd-hpa, OpenSSH and chrony images are built automatically by the first `make up`. After you change `openldap/build/`, `freeradius/build/`, `tftpd-hpa/build/`, `openssh/build/` or `chrony/build/`, rebuild them before you start the stack.

```sh
docker compose build openldap freeradius tftpd-hpa openssh chrony
make up
```

`make clean` keeps the sshd host keys (`openssh/hostkeys/`). A new host key makes the client of every user show a warning.

Follow the logs of a service:

```sh
docker compose logs -f freeradius
```

## Known limitations

- Changes to users and roles made without `bin/manage_users.sh` take up to a minute to reach SSH logins (the OpenSSH container reads them again every 60 seconds). Run `docker compose exec openssh koitohan-update-users` to apply them at once.
- When a user who logs in over SSH changes their password with `passwd`, it checks the length required for the kinds of characters (`PASSWDQC_MIN`). OpenLDAP itself checks only the length (`PPOLICY_MIN_LENGTH`). There may be a way to change the password from inside the OpenSSH container without `passwd`. A password changed that way does not have to meet the condition on the kinds of characters, only the one on the length. The check of `passwd` is there to keep users from setting a weak password by mistake.
- Anyone who can reach the login prompt of a network device or the SSH port can lock a user whose name they know, by sending wrong passwords. A lock ends by itself when its time is over (see [Password policy](docs/configuration.md#password-policy)).
- By default, a user logged in over SSH reaches nothing but OpenLDAP from the OpenSSH container. Names are still looked up through the DNS of Docker, outside names as well. With `OPENSSH_EGRESS='any'` the user can connect to the Docker host and to outside networks (see [Connections out of the container](docs/ssh.md#connections-out-of-the-container)).

## Security notes

These files contain private keys, shared secrets or password hashes. Git ignores all of them. Keep them out of backups and copies that others can read. The archive that `bin/backup.sh` writes holds most of them, unencrypted (see [Backup and restore](docs/backup.md#keep-the-archive-safe)).

- `CA/`
- `freeradius/config/clients.conf`
- `openldap/data/` (the LDAP directory, with the password hashes of the users)
- `openssh/hostkeys/`
- `tftpd-hpa/tftpboot/configs/` and `tftpd-hpa/tftpboot/incoming/` (device configurations, which can contain password hashes and shared secrets)

`make` and `make up` close `CA/` and `openssh/hostkeys/` to everyone but their owner (0700). `CA/freeradius_client.key` has the mode 0644, because FreeRADIUS reads it as uid 101 inside the container. The mode of the directory is what keeps it from the other users of the Docker host, so do not loosen it.

The private key of the CA is deleted once the certificates are issued. `make certs` makes a new CA every time, so the key is not needed again.

The device logs under `syslog-ng/log/Hosts/` are readable by every user on the Docker host, so that the users who log in over SSH can read them.

RADIUS logins use PAP, so the shared secret of each client is what protects the user's password on the wire. Use a long random secret for each device.

TFTP has neither authentication nor encryption. Anyone who can reach 69/udp and knows a file name can download files from `firmware/` and `configs/`, and can overwrite files in `configs/` and `incoming/`. That includes the configurations you have backed up to `configs/`. Have the devices back up to `incoming/`, which TFTP does not let anyone download from, with the time in the file names (see [TFTP](docs/tftp.md#incoming-uploads-only)). Publish 69/udp only to a trusted management network.

## Documentation

For the users, who log in to the devices:

- [User guide](docs/user-guide.md): what Koitohan does for them, roles, reading the logs, firmware and configurations, passwords

For the Koitohan administrators:

- [Configuration](docs/configuration.md): `.env`, device networks, serving the time, RADIUS clients, users and roles, passwords
- [TFTP](docs/tftp.md): handing out firmware and passing configurations, limits on uploads
- [The OpenSSH container](docs/ssh.md): what the container for the users is for, password rules, sources
- [Logs](docs/logs.md): where the logs are and how they rotate
- [Backup and restore](docs/backup.md): what a backup holds, running it every day, restoring onto a new host
- [Checking the services](docs/monitoring.md): checking that the services work, and doing it on a schedule (recommended)
- [Redundant pair](docs/pair.md): two hosts that share the LDAP directory, setting them up, rules, when they differ
- [Data on the NVMe](docs/storage.md): the data on the NVMe and the system on the SD card, moving a running Koitohan
- [Device configuration examples](docs/devices/README.md): settings on the network devices, sent by contributors
- [Basic design](docs/basic-design.md) (Japanese)

## Contributing

Configuration examples for network devices are especially welcome. See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

Copyright 2026 Cayenne Ryo

Licensed under the [Apache License 2.0](LICENSE). See also [NOTICE](NOTICE).

## Ice cream

If Koitohan saves you some trouble, buy me an ice cream. 🍦

*This is a request, not a license term. Koitohan is under Apache-2.0, with no extra conditions.*
