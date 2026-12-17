# Data on the NVMe

[日本語](storage.ja.md)

On a Raspberry Pi with an NVMe, Koitohan can keep its data on the NVMe and the system on the SD card. The logs and the LDAP directory write every day, and the SD card wears with writes. With the data on the NVMe, a broken SD card, or a new version of the OS, means a new SD card, and the data stays.

This is a choice of the Docker host. Koitohan itself does not need an NVMe nor LVM: the data stays at the paths in the repository, and a logical volume of LVM is mounted on each of them. `compose.yaml` and the scripts do not know which disk the data is on. On a server without an SD card, nothing here is needed. The design is in section 9.1 of the [basic design](design/09-resources.md) (Japanese).

An SSD on USB works the same, in place of the NVMe. It shows as `/dev/sda` instead of `/dev/nvme0n1`: read the commands below with that name. Choose a case whose USB bridge is known to work with Linux, and use the power supply of 5 A, which lets the USB ports give the current an SSD needs.

`make host_check` shows a `WARN storage:` line while the repository is on the SD card and the data is not on the NVMe or a USB disk.

## The layout

The whole NVMe is one physical volume of LVM, in one volume group, `koitohan`. Each directory gets a logical volume of its own, so that one that fills up does not stop the others: full logs leave the LDAP directory writable.

| Logical volume | Mounted on                    | Size |
| -------------- | ----------------------------- | ---: |
| `docker`       | `/var/lib/docker`             |  16G |
| `containerd`   | `/var/lib/containerd`         |  16G |
| `varlog`       | `/var/log`                    |   4G |
| `ldap-data`    | `openldap/data`               |   2G |
| `ldap-config`  | `openldap/config`             | 256M |
| `syslog`       | `syslog-ng/log`               |  28G |
| `radius`       | `freeradius/log`              |   2G |
| `tftplog`      | `tftpd-hpa/log`               |   1G |
| `configs`      | `tftpd-hpa/tftpboot/configs`  |   1G |
| `incoming`     | `tftpd-hpa/tftpboot/incoming` |   1G |
| `firmware`     | `tftpd-hpa/tftpboot/firmware` |   4G |
| `backup`       | `/var/backups/koitohan`       |   2G |

