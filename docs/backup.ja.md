# バックアップと復元

[English](backup.md)

`bin/backup.sh` は、Koitohan が作り直せないもの(設定、鍵、OpenLDAP の LDAP ディレクトリ)を、1つのアーカイブにまとめます。アーカイブとリポジトリがあれば、たとえば Raspberry Pi のストレージが壊れたときに、新しいホストで Koitohan を組み直せます。

## バックアップに入るもの

| アーカイブの中                       | 中身                                                                   |
| ------------------------------------ | ---------------------------------------------------------------------- |
| `.env`                               | 設定                                                                   |
| `freeradius/config/clients.conf`     | RADIUS のクライアントと共有シークレット                                |
| `openssh/hostkeys/`                  | OpenSSH のコンテナのホスト鍵                                           |
| `ldap/config.ldif`、`ldap/data.ldif` | LDAP ディレクトリの設定と中身(ユーザー、ロール、パスワード、ロック)    |
| `koitohan-backup.txt`                | バックアップを取った日時とホスト、リポジトリのコミット                 |

次のものは入れません。

- **ログ**(`syslog-ng/log/`、`freeradius/log/`、`tftpd-hpa/log/`)。Koitohan は2台の冗長構成を前提にしていて、機器は両方のサーバーにログを送ります。失ったサーバーのログは、もう片方に残っています。
- **`tftpd-hpa/tftpboot/firmware/`**。ファームウェアはベンダーから取り直せます。
- **`tftpd-hpa/tftpboot/configs/`**。機器と Koitohan のあいだでコンフィグをやり取りする場所で、長く置いておく場所ではありません。TFTP に届く相手なら誰でも読めます([TFTP](tftp.ja.md))。残しておきたいコンフィグは、別の場所に保管してください。TFTP からは返さない `incoming/` も入れません。受け取った履歴を残すことは、ログと同じく、Koitohan が約束するものではありません。その結果、アーカイブには機器のコンフィグも、その中の秘密も入りません。
- **`make` が作り直すもの**: `CA/` の証明書、LDIF、FreeRADIUS の LDAP 設定、syslog-ng の機器のネットワーク、logrotate の設定。証明書はスタックのコンテナ間でしか使わないので、CA が新しくなっても外には影響しません。
- **Docker ホストでの `sudo` の作業**(`configs/` と `incoming/` のイメージファイルや `/etc/fstab` など)。新しいホストでやり直します。

## バックアップを取る

