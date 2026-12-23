# TFTP

[English](tftp.md)

tftpd-hpa が、`tftpd-hpa/tftpboot/` を TFTP のルートとして公開します。役割の違うディレクトリが3つあります。

| ディレクトリ                   | 用途                                       | 機器からの操作     |
| ------------------------------ | ------------------------------------------ | ------------------ |
| `tftpd-hpa/tftpboot/firmware/` | ファームウェアなど、機器へ配布するファイル | 取得のみ           |
| `tftpd-hpa/tftpboot/configs/`  | 機器がアップロードや取得をするコンフィグ   | 取得とアップロード |
| `tftpd-hpa/tftpboot/incoming/` | 機器が提出するコンフィグや出力             | アップロードのみ   |

配布するファイルは、Docker ホスト上で `firmware/` に置きます。ロール `admin` のユーザーは、OpenSSH のコンテナに SSH でログインして、`/tftpboot/firmware/` にファイルを置き、`/tftpboot/configs/` と `/tftpboot/incoming/` からコンフィグを取り出せます(「[ユーザーズガイド](user-guide.ja.md#ファームウェアを配るコンフィグを取り出すadmin-のみ)」を参照)。機器からは `firmware/<ファイル名>`、`configs/<ファイル名>`、`incoming/<ファイル名>` というパスで指定します。Cisco IOS での例:

```
copy running-config tftp://<ホスト>/configs/core-switch.cfg
copy running-config tftp://<ホスト>/incoming/core-switch.cfg
copy tftp://<ホスト>/firmware/image.bin flash:
```

`configs/` は、機器と Koitohan のあいだでコンフィグをやり取りする場所で、保管する場所ではありません。69/udp に届く相手なら誰でもファイルを読めて、上書きもでき、`bin/backup.sh` もバックアップしません(「[バックアップと復元](backup.ja.md#バックアップに入るもの)」を参照)。残しておきたいコンフィグは取り出してください。

## `incoming/`: アップロードのみ

`incoming/` は、アップロードを受け取るだけで、TFTP からは何も返しません。ほかの誰にも渡したくないものを送らせる場所です。定期的に、または保存のたびにバックアップするコンフィグや、`show tech-support` の出力などです。これらにはパスワードのハッシュや共有シークレットが入っており、`configs/` では、69/udp に届く相手なら誰でも読めてしまいます。

- `incoming/` からの取得はエラー(Access violation)になります。パスの書き方(`incoming/x`、`/incoming/x`、`./incoming/x` など)によりません。`configs/../incoming/x` のように、パスに `..` を含む取得もエラーになります。`tftpd-hpa/log/tftpd.log` には、断った取得が `sending NAK (2, Access denied) to <アドレス>` として残ります。要求元のアドレスは残りますが、ファイル名は残りません。その前に `RRQ` の行もありません。
- すでにあるファイルと同じ名前でアップロードすると、`configs/` と同じく上書きされます。以前のものを残すため、また、ほかの誰かに偽のもので上書きされないよう、名前に時刻を入れるよう機器を設定してください(たとえば Cisco IOS の `archive` の `path` に `$h-$t`)。
- ロール `admin` のユーザーが、SSH でファイルを読み、消します(「[ユーザーズガイド](user-guide.ja.md#ファームウェアを配るコンフィグを取り出すadmin-のみ)」を参照)。定期的に消すものはありません。機器にコンフィグを戻すときは、`configs/` に写して機器に取得させ、そのあと `configs/` から消します。
- `bin/backup.sh` は `incoming/` をバックアップしません(「[バックアップと復元](backup.ja.md#バックアップに入るもの)」を参照)。[2台の構成](pair.ja.md)の台のあいだでも共有しません。

## アップロード先の容量を制限する(強く推奨)

TFTP には認証がありません。69/udp に到達できる相手は、誰でも `configs/` と `incoming/` に書き込めます。何も対策しないと、書き込まれたデータは Docker ホストのディスクを消費します。ディスクがいっぱいになれば、ログの保存も LDAP のデータベースも、ホスト自体も止まります。

これを防ぐため、最初の `make up` の前に、固定サイズのイメージファイルを作って `configs/` にマウントし、`incoming/` にも別のイメージファイルをマウントすることを強く推奨します。書き込める総量とファイル数がイメージの中に収まり、いっぱいになっても影響はそのディレクトリだけで済みます。[README](../README.ja.md#クイックスタート) のクイックスタートは、この手順を含みます。

リポジトリのディレクトリで、次を実行します。256MB のイメージを作る例です。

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

続けて、`incoming/` にも、別のイメージファイルで同じことをします。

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

`chown` と `chmod` は必ず `mount` の後に実行してください。所有者の 1000 は tftpd-hpa、グループの 10001 は SSH でログインしたロール `admin` のユーザーです。所有者を変えるのはイメージの中のディレクトリで、マウント前のディレクトリは root の所有のままにしておきます。こうしておくと、イメージがマウントされていないときはアップロードが失敗するだけで、ホストのディスクには書き込まれません。

スタックの起動後にマウントした場合は、`docker compose restart tftpd-hpa openssh` でコンテナに反映してください。OpenSSH のコンテナも `configs/` と `incoming/` をマウントしています。

イメージファイルの代わりに、パーティションや LVM の論理ボリュームなど、`configs/` や `incoming/` だけのファイルシステムをマウントしても構いません(「[基本設計書](design/09-resources.md)」の 9.1 節は、どちらも NVMe の論理ボリュームにしています)。同じオプションでマウントし、`chown` と `chmod` も同じく `mount` の後に実行します。別のファイルシステムのディレクトリを bind マウントしても、容量は制限されません。

`make host_check` で、2つのディレクトリのそれぞれについて、これらの手順を確かめられます。対象は次のとおりです。

- 所有者とパーミッション
- そのディレクトリだけのファイルシステムが、これらのオプションでマウントされていること
- `/etc/fstab` の行
- スタックが動いていれば、コンテナからマウントが見えていること

この手順を行わずに起動すると、Docker が `configs/` と `incoming/` を root の所有で作るため、アップロードは失敗します。上の `chown` と `chmod` で書き込みを許可できますが、容量の制限がなくなるので推奨しません。

## 1ファイルあたりの上限

`.env` の `TFTP_UPLOAD_MAX_BYTES` は、アップロードする1ファイルあたりの上限をバイト数で指定します。`.env.sample` の値は 16MB です。変更は `make up` で反映されます。

- これは総量の上限ではありません。小さなファイルを多数書き込まれることは防げないので、上のイメージファイルと併用してください。
- 上限を超えたアップロードは、エラーにならず、機器側でタイムアウトになります。`configs/` や `incoming/` には上限のサイズで途切れたファイルが残るので、手で削除してください。サーバーのログにも、打ち切ったことは記録されません。
- `firmware/` からの取得には、この上限はかかりません。

## 使うときの注意

- TFTP はディレクトリを作れません。機器が `incoming/<機器>/` や `configs/<機器>/` のような自分用のディレクトリにアップロードする場合は、最初のアップロードの前に、そのディレクトリがなければなりません。ないとアップロードは失敗します。どのディレクトリを使うかは、機器の設定によります。Docker ホストで、親のディレクトリと同じ所有者とパーミッションで作ります。

  ```sh
  sudo install -d -o 1000 -g 10001 -m 2770 tftpd-hpa/tftpboot/incoming/core-switch
  ```

  `make host_check` と `bin/check_services.sh` は、次のものに WARN を出します。

  - `configs/` や `incoming/` の下の、`in.tftpd` が書けないディレクトリと、グループ 10001 と setgid がないディレクトリ
  - `firmware/` の下の、`in.tftpd` が入れないディレクトリ
  - `firmware/` や `configs/` の、`in.tftpd` が読めないファイル

- バイナリモードで転送してください。Linux の `tftp` コマンドのように、既定がテキスト(netascii)モードのクライアントがあります(tftp-hpa のクライアントでは `-m binary`、Windows の `tftp` では `-i` を付けます)。
- サーバーは、69 番とは別の UDP ポートから応答します。PC のファイアウォールは、この応答を要求への返事とみなさずに遮断することがあります。そのときクライアントはタイムアウトになり、`tftpd-hpa/log/tftpd.log` には同じ要求が数秒おきに並びます。アップロードでは、`configs/` や `incoming/` に 0 バイトのファイルが残るので、手で削除してください。PC から試すときは、そのファイアウォールが Koitohan のホストからの UDP の受信を許しているか確かめてください。WSL2 をミラーモードのネットワークで使っている場合は、Windows の Hyper-V ファイアウォールが WSL への受信を判定します。管理者の PowerShell で、たとえば次のように許可します。

  ```powershell
  New-NetFirewallHyperVRule -Name KoitohanTftp -DisplayName 'Koitohan TFTP' -Direction Inbound -VMCreatorId '{40E0AC32-46A5-438A-A0B2-2B479E8F2E90}' -Protocol UDP -RemoteAddresses <ホストのアドレス>
  ```

  Windows の `tftp` では、Windows Defender ファイアウォールが応答を遮断することがあります(ネットワークのプロファイルが「パブリック」のときなど)。このとき `tftp` は「接続要求に失敗しました」で終わります。管理者の PowerShell で、たとえば次のように許可します。

  ```powershell
  New-NetFirewallRule -Name KoitohanTftpClient -DisplayName 'Koitohan TFTP client' -Direction Inbound -Program "$env:SystemRoot\System32\tftp.exe" -Protocol UDP -RemoteAddress <ホストのアドレス> -Action Allow
  ```
- `firmware/` には、`configs/` や `incoming/` のような容量の制限がありません。Docker ホストのディスク(データを [NVMe](storage.ja.md) に置いたときは、その論理ボリューム)に、そのまま置かれます。大きなファームウェアを置く前に、空き容量を確認してください。
- 転送の記録は `tftpd-hpa/log/tftpd.log` に保存されます。要求の種類(取得は `RRQ`、アップロードは `WRQ`)、要求元のアドレス、ファイル名が残ります。機器に返したエラーも、要求元のアドレスとともに残ります(たとえば `sending NAK (1, File not found) to <アドレス>`)。同じものを `docker compose logs tftpd-hpa` でも確認できます。
