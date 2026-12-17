# データを NVMe に置く

[English](storage.md)

NVMe のある Raspberry Pi では、データを NVMe に、システムを SD カードに置けます。ログと LDAP ディレクトリは毎日書き込まれ、SD カードは書き込みで劣化します。データが NVMe にあれば、SD カードが壊れたときも、OS の版を上げるときも、SD カードを替えるだけで済み、データは残ります。

これは Docker ホストの側の選択肢です。Koitohan の本体は、NVMe も LVM も必要としません。データはリポジトリの中のいまのパスに置いたまま、それぞれに LVM の論理ボリュームをマウントします。`compose.yaml` もスクリプトも、データがどのディスクにあるかを知りません。SD カードを使わないサーバーでは、ここの作業は要りません。設計は「[基本設計書](design/09-resources.md)」の 9.1 節にあります。

NVMe の代わりに、USB でつなぐ SSD も同じように使えます。`/dev/nvme0n1` ではなく `/dev/sda` に見えるので、以下のコマンドはその名前に読み替えてください。ケースは、USB の変換チップが Linux で動くと知られているものを選び、電源は 5A のものを使います(USB の端子から SSD が必要とする電流を出せるようになります)。

リポジトリが SD カードの上にあり、データが NVMe にも USB のディスクにもないあいだは、`make host_check` が `WARN storage:` の行を出します。

## レイアウト

NVMe の全体を LVM の1つの物理ボリュームにし、ボリュームグループを1つ(`koitohan`)作ります。ディレクトリごとに論理ボリュームを分けるので、1つが溢れてもほかは止まりません。たとえば、ログで溢れても、LDAP ディレクトリには書き込めます。

| 論理ボリューム | マウントポイント              | 大きさ |
| -------------- | ----------------------------- | -----: |
| `docker`       | `/var/lib/docker`             |    16G |
| `containerd`   | `/var/lib/containerd`         |    16G |
| `varlog`       | `/var/log`                    |     4G |
| `ldap-data`    | `openldap/data`               |     2G |
| `ldap-config`  | `openldap/config`             |   256M |
| `syslog`       | `syslog-ng/log`               |    28G |
| `radius`       | `freeradius/log`              |     2G |
| `tftplog`      | `tftpd-hpa/log`               |     1G |
| `configs`      | `tftpd-hpa/tftpboot/configs`  |     1G |
| `incoming`     | `tftpd-hpa/tftpboot/incoming` |     1G |
| `firmware`     | `tftpd-hpa/tftpboot/firmware` |     4G |
| `backup`       | `/var/backups/koitohan`       |     2G |

