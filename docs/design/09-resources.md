# Koitohan 基本設計書

[基本設計書（概要と目次）](../basic-design.md)の一部。「N 節」という参照は、目次から章のファイルをたどる。

## 9. Raspberry Pi 5 リソース設計

- **CPU:** 全サービス軽量のため余裕あり。RADIUS / LDAP は CPU負荷ほぼゼロ、SYSLOG がログ量に応じて多少負荷。
- **メモリ:** 4GB で十分、8GB なら余裕。
- **ストレージ:** NVMe 256〜512GB を推奨（SYSLOG 3年保持を考慮）。構成は 9.1 節。

### 9.1 ストレージの構成（SD カードと NVMe）

2026-11-28 に決定。`bin/check_host.sh` の確認、`bin/backup.sh`、運用ガイド（`docs/storage.md`）、8 節の `bin/bootstrap.sh` は実装した（2026-11-29）。

この節の「NVMe」は、USB でつなぐ SSD に置き換えてもよい（2026-12-09 に決定）。レイアウトも手順も同じで、デバイスの名前（`/dev/sda`）だけが違う。`bin/check_host.sh` の確認も、どちらもデータのディスクと数える。

`/var/lib/containerd` も NVMe に置く（2026-12-14 に決定）。Docker 29 は、新しく入れたときの既定が containerd のイメージストアになり、イメージとコンテナの書き込みの層を `/var/lib/docker` ではなく `/var/lib/containerd` に置く。2台目の Raspberry Pi（docker-ce 29 を新しく入れた）で、イメージが SD カードの上に 1.1G 置かれていたことで気づいた。1台目は Debian の docker.io から入れ替えたので、以前の overlay2（`/var/lib/docker`）のままだった。どちらの方式かは Docker の入れ方と経緯で決まるので、どちらの場合も両方を LV にする（下の「`/var` の範囲」）。

**目的**

- SD カードへの書き込みを減らす。SD カードは書き込みで劣化し、ログと LDAP ディレクトリは毎日書き込まれる。
- 作り直せるもの（システム）と、その台にしかないもの（データ）を分ける。SD カードが壊れたときも、版を上げるときも、SD カードを取り替えれば済むようにする。
- 将来、SD カードにイメージを焼けば Koitohan が立ち上がるようにする（配布用のイメージ。作り方は未着手）。

**前提**

Koitohan の本体（リポジトリのコードと設定）は、NVMe も LVM も前提にしない。SD カードを使わない環境（amd64 のサーバなど）や、LVM を使わない環境でも、いまのまま動く。

この節のレイアウトは Docker ホストの側の選択肢である。データはリポジトリの中のいまのパスに置いたまま、そこに LV をマウントする。`compose.yaml` もスクリプトも、データがどのディスクにあるかを知らない。`configs/` にループバックイメージをマウントする方式（6.3 節）と同じ考え方である。

LVM を必須とするのは、配布用のイメージの中だけである。

**分け方**

| 置き場所  | 中身                                                                                                                                           |
| --------- | ---------------------------------------------------------------------------------------------------------------------------------------------- |
| SD カード | OS、Docker、リポジトリ（`/srv/koitohan`）。設定（`.env`、`clients.conf`、`openssh/hostkeys/`、`openldap/peer/`）と、`make` が作るもの（`CA/` など） |
| NVMe      | LDAP ディレクトリ、ログ、TFTP のディレクトリ、バックアップ、書き込みの多いシステムのディレクトリ（`/var/lib/docker`、`/var/lib/containerd`、`/var/log`） |

設定は SD カードに残す。いまの構成から変える範囲が小さく、`.env` を NVMe から読ませる仕組みも要らない。その代わり、SD カードを焼き直すと設定は消えるので、バックアップから戻す（8 節の「SD カードや NVMe を替えたとき」）。

**リポジトリの場所**

`/srv/koitohan` とする（2026-11-28 に `/srv/docker` から移した）。

- FHS の `/srv` は、このシステムが提供するサービスのデータの置き場である。Koitohan は、TFTP で配るファイル、ログ、LDAP ディレクトリを持つ。`/opt` は追加のソフトウェアの置き場で、設定とデータを持つ Koitohan には合わない。
- Compose のプロジェクト名は、ディレクトリの名前から決まる（`compose.yaml` に `name:` を書いていない）。`/srv/docker` ではプロジェクト名が `docker` になり、ネットワークの名前（`docker_default` など）からは何のものかわからなかった。`/srv/koitohan` なら `koitohan` で、テスト用のスタック（`koitohan-test`）とイメージの名前（`koitohan/...`）とも揃う。
- Koitohan の本体は、リポジトリのパスに依存しない。logrotate の設定（6.2 節）は、生成スクリプトがリポジトリの実際のパスから作る。移すときは、スタックを止め、logrotate の設定を作り直して配置し直し、`/etc/fstab` のパスを直す。止めずに移すと、新しいパスは別のプロジェクトと見なされ、同じコンテナ名がぶつかる。

