# TFTP

[日本語](tftp.ja.md)

tftpd-hpa serves `tftpd-hpa/tftpboot/` as the TFTP root. It holds three directories with different roles.

| Directory                      | Purpose                                           | What devices can do |
| ------------------------------ | ------------------------------------------------- | ------------------- |
| `tftpd-hpa/tftpboot/firmware/` | Files you distribute to devices, such as firmware | Download only       |
| `tftpd-hpa/tftpboot/configs/`  | Configurations devices upload or download         | Download and upload |
| `tftpd-hpa/tftpboot/incoming/` | Configurations and outputs devices hand in        | Upload only         |

Put the files to distribute into `firmware/` on the Docker host. The users with the role `admin` can log in to the OpenSSH container over SSH, put files in `/tftpboot/firmware/` and take out configurations from `/tftpboot/configs/` and `/tftpboot/incoming/` (see the [user guide](user-guide.md#handing-out-firmware-and-taking-out-configurations-admin-only)). Devices refer to files as `firmware/<file>`, `configs/<file>` and `incoming/<file>`. An example on Cisco IOS:

```
copy running-config tftp://<host>/configs/core-switch.cfg
copy running-config tftp://<host>/incoming/core-switch.cfg
copy tftp://<host>/firmware/image.bin flash:
```

`configs/` is a place to pass configurations between the devices and Koitohan, not to keep them. Anyone who can reach 69/udp can read and overwrite its files, and `bin/backup.sh` does not take them (see [Backup and restore](backup.md#what-a-backup-holds)). Take out the configurations you want to keep.

## `incoming/`: uploads only

`incoming/` takes uploads, and gives nothing back over TFTP. Send it what devices should not hand to anyone else: the configurations they back up on a schedule or on every save, or the output of `show tech-support`. These hold password hashes and shared secrets, and `configs/` would let anyone who can reach 69/udp read them.

- A download from `incoming/` gets an error (Access violation), however the path is written (`incoming/x`, `/incoming/x`, `./incoming/x` and so on). So does any download with `..` in its path, such as `configs/../incoming/x`. `tftpd-hpa/log/tftpd.log` records a refused download as `sending NAK (2, Access denied) to <address>`, with the address of the requester and without the file name. No `RRQ` line comes before it.
- An upload with the name of a file already there overwrites it, as in `configs/`. To keep the earlier ones, and to keep someone else from overwriting them with a false one, have the device put the time in the name (`$h-$t` in the `path` of `archive` on Cisco IOS, for example).
- The users with the role `admin` read and delete the files over SSH (see the [user guide](user-guide.md#handing-out-firmware-and-taking-out-configurations-admin-only)). Nothing deletes them on a schedule. To give a configuration back to a device, copy it to `configs/`, let the device download it, then delete it from `configs/`.
- `bin/backup.sh` does not take `incoming/` (see [Backup and restore](backup.md#what-a-backup-holds)), and the two hosts of a [pair](pair.md) do not share it.

## Limit the space uploads can use (strongly recommended)

TFTP has no authentication. Anyone who can reach 69/udp can write to `configs/` and `incoming/`. With no protection, uploaded data uses the disk of the Docker host. When that disk fills up, log collection, the LDAP database and the host itself stop working.

To prevent this, it is strongly recommended to create a fixed-size image file and mount it on `configs/` before the first `make up`, and another on `incoming/`. The total size and the number of uploaded files are then bounded by the image, and a full image affects nothing but its directory. The quick start in the [README](../README.md#quick-start) includes these steps.

Run the following in the repository directory. This example creates a 256 MB image.

```sh
sudo fallocate -l 256M tftpd-hpa/configs.img
sudo mkfs.ext4 -m 0 tftpd-hpa/configs.img
sudo mkdir -p tftpd-hpa/tftpboot/configs
echo "$PWD/tftpd-hpa/configs.img $PWD/tftpd-hpa/tftpboot/configs ext4 loop,noatime,nodev,nosuid,noexec 0 2" | sudo tee -a /etc/fstab
sudo systemctl daemon-reload
sudo mount "$PWD/tftpd-hpa/tftpboot/configs"
sudo chown 1000:10001 tftpd-hpa/tftpboot/configs
sudo chmod 2770 tftpd-hpa/tftpboot/configs
```

Then the same for `incoming/`, with an image file of its own:

```sh
sudo fallocate -l 256M tftpd-hpa/incoming.img
sudo mkfs.ext4 -m 0 tftpd-hpa/incoming.img
sudo mkdir -p tftpd-hpa/tftpboot/incoming
echo "$PWD/tftpd-hpa/incoming.img $PWD/tftpd-hpa/tftpboot/incoming ext4 loop,noatime,nodev,nosuid,noexec 0 2" | sudo tee -a /etc/fstab
sudo systemctl daemon-reload
sudo mount "$PWD/tftpd-hpa/tftpboot/incoming"
sudo chown 1000:10001 tftpd-hpa/tftpboot/incoming
sudo chmod 2770 tftpd-hpa/tftpboot/incoming
```

Always run `chown` and `chmod` after `mount`. The owner, 1000, is tftpd-hpa. The group, 10001, is the users with the role `admin` who log in over SSH. The commands change the directory inside the image, and the directory underneath stays owned by root. That way, when the image is not mounted, uploads simply fail instead of landing on the host's disk.

If you mount the image after the stack has started, apply it to the containers with `docker compose restart tftpd-hpa openssh`. The OpenSSH container mounts `configs/` and `incoming/` too.

Instead of the image file, you can mount another filesystem of its own on `configs/` or `incoming/`, such as a partition or a logical volume of LVM (section 9.1 of the [basic design](design/09-resources.md) puts both on logical volumes of the NVMe). Mount it with the same options, and do the `chown` and `chmod` after `mount` in the same way. A directory of another filesystem bound onto them does not limit the space.

`make host_check` checks these steps for both directories:

- the owner and the mode
- that a filesystem of its own is mounted there with these options
- the line in `/etc/fstab`
- when the stack is running, that the containers see the mount

If you start the stack without these steps, Docker creates `configs/` and `incoming/` owned by root, and uploads fail. You can allow them with the `chown` and `chmod` above, but that leaves uploads with no space limit and is not recommended.

## Limit for a single file

`TFTP_UPLOAD_MAX_BYTES` in `.env` is the size limit, in bytes, for one uploaded file. The value in `.env.sample` is 16 MB. Apply a change with `make up`.

- This does not limit the total. It cannot stop someone from uploading many small files, so use it together with the image file above.
- An upload over the limit does not get an error. It times out on the device. A file cut off at the limit stays in `configs/` or `incoming/`, and you have to delete it by hand. The server log does not record that the upload was cut off.
- The limit does not apply to downloads from `firmware/`.

## Things to know

- TFTP cannot make directories. When a device uploads into a directory of its own, such as `incoming/<device>/` or `configs/<device>/`, that directory has to be there before the first upload, or the upload fails. Which directory a device uses depends on its settings. Make it on the Docker host with the same owner and mode as its parent:

  ```sh
  sudo install -d -o 1000 -g 10001 -m 2770 tftpd-hpa/tftpboot/incoming/core-switch
  ```

  `make host_check` and `bin/check_services.sh` give a WARN for:

  - a directory under `configs/` or `incoming/` that `in.tftpd` cannot write in, or that does not have the group 10001 with setgid
  - a directory under `firmware/` that `in.tftpd` cannot enter
  - a file in `firmware/` or `configs/` that `in.tftpd` cannot read

- Transfer files in binary mode. Some clients, such as the `tftp` command on Linux, default to text (netascii) mode (pass `-m binary` to the tftp-hpa client, and `-i` to `tftp` on Windows).
- The server replies from a UDP port other than 69. The firewall on a PC may not take that reply as an answer to the request, and block it. The client then times out, and `tftpd-hpa/log/tftpd.log` shows the same request again every few seconds. An upload leaves an empty file in `configs/` or `incoming/`; remove it by hand. When you try from a PC, check that its firewall lets in UDP from the Koitohan host. On WSL2 with mirrored networking, the Hyper-V firewall of Windows decides what reaches WSL. Allow it from PowerShell as an administrator, for example:

  ```powershell
  New-NetFirewallHyperVRule -Name KoitohanTftp -DisplayName 'Koitohan TFTP' -Direction Inbound -VMCreatorId '{40E0AC32-46A5-438A-A0B2-2B479E8F2E90}' -Protocol UDP -RemoteAddresses <host address>
  ```

  With `tftp` on Windows, Windows Defender Firewall may block the reply (for example, when the network profile is Public). `tftp` then ends with "Connect request failed". Allow it from PowerShell as an administrator, for example:

  ```powershell
  New-NetFirewallRule -Name KoitohanTftpClient -DisplayName 'Koitohan TFTP client' -Direction Inbound -Program "$env:SystemRoot\System32\tftp.exe" -Protocol UDP -RemoteAddress <host address> -Action Allow
  ```
- `firmware/` has no limit on its size like those of `configs/` and `incoming/`. It sits directly on the disk of the Docker host, or on its logical volume when the data is on the [NVMe](storage.md). Check the free space before you put large firmware images there.
- The transfers are recorded in `tftpd-hpa/log/tftpd.log`, with the kind of the request (`RRQ` for a download, `WRQ` for an upload), the address of the requester and the file name. An error sent back to a device is recorded too, with its address (`sending NAK (1, File not found) to <address>`, for example). `docker compose logs tftpd-hpa` shows the same.