スタックが起動している状態で、Docker ホストで `bin/backup.sh` を実行します。書き出す先のディレクトリを渡します。渡さなければ `/var/backups/koitohan` に書きます。SD カードを替えたあとに `bin/bootstrap.sh` が探す場所です(「[SD カードや NVMe を替えたとき](#sd-カードや-nvme-を替えたとき)」)。

`bin/backup.sh` はディレクトリを作りません。ディレクトリがないのは、そこにマウントするはずのディスクがマウントされていないことが多く、作ってしまうと、バックアップが何も言わずに SD カードへ書かれるからです。最初に1回だけ、自分だけが入れる形で作ってください。データを NVMe に置いたときは(「[データを NVMe に置く](storage.ja.md)」)、その手順で作ってあります。

```sh
sudo install -d -m 700 -o "$USER" -g "$USER" /var/backups/koitohan   # 最初に1回だけ
bin/backup.sh /var/backups/koitohan
```

`koitohan-<ホスト名>-<日付>-<時刻>.tar.gz` を、パーミッション 0600 で書き出します。スタックは止まりません。LDAP ディレクトリは `slapcat` で書き出していて、OpenLDAP が動いたままでも一貫した状態を読めます。

`-k` を付けると、新しいアーカイブを書き終えたあとで、同じディレクトリにある同じホストの古いアーカイブを消し、指定した数だけ残します。

```sh
bin/backup.sh -k 14 /var/backups/koitohan
```

### アーカイブの扱い

アーカイブは暗号化していません。機器の共有シークレット、ホスト鍵、ユーザーのパスワードのハッシュが、そのまま入っています。手に入れた人は、機器やユーザーに対して Koitohan になりすませます。

- こいとはん管理者だけが読める場所に置いてください。コピーするときも、パーミッション 0600 を保ってください。
- 暗号化された経路でコピーしてください(SSH を通した `scp` や `rsync` など)。
- Docker ホストの外にも置いてください。同じストレージにあるバックアップは、ストレージと一緒に失われます。

### 毎日実行する

`docker` を実行できるこいとはん管理者の crontab(`crontab -e`)に1行足します。`/path/to/koitohan` はリポジトリのディレクトリに書き換えてください。毎日 3 時 30 分にバックアップを取り、14 個を残し、出力をホストのジャーナルに送る例です。ディレクトリは先に作っておきます(「[バックアップを取る](#バックアップを取る)」)。

```
30 3 * * * /path/to/koitohan/bin/backup.sh -k 14 /var/backups/koitohan 2>&1 | logger -t koitohan-backup
```

結果は `journalctl -t koitohan-backup` で確かめます。成功すると `wrote <アーカイブ>` と出ます。

3 時 45 分にアーカイブを別のホストへコピーするなら、次のような行を足します。使う SSH の鍵はパスフレーズなしで使えるものになるので、相手のホストでできることを絞っておいてください。

```
45 3 * * * rsync -a /var/backups/koitohan/ backup-host:koitohan/ 2>&1 | logger -t koitohan-backup
```

## 新しいホストに復元する

リポジトリのディレクトリで、スタックを動かすユーザーとして実行します。`<アーカイブ>` はバックアップのパスです。

1. リポジトリを clone し、アーカイブに書いてあるコミットに切り替えます。新しいコミットでは、LDAP ディレクトリの組み立て方がバックアップのものと違う場合があります。

   ```sh
   git clone https://github.com/jolly-jive/Koitohan.git koitohan
   cd koitohan
   tar -x -O -z -f <アーカイブ> koitohan-backup.txt
   git checkout <コミット>
   ```

2. アーカイブから設定とホスト鍵を取り出し、`make` を実行します。`make` は、すでにあるホスト鍵をそのまま使い、証明書は新しく作ります。

   ```sh
   tar -x -z -f <アーカイブ> .env freeradius/config/clients.conf openssh/hostkeys
   make
   ```

3. [クイックスタート](../README.ja.md#クイックスタート)と [TFTP](tftp.ja.md#アップロード先の容量を制限する強く推奨) の `sudo` の作業をして、確かめます。

   ```sh
   make host_check
   ```

4. LDAP ディレクトリを読み込み、スタックを起動します。`bin/restore_ldap.sh` は、OpenLDAP のコンテナを起動せずに作り、空の永続データに LDAP ディレクトリを読み込んで、OpenLDAP が初期投入をやり直さないよう目印を置きます。

   ```sh
   bin/restore_ldap.sh <アーカイブ>
   make up
   ```

5. 機器から RADIUS でログインできること、ユーザーが SSH でログインできることを確かめます。ホスト鍵は以前と同じなので、ユーザーの手元で警告は出ません。

手順 1 で古いコミットに切り替えたときは、`git switch main` で追っているブランチに戻り、それ以降の変更を、稼働中の Koitohan と同じ手順で反映してください。

## SD カードや NVMe を替えたとき

データを NVMe に置いていると(「[データを NVMe に置く](storage.ja.md)」)、SD カードを替えれば設定が、NVMe を替えれば LDAP ディレクトリが失われます。`bin/bootstrap.sh` は、欠けているものだけをバックアップから戻し、あるものには触れません。状態は、`.env` があるかと、LDAP ディレクトリがあるかで決まります。

|                    | LDAP ディレクトリがある                  | LDAP ディレクトリが空                                         |
| ------------------ | ---------------------------------------- | ------------------------------------------------------------- |
| **`.env` がある**  | 1: 何もしない                            | 2: NVMe を替えた。LDAP ディレクトリを戻す                     |
| **`.env` がない**  | 3: SD カードを替えた。設定を戻す         | 4: 新しい台、または両方を替えた。設定、続いて LDAP ディレクトリ |

- 設定は、`.env`、`freeradius/config/clients.conf`、`openssh/hostkeys/` です。
- 3 では、`/var/backups/koitohan` のいちばん新しいアーカイブを使います。NVMe の上にあり、残っているからです。毎日のバックアップをここに書かせておくのは、このためです(「[毎日実行する](#毎日実行する)」)。最後のバックアップのあとに変えた設定は失われます。NVMe の LDAP ディレクトリはどのバックアップより新しいので、触れません。
- 2 と 4 では、NVMe の上のアーカイブも失われています。Docker ホストの外の写しを、`/var/backups/koitohan/bootstrap/` に1つだけ置いてください。置くことが「これを戻してよい」という意思表示になります。
- 見つけたものと、することを表示し、`yes` と打つまで何も変えません。アーカイブと違う設定は、それぞれに `y` と答えたときだけ戻し、置き換えたファイルは `<名前>.bootstrap-<日付>-<時刻>` として残します。添えられる手がかりを見てください。サンプルと同じ `clients.conf` や、バックアップより新しいホスト鍵は、先に `make` を実行したためです。
- `/etc/fstab` のファイルシステムがマウントされていないとき、または LVM のボリュームがあるのに `openldap/data` がマウントポイントでないときは、止まります。LDAP ディレクトリが空に見え、SD カードの上に戻してしまうためです。
- スタックが起動したら、`bootstrap/` のアーカイブは消してください。次のときに、戻してよいものと取り違えないためです。
- アーカイブがほかの場所にあれば、そのディレクトリを渡します: `bin/bootstrap.sh <ディレクトリ>`。
- `.env.sample` にある変数が `.env` になければ、知らせます(以前の版のアーカイブで起きます)。書き足しはしません。
- イメージ(`/var/lib/docker` か `/var/lib/containerd`)が失われたとき(NVMe を替えたとき、新しい台)は、最初の `make up` がイメージを取り直し、ビルドし直します。インターネットにつながっている必要があります。取りに行く先は、Docker Hub(`alpine` と FreeRADIUS の土台のイメージ)、`lscr.io`(syslog-ng)、Alpine のパッケージのミラー、`www.openwall.com`(OpenSSH が使う passwdqc のソース)です。どれかが応えないと `make up` は止まります。たいていは、もう一度実行すれば通ります。

### SD カードを替えた

SD カードが壊れたときや、OS を入れ直すときの手順です。NVMe の論理ボリューム(LDAP ディレクトリ、ログ、Docker のイメージ、ファームウェア、バックアップ)は、そのまま使います。SD カードにあった設定(`.env`、`clients.conf`、ホスト鍵)は、NVMe の上のいちばん新しいアーカイブから戻します。そのアーカイブのあとに変えた設定は失われます。

**NVMe を初期化するコマンド(`pvcreate`、`vgcreate`、`lvcreate`、`mkfs`)は実行しないでください。NVMe の中身が消えます。** この手順には出てきません。

以下では、リポジトリを `/srv/koitohan` に置きます。以前と違うパスに置いていたときは、`/srv/koitohan` をすべて以前のパスに読み替えてください。論理ボリュームは、リポジトリのパスにマウントします。

[冗長構成](pair.ja.md)の台なら、もう片方の台とファイルをコピーし合えるようにしておきます。途中で、CA の証明書を互いに渡します。たとえば scp を使うのであれば、この台からもう片方の台へ SSH でログインできる必要があります。以前の SD カードにあった SSH の鍵は、新しい SD カードにはありません。

1. 新しい SD カードに、Raspberry Pi Imager で Raspberry Pi OS Lite(64-bit)を書き込みます。Imager で、ユーザー、SSH、ネットワークを設定します。
   - ユーザーは、以前と同じ名前にします。Imager で作る最初のユーザーは uid 1000 になり、NVMe の上のファイル(ログやバックアップ)の所有者と合います。
   - ホスト名は、以前と違っても構いません。証明書の `OU` と、バックアップのファイル名に入るだけです。[冗長構成](pair.ja.md)では、2台で違う名前にしておくと、ログでどちらの台かを見分けられます。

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
   sudo vgchange -ay koitohan
   sudo lvs koitohan
   ```

   最後の行で、論理ボリュームが以前のとおり並ぶことを確かめます。

   **ここから手順 8 の再起動まで、Docker を止めたままにし、ホストを再起動しないでください。** NVMe の `/var/lib/docker` には、古い SD カードで動いていたコンテナが残っています。Docker が起動すると、それらも起動し、まだないファイル(証明書や `clients.conf`)の代わりに、root 所有の空のディレクトリを作ります。そうなると、手順 6 の `make` が失敗します。設定を戻して `make` を実行すれば、古いコンテナも正しく起動します。

   `usermod` を反映するため、一度ログアウトして、ログインし直します。tmux や screen を使っているときは、それも終わらせてからログアウトします(tmux なら `tmux kill-server`)。残しておくと、その中のシェルは `docker` グループに入らないままです。ログインし直したら、次が `docker` を含む行を表示することを確かめます。

   ```sh
   id -nG | grep -w docker
   ```

4. リポジトリを clone します。

   ```sh
   sudo mkdir /srv/koitohan
   sudo chown "$USER": /srv/koitohan
   git clone https://github.com/jolly-jive/Koitohan.git /srv/koitohan
   cd /srv/koitohan
   ```

   以降は、このディレクトリで実行します。

5. 論理ボリュームをマウントします。新しい SD カードと clone した直後のリポジトリには、マウントポイントのうち4つ(`/var/backups/koitohan`、`openldap/data`、`tftpboot/configs`、`tftpboot/incoming`)がないので、root の所有で作ります。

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

   - `/etc/fstab` の行で、起動のときに論理ボリュームがマウントされます。`nofail` があるので、NVMe が壊れても OS は起動します。
   - `docker.service.d` と `containerd.service.d` の設定で、Docker と containerd は、マウントを待ってから起動します。どれかがマウントされていなければ起動しません。空のディレクトリの上でスタックが動き、OpenLDAP が空の LDAP ディレクトリを作るのを防ぎます。
   - `journald.conf.d` の設定で、systemd のジャーナルを `/var/log`(NVMe)に残します。Raspberry Pi OS は、既定ではメモリに置きます。
   - 最後の行が `12` なら、すべての論理ボリュームがマウントされています。

6. 設定を戻し、`make` で残りを作ります。

   ```sh
   bin/bootstrap.sh
   ```

   `bin/bootstrap.sh` は、`State 3: the LDAP directory is here, the settings are not (a new SD card?).` と表示し、`/var/backups/koitohan` のいちばん新しいアーカイブから、`.env`、`clients.conf`、`openssh/hostkeys` を戻すと示します。

   - ホスト名を変えたときは、`NOTE: taken on another host than this one` が出ます。そのままで構いません。
   - `NOTE: this repository is at another commit` が出たら、アーカイブを取ったときのコミットに合わせます。`no` と答えて止め、`git checkout <アーカイブのコミット>` を実行してから、`bin/bootstrap.sh` をやり直します。`<アーカイブのコミット>` は、`taken` で始まる行の `at commit` のあとにあるものです。`NOTE` の行の括弧の中は、いまのリポジトリのコミットなので、使いません。
   - 古いコンテナや root 所有のディレクトリのことで止まったら、Docker が起動してしまっています。表示されたコマンドで片付けてから、やり直します。

   よければ `yes` と答えます。そのあと、次を実行します。

   ```sh
   make
   ```

   `make` は、新しい CA と証明書を作ります。終わったら、ログを切り替える logrotate の設定を置きます。SD カードの上にあったので、失われています。

   ```sh
   sudo install -m 644 -o root -g root logrotate/koitohan /etc/logrotate.d/koitohan
   ```

7. [冗長構成](pair.ja.md)の台なら、起動する前に、CA の証明書を互いに渡し直します。`make` でこの台の CA が新しくなり、もう片方の台の CA(`openldap/peer/ca.pem`)はアーカイブに入っていないためです。`<もう片方の台>` は、そのアドレスです。

   ```sh
   scp <もう片方の台>:/srv/koitohan/CA/default-ca.pem openldap/peer/ca.pem
   scp CA/default-ca.pem <もう片方の台>:/srv/koitohan/openldap/peer/ca.pem
   openssl x509 -noout -fingerprint -sha256 -in CA/default-ca.pem
   openssl x509 -noout -fingerprint -sha256 -in openldap/peer/ca.pem
   ```

   もう片方の台でも同じ2つを表示し、この台の `CA/default-ca.pem` と向こうの `openldap/peer/ca.pem`、向こうの `CA/default-ca.pem` とこの台の `openldap/peer/ca.pem` が、それぞれ同じであることを確かめます。

   1台の構成なら、この手順は飛ばします。

8. 再起動します。起動のときにすべてがマウントされ、Docker がそれを待ってから起動することを確かめられます。

   ```sh
   sudo reboot
   ```

9. 確かめて、スタックを起動します。

   ```sh
   cd /srv/koitohan
   make host_check
   make up
   bin/check_services.sh
   ```

   - `make host_check` は、すべて `OK` か `SKIP` になるはずです。`storage`、`docker.service`、`containerd.service` の行で、データが NVMe にあり、Docker がマウントを待つことがわかります。
   - 以前のコンテナが NVMe に残っていて、再起動のときに Docker と一緒に起動しています。そのため、`make up` は `Running` とだけ表示することがあります。そのままで構いません。
   - [冗長構成](pair.ja.md)の台なら、この時点の `bin/check_services.sh` は `WARN pair: cannot read the other host` を出します。もう片方の台が、まだ新しい CA を読み込んでいないためです。もう片方の台で `make down && make up` を実行して、読み込ませます。そのあと、両方の台の `bin/check_services.sh` が `OK pair: the same ... entries as the other host` を出すことを確かめます。

10. 機器から RADIUS でログインできること、機器のログが `syslog-ng/log/Hosts/` に届くことを確かめます。ユーザーが SSH でログインしても、ホスト鍵は以前と同じなので、警告は出ません。

    手順 6 で古いコミットに切り替えたときは、`git switch main` で追っているブランチに戻り、それ以降の変更を、稼働中の Koitohan と同じ手順で反映してください。

古い SD カードは、問題がないと確信できるまで取っておきます。挿し直せば、以前の状態に戻せます。

### NVMe を替えた

NVMe が壊れて、新しい NVMe に替えたときの手順です。SD カードの OS と設定(`.env`、`clients.conf`、ホスト鍵、`/etc/fstab` の行、Docker の設定)は、そのまま使います。NVMe にあった LDAP ディレクトリは、Docker ホストの外のアーカイブから戻します。ログ、Docker のイメージ、ファームウェア、NVMe の上のバックアップは失われます。

- [冗長構成](pair.ja.md)の台は、LDAP ディレクトリをアーカイブから戻さず、もう片方の台からすべて受け取ります。アーカイブは要りません。
- Docker のイメージは、最初の `make up` が取り直し、ビルドし直します。インターネットにつながっている必要があります(上の「イメージ」の項目)。

以下では、リポジトリが `/srv/koitohan` にあるものとします。コマンドは、そのディレクトリで、スタックを動かすユーザーとして実行します。

1. 新しい NVMe を取り付けて、起動します。論理ボリュームがマウントされないので、Docker は起動しません(そのように設定してあります)。念のため止めます。

   ```sh
   cd /srv/koitohan
   sudo systemctl stop docker.socket docker.service containerd.service
   ```

2. 論理ボリュームを作ります。**新しい NVMe の中身はすべて消えます。** `lsblk` で新しい NVMe の名前を確かめ、`DISK` に入れます。NVMe なら `/dev/nvme0n1`、USB でつないだ SSD なら `/dev/sda` のような名前です。SD カード(`/dev/mmcblk0`)を指定しないでください。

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

   新しい NVMe にパーティションがあるときは、`wipefs` の前に `sudo wipefs -a ${DISK}p*`(USB の SSD なら `${DISK}?*`)で消し、`sudo blockdev --rereadpt "${DISK}"` を実行します。

3. いまの `/var/log` を、新しい `varlog` の論理ボリュームに写します。NVMe がないあいだ、`/var/log` は SD カードの上のディレクトリで、ホストはそこに書いています。パッケージがインストールのときに作ったディレクトリも、そこにあります。

   ```sh
   sudo mkdir -p /mnt/koitohan
   sudo mount /dev/koitohan/varlog /mnt/koitohan \
     && sudo rmdir /mnt/koitohan/lost+found \
     && sudo rsync -aHAX --numeric-ids /var/log/ /mnt/koitohan/
   sudo umount /mnt/koitohan
   ```

4. 論理ボリュームをマウントします。`/etc/fstab` の行と Docker の設定は SD カードに残っているので、マウントするだけです。

   ```sh
   sudo mount -a
   findmnt -rn -o TARGET,SOURCE | grep -c koitohan
   ```

   最後の行が `12` なら、すべての論理ボリュームがマウントされています。

5. 新しい論理ボリュームに、所有者とパーミッションを与えます。`mkfs.ext4` が作る `lost+found` を消し、git が追跡しているファイル(`.gitkeep`)を置き直します。OpenLDAP のディレクトリの所有者は、OpenLDAP が起動のときに整えます。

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

   最後の行が何も出さなければ、リポジトリは元どおりです。

6. 再起動します。起動のときにすべてがマウントされ、Docker がそれを待ってから起動することを確かめられます。Docker は空の論理ボリュームの上で起動します。

   ```sh
   sudo reboot
   ```

7. LDAP ディレクトリを戻します。

   - 1台の構成: Docker ホストの外のアーカイブを1つだけ、`/var/backups/koitohan/bootstrap/` に写します。そこに置くことが「これを戻してよい」という意思表示になります。

     ```sh
     cd /srv/koitohan
     mkdir -p /var/backups/koitohan/bootstrap
     install -m 600 <アーカイブ> /var/backups/koitohan/bootstrap/
     bin/bootstrap.sh
     ```

     `bin/bootstrap.sh` は、`State 2: the settings are here, the LDAP directory is empty (a new NVMe?).` と表示し、アーカイブの LDAP ディレクトリを読み込むと示します。よければ `yes` と答えます。

   - [冗長構成](pair.ja.md)の台: アーカイブは使いません。次の手順の `make up` で、もう片方の台からすべてを受け取ります。

8. スタックを起動して、確かめます。

   ```sh
   cd /srv/koitohan
   make host_check
   make up
   bin/check_services.sh
   ```

   - `make host_check` は、すべて `OK` か `SKIP` になるはずです。
   - 最初の `make up` は、イメージを取り直してビルドするので、時間がかかります。
   - [冗長構成](pair.ja.md)の台は、もう片方の台から受け取り終わるまで使えません。終わったことは `docker compose logs -f openldap` の `received the data from the other host` でわかります。待つあいだ、OpenSSH が起動し直すことがあります。そのあと、両方の台の `bin/check_services.sh` が `OK pair: the same ... entries as the other host` を出すことを確かめます。

9. ファームウェアを `tftpd-hpa/tftpboot/firmware/` に置き直します。バックアップには入っていません。

10. `/var/backups/koitohan/bootstrap/` に写したアーカイブを消します。次に `bin/bootstrap.sh` を使うとき、戻してよいものと取り違えないためです。

    ```sh
    rm /var/backups/koitohan/bootstrap/*
    ```

11. 機器から RADIUS でログインできること、機器のログが `syslog-ng/log/Hosts/` に届くことを確かめます。

### 新しい台、または両方を替えた

SD カードと NVMe の両方を失ったとき、または新しい Raspberry Pi に組み直すときの手順です。設定(`.env`、`clients.conf`、ホスト鍵)と LDAP ディレクトリを、Docker ホストの外のアーカイブから戻します。ログ、Docker のイメージ、ファームウェアは失われます。

- [冗長構成](pair.ja.md)の台は、LDAP ディレクトリをアーカイブから戻さず、もう片方の台からすべて受け取ります。設定は、アーカイブから戻します。
- Docker のイメージは、最初の `make up` が取り直し、ビルドし直します。インターネットにつながっている必要があります(上の一覧の、イメージの項目)。

以下では、リポジトリを `/srv/koitohan` に置きます。

[冗長構成](pair.ja.md)の台なら、もう片方の台とファイルをコピーし合えるようにしておきます。途中で、CA の証明書を互いに渡します。たとえば scp を使うのであれば、この台からもう片方の台へ SSH でログインできる必要があります。以前の SD カードにあった SSH の鍵は、新しい SD カードにはありません。

1. 新しい SD カードに、Raspberry Pi Imager で Raspberry Pi OS Lite(64-bit)を書き込みます。Imager で、ユーザー、SSH、ネットワークを設定します。
   - ホスト名は、以前と違っても構いません。証明書の `OU` と、バックアップのファイル名に入るだけです。[冗長構成](pair.ja.md)では、2台で違う名前にしておくと、ログでどちらの台かを見分けられます。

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

4. 論理ボリュームを作ります。**NVMe の中身はすべて消えます。** `lsblk` で NVMe の名前を確かめ、`DISK` に入れます。NVMe なら `/dev/nvme0n1`、USB でつないだ SSD なら `/dev/sda` のような名前です。SD カード(`/dev/mmcblk0`)を指定しないでください。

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

5. リポジトリを clone し、アーカイブを取ったときのコミットに切り替えます。新しいコミットでは、LDAP ディレクトリの組み立て方がアーカイブのものと違う場合があります。`<アーカイブ>` は、Docker ホストの外から写したアーカイブのパスです。

   ```sh
   sudo mkdir /srv/koitohan
   sudo chown "$USER": /srv/koitohan
   git clone https://github.com/jolly-jive/Koitohan.git /srv/koitohan
   cd /srv/koitohan
   tar -x -O -z -f <アーカイブ> koitohan-backup.txt
   git checkout <表示されたコミット>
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
   - `/etc/fstab` の行で、起動のときに論理ボリュームがマウントされます。`nofail` があるので、NVMe が壊れても OS は起動します。
   - `docker.service.d` と `containerd.service.d` の設定で、Docker と containerd は、マウントを待ってから起動します。どれかがマウントされていなければ起動しません。空のディレクトリの上でスタックが動き、OpenLDAP が空の LDAP ディレクトリを作るのを防ぎます。
   - `journald.conf.d` の設定で、systemd のジャーナルを `/var/log`(NVMe)に残します。Raspberry Pi OS は、既定ではメモリに置きます。
   - 最後の行が `12` なら、すべての論理ボリュームがマウントされています。

   続いて、新しい論理ボリュームに、所有者とパーミッションを与えます。`mkfs.ext4` が作る `lost+found` を消し、git が追跡しているファイル(`.gitkeep`)を置き直します。OpenLDAP のディレクトリの所有者は、OpenLDAP が起動のときに整えます。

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

   最後の行が何も出さなければ、リポジトリは元どおりです。

7. 再起動します。起動のときにすべてがマウントされ、Docker がそれを待ってから起動することを確かめられます。Docker は空の論理ボリュームの上で起動します。

   ```sh
   sudo reboot
   ```

8. 設定を戻し、`make` で残りを作ります。アーカイブを1つだけ、`/var/backups/koitohan/bootstrap/` に写します。そこに置くことが「これを戻してよい」という意思表示になります。

   ```sh
   cd /srv/koitohan
   mkdir -p /var/backups/koitohan/bootstrap
   install -m 600 <アーカイブ> /var/backups/koitohan/bootstrap/
   bin/bootstrap.sh
   ```

   `bin/bootstrap.sh` は、`State 4: neither the settings nor the LDAP directory is here (a new host?).` と表示し、`.env`、`clients.conf`、`openssh/hostkeys` を戻すと示します。ホスト名を変えたときは、`NOTE: taken on another host than this one` も出ますが、そのままで構いません。よければ `yes` と答えます。そのあと、次を実行します。

   ```sh
   make
   ```

   `make` は、新しい CA と証明書を作ります。終わったら、ログを切り替える logrotate の設定を置きます。

   ```sh
   sudo install -m 644 -o root -g root logrotate/koitohan /etc/logrotate.d/koitohan
   ```

9. LDAP ディレクトリを戻します。

   - 1台の構成: `bin/bootstrap.sh` をもう一度実行します。`State 2: the settings are here, the LDAP directory is empty (a new NVMe?).` と表示し、アーカイブの LDAP ディレクトリを読み込むと示します。よければ `yes` と答えます。

     ```sh
     bin/bootstrap.sh
     ```

   - [冗長構成](pair.ja.md)の台: 戻しません。手順 11 の `make up` で、もう片方の台からすべてを受け取ります。その前に、CA の証明書を互いに渡し直します。`make` でこの台の CA が新しくなり、もう片方の台の CA(`openldap/peer/ca.pem`)はアーカイブに入っていないためです。`<もう片方の台>` は、そのアドレスです。

     ```sh
     scp <もう片方の台>:/srv/koitohan/CA/default-ca.pem openldap/peer/ca.pem
     scp CA/default-ca.pem <もう片方の台>:/srv/koitohan/openldap/peer/ca.pem
     openssl x509 -noout -fingerprint -sha256 -in CA/default-ca.pem
     openssl x509 -noout -fingerprint -sha256 -in openldap/peer/ca.pem
     ```

     もう片方の台でも同じ2つを表示し、この台の `CA/default-ca.pem` と向こうの `openldap/peer/ca.pem`、向こうの `CA/default-ca.pem` とこの台の `openldap/peer/ca.pem` が、それぞれ同じであることを確かめます。そのあと、もう片方の台で `make down && make up` を実行して、新しい CA を読み込ませます。

10. 確かめます。

    ```sh
    make host_check
    ```

    すべて `OK` か `SKIP` になるはずです。`storage`、`docker.service`、`containerd.service` の行で、データが NVMe にあり、Docker がマウントを待つことがわかります。

11. スタックを起動して、確かめます。

    ```sh
    make up
    bin/check_services.sh
    ```

    - 最初の `make up` は、イメージを取り直してビルドするので、時間がかかります。
    - [冗長構成](pair.ja.md)の台は、もう片方の台から受け取り終わるまで使えません。終わったことは `docker compose logs -f openldap` の `received the data from the other host` でわかります。待つあいだ、OpenSSH が起動し直すことがあります。そのあと、両方の台の `bin/check_services.sh` が `OK pair: the same ... entries as the other host` を出すことを確かめます。

12. ファームウェアを `tftpd-hpa/tftpboot/firmware/` に置き直します。バックアップには入っていません。

13. `/var/backups/koitohan/bootstrap/` に写したアーカイブを消します。次に `bin/bootstrap.sh` を使うとき、戻してよいものと取り違えないためです。

    ```sh
    rm /var/backups/koitohan/bootstrap/*
    ```

14. 機器から RADIUS でログインできること、ユーザーが SSH でログインできることを確かめます。ホスト鍵は以前と同じなので、ユーザーの手元で警告は出ません。

    手順 5 で古いコミットに切り替えたときは、`git switch main` で追っているブランチに戻り、それ以降の変更を、稼働中の Koitohan と同じ手順で反映してください。

## LDAP ディレクトリだけを復元する

LDAP ディレクトリが壊れたときや、大きな部分を誤って消したときは、空の OpenLDAP にバックアップの LDAP ディレクトリを読み込みます。いまの LDAP ディレクトリの中身はすべて失われるので、必ず事前に確認してください。

```sh
make down
sudo find openldap/data openldap/config -mindepth 1 ! -name .gitkeep -delete
bin/restore_ldap.sh <アーカイブ>
make up
```

`openldap/data/` か `openldap/config/` に何かが残っていると、`bin/restore_ldap.sh` は実行を断ります。

証明書は何もしなくて構いません。FreeRADIUS と OpenSSH は、バックアップにかかわらず、`make` が作った証明書で bind します。以前の版のアーカイブには `secrets/` も入っていますが、もう使わないので、取り出さないでください。

## 冗長構成の復元

[冗長構成](pair.ja.md)では、バックアップから戻すのは片方の台だけにします(どちらでもかまいません)。もう片方の台は、LDAP ディレクトリを消して、戻した台からすべて受け取ります。

**もう片方の台の削除を省かないでください。** LDAP ディレクトリを残したまま起動すると、もう片方の台の内容が、戻した台を上書きすることがあります。試したときは、戻した台のバックアップの内容は残らず、何も言わずに、2台とも、もう片方の台が持っていた状態(戻す前と同じ状態)に揃いました。それより前の試作では、逆に、2台が食い違ったまま直りませんでした。`bin/check_services.sh` は、後者では `WARN pair: differs from the other host` を出しますが、前者では何も出しません。`bin/restore_ldap.sh` は、対の台では最後にそのことを注意します。

1. 両方の台を止めます。そのあいだ、機器はローカルのアカウントでしかログインできません。

   ```sh
   make down     # 両方の台で
   ```

2. 戻す台で、バックアップを読み込みます。

   ```sh
   sudo find openldap/data openldap/config -mindepth 1 ! -name .gitkeep -delete
   bin/restore_ldap.sh <アーカイブ>
   ```

3. もう片方の台で、OpenLDAP の永続データ(LDAP ディレクトリ)を消します。

   ```sh
   sudo find openldap/data openldap/config -mindepth 1 ! -name .gitkeep -delete
   ```

4. 両方の台を起動します。順序は問いません。戻した台が起動すると、もう片方の台は LDAP ディレクトリを受け取ります(「[稼働中の Koitohan から対を作る](pair.ja.md#稼働中の-koitohan-から対を作る)」の手順 5 を参照)。

   ```sh
   make up       # 両方の台で
   ```

5. 両方の台で `bin/check_services.sh` を実行し、`OK pair: the same ... entries as the other host` が出ることを確かめます。

## 知っておくこと

- 復元すると、LDAP ディレクトリはバックアップの時点に戻ります。そのあとのユーザーの追加と削除、ロールの変更、パスワードの変更は失われ、ロックもその時点の状態になります。バックアップのあとでパスワードを変えたユーザーには、古いパスワードに戻ったことを伝えてください。
- `make up` がユーザーを読み直すので、`koitohan-update-users` を実行しなくても、SSH のログインは復元した LDAP ディレクトリに従います。
- `bin/restore_ldap.sh` は、LDAP ディレクトリの設定(`cn=config`)もバックアップから戻します。ただし、アクセス制御、TLS の下限、パスワードのハッシュの方式など、OpenLDAP が起動のたびに書く設定は、最初の起動で、いまのイメージのものに書き直されます。パスワードポリシーの値はデータの側にあり、バックアップの時点のものになります。
- 以前の版のアーカイブには、`tftp-configs.tar`(その時点の `configs/` のファイル)も入っています。ここの手順は、どれもこれを戻しません。中身を見るには `tar -x -O -z -f <アーカイブ> tftp-configs.tar | tar -t -v -f -` を使います。
- アーカイブにはファイルだけを入れ、ファイルシステムのディレクトリのエントリは入れていないので、展開しても、リポジトリのディレクトリのパーミッションは変わりません。