**LVM**

NVMe の全体を1つの PV とし、VG を1つ作る（名前は `koitohan`）。LV は、マウントするディレクトリごとに1つ作る。

- 1つの LV が溢れても、ほかの LV に響かない。たとえば、ログで溢れても slapd は書き続けられる。
- LV の数に制限はない。`/etc/fstab` の行は LV の数だけ増えるが、配布用のイメージでは、こいとはん管理者が書くものではない。
- `/etc/fstab` には `/dev/koitohan/<LV>` の名前で書く。どの台でも同じ名前になるので、配布用のイメージに入れられる。UUID は NVMe ごとに違うので、イメージに入れられない。
- ファイルシステムは ext4 とする。マウントしたまま広げられ、外せば縮められる。XFS は縮められない。
- 最初は控えめに割り当て、残りは VG に余らせておく。足りなくなった LV を、あとから広げる（`lvextend -r`）。

| LV            | マウントポイント                   | 大きさ |
| ------------- | ---------------------------------- | -----: |
| `docker`      | `/var/lib/docker`                  |    16G |
| `containerd`  | `/var/lib/containerd`              |    16G |
| `varlog`      | `/var/log`                         |     4G |
| `ldap-data`   | `openldap/data`                    |     2G |
| `ldap-config` | `openldap/config`                  |   256M |
| `syslog`      | `syslog-ng/log`                    |    28G |
| `radius`      | `freeradius/log`                   |     2G |
| `tftplog`     | `tftpd-hpa/log`                    |     1G |
| `configs`     | `tftpd-hpa/tftpboot/configs`       |     1G |
| `incoming`    | `tftpd-hpa/tftpboot/incoming`      |     1G |
| `firmware`    | `tftpd-hpa/tftpboot/firmware`      |     4G |
| `backup`      | `/var/backups/koitohan`            |     2G |
| （余り）      |                                    | 約161G |

リポジトリの中のパスは、`/srv/koitohan/` からの相対で書いた。大きさは叩き台である。2026-11 の時点の量は、syslog が約3か月・8台で 208K、FreeRADIUS のログが 12M、LDAP ディレクトリが 460K で、どの LV にも十分な余裕がある。

- `incoming/` は、TFTP から書き込めて、読み出せない、受け取り専用の場所である（6.3 節）。名前は、匿名 FTP の受け取り専用のディレクトリの慣習に倣った。`configs/` の名前は変えない。公開済みの版の文書に沿って、機器の設定にパスが書かれているためである。
- `tftpd-hpa/configs.img`（6.3 節）は使わなくなり、中身は LV の `configs` に写す。総量の制限は、LV の大きさが受け持つ。
- `backup` だけはリポジトリの外に置く。リポジトリを入れ直すとき（`rm -rf` のあとでクローンし直す）や `git clean -fdx` は、マウントポイントで止まらずに LV の中身まで消す。データの LV はその範囲に入るが、バックアップは最後の砦なので、同じ範囲に入れない。パスは、運用ガイド（`docs/backup.md`）の crontab の例と同じである。

**作ったあとの作業**

- `mkfs.ext4` が作る `lost+found` を消す（`e2fsck` は必要なときに作り直す）。残すと、`bin/check_host.sh` の所有者の確認（`freeradius/log/` は、`.gitkeep` を除くすべてが uid 101 であること）に掛かる。作り直された場合に備えて、確認の側でも `lost+found` を除く。OpenLDAP の起動と `bin/restore_ldap.sh` は、決まったファイル（`cn=config.ldif`、`data.mdb`）があるかで空かどうかを見るので、`lost+found` があっても影響しない。
- リポジトリで追跡している `.gitkeep`（`syslog-ng/log/`、`freeradius/log/`、`tftpd-hpa/log/`、`openldap/config/`、`tftpd-hpa/tftpboot/firmware/`）を、LV の側にも置く。置かないと、マウントで下の `.gitkeep` が隠れ、`git status` に削除として出る。
- LV の一番上のディレクトリの所有者とパーミッションを、いまの決まりに揃える（`freeradius/log/` は 101:101、`firmware/` と `configs/` は 1000:10001 の 2770 など）。手順は運用ガイドのものと同じである。
- `configs/` の下（SD カードの側）のディレクトリは、いまと同じく root の所有のままにする（6.3 節）。LV がマウントされていないとき、アップロードが SD カードに落ちずに失敗する。