The paths without a leading `/` are in the repository (`/srv/koitohan`). The rest of the NVMe stays in the volume group, for the volumes that need more later (see [Growing a volume](#growing-a-volume)).

- The settings (`.env`, `clients.conf`, `openssh/hostkeys/`, `openldap/peer/`) and what `make` makes (`CA/` and others) stay on the SD card. Take [backups](backup.md): a new SD card does not have them. The backups hold the settings but `openldap/peer/`, which you take again from the other host of a [pair](pair.md). `make` makes the rest again.
- Of `/var`, only `/var/lib/docker`, `/var/lib/containerd` and `/var/log` go to the NVMe. The package database in `/var/lib/dpkg` belongs with the system on the SD card.
- The images and the containers are in `/var/lib/docker` or in `/var/lib/containerd`, by the image store of Docker: overlay2 uses the former, and the image store of containerd, the default of a new install of Docker 29, the latter. Both get volumes, so that the layout does not depend on how Docker was installed; the one not in use stays nearly empty.
- `configs/` and `incoming/` get logical volumes in place of the image files of [TFTP](tftp.md#limit-the-space-uploads-can-use-strongly-recommended). The size of each volume limits the uploads.
- The backups go outside the repository. `rm -rf` of the repository, or `git clean -fdx`, does not stop at a mount point, and the backups must not go with it. Keep a copy off the host as well: the NVMe can fail too.

## Moving a running Koitohan to the NVMe

Run these in the directory of the repository, as the user who runs the stack. The stack is down from step 3 to step 8, and the devices can log in with their local accounts only. On a new host, follow [On a new host](#on-a-new-host) instead.

1. Install LVM, and make the volumes. **This deletes everything on the NVMe.** Check that `/dev/nvme0n1` is the NVMe with `lsblk` first (on a USB disk, `/dev/sda`).

   ```sh
   sudo apt install lvm2
   sudo wipefs -a /dev/nvme0n1p* /dev/nvme0n1   # the partitions, then the disk; skip the first if it has none
   sudo blockdev --rereadpt /dev/nvme0n1
   sudo pvcreate /dev/nvme0n1
   sudo vgcreate koitohan /dev/nvme0n1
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

2. Take a backup, and copy it off the host (see [Backup and restore](backup.md)). The backup volume is ready for it:

   ```sh
   sudo mkdir -p /var/backups/koitohan
   sudo mount /dev/koitohan/backup /var/backups/koitohan
   sudo rmdir /var/backups/koitohan/lost+found
   sudo chown "$USER": /var/backups/koitohan
   sudo chmod 700 /var/backups/koitohan
   bin/backup.sh /var/backups/koitohan
   ```

3. Stop the stack and Docker, so that nothing writes while the data is copied.

   ```sh
   make down
   sudo systemctl stop docker.socket docker.service containerd.service
   ```

4. Copy each directory into its volume. `rsync -a` keeps the owners and the modes, of the files and of the directory itself (`2770` of `firmware/` and `configs/`, for example), and the `.gitkeep` files that git tracks. `lost+found`, which `mkfs.ext4` makes, is removed: `make host_check` would count it as a file of the wrong owner. `configs/` is copied from the image file mounted there now.

   ```sh
   sudo mkdir -p /mnt/koitohan
   function copy_to() {
     sudo mount "/dev/koitohan/$1" /mnt/koitohan \
       && sudo rmdir /mnt/koitohan/lost+found \
       && sudo rsync -aHAX --numeric-ids --exclude=/lost+found "$2/" /mnt/koitohan/
     sudo umount /mnt/koitohan
   }
   copy_to ldap-data   openldap/data
   copy_to ldap-config openldap/config
   copy_to syslog      syslog-ng/log
   copy_to radius      freeradius/log
   copy_to tftplog     tftpd-hpa/log
   copy_to configs     tftpd-hpa/tftpboot/configs
   copy_to firmware    tftpd-hpa/tftpboot/firmware
   copy_to docker      /var/lib/docker
   copy_to containerd  /var/lib/containerd
   copy_to varlog      /var/log
   ```

   `incoming/` is new, and has nothing to copy. Give its volume the owner and the mode, and make the mount point, owned by root:

   ```sh
   sudo mount /dev/koitohan/incoming /mnt/koitohan \
     && sudo rmdir /mnt/koitohan/lost+found \
     && sudo chown 1000:10001 /mnt/koitohan \
     && sudo chmod 2770 /mnt/koitohan
   sudo umount /mnt/koitohan
   sudo mkdir -p tftpd-hpa/tftpboot/incoming
   ```

   `/var/lib/docker` and `/var/lib/containerd` may also start empty: skip their `copy_to`, and Docker builds and pulls the images again at the next `make up`. Copy `/var/log`: the packages made their directories in it when they were installed, and nothing makes them again.

5. Mount the volumes at boot. First turn the line of `configs.img` in `/etc/fstab` into a comment. **Do not leave it**: with two lines for `configs/`, systemd mounts the first one, the image file, and drops the line of the volume with only a word in the journal. `make host_check` warns of it.

   ```sh
   sudo sed -i '\|/tftpd-hpa/configs\.img |s|^|# |' /etc/fstab
   grep configs /etc/fstab      # the line of configs.img starts with "# "
   ```

   Then add the lines of the volumes:

   ```sh
   R=$PWD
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
   ```

   `nofail` lets the host boot when the NVMe has failed, so that you can still log in over SSH and mend it. `/var/lib/docker` and `/var/lib/containerd` have no `noexec`: the containers run programs from there.

6. Make Docker and containerd wait for the mounts. Without this, Docker can start before the NVMe is mounted, and the containers then use the empty directories under the mount points: OpenLDAP makes a new, empty LDAP directory, and every login is rejected.

   ```sh
   R=$PWD
   sudo mkdir -p /etc/systemd/system/docker.service.d
   sudo tee /etc/systemd/system/docker.service.d/koitohan-mounts.conf > /dev/null <<EOF
   [Unit]
   RequiresMountsFor=/var/lib/docker /var/lib/containerd ${R}/openldap/data ${R}/openldap/config ${R}/syslog-ng/log ${R}/freeradius/log ${R}/tftpd-hpa/log ${R}/tftpd-hpa/tftpboot/firmware ${R}/tftpd-hpa/tftpboot/incoming
   EOF
   sudo mkdir -p /etc/systemd/system/containerd.service.d
   printf '[Unit]\nRequiresMountsFor=/var/lib/containerd\n' | sudo tee /etc/systemd/system/containerd.service.d/koitohan-mounts.conf > /dev/null
   sudo systemctl daemon-reload
   ```

   containerd is a service of its own, and needs the setting too: it can start before the NVMe is mounted, and keep the images on the SD card. When one of them is not mounted, Docker does not start. That is the point: a stack that does not start is noticed, a stack on empty directories is not.

7. Reboot. This mounts everything, `/var/log` too, and shows that the order at boot works.

   ```sh
   sudo reboot
   ```

8. Check, then start the stack.

   ```sh
   findmnt -n -o TARGET,SOURCE | grep koitohan
   make host_check      # "OK storage: the data is on nvme0n1", "OK docker.service: waits for the mounts on 9 paths" and "OK containerd.service: waits for the mount on /var/lib/containerd"
   make up
   bin/check_services.sh
   ```

   Check that a device can log in over RADIUS, and that its logs arrive in `syslog-ng/log/Hosts/`.

### On a new host

These steps build Koitohan for the first time on a Raspberry Pi with an NVMe or a USB SSD, from installing the OS to starting the stack. Follow them in place of the [quick start](../README.md#quick-start).

They put the repository at `/srv/koitohan`. The volumes are mounted at the paths of the repository, so if you put it elsewhere, read every `/srv/koitohan` as that path.

1. Write Raspberry Pi OS Lite (64-bit) to the SD card with Raspberry Pi Imager. In Imager, set the host name, the user, SSH and the network. For a [pair](pair.md), different host names on the two hosts tell them apart in the logs.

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

4. Make the volumes, with the sizes in the table of [The layout](#the-layout). **This deletes everything on the NVMe.** Find the name of the NVMe with `lsblk`, and put it in `DISK`: `/dev/nvme0n1` for an NVMe, or a name like `/dev/sda` for an SSD on USB. Do not give the SD card (`/dev/mmcblk0`).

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

5. Clone the repository:

   ```sh
   sudo mkdir /srv/koitohan
   sudo chown "$USER": /srv/koitohan
   git clone https://github.com/jolly-jive/Koitohan.git /srv/koitohan
   cd /srv/koitohan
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
   - The lines of `/etc/fstab` mount the volumes at boot. With `nofail`, the OS still boots when the NVMe has failed, so that you can log in over SSH and mend it. `/var/lib/docker` and `/var/lib/containerd` have no `noexec`: the containers run programs from there.
   - The settings in `docker.service.d` and `containerd.service.d` make Docker and containerd wait for the mounts, and not start when one is missing. Without them, Docker can start before the NVMe is mounted, and the containers then use the empty directories under the mount points: OpenLDAP makes a new, empty LDAP directory, and every login is rejected. A stack that does not start is noticed; a stack on empty directories is not.
   - The setting in `journald.conf.d` keeps the journal of systemd in `/var/log`, on the NVMe. Raspberry Pi OS keeps it in memory by default, to spare the SD card ([Keep the journal](#keep-the-journal)).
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

   - `freeradius/log` belongs to the user that FreeRADIUS runs as (uid 101). If it cannot write there, it cannot record logins, and rejects every request.
   - `firmware/`, `configs/` and `incoming/` belong to `in.tftpd` (uid 1000) and the role `admin` (GID 10001) ([TFTP](tftp.md)). The size of the volumes of `configs/` and `incoming/` limits how much can be uploaded.
   - `/var/backups/koitohan` is where the backups go ([Backup and restore](backup.md)). Only you can enter it.
   - When the last line shows nothing, the repository is as it was.

7. Reboot. This shows that everything is mounted at boot, and that Docker waits for it before it starts.

   ```sh
   sudo reboot
   ```

8. Configure Koitohan:

   ```sh
   cd /srv/koitohan
   cp .env.sample .env
   $EDITOR .env
   make
   $EDITOR freeradius/config/clients.conf
   ```

   - The items of `.env` are in [Configuration](configuration.md).
   - `make` makes the certificates, the LDIF, the LDAP configuration of FreeRADIUS, the host keys of sshd and the configuration of logrotate, and makes `freeradius/config/clients.conf` from `clients.conf.sample`. Replace the sample clients with your devices.

   Then put the configuration of logrotate, which turns over the logs, in place ([Rotation](logs.md#rotation)):

   ```sh
   sudo install -m 644 -o root -g root logrotate/koitohan /etc/logrotate.d/koitohan
   ```

9. Check, and start the stack:

   ```sh
   make host_check
   make up
   bin/check_services.sh
   ```

   - `make host_check` should show only `OK` and `SKIP`. The lines of `storage`, `docker.service` and `containerd.service` show that the data is on the NVMe, and that Docker waits for the mounts.
   - The first `make up` takes a while: it downloads and builds the images.

10. Add the users ([Users and roles](configuration.md#users-and-roles)), and check that the devices can log in over RADIUS, and that their logs arrive in `syslog-ng/log/Hosts/`. Then set up the daily backup ([Backup and restore](backup.md#running-it-every-day)).

### After the move

The old copies stay on the SD card, under the mount points. Keep them until you are sure, then delete them to free the SD card. They are seen through a bind mount of `/`, which does not show what is mounted on top:

```sh
sudo mkdir -p /mnt/sd
sudo mount --bind / /mnt/sd
ls -la /mnt/sd/srv/koitohan/openldap/data    # the old copy
```

1. Delete what is under each directory copied to a volume (`openldap/data`, `openldap/config`, `syslog-ng/log`, `freeradius/log`, `tftpd-hpa/log`, `tftpd-hpa/tftpboot/configs`, `tftpd-hpa/tftpboot/firmware`, `/var/lib/docker`, `/var/lib/containerd` and `/var/log`) with `sudo find /mnt/sd<path> -mindepth 1 -delete`. Check each path before you delete. Leave two of them:
   - `tftpd-hpa/tftpboot/configs`: an empty directory owned by root (see [TFTP](tftp.md#limit-the-space-uploads-can-use-strongly-recommended)).
   - `/var/log`: as it is. The host uses it when the NVMe is missing, and a new NVMe gets its copy from it.
2. Run `sudo umount /mnt/sd`.
3. Delete the image file: `sudo rm tftpd-hpa/configs.img`.

Leave the directories themselves. They are the mount points.

### Adding `incoming/` to a Koitohan already on the NVMe

A Koitohan moved before `incoming/` came (see [TFTP](tftp.md)) has no volume for it. Make one, and add it to `/etc/fstab` and to the setting that makes Docker wait for the mounts (`docker.service.d/koitohan-mounts.conf`):

```sh
R=$PWD
sudo lvcreate -L 1G -n incoming koitohan
sudo mkfs.ext4 -q -L incoming /dev/koitohan/incoming
sudo mkdir -p tftpd-hpa/tftpboot/incoming
echo "/dev/koitohan/incoming    ${R}/tftpd-hpa/tftpboot/incoming ext4 noatime,nodev,nosuid,noexec,nofail,x-systemd.device-timeout=10s 0 2" | sudo tee -a /etc/fstab
sudo sed -i "/^RequiresMountsFor=/s|\$| ${R}/tftpd-hpa/tftpboot/incoming|" /etc/systemd/system/docker.service.d/koitohan-mounts.conf
sudo systemctl daemon-reload
sudo mount tftpd-hpa/tftpboot/incoming
sudo rmdir tftpd-hpa/tftpboot/incoming/lost+found
sudo chown 1000:10001 tftpd-hpa/tftpboot/incoming
sudo chmod 2770 tftpd-hpa/tftpboot/incoming
make up
make host_check      # "OK docker.service: waits for the mounts on 9 paths" (8 without the volume of /var/lib/containerd)
```

Run the `sed` once: each run adds the path again. `make up` makes tftpd-hpa and OpenSSH again, with the new mount. If they were already made again with this version before the mount, `docker compose restart tftpd-hpa openssh` instead.

### Adding `/var/lib/containerd` to a Koitohan already on the NVMe

A Koitohan moved with an earlier version of this guide has no volume for `/var/lib/containerd`. With overlay2, the directory is nearly empty, but Docker moves the images there when it changes to the image store of containerd, so give it a volume all the same. Make it, copy the directory with the stack, Docker and containerd stopped, and add the volume to `/etc/fstab` and to the settings that make Docker and containerd wait for the mounts:

```sh
sudo lvcreate -L 16G -n containerd koitohan
sudo mkfs.ext4 -q -L containerd /dev/koitohan/containerd
make down
sudo systemctl stop docker.socket docker.service containerd.service
sudo mkdir -p /mnt/koitohan
sudo mount /dev/koitohan/containerd /mnt/koitohan \
  && sudo rmdir /mnt/koitohan/lost+found \
  && sudo rsync -aHAX --numeric-ids /var/lib/containerd/ /mnt/koitohan/
sudo umount /mnt/koitohan
echo "/dev/koitohan/containerd  /var/lib/containerd          ext4 noatime,nofail,x-systemd.device-timeout=10s 0 2" | sudo tee -a /etc/fstab
sudo sed -i '/^RequiresMountsFor=/s|$| /var/lib/containerd|' /etc/systemd/system/docker.service.d/koitohan-mounts.conf
sudo mkdir -p /etc/systemd/system/containerd.service.d
printf '[Unit]\nRequiresMountsFor=/var/lib/containerd\n' | sudo tee /etc/systemd/system/containerd.service.d/koitohan-mounts.conf > /dev/null
sudo systemctl daemon-reload
sudo reboot
```

Run the `sed` once only. After the reboot:

```sh
make host_check      # "OK docker.service: waits for the mounts on 9 paths" and "OK containerd.service: waits for the mount on /var/lib/containerd"
make up
```

Then delete what is left under `/var/lib/containerd` on the SD card, as in [After the move](#after-the-move).

### Keep the journal

Raspberry Pi OS keeps the journal of systemd in memory (`Storage=volatile` in `/usr/lib/systemd/journald.conf.d/40-rpi-volatile-storage.conf`), to spare the SD card. It is lost when the host restarts, and so are the logs of the containers when Docker sends them to the journal ([Logs](logs.md#standard-output-of-the-containers)). With `/var/log` on the NVMe, keep it in files. A name after `40-` takes precedence:

```sh
sudo mkdir -p /etc/systemd/journald.conf.d
printf '[Journal]\nStorage=persistent\n' | sudo tee /etc/systemd/journald.conf.d/50-koitohan-persistent.conf
sudo systemctl restart systemd-journald
sudo journalctl --flush
journalctl --disk-usage
```

journald keeps it within 10% of the filesystem (about 400M of `varlog`), and deletes the oldest first. While the NVMe is missing, `/var/log` is the directory on the SD card, and the journal goes there.

## Growing a volume

`df -h` shows how full each volume is, and `sudo vgs koitohan` how much the volume group has left. A volume grows while it is mounted:

```sh
sudo lvextend -r -L +8G koitohan/syslog
```

`-r` grows the filesystem with it.

## When the NVMe is not mounted

When the NVMe has failed, or a volume is not mounted, Docker does not start, and `systemctl status docker` names the mount it waits for. `/var/log` is then the directory on the SD card, so the journal of that boot is there.

- A volume that does not mount: `sudo journalctl -b -u '*.mount'` and `sudo fsck /dev/koitohan/<volume>`.
- A new NVMe: follow [A new NVMe](backup.md#a-new-nvme) in [Backup and restore](backup.md).

Do not start the stack while a volume is missing. OpenLDAP would make an empty LDAP directory on the SD card.
