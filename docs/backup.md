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

1. Set up the new SD card as the old one: Raspberry Pi OS, the same host name, Docker, and the repository cloned to the same path. Check out the commit of the archive if it is older (step 1 of [Restoring onto a new host](#restoring-onto-a-new-host)).
2. Mount the volumes again, following [Data on the NVMe](storage.md#moving-a-running-koitohan-to-the-nvme):
   1. From step 1, run `sudo apt install lvm2` only. **Do not run the other commands of step 1: they wipe the NVMe.**
   2. Add the lines of `/etc/fstab` of step 5.
   3. Add the setting of step 6.
   4. Run `sudo systemctl daemon-reload && sudo mount -a`.
   5. Keep the journal as well ([Keep the journal](storage.md#keep-the-journal)).
3. Put back the settings, then make the rest and start:

   ```sh
   bin/bootstrap.sh
   make
   make host_check
   make up
   ```

   Do the steps with `sudo` that `make host_check` points to, such as the logrotate config.

`make` makes a new CA. In a [pair](pair.md), put `CA/default-ca.pem` of this host into `openldap/peer/ca.pem` of the other host, and the CA of the other host into `openldap/peer/ca.pem` here, then `make down && make up` on both. Until then the two hosts do not replicate. `bin/bootstrap.sh` reminds you of this.

### A new NVMe

1. Make the volumes and mount them, as in [A new NVMe](storage.md#when-the-nvme-is-not-mounted).
2. Copy an archive from off the host, then put back the LDAP directory and start:

   ```sh
   mkdir -p /var/backups/koitohan/bootstrap
   install -m 600 <archive> /var/backups/koitohan/bootstrap/
   bin/bootstrap.sh
   make up
   ```

3. Put the firmware back into `tftpd-hpa/tftpboot/firmware/`.

In a pair, the host does not take the LDAP directory from a backup: `bin/bootstrap.sh` stops and tells you to run `make up`, and the host receives everything from the other one. If both hosts have lost it, restore one of them with `bin/restore_ldap.sh` ([Restoring a pair](#restoring-a-pair)).

### A new host, or both replaced

1. Set up the host as in step 1 of [A new SD card](#a-new-sd-card).
2. Make the volumes and mount them as in [A new NVMe](storage.md#when-the-nvme-is-not-mounted).
3. Add the lines of `/etc/fstab` of step 5 and the setting of step 6 of the move as well.

Then run:

```sh
mkdir -p /var/backups/koitohan/bootstrap
install -m 600 <archive> /var/backups/koitohan/bootstrap/
bin/bootstrap.sh       # puts back the settings
make
bin/bootstrap.sh       # puts back the LDAP directory
make host_check
make up
```

Put the firmware back as well.

In a pair, the second `bin/bootstrap.sh` does not put back the LDAP directory, as in [A new NVMe](#a-new-nvme): it stops, and the host receives everything from the other one at `make up`. Give the CAs to each other first, as for [A new SD card](#a-new-sd-card): the host receives nothing until the other host has its new CA. While it waits, its OpenSSH restarts again and again (step 5 of [Making a pair](pair.md#making-a-pair-from-a-running-koitohan)).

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