**`/var` の範囲**

`/var` の全体ではなく、書き込みの多い `/var/lib/docker` と `/var/lib/containerd`（イメージとコンテナ）と `/var/log`（journald。このホストではコンテナの標準出力のログも journald に入る。6.4 節）だけを NVMe に置く。

- イメージとコンテナの書き込みの層は、Docker のイメージストアによって置き場が違う。overlay2 なら `/var/lib/docker`、containerd のイメージストア（Docker 29 を新しく入れたときの既定）なら `/var/lib/containerd` である。どちらかに決めて手順を分けると、こいとはん管理者が自分の Docker の方式を調べる手間が増え、方式が変わったとき（Docker を入れ直したときなど）に黙って SD カードに戻る。両方を LV にすれば、使われないほうは空のまま（1台目の `/var/lib/containerd` は 4K）で、無駄は VG の割り当てだけである。containerd のイメージストアでも、`/var/lib/docker` にはボリュームとコンテナの設定が残る。
- Docker の方式は固定しない（`daemon.json` で containerd のイメージストアを切って overlay2 に戻す案は採らなかった。Docker が既定をやめた方式に固定することになる）。Docker は公式のリポジトリの docker-ce を勧めるが、必須にはしない。必須にしても、入れ替えた台は overlay2 のままで、方式は揃わない。

- `/var/lib/dpkg` と `/var/lib/apt` には、パッケージのデータベースがある。SD カードの `/usr` などと対になっていて、新しいイメージを焼いた SD カードに以前の `/var` を組み合わせると、食い違って `apt` が壊れる。
- `/var/lib/docker` と `/var/lib/containerd` は、空から始めても Docker が作り直す。`/var/log` は、journald のファイルは作り直されるが、パッケージがインストールのときに作ったディレクトリ（`apt/` など）は作り直されないので、移すときは写す（2026-11-29 に改めた。以前は、どちらも空から始められるとしていた）。どちらも、焼き直したあとに以前の中身と組み合わせても困らない。
- Raspberry Pi OS の journald は既定で `Storage=volatile`（ジャーナルをメモリに置く。SD カードを守るため）なので、`/var/log` を NVMe に置いたら `Storage=persistent` に切り替える（6.4 節）。

**マウントされないまま起動したとき**

コンテナは `restart: unless-stopped` なので、Docker ホストの起動のときに、NVMe のマウントより先に Docker が上がると、コンテナは SD カードの上の空のディレクトリを使い始める。

- OpenLDAP は、空の LDAP ディレクトリを新しく作る（4.6 節の初期投入）。1台の構成では、ユーザがだれもいない状態で動き出し、すべての認証が拒否される。エラーにはならない。
- ログは SD カードに書かれ、LV をマウントし直すと見えなくなる。

これを避けるため、次の2つを組み合わせる。

- `docker.service` に、LV のマウントポイントを並べた `RequiresMountsFor=` を足す（`/etc/systemd/system/docker.service.d/` の追加の設定）。マウントされていなければ、Docker は起動しない。少なくとも、下の `bin/check_host.sh` の 2 の確認の対象を並べる。NVMe や LVM に限らず、これらのパスに何かをマウントする環境なら、同じ設定が要る。
- `containerd.service` にも、`/var/lib/containerd` の `RequiresMountsFor=` を足す（`/etc/systemd/system/containerd.service.d/`）。containerd は Docker とは別のユニットで、`nofail` のマウントは `local-fs.target` より前に並ばないので、マウントより先に起動しうる。`docker.service` の `RequiresMountsFor=` にも `/var/lib/containerd` を入れる（containerd が起動しないとき、Docker も起動しないようにする）。
- `/etc/fstab` の LV の行には `nofail` を付ける。NVMe が壊れたときでも OS は起動し、SSH でログインして直せる。

LV をマウントする前の下のディレクトリを書き込めなくする守り（`configs/` を root の所有にしているのと同じもの）は、これだけでは足りない。コンテナの中の root が chown できるためである。何が効くかは確かめていない。

**`bin/check_host.sh` の確認**

sudo を使わず、`findmnt` と `/sys/block/` で調べる。確かめることは2つあり、互いに独立している。