`/` で始まらないパスは、リポジトリ(`/srv/koitohan`)の中です。NVMe の残りはボリュームグループに余らせておき、足りなくなった論理ボリュームをあとで広げます(「[論理ボリュームを広げる](#論理ボリュームを広げる)」)。

- 設定(`.env`、`clients.conf`、`openssh/hostkeys/`、`openldap/peer/`)と、`make` が作るもの(`CA/` など)は SD カードに残します。新しい SD カードにはないので、[バックアップ](backup.ja.md)を取ってください。バックアップに入るのは設定で、`openldap/peer/` は入りません。[冗長構成](pair.ja.md)では、もう片方の台から取り直します。`make` が作るものは、`make` で作り直します。
- `/var` のうち NVMe に置くのは、`/var/lib/docker`、`/var/lib/containerd`、`/var/log` だけです。`/var/lib/dpkg` のパッケージのデータベースは、SD カードのシステムと対になっています。
- イメージとコンテナは、Docker のイメージストアによって、`/var/lib/docker` か `/var/lib/containerd` に置かれます。overlay2 なら前者、containerd のイメージストア(Docker 29 を新しく入れたときの既定)なら後者です。Docker の入れ方によらず同じレイアウトになるよう、両方を論理ボリュームにします。使われないほうは、ほとんど空のままです。
- `configs/` と `incoming/` には、[TFTP](tftp.ja.md#アップロード先の容量を制限する強く推奨) のイメージファイルの代わりに、論理ボリュームをマウントします。アップロードの総量は、それぞれの論理ボリュームの大きさで制限されます。
- バックアップはリポジトリの外に置きます。リポジトリの `rm -rf` や `git clean -fdx` は、マウントポイントで止まらないので、バックアップを巻き込まないためです。NVMe も壊れることがあるので、ホストの外にも写しを置いてください。

## 稼働中の Koitohan を NVMe に移す

リポジトリのディレクトリで、スタックを動かすユーザーとして実行します。手順 3 から手順 8 までスタックが止まり、そのあいだ、機器にはローカルのアカウントでしかログインできません。新しいホストでは、この手順ではなく「[新しいホストで](#新しいホストで)」に従ってください。

1. LVM を入れ、論理ボリュームを作ります。**NVMe の中身はすべて消えます。** 先に `lsblk` で、`/dev/nvme0n1` が NVMe であることを確かめてください(USB のディスクなら `/dev/sda`)。

   ```sh
   sudo apt install lvm2
   sudo wipefs -a /dev/nvme0n1p* /dev/nvme0n1   # パーティション、ディスクの順。パーティションがなければ前者は省く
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

2. バックアップを取り、ホストの外に写します(「[バックアップと復元](backup.ja.md)」)。置き場所には、バックアップの論理ボリュームを使えます。

   ```sh
   sudo mkdir -p /var/backups/koitohan
   sudo mount /dev/koitohan/backup /var/backups/koitohan
   sudo rmdir /var/backups/koitohan/lost+found
   sudo chown "$USER": /var/backups/koitohan
   sudo chmod 700 /var/backups/koitohan
   bin/backup.sh /var/backups/koitohan
   ```

3. 写すあいだに書き込まれないよう、スタックと Docker を止めます。

   ```sh
   make down
   sudo systemctl stop docker.socket docker.service containerd.service
   ```

4. 各ディレクトリを、対応する論理ボリュームに写します。`rsync -a` は、ファイルとディレクトリ自身の所有者とパーミッション(たとえば `firmware/` と `configs/` の `2770`)を保ち、git が追跡している `.gitkeep` も写します。`mkfs.ext4` が作る `lost+found` は消します。残すと、`make host_check` が所有者の違うファイルとして数えるためです。`configs/` は、いまマウントされているイメージファイルの中身を写します。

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

   `incoming/` は新しいディレクトリで、写すものがありません。論理ボリュームに所有者とパーミッションを与え、マウントポイントを root の所有で作ります。

   ```sh
   sudo mount /dev/koitohan/incoming /mnt/koitohan \
     && sudo rmdir /mnt/koitohan/lost+found \
     && sudo chown 1000:10001 /mnt/koitohan \
     && sudo chmod 2770 /mnt/koitohan
   sudo umount /mnt/koitohan
   sudo mkdir -p tftpd-hpa/tftpboot/incoming
   ```

   `/var/lib/docker` と `/var/lib/containerd` は、写さずに空から始めても構いません(`copy_to` を飛ばします)。その場合は、次の `make up` で Docker がイメージをビルドし直し、取得し直します。`/var/log` は写してください。パッケージがインストールのときに中にディレクトリを作っていて、それを作り直すものはありません。

5. 起動のときに論理ボリュームをマウントするようにします。まず、`/etc/fstab` の `configs.img` の行をコメントにします。**残さないでください。** `configs/` の行が2つあると、systemd は1つ目のイメージファイルをマウントし、論理ボリュームの行はジャーナルに一言残すだけで捨てます。`make host_check` が警告します。

   ```sh
   sudo sed -i '\|/tftpd-hpa/configs\.img |s|^|# |' /etc/fstab
   grep configs /etc/fstab      # configs.img の行が "# " で始まっていること
   ```

   続いて、論理ボリュームの行を足します。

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

   `nofail` があるので、NVMe が壊れても OS は起動し、SSH でログインして直せます。`/var/lib/docker` と `/var/lib/containerd` には `noexec` を付けません。コンテナはそこからプログラムを実行します。

6. Docker と containerd が、マウントを待ってから起動するようにします。これがないと、NVMe のマウントより先に Docker が起動することがあり、コンテナはマウントポイントの下の空のディレクトリを使い始めます。OpenLDAP は空の LDAP ディレクトリを新しく作り、すべてのログインが拒否されます。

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

   containerd は別のサービスなので、同じ設定が要ります。ないと、NVMe のマウントより先に起動して、イメージを SD カードに置くことがあります。どれかがマウントされていなければ、Docker は起動しません。それが狙いです。起動しないスタックには気づけますが、空のディレクトリの上で動くスタックには気づけません。

7. 再起動します。`/var/log` も含めてすべてがマウントされ、起動のときの順序が働くことも確かめられます。

   ```sh
   sudo reboot
   ```

8. 確かめてから、スタックを起動します。

   ```sh
   findmnt -n -o TARGET,SOURCE | grep koitohan
   make host_check      # "OK storage: the data is on nvme0n1"、"OK docker.service: waits for the mounts on 9 paths"、"OK containerd.service: waits for the mount on /var/lib/containerd"
   make up
   bin/check_services.sh
   ```

   機器から RADIUS でログインできること、機器のログが `syslog-ng/log/Hosts/` に届くことも確かめてください。

### 新しいホストで

NVMe か USB の SSD のある Raspberry Pi に、Koitohan を初めて組むときの手順です。OS を入れるところから、スタックを起動するところまでを書いています。[クイックスタート](../README.ja.md#クイックスタート)の代わりに、この手順を進めてください。

以下では、リポジトリを `/srv/koitohan` に置きます。論理ボリュームはリポジトリのパスにマウントするので、ほかの場所に置くときは、`/srv/koitohan` をすべてそのパスに読み替えてください。

1. SD カードに、Raspberry Pi Imager で Raspberry Pi OS Lite(64-bit)を書き込みます。Imager で、ホスト名、ユーザー、SSH、ネットワークを設定します。[冗長構成](pair.ja.md)にするときは、2台で違うホスト名にしておくと、ログでどちらの台かを見分けられます。

2. 起動したら、ログインして OS を新しくし、再起動の要る設定を済ませます。

   ```sh
   sudo apt update && sudo apt full-upgrade
   sudo sed -i '1 s/$/ cgroup_enable=memory/' /boot/firmware/cmdline.txt
   ```

   2行目は、cgroup の memory コントローラを有効にします。[SSH](ssh.ja.md) の利用者作業用コンテナのメモリの上限に要ります。

   Raspberry Pi 5 に RTC の電池を載せているときは、充電を有効にします。

   ```sh
   printf '\n[all]\ndtparam=rtc_bbat_vchg=3000000\n' | sudo tee -a /boot/firmware/config.txt
   ```

   そのあと再起動します。

   ```sh
   sudo reboot
   ```

3. Docker と LVM を入れ、Docker を止めます。まず、[Docker の手順](https://docs.docker.com/engine/install/debian/)のとおりに、apt のリポジトリを足して Docker を入れます。最後の `sudo docker run hello-world` は、実行しても構いません。それが終わったら、次に進みます。

   ```sh
   sudo apt install lvm2
   sudo usermod -aG docker "$USER"
   sudo systemctl stop docker.socket docker.service containerd.service
   ```

   Docker を止めるのは、Docker が使うディレクトリ(`/var/lib/docker` と `/var/lib/containerd`)に、手順 6 で論理ボリュームをマウントするためです。手順 7 の再起動まで止めたままにします。

   `usermod` を反映するため、一度ログアウトして、ログインし直します。tmux や screen を使っているときは、それも終わらせてからログアウトします(tmux なら `tmux kill-server`)。残しておくと、その中のシェルは `docker` グループに入らないままです。ログインし直したら、次が `docker` を含む行を表示することを確かめます。

   ```sh
   id -nG | grep -w docker
   ```

4. 論理ボリュームを作ります(大きさは「[レイアウト](#レイアウト)」の表のとおりです)。**NVMe の中身はすべて消えます。** `lsblk` で NVMe の名前を確かめ、`DISK` に入れます。NVMe なら `/dev/nvme0n1`、USB でつないだ SSD なら `/dev/sda` のような名前です。SD カード(`/dev/mmcblk0`)を指定しないでください。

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

   NVMe にパーティションがあるときは、`wipefs` の前に `sudo wipefs -a ${DISK}p*`(USB の SSD なら `${DISK}?*`)で消し、`sudo blockdev --rereadpt "${DISK}"` を実行します。

5. リポジトリを clone します。

   ```sh
   sudo mkdir /srv/koitohan
   sudo chown "$USER": /srv/koitohan
   git clone https://github.com/jolly-jive/Koitohan.git /srv/koitohan
   cd /srv/koitohan
   ```

   以降は、このディレクトリで実行します。

6. 論理ボリュームをマウントします。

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

   - はじめの4行は、パッケージがインストールのときに `/var/log` の中に作ったディレクトリを、新しい論理ボリュームに写します。作り直すものはありません。
   - `mkdir` は、clone した直後のリポジトリと新しい SD カードにないマウントポイントを、root の所有で作ります。
   - `/etc/fstab` の行で、起動のときに論理ボリュームがマウントされます。`nofail` があるので、NVMe が壊れても OS は起動し、SSH でログインして直せます。`/var/lib/docker` と `/var/lib/containerd` には `noexec` を付けません。コンテナはそこからプログラムを実行します。
   - `docker.service.d` と `containerd.service.d` の設定で、Docker と containerd は、マウントを待ってから起動します。どれかがマウントされていなければ起動しません。これがないと、NVMe のマウントより先に Docker が起動することがあり、コンテナはマウントポイントの下の空のディレクトリを使い始めます。OpenLDAP は空の LDAP ディレクトリを新しく作り、すべてのログインが拒否されます。起動しないスタックには気づけますが、空のディレクトリの上で動くスタックには気づけません。
   - `journald.conf.d` の設定で、systemd のジャーナルを `/var/log`(NVMe)に残します。Raspberry Pi OS は、SD カードを守るため、既定ではメモリに置きます(「[ジャーナルを残す](#ジャーナルを残す)」)。
   - 最後の行が `12` なら、すべての論理ボリュームがマウントされています。

   続いて、論理ボリュームに、所有者とパーミッションを与えます。`mkfs.ext4` が作る `lost+found` を消し、git が追跡しているファイル(`.gitkeep`)を置き直します。OpenLDAP のディレクトリの所有者は、OpenLDAP が起動のときに整えます。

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

   - `freeradius/log` は、FreeRADIUS の実行ユーザー(uid 101)のものにします。書けないと、ログインを記録できず、すべての要求を拒否します。
   - `firmware/`、`configs/`、`incoming/` は、`in.tftpd`(uid 1000)とロール `admin`(GID 10001)のものにします([TFTP](tftp.ja.md))。アップロードの総量は、`configs/` と `incoming/` の論理ボリュームの大きさで制限されます。
   - `/var/backups/koitohan` は、バックアップの置き場所です(「[バックアップと復元](backup.ja.md)」)。自分だけが入れるようにします。
   - 最後の行が何も出さなければ、リポジトリは元どおりです。

7. 再起動します。起動のときにすべてがマウントされ、Docker がそれを待ってから起動することを確かめられます。

   ```sh
   sudo reboot
   ```

8. Koitohan を設定します。

   ```sh
   cd /srv/koitohan
   cp .env.sample .env
   $EDITOR .env
   make
   $EDITOR freeradius/config/clients.conf
   ```

   - `.env` の項目は「[設定](configuration.ja.md)」にあります。
   - `make` は、証明書、LDIF、FreeRADIUS の LDAP の設定、sshd のホスト鍵、logrotate の設定を作り、`clients.conf.sample` から `freeradius/config/clients.conf` を作ります。サンプルのクライアントを、自分の機器に書き換えてください。

   続けて、ログを切り替える logrotate の設定を置きます(「[ローテーション](logs.ja.md#ローテーション)」)。

   ```sh
   sudo install -m 644 -o root -g root logrotate/koitohan /etc/logrotate.d/koitohan
   ```

9. 確かめて、スタックを起動します。

   ```sh
   make host_check
   make up
   bin/check_services.sh
   ```

   - `make host_check` は、すべて `OK` か `SKIP` になるはずです。`storage`、`docker.service`、`containerd.service` の行で、データが NVMe にあり、Docker がマウントを待つことがわかります。
   - 最初の `make up` は、イメージを取得してビルドするので、時間がかかります。

10. ユーザーを登録し(「[ユーザーとロール](configuration.ja.md#ユーザーとロール)」)、機器から RADIUS でログインできること、機器のログが `syslog-ng/log/Hosts/` に届くことを確かめます。続けて、バックアップを毎日取るように設定します(「[バックアップと復元](backup.ja.md#毎日実行する)」)。

### 移したあと

以前の中身は、SD カードの上、マウントポイントの下に残っています。問題がないと確信できるまで残しておき、そのあとで消して SD カードを空けます。`/` を bind マウントすると、上にマウントされたものを除いた、下のディレクトリが見えます。

```sh
sudo mkdir -p /mnt/sd
sudo mount --bind / /mnt/sd
ls -la /mnt/sd/srv/koitohan/openldap/data    # 以前の中身
```

1. 論理ボリュームに写したディレクトリ(`openldap/data`、`openldap/config`、`syslog-ng/log`、`freeradius/log`、`tftpd-hpa/log`、`tftpd-hpa/tftpboot/configs`、`tftpd-hpa/tftpboot/firmware`、`/var/lib/docker`、`/var/lib/containerd`、`/var/log`)の下を、それぞれ `sudo find /mnt/sd<パス> -mindepth 1 -delete` で消します。消す前に、パスを1つずつ確かめてください。ただし、次の2つは残します。
   - `tftpd-hpa/tftpboot/configs`: root の所有の空のディレクトリのままにします([TFTP](tftp.ja.md#アップロード先の容量を制限する強く推奨))。
   - `/var/log`: そのままにします。NVMe がないときにホストが使い、新しい NVMe に写す元にもなります。
2. `sudo umount /mnt/sd` を実行します。
3. イメージファイルを消します(`sudo rm tftpd-hpa/configs.img`)。

ディレクトリ自体は残してください。マウントポイントです。

### NVMe に移したあとで `incoming/` を足す

`incoming/`([TFTP](tftp.ja.md))ができる前に移した Koitohan には、その論理ボリュームがありません。作って、`/etc/fstab` と、Docker がマウントを待つ設定(`docker.service.d/koitohan-mounts.conf`)に足します。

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
make host_check      # "OK docker.service: waits for the mounts on 9 paths"(/var/lib/containerd の論理ボリュームがなければ 8)
```

`sed` は1回だけ実行します。実行するたびにパスが足されます。`make up` が、新しいマウントで tftpd-hpa と OpenSSH を作り直します。マウントの前に、この版ですでに作り直していた場合は、代わりに `docker compose restart tftpd-hpa openssh` を実行します。

### NVMe に移したあとで `/var/lib/containerd` を足す

以前の版のこのガイドで移した Koitohan には、`/var/lib/containerd` の論理ボリュームがありません。overlay2 ならこのディレクトリはほとんど空ですが、Docker が containerd のイメージストアに切り替わると、イメージがここに移ります。そのため、同じく論理ボリュームにします。作って、スタック、Docker、containerd を止めて写し、`/etc/fstab` と、Docker と containerd がマウントを待つ設定に足します。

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

`sed` は1回だけ実行します。再起動したら、次を実行します。

```sh
make host_check      # "OK docker.service: waits for the mounts on 9 paths" と "OK containerd.service: waits for the mount on /var/lib/containerd"
make up
```

そのあと、SD カードの上の `/var/lib/containerd` の下に残ったものを、「[移したあと](#移したあと)」と同じ要領で消します。

### ジャーナルを残す

Raspberry Pi OS は、SD カードを守るため、systemd のジャーナルをメモリに置きます(`/usr/lib/systemd/journald.conf.d/40-rpi-volatile-storage.conf` の `Storage=volatile`)。ホストを再起動すると消え、Docker がコンテナのログをジャーナルに送っていれば、それも消えます(「[ログ](logs.ja.md#コンテナの標準出力)」)。`/var/log` が NVMe にあるなら、ファイルに残します。`40-` より後ろに並ぶ名前の設定が優先されます。

```sh
sudo mkdir -p /etc/systemd/journald.conf.d
printf '[Journal]\nStorage=persistent\n' | sudo tee /etc/systemd/journald.conf.d/50-koitohan-persistent.conf
sudo systemctl restart systemd-journald
sudo journalctl --flush
journalctl --disk-usage
```

journald は、ファイルシステムの 10%(`varlog` なら約 400M)に収まるよう、古いものから消します。NVMe がないあいだは、`/var/log` が SD カードの上のディレクトリになり、ジャーナルもそこに書かれます。

## 論理ボリュームを広げる

各論理ボリュームの使用量は `df -h` で、ボリュームグループの残りは `sudo vgs koitohan` でわかります。論理ボリュームは、マウントしたまま広げられます。

```sh
sudo lvextend -r -L +8G koitohan/syslog
```

`-r` を付けると、ファイルシステムも一緒に広がります。

## NVMe がマウントされていないとき

NVMe が壊れたときや、論理ボリュームがマウントされていないときは、Docker が起動しません。待っているマウントは `systemctl status docker` でわかります。このとき `/var/log` は SD カードの上のディレクトリなので、その起動のジャーナルはそこにあります。

- マウントできない論理ボリューム: `sudo journalctl -b -u '*.mount'` と `sudo fsck /dev/koitohan/<論理ボリューム>`。
- 新しい NVMe: 「[バックアップと復元](backup.ja.md)」の「[NVMe を替えた](backup.ja.md#nvme-を替えた)」に従います。

論理ボリュームが欠けたまま、スタックを起動しないでください。OpenLDAP が SD カードの上に空の LDAP ディレクトリを作ります。
