# CLAUDE.md(`syslog-ng/`)

リポジトリの直下の `CLAUDE.md` の続きで、`syslog-ng/` に関わる部分。全体の構成、コマンド、複数のディレクトリにまたがる注意は直下にある。

**syslog-ng。** コンテナ内で 1514 udp/tcp を待ち受ける(ホストの 514 として公開)。`syslog-ng/config/syslog-ng.conf` は機器ごとのファイルを `/var/log/Hosts/${SOURCEIP}/${SOURCEIP}.log`(ホスト側: `syslog-ng/log/Hosts/`)に書き出し、行頭の時刻は受信した時刻(`${R_ISODATE}`)にしている。パスを `${HOST}` に、時刻をメッセージのものに戻さないこと(どちらも送る側が書く値で、機器のネットワークの中の誰でも、ほかの機器のログに好きな時刻の行を足せるようになる。名乗ったホスト名は行の中に残してある。NAT の向こうの機器が1つのファイルにまとまるのは受け入れている。設計書の 6.1 節)。RFC 5424 は読ませていない。syslog-ng は `syslog-ng/log` の所有者として動く(`PUID` と `PGID` は `scripts/generate_syslog_owner.sh` が `syslog-ng/owner.env` に書き、`compose.yaml` が `env_file` で読む。logrotate の設定の `su` も同じファイルから。`make` を実行したユーザーから取らないこと。`sudo make` で root になる)。`syslog-ng.conf` の `owner()` などは空にしてあり、ファイルは実行ユーザーの所有になる。uid を書き込まないこと(以前は 1000 に固定していて、Docker ホストのユーザーが uid 1000 でないと、ログが痕跡なく失われた。設計書の 6.1 節)。加えて生メッセージとホスト系マクロを記録する `debug.log` を出力する。`syslog-ng.conf.dist` はイメージのデフォルト設定。