```text
// 1. データのディスクを勧める確認（リポジトリが SD カードの上にあるときだけ）
if リポジトリが SD カードの上にある then
  if NVMe も USB のディスクもない then
    WARN: NVMe か USB のディスクを勧める
  else if 上の表のマウントポイントに、どれも LV がマウントされていない then
    WARN: LV の切り方とマウントポイントを案内する
  else if 一部だけマウントされている then
    WARN: マウントされていないパスを挙げる
  else
    OK
  end
end                                  // SD カードの上にないときは何も出さない

// 2. マウントの順序の確認（環境を問わない）
if 確認の対象のパスのどれかが、マウントポイントになっている then
  if マウントポイントになっているパスが、docker.service の RequiresMountsFor= にすべて入っている then
    OK
  else
    NG: 入っていないパスを挙げる
  end
end                                  // どれもマウントポイントでなければ何も出さない
// containerd.service と /var/lib/containerd も同じ形で確かめる
```

- 1 の、リポジトリが SD カードの上にあるかは、`findmnt -T` で見たデバイスが `mmcblk*` かどうかで判定する。データが SD カードの上にあるだけなら、壊れてはいないので WARN にとどめる。
- 1 で「LV がマウントされている」とは、マウントされたデバイスが NVMe か USB のディスクの上にあることとする（`lsblk -s` でたどった先に `nvme*` か `sd*` がある。`sd*` には SATA のディスクも入る）。LVM かどうかは見ない。SD カードの上の `configs.img` は、データのディスクの上にないと数える。OK の行には、データのあるディスクの名前を出す。リポジトリの判定も同じたどり方で、SD カードの上の LVM も SD カードと数える。
- `incoming/` は、設計の前（2026-11-30 まで）は、まだないあいだ 1 と 2 の対象から外していた。いまは、ほかのパスと同じく対象にする。
- 2 は、LV かどうかではなく、マウントポイントかどうか（`findmnt --mountpoint`）で判定する。LVM を前提にしないので、amd64 のサーバでこいとはん管理者が独自にディスクをマウントした場合も、設定の抜けを見つけられる。マウントしていない環境（ふつうのサーバ）では何も出さない。
- 2 の確認の対象は、マウントが外れたまま Docker が起動すると困るパスに限る。上の表のうち、次のパスである。
  - `openldap/data`、`openldap/config`: 空の LDAP ディレクトリが作られる。
  - `syslog-ng/log`、`freeradius/log`、`tftpd-hpa/log`、`tftpd-hpa/tftpboot/firmware`、`tftpd-hpa/tftpboot/incoming`: 書き込みが SD カードに落ちて、マウントし直すと見えなくなる。`freeradius/log` は所有者が root になり、ログインがすべて拒否される。
  - `/var/lib/docker`、`/var/lib/containerd`: イメージとコンテナがない状態で Docker が起動し、ビルドしたイメージが SD カードに書かれる。`/var/lib/containerd` は、`containerd.service` についても同じ確認をする。
- 次のパスは 2 の対象にしない。9.1 節のレイアウトでは、これらを `RequiresMountsFor=` に並べても構わない。
  - `tftpd-hpa/tftpboot/configs`: 下のディレクトリが root の所有なので、アップロードが失敗する側に倒れる。いまの `configs.img` の環境でもマウントポイントだが、NG にはしない。
  - `/var/log`: journald のもので、Docker の起動の順序とは関係がない。サーバでは別のパーティションにすることも多く、NG にすると誤った警告になる。
  - `/var/backups/koitohan`: スタックの起動には使わない。
- 既存の確認も、LV に合わせて直す。
  - `configs/` は、イメージファイル（ループバック）に限らず、それだけのファイルシステムがマウントされていれば OK とする。別のファイルシステムのディレクトリを bind マウントしたもの（`FSROOT` が `/` でない）だけを WARN にする。
  - `freeradius/log/` の所有者の確認は、`lost+found` を除く。
  - バインドマウントの元の確認（root の所有の空のディレクトリは、Docker が作ったものとみなす）は、マウントポイントを除く。作ったばかりの LV は、root の所有で空だからである。
- `/etc/fstab` に同じマウントポイントの行が複数あれば WARN にする（2026-11-29 に足した）。systemd は1つ目の行からマウントの単位を作り、ほかの行はジャーナルに一言残すだけで捨てる。本番の移行で `configs.img` の行が残り、LV の代わりにイメージファイルがマウントされたまま動いていた（1 の WARN で気づいた）。対象は fstab の全体で、Koitohan のパスに限らない。
- 運用の手順を変えたら、このスクリプトも揃える（直下の `CLAUDE.md` の決まり）。

