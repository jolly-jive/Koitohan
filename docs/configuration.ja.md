# 設定

[English](configuration.md)

## `.env`

`.env` が唯一の設定元です。スクリプトも `compose.yaml` もこのファイルを読みます。

| 変数                        | 意味                                                                                                                                                                      |
| --------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `LDAP_DOMAIN`               | LDAP ディレクトリのドメイン。`example.com` はサフィックス `dc=example,dc=com` になります。                                                                                |
| `LDAP_ORGANISATION`         | LDAP ディレクトリに保存する組織名。                                                                                                                                       |
| `OPENLDAP_CONTAINER_NAME`   | OpenLDAP のコンテナ名。                                                                                                                                                   |
| `OPENLDAP_ALLOWED_NETWORKS` | Docker ホストの外で LDAPS を受け付ける送信元。`none` かアドレス。「[LDAPS の接続元](#ldaps-の接続元)」を参照。                                                            |
| `OPENLDAP_HOST_ADDRESS`     | [冗長構成](pair.ja.md)で、もう片方の台から見たこの台のアドレス。1台なら `none`。                                                                                          |
| `OPENLDAP_PEER_ADDRESS`     | [冗長構成](pair.ja.md)の、もう片方の台のアドレス。1台なら `none`。                                                                                                        |
| `FREERADIUS_CONTAINER_NAME` | FreeRADIUS のコンテナ名。                                                                                                                                                 |
| `SYSLOG_CONTAINER_NAME`     | syslog-ng のコンテナ名。                                                                                                                                                  |
| `TFTP_CONTAINER_NAME`       | tftpd-hpa のコンテナ名。                                                                                                                                                  |
| `TFTP_UPLOAD_MAX_BYTES`     | TFTP でアップロードできる1ファイルあたりの上限(バイト数)。「[TFTP](tftp.ja.md)」を参照。                                                                                  |
| `OPENSSH_CONTAINER_NAME`    | OpenSSH のコンテナ名。                                                                                                                                                    |
| `OPENSSH_HOSTNAME`          | OpenSSH のコンテナのホスト名。ログインしたシェルのプロンプトに表示されます。                                                                                              |
| `OPENSSH_PORT`              | SSH を公開する Docker ホストのポート番号。ホスト自身の sshd とは別の番号にします。                                                                                        |
| `OPENSSH_SUBNET`            | OpenSSH と OpenLDAP だけをつなぐ Docker ネットワークのサブネット(CIDR 表記)。                                                                                             |
| `OPENSSH_ALLOWED_NETWORKS`  | SSH の接続を受け付ける送信元のネットワーク。「[SSH の接続元](ssh.ja.md#ssh-の接続元)」を参照。                                                                            |
| `OPENSSH_EGRESS`            | OpenSSH のコンテナからユーザーが接続できる先。`none`、`any`、または `ssh` と `icmp`(空白で区切る)。「[コンテナから外への接続](ssh.ja.md#コンテナから外への接続)」を参照。 |
| `NTP_CONTAINER_NAME`        | NTP サーバー(chrony)のコンテナ名。書かなければ `chrony`。                                                                                                                 |
| `PASSWDQC_MIN`              | `passwd` が受け付けるパスワードの最小の長さ。「[パスワードの規則](ssh.ja.md#パスワードの規則)」を参照。                                                                   |
| `PPOLICY_MIN_LENGTH`        | OpenLDAP が受け付けるパスワードの最小の長さ。「[パスワードポリシー](#パスワードポリシー)」を参照。                                                                        |
| `PPOLICY_MAX_FAILURE`       | ユーザーをロックするまでの、認証の失敗の回数。                                                                                                                            |
| `PPOLICY_FAILURE_WINDOW`    | 失敗を数える期間(秒)。                                                                                                                                                    |
| `PPOLICY_LOCKOUT_DURATION`  | ロックする時間(秒)。                                                                                                                                                      |
| `DOCKER_SUBNET`             | コンテナ同士をつなぐ Docker ネットワークのサブネット(CIDR 表記)。                                                                                                         |
| `DEVICE_NETWORKS`           | RADIUS、syslog、TFTP、NTP を受け付ける送信元のネットワーク。「[機器のネットワーク](#機器のネットワーク)」を参照。                                                         |
| `TZ`                        | 全コンテナのタイムゾーン。`Asia/Tokyo` のような tz database の名前で指定します。                                                                                          |
| `COMPOSE_PROFILES`          | 起動する任意のサービス。`ntp` で NTP サーバーを起動します。「[時刻の配布](#時刻の配布)」を参照。                                                                          |

OpenLDAP のコンテナ名は、そのサーバー証明書のホスト名を兼ねています。FreeRADIUS と OpenSSH は、この名前で OpenLDAP に接続します。変更したら `make clean && make` で証明書を作り直してください。FreeRADIUS と OpenSSH のコンテナ名は、証明書に入りません(「[FreeRADIUS と OpenSSH の身元](#freeradius-と-openssh-の身元)」を参照)。

`DOCKER_SUBNET` と `OPENSSH_SUBNET` には、機器のいるネットワークやホストから到達するネットワークと重ならない範囲を、互いにも重ならないように指定してください。変更は `make down && make up` で反映されます。

## 機器のネットワーク

FreeRADIUS、syslog-ng、TFTP サーバー、NTP サーバーは、`DEVICE_NETWORKS` に書いたネットワークからの通信だけを受け付けます。IPv4 のアドレスかプレフィックスを、空白で区切って並べます。

```sh
DEVICE_NETWORKS='10.0.0.0/8 172.16.0.0/12 192.168.0.0/16'
```

既定はプライベートアドレスの全体です。機器の管理用のネットワークが決まっているなら、その範囲だけにしてください。範囲の外から届いたものは、応答を返さずに捨てます。

- RADIUS は、この範囲に加えて `clients.conf` にも登録された機器だけが使えます(「[RADIUS クライアント](#radius-クライアント)」を参照)。
- TFTP は、機器がブートローダーからファームウェアを取りにくるときのアドレスも、範囲に含めてください。
- Docker ホスト自身から送ったものは、コンテナからは `DOCKER_SUBNET` のゲートウェイから届いたように見えます。ホストから動作を確かめるなら、`DOCKER_SUBNET` も範囲に含めてください。
- SSH(利用者作業用コンテナ)の接続元は、別の変数で指定します(「[SSH の接続元](ssh.ja.md#ssh-の接続元)」を参照)。

変更は `make down && make up` で反映されます。

### LDAPS の接続元

OpenLDAP は Docker ホストで LDAPS(636/tcp)を公開していますが、ホストの外からつなぐものはありません。FreeRADIUS と OpenSSH のコンテナは Docker のネットワークを通ってつなぎ、こちらは常に受け付けます。それ以外に受け付ける相手を `OPENLDAP_ALLOWED_NETWORKS` で指定します。

```sh
OPENLDAP_ALLOWED_NETWORKS='none'
```

`none`(既定)は、ホストの外からは何も受け付けません。[冗長構成](pair.ja.md)では、各台に相手の台のアドレスを書きます。書き方は、`none` のほかは `DEVICE_NETWORKS` と同じです。値が空のとき、書式が誤っているとき、`none` とアドレスを混ぜたときは、OpenLDAP は起動しません。

ユーザーの管理は、外から LDAP のツールでつながず、`bin/manage_users.sh` で行ってください(「[ユーザーとロール](#ユーザーとロール)」を参照)。番号の割り当てや、ユーザーごとにロールを1つにすることなど、Koitohan の決まりをスクリプトが守ります。

変更は `make up` で反映されます。

`OPENSSH_HOSTNAME` は、ユーザーがどのサーバーにログインしているかを見分けるための名前です。プロンプトは `alice@koitohan:/logs/Hosts$` の形になります。Koitohan を複数台で動かすときは、台ごとに別の名前にしてください。変更は `make up` で反映されます。

`TZ` は、各コンテナが書き出すログの時刻のタイムゾーンを決めます。変更は `make up` で反映されます。

## 時刻の配布

Koitohan は、Docker ホストの時計を NTP(123/udp)で機器に配れます。コンテナはホストの時計を共有しているので、機器のログと Koitohan のログの時刻が揃います。ホストの時計は、ホスト自身の NTP クライアント(Raspberry Pi OS では既定で `systemd-timesyncd`)が合わせます。Koitohan の NTP サーバーは、自分では上流のサーバーを持ちません。

使うかどうかは選べ、既定では使いません。使うときは `.env` に書きます。

```sh
COMPOSE_PROFILES='ntp'
```

`make up` で反映されます。やめるときは、この行をコメントアウトして `make down && make up` を実行します。`make up` だけでは、動いているコンテナが残ります。

ホストがすでに時刻を配っている(chrony などの NTP サーバー)なら、これは使わずに、ホストに配らせてください。123/udp は両方では使えません。そのときの接続元の制限は、ホストの設定で行います。`DEVICE_NETWORKS` は届きません。

サーバーは `DEVICE_NETWORKS` のネットワークにだけ答えます(「[機器のネットワーク](#機器のネットワーク)」を参照)。stratum は 10 です。

ホストの時計の同期が外れると、サーバーは配るのを止めます。見ているのは、カーネルが時計について持っている誤差の上限です。この値は、ホストが同期するたびにほぼ 0 に戻り、そのあいだは毎秒 0.5 ミリ秒ずつ増えます。3.6 秒(`systemd-timesyncd` で、同期しないまま 2 時間)を超えると、サーバーは「同期していない」と答え、機器はその時刻を採らなくなります。2つ目の NTP サーバー(冗長構成のもう片方の Koitohan など)を設定してある機器は、そちらに移ります。ホストが同期し直すと、また配ります。確かめるのは1分ごとで、したことをログに出します。

```sh
docker compose logs chrony
```

```text
koitohan: serving the host clock, maxerror 128500us
koitohan: stopped serving, maxerror 3600500us is over 3600000us
```

`make host_check` は、NTP サーバーを使うかどうかにかかわらず、ホストの時計が同期していることを確かめます。

## RADIUS クライアント

ネットワーク機器を `freeradius/config/clients.conf` に記述します。`ipaddr` には、1台のアドレスのほかに、`192.168.10.0/24` のようなネットワークの範囲も書けます。範囲で書いた機器は、共有シークレットと `nas_type` が同じになります。クライアントの `nas_type` が、その機器に返す応答属性を決めます。

```
client core-switch {
	ipaddr = 192.168.1.1
	secret = changeme
	nas_type = cisco
}

client access-switches {
	ipaddr = 192.168.10.0/24
	secret = changeme
	nas_type = aruba-cx
}
```

共有シークレットはクライアントごとに決め、機器にも同じものを設定してください。共有シークレットを知っている人は、その機器が送るパスワードを読めます。サンプルの `changeme` のままだと、ループバックを除いて、`bin/check_services.sh` と `make host_check` が NG にします。アドレスは `DEVICE_NETWORKS` にも含まれている必要があり(「[機器のネットワーク](#機器のネットワーク)」を参照)、これも2つのコマンドが確かめます。

`nas_type` は大文字小文字を区別せず、前方一致で判定します。

| `nas_type`                | 属性                         | admin                 | operator           | readonly           |
| ------------------------- | ---------------------------- | --------------------- | ------------------ | ------------------ |
| `cisco`                   | `Cisco-AVPair`               | `shell:priv-lvl=15`   | `shell:priv-lvl=7` | `shell:priv-lvl=1` |
| `aruba-cx`                | `Aruba-Priv-Admin-User`      | 15                    | 7                  | 1                  |
| `aruba-ap`                | なし                         | 許可                  | 拒否               | 拒否               |
| `fortinet`、`fortigate`   | `Fortinet-Group-Name`        | `super_admin`         | `readonly`         | `readonly`         |
| `juniper`                 | `Juniper-Local-User-Name`    | `superuser`           | `operator`         | `read-only`        |
| `palo-alto`               | `PaloAlto-Admin-Role`        | `superuser`           | `readonly`         | `readonly`         |
| `vyos`                    | `Cisco-AVPair`               | `shell:priv-lvl=15`   | `shell:priv-lvl=7` | `shell:priv-lvl=1` |
| `service-type`、`rfc2865` | `Service-Type`               | `Administrative-User` | `NAS-Prompt-User`  | `Login-User`       |
| `ietf-mpl`、`allied`      | `Management-Privilege-Level` | 15                    | 7                  | 1                  |
| `nothing`、`no`、`none`   | なし                         | 許可                  | 許可               | 許可               |

これ以外の値は `Management-Privilege-Level` として扱います。

Fortinet、Juniper、Palo Alto の値は、機器側のプロファイル名やユーザー名です。機器側に同じ名前のものを定義してください。

VyOS の権限は2段階だけです。`shell:priv-lvl=15` 以上なら設定を変えられ、それより低いと運用モードだけになるので、VyOS の上では `operator` と `readonly` が同じになります。応答は `cisco` と同じで、`vyos` は `clients.conf` で機器を見分けられるように用意しています。

コントリビュータが自分の機器で使った設定を、「[機器の設定例](devices/README.md)」(英語)に集めています。

FreeRADIUS は、`DEVICE_NETWORKS` のネットワーク(「[機器のネットワーク](#機器のネットワーク)」を参照)とループバックからの要求だけを受け付けます。

### 機器のローカル認証との関係

RADIUS で認証するように設定したネットワーク機器が、RADIUS とローカル認証をどう使い分けるかは、機器と設定によって異なります。これまでに確かめた範囲では、RADIUS サーバーから応答がないときだけローカル認証に回り、RADIUS サーバーが拒否したとき(許可したときも)はローカル認証を試さない機器がありました。ただし、すべての機器がこう振る舞うとは限りません。認証の順序を設定でき、ローカル認証を先に試すようにできる機器もあると考えられます。お使いの機器のマニュアルと実際の動作で確かめてください。

上のように振る舞う機器では、次のことに気をつけてください。

- 機器には、ローカルの非常用アカウントを残してください。Koitohan が止まっているときは、これでログインします。
- ロックされたユーザーや、ロールのないユーザーは拒否されるので、機器のローカル認証には回りません。
- OpenLDAP が止まっていて FreeRADIUS が動いているあいだ、FreeRADIUS はログインに応答しません(OpenLDAP を最長で 30 秒待ち、要求を捨てます)。機器は、Koitohan の全体が止まっているときと同じく、ローカル認証に回ります。OpenLDAP の再起動の最中に届いたログインには、OpenLDAP が戻ってから応答します。
- FreeRADIUS は、`clients.conf` にない機器や、`DEVICE_NETWORKS` の外からの要求に応答しません。このとき機器はローカル認証に回るので、ローカルのパスワードではログインできてしまい、RADIUS が使われていないことに気づきにくくなります。機器を登録したら、Koitohan のアカウントでログインできることと、`freeradius/log/radacct/<機器のアドレス>/` に記録が残ることを確かめてください。

ローカル認証を先に試す設定にした機器では、機器にローカルのアカウントがあるユーザーは、Koitohan のロックやロールに関係なくログインできます。

## ユーザーとロール

ユーザーの登録、削除、ロールの変更、パスワードの再発行、ロックの解除、一覧の表示は、Docker ホストで `bin/manage_users.sh` を使って行います。スタックが起動している状態で実行してください。

```sh
bin/manage_users.sh add alice operator            # 登録。3つ目の引数に氏名を付けられます
bin/manage_users.sh role alice admin              # ロールの変更
bin/manage_users.sh passwd alice                  # パスワードの再発行
bin/manage_users.sh unlock alice                  # ロックの解除
bin/manage_users.sh delete alice                  # 削除
bin/manage_users.sh list                          # 一覧
```

- ユーザーに割り当てるロールは、`admin`、`operator`、`readonly` のうちの1つです。どのロールにも所属していないユーザーは、すべての機器で拒否されます。スクリプトを使わずに複数のロールに所属させたユーザーは、そのうちいちばん弱いロール(`readonly`、`operator`、`admin` の順)として扱われます。機器へのログインでも、SSH でも同じです。
- `add` と `passwd` は、パスワードを端末から尋ねます。パスワードは、ユーザーが `passwd` で変更するときと同じ規則で判定します(「[パスワードの規則](ssh.ja.md#パスワードの規則)」を参照)。発行したパスワードは、ユーザー本人に SSH でログインして変更してもらってください。
- ユーザー名に使えるのは、英小文字、数字、`_`、`-` で、32 文字までです。
- `uidNumber` は 10000 から順に割り当てます。一度使った番号は、ユーザーを削除したあとも再利用しません。ユーザーが置いたファイルの所有者は、番号で残るためです。次に割り当てる番号は、LDAP ディレクトリの `cn=nextUidNumber` に記録しています。
- 変更は、SSH のログインにもすぐに反映されます。`delete` と `role` では、そのユーザーのログイン中のセッションが切れます(「[ユーザーとロールの変更を反映する](ssh.ja.md#ユーザーとロールの変更を反映する)」を参照)。
- `unlock` は、認証の失敗が続いてロックされたユーザーを、時間を待たずに解除します(「[パスワードポリシー](#パスワードポリシー)」を参照)。`passwd` でパスワードを再発行しても、ロックは解除されます。
- `list` は、`ou=People` の下のすべてのユーザーを1行ずつ表示します。

  ```text
  USER             UID     ROLE                           LOCKED                    FAILURES PASSWORD   NAME
  alice            10004   operator                       -                         0        ARGON2     Alice Example
  bob              10005   readonly (also admin)          until 2026-11-29 18:39:19 10       ARGON2     bob
  carol            10006   -                              -                         0        none       carol
  ```

  - `ROLE` は、機器へのログインと SSH で扱われるロールです。複数のロールに所属しているユーザーは、ほかのロールを括弧の中に続けます。`-` はロールがないことを表します(ロール以外のグループは数えません)。
  - `LOCKED` は、時間で解けるロックなら `until` と解ける時刻、`unlock` でしか解けないロックなら `yes`、ロックされていなければ `-` です。
  - `FAILURES` は、ロックに数えられている認証の失敗の数です。
  - `PASSWORD` は、保存されているハッシュの方式です(ハッシュそのものは表示しません)。
    - `ARGON2`: いまの方式です。
    - `SSHA`: Koitohan が Argon2 を使う前のハッシュです。次にパスワードを変えたときに切り替わります(「[パスワードのハッシュ](#パスワードのハッシュ)」を参照)。
    - `none`: パスワードがなく、そのユーザーはどこにもログインできません。`add` が途中で止まった場合や、手で登録した場合に起こります。`passwd` で設定するか、ユーザーを削除してください。

LDAP ディレクトリの中では、ユーザーは `ou=People` の下にあり、ロールは `ou=Roles` の下の `groupOfUniqueNames` です。ロールへの所属は、ロールの `uniqueMember` にユーザーの DN があることで表します。

スクリプトを使わずに登録したユーザーも、`delete`、`role`、`passwd`、`unlock`、`list` で扱えます。そうしたユーザーに SSH でログインさせるには、次のようにします。

- `posixAccount` を持たせます。
- `uidNumber` は 10000〜59999 の範囲で、ほかのユーザーと重ならず、過去に使っていない番号にします。
- `gidNumber` は 10000 にします。

スクリプトを初めて `add` で使うとき、次に割り当てる番号は、その時点で使われている最大の番号の次から始まります。

既存のユーザーに持たせる例:

```sh
docker compose exec -T openldap ldapmodify -Q -Y EXTERNAL -H ldapi:/// <<'EOF'
dn: uid=alice,ou=People,dc=example,dc=com
changetype: modify
add: objectClass
objectClass: posixAccount
-
add: uidNumber
uidNumber: 10000
-
add: gidNumber
gidNumber: 10000
-
add: homeDirectory
homeDirectory: /home/alice
-
add: loginShell
loginShell: /bin/sh
EOF
```

## パスワードポリシー

パスワードの規則は、2か所で強制しています。

| 場所                                             | 強制する内容                                   |
| ------------------------------------------------ | ---------------------------------------------- |
| `passwd` と `bin/manage_users.sh`                | 文字の種類に応じた最小の長さ(`PASSWDQC_MIN`。「[パスワードの規則](ssh.ja.md#パスワードの規則)」を参照) |
| OpenLDAP(ppolicy オーバーレイ)                   | 最小の長さ(`PPOLICY_MIN_LENGTH`)と、ロック     |

OpenLDAP は、ハッシュ済みのパスワードの書き込みを受け付けません(長さを確かめられないためです)。ユーザーのパスワードは `bin/manage_users.sh` か `passwd` で設定してください。

認証に続けて失敗したユーザーは、しばらくロックされます。`.env.sample` の値では、5 分(`PPOLICY_FAILURE_WINDOW`)のあいだに 10 回(`PPOLICY_MAX_FAILURE`)失敗すると、5 分(`PPOLICY_LOCKOUT_DURATION`)ロックされます。

- 失敗の回数は、ネットワーク機器へのログインと SSH のログインで共通に数えます。認証に成功すると 0 に戻ります。
- ロックされているあいだは、正しいパスワードでも拒否されます。応答はパスワードを誤ったときと同じで、ロックされていることは相手に伝わりません。
- ロックは時間が過ぎると解除されます。すぐに解除するには `bin/manage_users.sh unlock <ユーザー>` を使います。
- FreeRADIUS と OpenSSH は、パスワードではなく証明書で bind するので(「[FreeRADIUS と OpenSSH の身元](#freeradius-と-openssh-の身元)」)、ロックで止まることはありません。

`PPOLICY_*` の値を変えたときは、LDIF を生成し直して、稼働中の OpenLDAP に適用します。LDAP ディレクトリのデータを消す必要はありません。

```sh
make ldap_dir
docker compose exec -T openldap ldapmodify -c -Q -Y EXTERNAL -H ldapi:/// < openldap/ldif/400-PPolicy.ldif
```

すでにあるエントリには `Already exists` と表示されますが、問題ありません。値だけが置き換わります。

### パスワードのハッシュ

OpenLDAP は、パスワードを Argon2id のハッシュ(`{ARGON2}`)にして保存します。バックアップのアーカイブなどからハッシュが漏れたときに、パスワードを割り出されにくくするためです。設定する値はありません。OpenLDAP のコンテナが、起動するたびにこの方式を設定し直します。

以前の Koitohan は、ソルト付きの SHA-1(`{SSHA}`)で保存していました。その頃に作った LDAP ディレクトリは、次の手順で切り替えます。LDAP ディレクトリのデータを消す必要はありません。

```sh
docker compose build openldap
make up
```

OpenLDAP のコンテナが作り直され、起動し直すまでのあいだ、ログインは通りません。

- すでにあるハッシュは、そのまま残ります。認証には引き続き使えます。Argon2id に替わるのは、次にパスワードを変えたときです(`passwd` か `bin/manage_users.sh passwd`)。
- 古いハッシュが残っているエントリは、次のコマンドで一覧にできます。

  ```sh
  docker compose exec -T openldap slapcat -n 1 -o ldif-wrap=no | awk '/^dn: /{dn=$0} /^userPassword:: e1NTSEF9/{print dn}'
  ```

- 切り替えたあとの LDAP ディレクトリは、以前のイメージでは起動しません(Argon2 のモジュールがないためです)。切り替えたあとに取ったバックアップも同じです。

## FreeRADIUS と OpenSSH の身元

FreeRADIUS と OpenSSH のコンテナは、クライアント証明書だけで OpenLDAP に bind します。アカウントもパスワードもありません。OpenLDAP は、証明書の subject を身元に対応づけ、その身元に、パスワードを除く LDAP ディレクトリの読み取りを許します。

| 証明書                     | subject                                       | 身元                        |
| -------------------------- | --------------------------------------------- | --------------------------- |
| `CA/freeradius_client.crt` | `CN=freeradius, OU=<ホスト名>, O=koitohan`    | `cn=freeradius,cn=koitohan` |
| `CA/openssh_client.crt`    | `CN=openssh, OU=<ホスト名>, O=koitohan`       | `cn=openssh,cn=koitohan`    |

- 証明書は `make`(`make certs`)が作ります。`OU` は Docker ホストの短いホスト名です。OpenLDAP のログで、どのホストからの接続かを見分けるためだけのものです。
- 対応づけとアクセス制御は、OpenLDAP のコンテナが起動するたびに書き直します。LDAP ディレクトリの側で変えても、次の起動で元に戻ります。
- 証明書を1枚だけ無効にすることはできません。`CA/` の秘密鍵が漏れたときは、`make certs` ですべての証明書を作り直し、`make down && make up` を実行してください。

## OpenLDAP の管理者

OpenLDAP には、管理者が2つあります。データの管理者(`cn=admin,<サフィックス>`)と、設定の管理者(`cn=admin,cn=config`)です。どちらも、アクセス制御とパスワードポリシーの判定を受けません。どちらにもパスワードはなく、ネットワークから管理者としてログインすることはできません。

管理者としての作業は、Docker ホストで、コンテナ内の `ldapi:///` から行います。パスワードなしで管理者になれます(`docker compose exec openldap ldapsearch -Q -Y EXTERNAL -H ldapi:/// ...`)。このスタックのスクリプトも同じです。

OpenLDAP のコンテナは、起動するたびに、管理者のパスワードを消します。LDAP ディレクトリの側で設定しても、次の起動で消えます。以前の Koitohan は、このパスワードを `secrets/` に置いていました。そのファイルはもう使われないので、消して構いません。

## LDAP ディレクトリの初期データを変更する

OpenLDAP が生成済みの LDIF を読み込むのは、データベースが空の状態での初回起動時だけです。その後に `.env` や LDIF の変更を反映するには、`openldap/data/` と `openldap/config/` を削除して起動し直す必要があります。このとき、LDAP ディレクトリ内のユーザーとロールはすべて失われます。`PPOLICY_*` の変更は例外で、データを消さずに反映できます(「[パスワードポリシー](#パスワードポリシー)」を参照)。

LDIF の読み込みが途中で失敗したときは、OpenLDAP は起動しません。`docker compose logs openldap` で原因を確かめ、LDIF を直してから起動し直してください。
