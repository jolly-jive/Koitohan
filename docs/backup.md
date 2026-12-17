# Backup and restore

[日本語](backup.ja.md)

`bin/backup.sh` puts what Koitohan cannot make again into one archive: the settings, the keys and the LDAP directory of OpenLDAP. With the archive and the repository, you can rebuild Koitohan on a new host, for example after the storage of the Raspberry Pi has failed.

## What a backup holds

| In the archive                       | What it is                                                                                |
| ------------------------------------ | ----------------------------------------------------------------------------------------- |
| `.env`                               | The settings                                                                              |
| `freeradius/config/clients.conf`     | The RADIUS clients and their shared secrets                                               |
| `openssh/hostkeys/`                  | The host keys of the OpenSSH container                                                    |
| `ldap/config.ldif`, `ldap/data.ldif` | The configuration and the contents of the LDAP directory (users, roles, passwords, locks) |
| `koitohan-backup.txt`                | When and on which host the backup was taken, and the commit of the repository             |

These are left out:

- **The logs** (`syslog-ng/log/`, `freeradius/log/`, `tftpd-hpa/log/`). Koitohan is meant to run as a redundant pair, and the devices send their logs to both servers. The logs of a lost server are on the other one.
- **`tftpd-hpa/tftpboot/firmware/`**. Firmware can be downloaded again from the vendors.
- **`tftpd-hpa/tftpboot/configs/`**. It is where the devices and Koitohan pass configurations to each other, not where they are kept, and anyone who can reach TFTP can read it ([TFTP](tftp.md)). Keep the configurations you need somewhere else. Nor does it take `incoming/`, where the devices hand in what TFTP does not give back: keeping that history is not something Koitohan promises, the same as the logs. As a result, the archive holds no configuration of a device, nor the secrets in them.
- **What `make` makes again**: the certificates in `CA/`, the LDIF files, the FreeRADIUS LDAP config, the device networks of syslog-ng and the logrotate config. The certificates are used only between the containers of the stack, so a new CA affects nothing outside.
- **The steps done with `sudo`** on the Docker host, such as the image files of `configs/` and `incoming/` and `/etc/fstab`. Do them again on a new host.

## Taking a backup