**稼働中の Koitohan からの移行**

手順は運用ガイド（`docs/storage.md`）にある。要点は次のとおり。

- スタックと Docker を止めてから写す。データを写すあいだに書き込まれないようにする。
- 各ディレクトリの中身を、所有者とパーミッションを保ったまま、対応する LV に写す。`configs/` は `configs.img` の中身を写し、`/etc/fstab` の `configs.img` の行を LV の行に置き換える。
- `/var/lib/docker` と `/var/lib/containerd` は、写すか空から始めるかを選べる。`/var/log` は写す（上の「`/var` の範囲」）。
- 写したあとで `make host_check` と `bin/check_services.sh` で確かめる。

**採らなかった案**

- リポジトリごと NVMe に置く: パスが変わらないので、いまの構成から直すところは最も少ない。しかし、コードがデータの側に入るので、SD カードのイメージは素の OS になり、焼いただけでは Koitohan が立ち上がらない。
- `/var` の全体を NVMe に置く: パッケージのデータベースが SD カードと食い違う（上記）。
- データの置き場を `compose.yaml` の変数にする（たとえば `${KOITOHAN_DATA_DIR:-.}/syslog-ng/log`）: 一度はこれに決めた。置き場が `.env` に書かれ、スモークテストでも確かめられる。しかし、LV をディレクトリごとに切ると、どちらの案でも `/etc/fstab` の行は LV の数だけ要り、変数の分だけ手間が増える。LV をいまのパスにマウントすれば、`compose.yaml`、logrotate の設定、`bin/` のスクリプト、スモークテストを変えずに済む。
- シンボリックリンクでリポジトリの外を指す: 追跡している `.gitkeep` のあるディレクトリがリンクに変わり、git に変更として出る。リンクに気づかないと、どこにあるのかわからない。
- 1つの LV に複数のディレクトリを入れ、bind マウントで各パスに付ける: LV は少なくなるが、マウントが二段になり、確認も二段になる。
- LVM を使わず、パーティションを切る: 大きさをあとから変えにくい。`/etc/fstab` に UUID を書くことになり、台ごとに違う。
- `tftpboot/` を1つのパーティションにして、その中にループバックイメージを置く: LV なら、ディレクトリごとに大きさを決められ、ループバックの仕組みが要らない。

### 9.2 Raspberry Pi を勧める理由

2026-12-05 に記録。Koitohan は Raspberry Pi 専用ではない。使っているイメージはすべて arm64 と amd64 に対応しており、amd64 の PC やサーバ、仮想マシンでも動くはずである（amd64 での動作は未確認。2台での確認（12 節）と併せて確かめる）。それでも、Docker ホストには Raspberry Pi 5 を勧める。

- **同じハードウェアを長く買える。** PC や amd64 のサーバはモデルチェンジが頻繁で、時期が少しずれると同じ機種は手に入らない。機種が変われば、その上で動くかを確かめ直すことになりかねない。Raspberry Pi 5 は、少なくとも 2036 年 1 月まで製造を続けると公表されている（2026-12 時点の製品ページ）。冗長構成の2台目、予備、買い替えを、同じハードウェアで揃えられる。
- **安いので、2台目と予備を持てる。** 冗長構成（12 節）の2台に予備を加えても、費用がかさまない。壊れたら差し替えてバックアップから戻す（8 節、9.1 節）という回復の手順は、予備を気軽に持てることを前提にしている。
- **SD カードを差し替えて版を上げられる。** システムを SD カードに、データを NVMe に置けば（9.1 節）、SD カードを替えるだけでシステムがまるごと入れ替わる。ネットワーク機器のファームウェアに近い扱いになる。配布用のイメージ（9.1 節。未着手）の前提でもある。
- **現場の裁量で始められる。** 仮想基盤のリソースの割り当てを待たず、大きな予算も要らない。
- **拠点に置ける。** 安くて小さいので、置き場所を選ばず、WAN でつながった拠点にも置ける。認証のサーバが WAN の向こうにしかないと、WAN の障害のあいだ、拠点の機器は RADIUS で認証できず、機器のローカルアカウント（非常用。5.8 節）でしか入れない。拠点の中に置けば、WAN の障害のあいだも、いつものアカウントで入れる。ただし、いまの冗長構成は2台での同期だけで、拠点ごとに置く構成には対応していない（13 節の「一方向の複製」）。
