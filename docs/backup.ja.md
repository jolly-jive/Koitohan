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

1. 新しい SD カードを、以前と同じに用意します。Raspberry Pi OS、同じホスト名、Docker、同じパスへのリポジトリの clone です。アーカイブのコミットが古ければ、それに切り替えます(「[新しいホストに復元する](#新しいホストに復元する)」の手順 1)。
2. 「[データを NVMe に置く](storage.ja.md#稼働中の-koitohan-を-nvme-に移す)」に従って、ボリュームをマウントし直します。
   1. 手順 1 からは `sudo apt install lvm2` だけを実行します。**手順 1 のほかのコマンドは実行しないこと。NVMe が消えます。**
   2. 手順 5 の `/etc/fstab` の行を入れます。
   3. 手順 6 の設定を入れます。
   4. `sudo systemctl daemon-reload && sudo mount -a` を実行します。
   5. ジャーナルも残します(「[ジャーナルを残す](storage.ja.md#ジャーナルを残す)」)。
3. 設定を戻し、残りを作って起動します。

   ```sh
   bin/bootstrap.sh
   make
   make host_check
   make up
   ```

   `make host_check` が示す `sudo` の作業(logrotate の設定など)も行います。

`make` は新しい CA を作ります。[冗長構成](pair.ja.md)では、この台の `CA/default-ca.pem` をもう片方の台の `openldap/peer/ca.pem` に、もう片方の台の CA をこの台の `openldap/peer/ca.pem` に置き、両方で `make down && make up` します。それまで、2台は複製しません。`bin/bootstrap.sh` も、最後にこのことを知らせます。

### NVMe を替えた

1. 「[NVMe がマウントされていないとき](storage.ja.md#nvme-がマウントされていないとき)」の新しい NVMe の手順で、ボリュームを作ってマウントします。
2. Docker ホストの外からアーカイブを写し、LDAP ディレクトリを戻して起動します。

   ```sh
   mkdir -p /var/backups/koitohan/bootstrap
   install -m 600 <アーカイブ> /var/backups/koitohan/bootstrap/
   bin/bootstrap.sh
   make up
   ```

3. ファームウェアを `tftpd-hpa/tftpboot/firmware/` に戻します。

冗長構成の台は、LDAP ディレクトリをバックアップから戻しません。`bin/bootstrap.sh` は止まって `make up` を案内し、台はもう片方の台からすべてを受け取ります。両方の台で失われたときは、片方を `bin/restore_ldap.sh` で戻します(「[冗長構成の復元](#冗長構成の復元)」)。

### 新しい台、または両方を替えた

1. 「[SD カードを替えた](#sd-カードを替えた)」の手順 1 のとおりにホストを用意します。
2. 「[NVMe がマウントされていないとき](storage.ja.md#nvme-がマウントされていないとき)」の新しい NVMe の手順で、ボリュームを作ってマウントします。
3. 移す手順の、手順 5 の `/etc/fstab` の行と、手順 6 の設定も入れます。

そのあと、次を実行します。

```sh
mkdir -p /var/backups/koitohan/bootstrap
install -m 600 <アーカイブ> /var/backups/koitohan/bootstrap/
bin/bootstrap.sh       # 設定を戻す
make
bin/bootstrap.sh       # LDAP ディレクトリを戻す
make host_check
make up
```

ファームウェアも戻します。

冗長構成の台では、2回目の `bin/bootstrap.sh` は、「[NVMe を替えた](#nvme-を替えた)」と同じく LDAP ディレクトリを戻さずに止まり、台は `make up` のあとでもう片方の台からすべてを受け取ります。その前に、「[SD カードを替えた](#sd-カードを替えた)」のとおりに CA を互いに渡してください。もう片方の台が新しい CA を持つまで、受け取りは始まりません。待つあいだ、この台の OpenSSH は起動し直しを繰り返します(「[稼働中の Koitohan から対を作る](pair.ja.md#稼働中の-koitohan-から対を作る)」の手順 5)。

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
