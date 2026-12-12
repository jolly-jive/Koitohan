# Logs

[日本語](logs.ja.md)

| Path                                    | Content                                | For the users (SSH)             |
| --------------------------------------- | -------------------------------------- | ------------------------------- |
| `syslog-ng/log/Hosts/<address>/<address>.log` | Syslog from each device          | `/logs/Hosts/<address>/<address>.log` |
| `syslog-ng/log/debug.log`               | Every raw message, for troubleshooting | not visible                     |
| `freeradius/log/`                       | FreeRADIUS authentication logs         | not visible                     |
| `tftpd-hpa/log/tftpd.log`               | TFTP transfers                         | not visible                     |

The users cannot log in to the Docker host, so they read the syslog of the devices by logging in to the OpenSSH container over SSH. How is in the [user guide](user-guide.md#reading-the-logs). The Koitohan administrators read the other logs on the Docker host.

The syslog of the devices goes to one file for each source address. A line looks like this.

```
2026-11-15T09:24:30+09:00 core-switch %SYS-5-CONFIG_I: Configured from console by admin
```

- The time at the head of the line is the time when Koitohan received the message. The time that the device put in the message is not used.
- The host name that follows is the one that the device gave (or its address, if the device gives none).
- The name of the file and the time do not come from what the device says, because syslog has no authentication: anyone in the device networks can send a log under the name of another device and under any time. The host name in the line is what the sender wrote, so the name of the file is the one to trust.
- If a device has more than one source address, fix the interface that it sends its logs from in the configuration of the device. Otherwise its logs are split over several files.
- The logs of the devices that arrive through address translation (NAT) go to the one file of the translated address.

The files under `freeradius/log/` belong to uid 101. Read them with `sudo`.

SSH logins are not logged to a file. See them with `docker compose logs openssh`.

What syslog-ng says about itself, such as an error in writing a log, is not in these files either. When the logs of a device stop arriving, look at `docker compose logs syslog-ng`. A file that syslog-ng cannot write shows like this.

```
[2026-12-11T08:12:30.127098] Error opening file for writing; filename='/var/log/Hosts/192.0.2.1/192.0.2.1.log', error='Permission denied (13)'
```

Earlier versions kept these messages in `syslog-ng/config/log/`, which nothing writes now. Remove it once you no longer need what is in it: `rm -r syslog-ng/config/log`.

## Rotation

logrotate on the Docker host rotates the files in the table above once a day. `make` generates its configuration as `logrotate/koitohan`. Put it where logrotate reads it.

```sh
make logrotate_conf
sudo install -m 644 -o root -g root logrotate/koitohan /etc/logrotate.d/koitohan
```

`make host_check` checks that the installed file is owned by root, that the group and the others cannot write it (logrotate skips such a file), and that it is the same as `logrotate/koitohan`.

| File                                               | Name after the rotation               | Days kept |
| -------------------------------------------------- | ------------------------------------- | --------- |
| `syslog-ng/log/Hosts/<address>/<address>.log`      | `<address>.log-2026-10-10.gz`         | 1096 (three years) |
| `syslog-ng/log/debug.log`                          | `debug.log-2026-10-10.gz`             | 7         |
| `freeradius/log/radius.log`                        | `radius.log-2026-10-10.gz`            | 1096      |
| `freeradius/log/radacct/<client>/auth-detail`, `reply-detail` | `auth-detail-2026-10-10.gz`, `reply-detail-2026-10-10.gz` | 1096 |
| `tftpd-hpa/log/tftpd.log`                          | `tftpd.log-2026-10-10.gz`             | 1096      |

- The date in the name is the date of the content. The rotation happens when logrotate runs after the date has changed.
- The file of the day before stays uncompressed for one more day (`<address>.log-2026-10-10`).
- A day without a single line leaves no file.
- logrotate only takes note of a file it sees for the first time, and starts rotating it the day after.
- The generated configuration contains the absolute path of the repository and the name of the syslog-ng container (`SYSLOG_CONTAINER_NAME` in `.env`). Run the two lines above again after you move the repository or change the container name.
- To keep the files for another number of days, change the values at the top of `scripts/generate_logrotate.sh`, then run the same two lines.
- To try the configuration, use `sudo logrotate -d /etc/logrotate.d/koitohan`. It changes nothing, and shows the files and what it would do with them.

## Standard output of the containers

The logs you read with `docker compose logs` (SSH logins, OpenLDAP, TFTP transfers, the messages of syslog-ng itself) are kept by the logging driver of Docker. Of these, only the TFTP transfers are kept in a file as well. `compose.yaml` names no driver and follows the configuration of the Docker host.

The default driver of Docker (`json-file`) keeps logs without limit unless you set one. Choose a driver with a limit in `/etc/docker/daemon.json`. For example, this sends the logs to the journal of systemd.

```json
{
  "log-driver": "journald"
}
```

Other choices are `local`, which rotates by default, and `json-file` with `max-size` and `max-file`. The change applies to the containers created after Docker has restarted.

Raspberry Pi OS keeps the journal in memory (`Storage=volatile`, to spare the SD card), so with `journald` the logs of the containers are lost when the host restarts. To keep them, see [Keep the journal](storage.md#keep-the-journal) in Data on the NVMe. On the SD card, that adds writes to it.