Run `bin/backup.sh` on the Docker host while the stack is running. Give it the directory to write to. Without one, it writes to `/var/backups/koitohan`, which is where `bin/bootstrap.sh` looks after a new SD card (see [Replacing the SD card or the NVMe](#replacing-the-sd-card-or-the-nvme)).

`bin/backup.sh` does not make the directory. When it is missing, the disk meant to be there is often not mounted, and making it would put the backups on the SD card without a word. Make it once, for you alone. If you put the data on the NVMe ([Putting the data on the NVMe](storage.md)), its steps have made it already.

```sh
sudo install -d -m 700 -o "$USER" -g "$USER" /var/backups/koitohan   # once
bin/backup.sh /var/backups/koitohan
```

It writes `koitohan-<host>-<date>-<time>.tar.gz` with the mode 0600. The stack keeps running: the LDAP directory is dumped with `slapcat`, which reads a consistent state while OpenLDAP runs.

With `-k`, it deletes the older archives of the same host in that directory once the new one is written, and keeps the given number of them.

```sh
bin/backup.sh -k 14 /var/backups/koitohan
```

### Keep the archive safe

The archive is not encrypted. It holds the shared secrets of the devices, the host keys and the password hashes of the users, all as they are. Anyone who has it can pose as Koitohan to the devices and to the users.

- Keep it where only the Koitohan administrators can read it. Keep the mode 0600 when you copy it.
- Copy it over an encrypted channel, such as `scp` or `rsync` over SSH.
- Keep a copy off the Docker host. A backup on the same storage is lost with it.

### Running it every day

Add a line to the crontab of a Koitohan administrator who can run `docker` (`crontab -e`). Replace `/path/to/koitohan` with the directory of the repository. This example takes a backup at 3:30 every day, keeps 14 of them, and sends the output to the journal of the host. Make the directory first ([Taking a backup](#taking-a-backup)).

```
30 3 * * * /path/to/koitohan/bin/backup.sh -k 14 /var/backups/koitohan 2>&1 | logger -t koitohan-backup
```

Check the result with `journalctl -t koitohan-backup`. A successful run prints `wrote <archive>`.

To copy the archives to another host at 3:45, add a line like this. The SSH key it uses must work without a passphrase, so limit what it can do on the other host.

```
45 3 * * * rsync -a /var/backups/koitohan/ backup-host:koitohan/ 2>&1 | logger -t koitohan-backup
```

## Restoring onto a new host

Run these in the directory of the repository, as the user who will run the stack. `<archive>` is the path of the backup.

1. Clone the repository and check out the commit written in the archive. A newer commit may set up the LDAP directory differently from the one in the backup.

   ```sh
   git clone https://github.com/jolly-jive/Koitohan.git koitohan
   cd koitohan
   tar -x -O -z -f <archive> koitohan-backup.txt
   git checkout <commit>
   ```

2. Take the settings and the host keys out of the archive, then run `make`. `make` keeps the host keys it finds, and makes new certificates.

   ```sh
   tar -x -z -f <archive> .env freeradius/config/clients.conf openssh/hostkeys
   make
   ```

3. Do the steps with `sudo` from the [quick start](../README.md#quick-start) and from [TFTP](tftp.md#limit-the-space-uploads-can-use-strongly-recommended), and check them.

   ```sh
   make host_check
   ```

4. Load the LDAP directory, then start the stack. `bin/restore_ldap.sh` makes the OpenLDAP container without starting it, loads the LDAP directory into its empty data, and marks it so that OpenLDAP does not seed it again.

   ```sh
   bin/restore_ldap.sh <archive>
   make up
   ```

5. Check that a device can log in over RADIUS and that a user can log in over SSH. The host keys are the same as before, so the clients of the users show no warning.

If you checked out an older commit in step 1, go back to the branch you follow with `git switch main`, and apply the changes since then as you would on a running Koitohan.

## Replacing the SD card or the NVMe

With the data on the NVMe ([Data on the NVMe](storage.md)), a new SD card loses the settings, and a new NVMe loses the LDAP directory. `bin/bootstrap.sh` puts back from a backup what is missing, and leaves alone what is there. It tells the state from whether `.env` is there and whether the LDAP directory is there:

|                     | LDAP directory there                           | LDAP directory empty                                                   |
| ------------------- | ---------------------------------------------- | ---------------------------------------------------------------------- |
| **`.env` there**    | 1: nothing to do                               | 2: a new NVMe. It puts back the LDAP directory                         |
| **no `.env`**       | 3: a new SD card. It puts back the settings    | 4: a new host, or both replaced. The settings, then the LDAP directory |

- The settings are `.env`, `freeradius/config/clients.conf` and `openssh/hostkeys/`.
- In 3, it takes the newest archive in `/var/backups/koitohan`, which is on the NVMe and still there. This is why the daily backup should write there ([Running it every day](#running-it-every-day)). A change to the settings after the last backup is lost. The LDAP directory on the NVMe is newer than any backup, so it is left alone.
- In 2 and 4, the archives on the NVMe are gone as well. Copy one from off the host into `/var/backups/koitohan/bootstrap/`, as the only file there. Putting it there is what says that it may be restored.
- It shows what it found and what it will do, and changes nothing until you type `yes`. A setting that differs from the archive is put back only if you answer `y` for it, and the file it replaces is kept as `<name>.bootstrap-<date>-<time>`. Look at the hints it gives: a `clients.conf` the same as the sample, or host keys made after the backup, come from running `make` first.
- It stops when a filesystem of `/etc/fstab` is not mounted, or when the host has an LVM volume and `openldap/data` is not a mount point. The LDAP directory would look empty and be put back on the SD card.
- Once the stack is up, delete the archive in `bootstrap/`, so that it is not taken for one to restore the next time.
- Give it another directory if the archives are elsewhere: `bin/bootstrap.sh <directory>`.
- It tells you when `.env` lacks a variable that `.env.sample` has, as an archive of an earlier version may. It adds nothing.
- Without the images in `/var/lib/docker` or `/var/lib/containerd` (a new NVMe, or a new host), the first `make up` downloads and builds the images again. It needs the Internet: Docker Hub (`alpine` and the base image of FreeRADIUS), `lscr.io` (syslog-ng), the package mirrors of Alpine, and `www.openwall.com` (the source of passwdqc, for OpenSSH). When one of them does not answer, `make up` stops; running it again usually goes through.

### A new SD card

This is for an SD card that has failed, or for installing the OS again. The volumes on the NVMe (the LDAP directory, the logs, the images of Docker, the firmware and the backups) are used as they are. The settings that were on the SD card (`.env`, `clients.conf` and the host keys) are put back from the newest archive on the NVMe. A change to the settings after that archive is lost.

**Do not run the commands that set up the NVMe (`pvcreate`, `vgcreate`, `lvcreate`, `mkfs`): they delete what is on it.** They do not appear in these steps.

These steps put the repository at `/srv/koitohan`. If it was at another path, read every `/srv/koitohan` as that path. The volumes are mounted at the paths of the repository.

On a host of a [pair](pair.md), make sure that files can be copied to and from the other host: on the way, the two hosts give their CAs to each other. With scp, for example, you need to be able to log in to the other host from this one over SSH. The SSH keys that were on the old SD card are not on the new one.

1. Write Raspberry Pi OS Lite (64-bit) to the new SD card with Raspberry Pi Imager. In Imager, set the user, SSH and the network.
   - Give the user the same name as before. The first user that Imager makes gets uid 1000, which owns the files on the NVMe (the logs and the backups).
   - The host name may differ from before. It only goes into the `OU` of the certificates and into the names of the backups. In a [pair](pair.md), different names on the two hosts tell them apart in the logs.

2. Once it has started, log in, bring the OS up to date, and make the settings that need a reboot:

   ```sh
   sudo apt update && sudo apt full-upgrade
   sudo sed -i '1 s/$/ cgroup_enable=memory/' /boot/firmware/cmdline.txt
   ```

   The second line turns on the memory controller of cgroup. The memory limit of the work container of [SSH](ssh.md) needs it.

   If the Raspberry Pi 5 has a battery for its RTC, turn on its charging:

   ```sh
   printf '\n[all]\ndtparam=rtc_bbat_vchg=3000000\n' | sudo tee -a /boot/firmware/config.txt
   ```

   Then reboot:

   ```sh
   sudo reboot
   ```

3. Install Docker and LVM, and stop Docker. First follow [the steps of Docker](https://docs.docker.com/engine/install/debian/) to add its apt repository and install Docker. You may run the `sudo docker run hello-world` at their end. Then go on with these:

   ```sh
   sudo apt install lvm2
   sudo usermod -aG docker "$USER"
   sudo systemctl stop docker.socket docker.service containerd.service
   sudo vgchange -ay koitohan
   sudo lvs koitohan
   ```

   Check that the last line lists the volumes as before.

   **From here to the reboot of step 8, keep Docker stopped, and do not reboot the host.** `/var/lib/docker` on the NVMe still has the containers that ran with the old SD card. When Docker starts, they start too, and Docker makes empty directories owned by root in place of the files that are not there yet (the certificates, `clients.conf`). `make` of step 6 then fails. Once the settings are back and `make` has run, the old containers start as they should.

   Log out and log in again, so that `usermod` takes effect. If you use tmux or screen, end it before you log out (for tmux, `tmux kill-server`): the shells in one that is left running stay outside the `docker` group. Once logged in again, check that this shows a line with `docker`:

   ```sh
   id -nG | grep -w docker
   ```

4. Clone the repository:

   ```sh
   sudo mkdir /srv/koitohan
   sudo chown "$USER": /srv/koitohan
   git clone https://github.com/jolly-jive/Koitohan.git /srv/koitohan
   cd /srv/koitohan
   ```

   Run the rest in this directory.

5. Mount the volumes. A new SD card and a fresh clone lack four of the mount points (`/var/backups/koitohan`, `openldap/data`, `tftpboot/configs` and `tftpboot/incoming`), so make them, owned by root.

   ```sh
   R=$PWD
   sudo mkdir -p /var/backups/koitohan openldap/data tftpd-hpa/tftpboot/configs tftpd-hpa/tftpboot/incoming

   OPTS=noatime,nodev,nosuid,noexec,nofail,x-systemd.device-timeout=10s
   sudo tee -a /etc/fstab > /dev/null <<EOF
   # Koitohan on the NVMe (docs/storage.md)
   /dev/koitohan/docker      /var/lib/docker              ext4 noatime,nofail,x-systemd.device-timeout=10s 0 2
   /dev/koitohan/containerd  /var/lib/containerd          ext4 noatime,nofail,x-systemd.device-timeout=10s 0 2
   /dev/koitohan/varlog      /var/log                     ext4 ${OPTS} 0 2
   /dev/koitohan/ldap-data   ${R}/openldap/data           ext4 ${OPTS} 0 2
   /dev/koitohan/ldap-config ${R}/openldap/config         ext4 ${OPTS} 0 2
   /dev/koitohan/syslog      ${R}/syslog-ng/log           ext4 ${OPTS} 0 2
   /dev/koitohan/radius      ${R}/freeradius/log          ext4 ${OPTS} 0 2
   /dev/koitohan/tftplog     ${R}/tftpd-hpa/log           ext4 ${OPTS} 0 2
   /dev/koitohan/configs     ${R}/tftpd-hpa/tftpboot/configs  ext4 ${OPTS} 0 2
   /dev/koitohan/incoming    ${R}/tftpd-hpa/tftpboot/incoming ext4 ${OPTS} 0 2
   /dev/koitohan/firmware    ${R}/tftpd-hpa/tftpboot/firmware ext4 ${OPTS} 0 2
   /dev/koitohan/backup      /var/backups/koitohan        ext4 ${OPTS} 0 2
   EOF

   sudo mkdir -p /etc/systemd/system/docker.service.d
   sudo tee /etc/systemd/system/docker.service.d/koitohan-mounts.conf > /dev/null <<EOF
   [Unit]
   RequiresMountsFor=/var/lib/docker /var/lib/containerd ${R}/openldap/data ${R}/openldap/config ${R}/syslog-ng/log ${R}/freeradius/log ${R}/tftpd-hpa/log ${R}/tftpd-hpa/tftpboot/firmware ${R}/tftpd-hpa/tftpboot/incoming
   EOF
   sudo mkdir -p /etc/systemd/system/containerd.service.d
   printf '[Unit]\nRequiresMountsFor=/var/lib/containerd\n' | sudo tee /etc/systemd/system/containerd.service.d/koitohan-mounts.conf > /dev/null

   sudo mkdir -p /etc/systemd/journald.conf.d
   printf '[Journal]\nStorage=persistent\n' | sudo tee /etc/systemd/journald.conf.d/50-koitohan-persistent.conf > /dev/null

   sudo systemctl daemon-reload
   sudo mount -a
   findmnt -rn -o TARGET,SOURCE | grep -c koitohan
   ```

   - The lines of `/etc/fstab` mount the volumes at boot. With `nofail`, the OS still boots when the NVMe has failed.
   - The settings in `docker.service.d` and `containerd.service.d` make Docker and containerd wait for the mounts, and not start when one is missing. This keeps the stack from running on empty directories, where OpenLDAP would make an empty LDAP directory.
   - The setting in `journald.conf.d` keeps the journal of systemd in `/var/log`, on the NVMe. Raspberry Pi OS keeps it in memory by default.
   - When the last line shows `12`, every volume is mounted.

6. Put back the settings, and make the rest with `make`:

   ```sh
   bin/bootstrap.sh
   ```

   `bin/bootstrap.sh` shows `State 3: the LDAP directory is here, the settings are not (a new SD card?).`, and that it puts back `.env`, `clients.conf` and `openssh/hostkeys` from the newest archive in `/var/backups/koitohan`.

   - With another host name, it shows `NOTE: taken on another host than this one`. That is fine.
   - When it shows `NOTE: this repository is at another commit`, move to the commit of the archive: answer `no` to stop, run `git checkout <commit of the archive>`, and run `bin/bootstrap.sh` again. `<commit of the archive>` is the one after `at commit`, on the line that starts with `taken`. The one in parentheses on the `NOTE` line is the commit the repository is at now: do not use it.
   - When it stops at old containers or at directories owned by root, Docker has started. Remove them with the commands it shows, and run it again.

   If all is well, answer `yes`. Then run:

   ```sh
   make
   ```

   `make` makes a new CA and new certificates. When it is done, put the configuration of logrotate, which turns over the logs, in place. It was on the SD card, and is gone.

   ```sh
   sudo install -m 644 -o root -g root logrotate/koitohan /etc/logrotate.d/koitohan
   ```

7. On a host of a [pair](pair.md), give the CAs to each other again before starting: `make` has made a new CA here, and the CA of the other host (`openldap/peer/ca.pem`) is not in the archive. `<other host>` is the address of the other host.

   ```sh
   scp <other host>:/srv/koitohan/CA/default-ca.pem openldap/peer/ca.pem
   scp CA/default-ca.pem <other host>:/srv/koitohan/openldap/peer/ca.pem
   openssl x509 -noout -fingerprint -sha256 -in CA/default-ca.pem
   openssl x509 -noout -fingerprint -sha256 -in openldap/peer/ca.pem
   ```

   Show the same two on the other host, and check that `CA/default-ca.pem` here is the same as `openldap/peer/ca.pem` there, and `CA/default-ca.pem` there the same as `openldap/peer/ca.pem` here.

   On a single host, skip this step.

8. Reboot. This shows that everything is mounted at boot, and that Docker waits for it before it starts.

   ```sh
   sudo reboot
   ```

9. Check, and start the stack:

   ```sh
   cd /srv/koitohan
   make host_check
   make up
   bin/check_services.sh
   ```

   - `make host_check` should show only `OK` and `SKIP`. The lines of `storage`, `docker.service` and `containerd.service` show that the data is on the NVMe, and that Docker waits for the mounts.
   - The old containers are still on the NVMe, and started with Docker at the reboot. `make up` may therefore show only `Running`. That is fine.
   - On a host of a [pair](pair.md), `bin/check_services.sh` shows `WARN pair: cannot read the other host` at this point: the other host has not read the new CA yet. Run `make down && make up` on the other host, so that it does. Then check that `bin/check_services.sh` shows `OK pair: the same ... entries as the other host` on both hosts.

10. Check that the devices can log in over RADIUS, and that their logs arrive in `syslog-ng/log/Hosts/`. When a user logs in over SSH, there is no warning: the host keys are the same as before.

    If step 6 moved to an older commit, go back to the branch you follow with `git switch main`, and bring in the later changes as for a running Koitohan.

Keep the old SD card until you are sure. Putting it back in brings back the state before.

### A new NVMe

This is for an NVMe that has failed and has been replaced with a new one. The OS and the settings on the SD card (`.env`, `clients.conf`, the host keys, the lines of `/etc/fstab` and the settings of Docker) are used as they are. The LDAP directory that was on the NVMe is put back from an archive off the host. The logs, the images of Docker, the firmware and the backups on the NVMe are lost.

- A host of a [pair](pair.md) does not take the LDAP directory from an archive: it receives everything from the other host. It needs no archive.
- The first `make up` downloads and builds the images of Docker again. It needs the Internet (the item on the images above).

These steps take the repository to be at `/srv/koitohan`. Run the commands in that directory, as the user who runs the stack.

1. Fit the new NVMe, and start the host. The volumes are not mounted, so Docker does not start: it is set up that way. Stop it to be sure:

   ```sh
   cd /srv/koitohan
   sudo systemctl stop docker.socket docker.service containerd.service
   ```

2. Make the volumes. **This deletes everything on the new NVMe.** Find the name of the new NVMe with `lsblk`, and put it in `DISK`: `/dev/nvme0n1` for an NVMe, or a name like `/dev/sda` for an SSD on USB. Do not give the SD card (`/dev/mmcblk0`).

   ```sh
   lsblk
   DISK=/dev/nvme0n1
   sudo wipefs -a "${DISK}"
   sudo pvcreate "${DISK}"
   sudo vgcreate koitohan "${DISK}"
   sudo lvcreate -L 16G  -n docker      koitohan
   sudo lvcreate -L 16G  -n containerd  koitohan
   sudo lvcreate -L 4G   -n varlog      koitohan
   sudo lvcreate -L 2G   -n ldap-data   koitohan
   sudo lvcreate -L 256M -n ldap-config koitohan
   sudo lvcreate -L 28G  -n syslog      koitohan
   sudo lvcreate -L 2G   -n radius      koitohan
   sudo lvcreate -L 1G   -n tftplog     koitohan
   sudo lvcreate -L 1G   -n configs     koitohan
   sudo lvcreate -L 1G   -n incoming    koitohan
   sudo lvcreate -L 4G   -n firmware    koitohan
   sudo lvcreate -L 2G   -n backup      koitohan
   for LV in docker containerd varlog ldap-data ldap-config syslog radius tftplog configs incoming firmware backup; do
     sudo mkfs.ext4 -q -L "${LV}" "/dev/koitohan/${LV}"
   done
   ```

   If the new NVMe has partitions, delete them before `wipefs` with `sudo wipefs -a ${DISK}p*` (`${DISK}?*` for an SSD on USB), and run `sudo blockdev --rereadpt "${DISK}"`.

3. Copy the present `/var/log` to the new volume `varlog`. While the NVMe is missing, `/var/log` is the directory on the SD card, and the host writes there. The directories that the packages made when they were installed are there too.

   ```sh
   sudo mkdir -p /mnt/koitohan
   sudo mount /dev/koitohan/varlog /mnt/koitohan \
     && sudo rmdir /mnt/koitohan/lost+found \
     && sudo rsync -aHAX --numeric-ids /var/log/ /mnt/koitohan/
   sudo umount /mnt/koitohan
   ```

4. Mount the volumes. The lines of `/etc/fstab` and the settings of Docker are still on the SD card, so mounting is all there is to do:

   ```sh
   sudo mount -a
   findmnt -rn -o TARGET,SOURCE | grep -c koitohan
   ```

   When the last line shows `12`, every volume is mounted.

5. Give the new volumes their owners and modes. This deletes the `lost+found` that `mkfs.ext4` makes, and puts back the files that git tracks (`.gitkeep`). OpenLDAP gives its directories their owner when it starts.

   ```sh
   for DIR in openldap/data openldap/config syslog-ng/log freeradius/log tftpd-hpa/log tftpd-hpa/tftpboot/configs tftpd-hpa/tftpboot/incoming tftpd-hpa/tftpboot/firmware /var/backups/koitohan; do
     sudo rmdir "${DIR}/lost+found"
   done
   sudo touch openldap/config/.gitkeep syslog-ng/log/.gitkeep freeradius/log/.gitkeep tftpd-hpa/log/.gitkeep tftpd-hpa/tftpboot/firmware/.gitkeep
   sudo chown "$USER": syslog-ng/log tftpd-hpa/log /var/backups/koitohan
   sudo chmod 700 /var/backups/koitohan
   sudo chown -R 101:101 freeradius/log
   sudo chown 1000:10001 tftpd-hpa/tftpboot/configs tftpd-hpa/tftpboot/incoming tftpd-hpa/tftpboot/firmware
   sudo chmod 2770 tftpd-hpa/tftpboot/configs tftpd-hpa/tftpboot/incoming tftpd-hpa/tftpboot/firmware
   git status --short
   ```

   When the last line shows nothing, the repository is as it was.

6. Reboot. This shows that everything is mounted at boot, and that Docker waits for it before it starts. Docker starts on empty volumes.

   ```sh
   sudo reboot
   ```

7. Put back the LDAP directory.

   - On a single host: copy one archive from off the host into `/var/backups/koitohan/bootstrap/`, as the only file there. Putting it there is what says that it may be restored.

     ```sh
     cd /srv/koitohan
     mkdir -p /var/backups/koitohan/bootstrap
     install -m 600 <archive> /var/backups/koitohan/bootstrap/
     bin/bootstrap.sh
     ```

     `bin/bootstrap.sh` shows `State 2: the settings are here, the LDAP directory is empty (a new NVMe?).`, and that it loads the LDAP directory of the archive. If all is well, answer `yes`.

   - On a host of a [pair](pair.md): use no archive. At `make up` in the next step, the host receives everything from the other host.

8. Start the stack, and check:

   ```sh
   cd /srv/koitohan
   make host_check
   make up
   bin/check_services.sh
   ```

   - `make host_check` should show only `OK` and `SKIP`.
   - The first `make up` takes a while: it downloads and builds the images again.
   - A host of a [pair](pair.md) is not ready until it has received everything from the other host. `received the data from the other host` in `docker compose logs -f openldap` shows that it has. Meanwhile, OpenSSH may restart. Then check that `bin/check_services.sh` shows `OK pair: the same ... entries as the other host` on both hosts.

9. Put the firmware back into `tftpd-hpa/tftpboot/firmware/`. It is not in the backups.

10. Delete the archive you copied into `/var/backups/koitohan/bootstrap/`, so that it is not taken for one to restore the next time you use `bin/bootstrap.sh`:

    ```sh
    rm /var/backups/koitohan/bootstrap/*
    ```

11. Check that the devices can log in over RADIUS, and that their logs arrive in `syslog-ng/log/Hosts/`.

### A new host, or both replaced

This is for when both the SD card and the NVMe are lost, or for building Koitohan again on a new Raspberry Pi. The settings (`.env`, `clients.conf` and the host keys) and the LDAP directory are put back from an archive off the host. The logs, the images of Docker and the firmware are lost.

- A host of a [pair](pair.md) does not take the LDAP directory from the archive: it receives everything from the other host. It does take the settings from the archive.
- The first `make up` downloads and builds the images of Docker again. It needs the Internet (the item on the images in the list above).

These steps put the repository at `/srv/koitohan`.

On a host of a [pair](pair.md), make sure that files can be copied to and from the other host: on the way, the two hosts give their CAs to each other. With scp, for example, you need to be able to log in to the other host from this one over SSH. The SSH keys that were on the old SD card are not on the new one.

1. Write Raspberry Pi OS Lite (64-bit) to a new SD card with Raspberry Pi Imager. In Imager, set the user, SSH and the network.
   - The host name may differ from before. It only goes into the `OU` of the certificates and into the names of the backups. In a [pair](pair.md), different names on the two hosts tell them apart in the logs.

2. Once it has started, log in, bring the OS up to date, and make the settings that need a reboot:

   ```sh
   sudo apt update && sudo apt full-upgrade
   sudo sed -i '1 s/$/ cgroup_enable=memory/' /boot/firmware/cmdline.txt
   ```

   The second line turns on the memory controller of cgroup. The memory limit of the work container of [SSH](ssh.md) needs it.

   If the Raspberry Pi 5 has a battery for its RTC, turn on its charging:

   ```sh
   printf '\n[all]\ndtparam=rtc_bbat_vchg=3000000\n' | sudo tee -a /boot/firmware/config.txt
   ```

   Then reboot:

   ```sh
   sudo reboot
   ```

3. Install Docker and LVM, and stop Docker. First follow [the steps of Docker](https://docs.docker.com/engine/install/debian/) to add its apt repository and install Docker. You may run the `sudo docker run hello-world` at their end. Then go on with these:

   ```sh
   sudo apt install lvm2
   sudo usermod -aG docker "$USER"
   sudo systemctl stop docker.socket docker.service containerd.service
   ```

   Docker is stopped because step 6 mounts volumes on the directories it uses (`/var/lib/docker` and `/var/lib/containerd`). Keep it stopped until the reboot of step 7.

   Log out and log in again, so that `usermod` takes effect. If you use tmux or screen, end it before you log out (for tmux, `tmux kill-server`): the shells in one that is left running stay outside the `docker` group. Once logged in again, check that this shows a line with `docker`:

   ```sh
   id -nG | grep -w docker
   ```

4. Make the volumes. **This deletes everything on the NVMe.** Find the name of the NVMe with `lsblk`, and put it in `DISK`: `/dev/nvme0n1` for an NVMe, or a name like `/dev/sda` for an SSD on USB. Do not give the SD card (`/dev/mmcblk0`).

   ```sh
   lsblk
   DISK=/dev/nvme0n1
   sudo wipefs -a "${DISK}"
   sudo pvcreate "${DISK}"
   sudo vgcreate koitohan "${DISK}"
   sudo lvcreate -L 16G  -n docker      koitohan
   sudo lvcreate -L 16G  -n containerd  koitohan
   sudo lvcreate -L 4G   -n varlog      koitohan
   sudo lvcreate -L 2G   -n ldap-data   koitohan
   sudo lvcreate -L 256M -n ldap-config koitohan
   sudo lvcreate -L 28G  -n syslog      koitohan
   sudo lvcreate -L 2G   -n radius      koitohan
   sudo lvcreate -L 1G   -n tftplog     koitohan
   sudo lvcreate -L 1G   -n configs     koitohan
   sudo lvcreate -L 1G   -n incoming    koitohan
   sudo lvcreate -L 4G   -n firmware    koitohan
   sudo lvcreate -L 2G   -n backup      koitohan
   for LV in docker containerd varlog ldap-data ldap-config syslog radius tftplog configs incoming firmware backup; do
     sudo mkfs.ext4 -q -L "${LV}" "/dev/koitohan/${LV}"
   done
   ```

   If the NVMe has partitions, delete them before `wipefs` with `sudo wipefs -a ${DISK}p*` (`${DISK}?*` for an SSD on USB), and run `sudo blockdev --rereadpt "${DISK}"`.

5. Clone the repository, and move to the commit at which the archive was taken. A newer commit may build the LDAP directory differently from the archive. `<archive>` is the path of the archive you copied from off the host.

   ```sh
   sudo mkdir /srv/koitohan
   sudo chown "$USER": /srv/koitohan
   git clone https://github.com/jolly-jive/Koitohan.git /srv/koitohan
   cd /srv/koitohan
   tar -x -O -z -f <archive> koitohan-backup.txt
   git checkout <the commit shown>
   ```

   Run the rest in this directory.

6. Mount the volumes:

   ```sh
   R=$PWD

   sudo mkdir -p /mnt/koitohan
   sudo mount /dev/koitohan/varlog /mnt/koitohan \
     && sudo rmdir /mnt/koitohan/lost+found \
     && sudo rsync -aHAX --numeric-ids /var/log/ /mnt/koitohan/
   sudo umount /mnt/koitohan

   sudo mkdir -p /var/backups/koitohan openldap/data tftpd-hpa/tftpboot/configs tftpd-hpa/tftpboot/incoming

   OPTS=noatime,nodev,nosuid,noexec,nofail,x-systemd.device-timeout=10s
   sudo tee -a /etc/fstab > /dev/null <<EOF
   # Koitohan on the NVMe (docs/storage.md)
   /dev/koitohan/docker      /var/lib/docker              ext4 noatime,nofail,x-systemd.device-timeout=10s 0 2
   /dev/koitohan/containerd  /var/lib/containerd          ext4 noatime,nofail,x-systemd.device-timeout=10s 0 2
   /dev/koitohan/varlog      /var/log                     ext4 ${OPTS} 0 2
   /dev/koitohan/ldap-data   ${R}/openldap/data           ext4 ${OPTS} 0 2
   /dev/koitohan/ldap-config ${R}/openldap/config         ext4 ${OPTS} 0 2
   /dev/koitohan/syslog      ${R}/syslog-ng/log           ext4 ${OPTS} 0 2
   /dev/koitohan/radius      ${R}/freeradius/log          ext4 ${OPTS} 0 2
   /dev/koitohan/tftplog     ${R}/tftpd-hpa/log           ext4 ${OPTS} 0 2
   /dev/koitohan/configs     ${R}/tftpd-hpa/tftpboot/configs  ext4 ${OPTS} 0 2
   /dev/koitohan/incoming    ${R}/tftpd-hpa/tftpboot/incoming ext4 ${OPTS} 0 2
   /dev/koitohan/firmware    ${R}/tftpd-hpa/tftpboot/firmware ext4 ${OPTS} 0 2
   /dev/koitohan/backup      /var/backups/koitohan        ext4 ${OPTS} 0 2
   EOF

   sudo mkdir -p /etc/systemd/system/docker.service.d
   sudo tee /etc/systemd/system/docker.service.d/koitohan-mounts.conf > /dev/null <<EOF
   [Unit]
   RequiresMountsFor=/var/lib/docker /var/lib/containerd ${R}/openldap/data ${R}/openldap/config ${R}/syslog-ng/log ${R}/freeradius/log ${R}/tftpd-hpa/log ${R}/tftpd-hpa/tftpboot/firmware ${R}/tftpd-hpa/tftpboot/incoming
   EOF
   sudo mkdir -p /etc/systemd/system/containerd.service.d
   printf '[Unit]\nRequiresMountsFor=/var/lib/containerd\n' | sudo tee /etc/systemd/system/containerd.service.d/koitohan-mounts.conf > /dev/null

   sudo mkdir -p /etc/systemd/journald.conf.d
   printf '[Journal]\nStorage=persistent\n' | sudo tee /etc/systemd/journald.conf.d/50-koitohan-persistent.conf > /dev/null

   sudo systemctl daemon-reload
   sudo mount -a
   findmnt -rn -o TARGET,SOURCE | grep -c koitohan
   ```

   - The first four lines copy the directories that the packages made in `/var/log` when they were installed to the new volume. Nothing makes them again.
   - `mkdir` makes the mount points that a fresh clone and a new SD card lack, owned by root.
   - The lines of `/etc/fstab` mount the volumes at boot. With `nofail`, the OS still boots when the NVMe has failed.
   - The settings in `docker.service.d` and `containerd.service.d` make Docker and containerd wait for the mounts, and not start when one is missing. This keeps the stack from running on empty directories, where OpenLDAP would make an empty LDAP directory.
   - The setting in `journald.conf.d` keeps the journal of systemd in `/var/log`, on the NVMe. Raspberry Pi OS keeps it in memory by default.
   - When the last line shows `12`, every volume is mounted.

   Then give the volumes their owners and modes. This deletes the `lost+found` that `mkfs.ext4` makes, and puts back the files that git tracks (`.gitkeep`). OpenLDAP gives its directories their owner when it starts.

   ```sh
   for DIR in openldap/data openldap/config syslog-ng/log freeradius/log tftpd-hpa/log tftpd-hpa/tftpboot/configs tftpd-hpa/tftpboot/incoming tftpd-hpa/tftpboot/firmware /var/backups/koitohan; do
     sudo rmdir "${DIR}/lost+found"
   done
   sudo touch openldap/config/.gitkeep syslog-ng/log/.gitkeep freeradius/log/.gitkeep tftpd-hpa/log/.gitkeep tftpd-hpa/tftpboot/firmware/.gitkeep
   sudo chown "$USER": syslog-ng/log tftpd-hpa/log /var/backups/koitohan
   sudo chmod 700 /var/backups/koitohan
   sudo chown -R 101:101 freeradius/log
   sudo chown 1000:10001 tftpd-hpa/tftpboot/configs tftpd-hpa/tftpboot/incoming tftpd-hpa/tftpboot/firmware
   sudo chmod 2770 tftpd-hpa/tftpboot/configs tftpd-hpa/tftpboot/incoming tftpd-hpa/tftpboot/firmware
   git status --short
   ```

   When the last line shows nothing, the repository is as it was.

7. Reboot. This shows that everything is mounted at boot, and that Docker waits for it before it starts. Docker starts on empty volumes.

   ```sh
   sudo reboot
   ```

8. Put back the settings, and make the rest with `make`. Copy one archive into `/var/backups/koitohan/bootstrap/`, as the only file there. Putting it there is what says that it may be restored.

   ```sh
   cd /srv/koitohan
   mkdir -p /var/backups/koitohan/bootstrap
   install -m 600 <archive> /var/backups/koitohan/bootstrap/
   bin/bootstrap.sh
   ```

   `bin/bootstrap.sh` shows `State 4: neither the settings nor the LDAP directory is here (a new host?).`, and that it puts back `.env`, `clients.conf` and `openssh/hostkeys`. With another host name, it also shows `NOTE: taken on another host than this one`, which is fine. If all is well, answer `yes`. Then run:

   ```sh
   make
   ```

   `make` makes a new CA and new certificates. When it is done, put the configuration of logrotate, which turns over the logs, in place.

   ```sh
   sudo install -m 644 -o root -g root logrotate/koitohan /etc/logrotate.d/koitohan
   ```

9. Put back the LDAP directory.

   - On a single host: run `bin/bootstrap.sh` again. It shows `State 2: the settings are here, the LDAP directory is empty (a new NVMe?).`, and that it loads the LDAP directory of the archive. If all is well, answer `yes`.

     ```sh
     bin/bootstrap.sh
     ```

   - On a host of a [pair](pair.md): do not put it back. At `make up` in step 11, the host receives everything from the other host. Before that, give the CAs to each other again: `make` has made a new CA here, and the CA of the other host (`openldap/peer/ca.pem`) is not in the archive. `<other host>` is the address of the other host.

     ```sh
     scp <other host>:/srv/koitohan/CA/default-ca.pem openldap/peer/ca.pem
     scp CA/default-ca.pem <other host>:/srv/koitohan/openldap/peer/ca.pem
     openssl x509 -noout -fingerprint -sha256 -in CA/default-ca.pem
     openssl x509 -noout -fingerprint -sha256 -in openldap/peer/ca.pem
     ```

     Show the same two on the other host, and check that `CA/default-ca.pem` here is the same as `openldap/peer/ca.pem` there, and `CA/default-ca.pem` there the same as `openldap/peer/ca.pem` here. Then run `make down && make up` on the other host, so that it reads the new CA.

10. Check:

    ```sh
    make host_check
    ```

    It should show only `OK` and `SKIP`. The lines of `storage`, `docker.service` and `containerd.service` show that the data is on the NVMe, and that Docker waits for the mounts.

11. Start the stack, and check:

    ```sh
    make up
    bin/check_services.sh
    ```

    - The first `make up` takes a while: it downloads and builds the images again.
    - A host of a [pair](pair.md) is not ready until it has received everything from the other host. `received the data from the other host` in `docker compose logs -f openldap` shows that it has. Meanwhile, OpenSSH may restart. Then check that `bin/check_services.sh` shows `OK pair: the same ... entries as the other host` on both hosts.

12. Put the firmware back into `tftpd-hpa/tftpboot/firmware/`. It is not in the backups.

13. Delete the archive you copied into `/var/backups/koitohan/bootstrap/`, so that it is not taken for one to restore the next time you use `bin/bootstrap.sh`:

    ```sh
    rm /var/backups/koitohan/bootstrap/*
    ```

14. Check that the devices can log in over RADIUS, and that the users can log in over SSH. There is no warning on the users' side: the host keys are the same as before.

    If step 5 moved to an older commit, go back to the branch you follow with `git switch main`, and bring in the later changes as for a running Koitohan.

## Restoring the LDAP directory only

When the LDAP directory is broken, or a large part of it was deleted by mistake, load the LDAP directory of a backup into an empty OpenLDAP. Everything in the LDAP directory now is lost, so check that this is what you want first.

```sh
make down
sudo find openldap/data openldap/config -mindepth 1 ! -name .gitkeep -delete
bin/restore_ldap.sh <archive>
make up
```

`bin/restore_ldap.sh` refuses to run while `openldap/data/` or `openldap/config/` has anything in it.

The certificates need nothing: FreeRADIUS and OpenSSH bind with the ones that `make` made, whatever the backup. An archive of an earlier version holds `secrets/` as well, which is no longer used: do not take it out.

## Restoring a pair

In a [redundant pair](pair.md), restore one host only, either of them. The other host deletes its LDAP directory and receives everything from the restored one.

**Do not skip the delete on the other host.** Started with its own LDAP directory, the other host can write it over the restored host: in a test, the backup put back on the restored host did not last, and without a word, both hosts ended up with the LDAP directory of the other host, as before the restore. In an earlier trial, the two hosts stayed different for good instead. `bin/check_services.sh` gives `WARN pair: differs from the other host` for the second, and nothing for the first. `bin/restore_ldap.sh` reminds you at the end when the host is one of a pair.

1. Stop both hosts. Meanwhile the devices can log in with their local accounts only.

   ```sh
   make down     # on both hosts
   ```

2. On the host to restore, load the backup:

   ```sh
   sudo find openldap/data openldap/config -mindepth 1 ! -name .gitkeep -delete
   bin/restore_ldap.sh <archive>
   ```

3. On the other host, delete the persistent data of OpenLDAP (its LDAP directory):

   ```sh
   sudo find openldap/data openldap/config -mindepth 1 ! -name .gitkeep -delete
   ```

4. Start both hosts, in either order. The other host receives the LDAP directory once the restored one is up (see step 5 of [Making a pair](pair.md#making-a-pair-from-a-running-koitohan)).

   ```sh
   make up       # on both hosts
   ```

5. Check with `bin/check_services.sh` on both hosts: `OK pair: the same ... entries as the other host`.

## Things to know

- A restore brings back the LDAP directory as it was at the backup. Users added or deleted, roles changed and passwords changed after that are lost, and the locks are as they were then. Tell the users who changed their password since the backup that the old one is back.
- `make up` reads the users again, so SSH logins follow the restored LDAP directory without `koitohan-update-users`.
- `bin/restore_ldap.sh` brings back the configuration of the LDAP directory (`cn=config`) from the backup as well. The settings that OpenLDAP writes on every start, such as the access control, the minimum version of TLS and the hash scheme of the passwords, are written again at the first start, as the current image has them. The values of the password policy are in the data, and are those of the backup.
- An archive of an earlier version holds `tftp-configs.tar` as well, the files in `configs/` then. None of the steps here put it back. To see what is in it: `tar -x -O -z -f <archive> tftp-configs.tar | tar -t -v -f -`.
- The archive lists files only, with no entries for the directories of the file system, so unpacking it does not change the mode of any directory in the repository.
