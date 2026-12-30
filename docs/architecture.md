# 構成

イカトドンの Web サーバー周りが今どうなっていて、なぜそうしているかをまとめます。構成を変えたら
この文書も書き換えます。手順は [setup.md](setup.md) にあります。

## 全体

```
Client → Cloudflare → (Tunnel) → cloudflared（各 Web サーバー） → web (127.0.0.1:3000) / streaming (127.0.0.1:4000)
```

- 本体（`ika.queloud.net`）の DNS は、トンネルを指す Proxied の CNAME（`cloudflare/dns.tf`）
- Web サーバー 2 台の cloudflared が同じトンネルに接続し、Cloudflare が両方へ振り分ける
- cloudflared は Cloudflare へ外向きに接続するだけで、Web サーバーは外からの接続を受け付けない

2026-11-22 までは、各 Web サーバーの nginx が 80 / 443 を直接公開していました。nginx の脆弱性
（NGINX2Root）をきっかけに置き換えました。経緯は koba-lab/mastodon の
`ikatodon/docs/infrastructure.md` にあります。

## 処理の担当

nginx が担っていた処理は、次のところで行っています。

| 処理                                                        | 担当                                            |
| ----------------------------------------------------------- | ----------------------------------------------- |
| TLS の終端                                                  | Cloudflare                                      |
| `/api/v1/streaming` を streaming へ振り分け                  | トンネルの ingress（`cloudflare/tunnel.tf`）    |
| アプリ・API 経由の新規登録（`POST /api/v1/accounts`）の遮断 | WAF のカスタムルール（`cloudflare/rules.tf`）   |
| 旧メディア URL（`/ikatodon-media/`）のリダイレクト          | Redirect Rules（`cloudflare/rules.tf`）         |
| `Forwarded` ヘッダーの除去                                  | Request Header Transform（`cloudflare/rules.tf`） |

次のものは持っていません。

- **メンテナンスモード**（nginx の `geo $allow_ip` で、許可した IP 以外を止める仕組み）。使う予定がない
  ため移しませんでした。必要になったら Cloudflare 側で用意します
- **API 登録の遮断の独自レスポンス**。nginx では JSON のエラーメッセージを返していましたが、
  Cloudflare の WAF で独自のレスポンスを返すには Pro プラン以上が要るため、Cloudflare 標準の 403
  ページを返しています

## Host ヘッダー

トンネルは Host ヘッダーを書き換えません（ingress に `httpHostHeader` を設定しない）。クライアントが
送った Host（`ika.queloud.net`）のまま Mastodon に届き、Mastodon の Host チェック
（`config/initializers/1_hosts.rb`）を通ります。

`httpHostHeader` を設定しても、cloudflared は書き換え前の Host を `X-Forwarded-Host` に入れて送ります
（cloudflared 2026.10.7 の `ingress/origin_proxy.go`）。Rails は `X-Forwarded-Host` を `request.host`
として扱うので、書き換えは効きません。

## クライアント IP

Mastodon（Rails）は利用者の IP を `X-Forwarded-For` から取ります。

- Cloudflare は `X-Forwarded-For` の右端に、Cloudflare に接続してきた IP を足してオリジンに送る。
  右端が本物で、それより左は利用者が自由に書ける
  （[Cloudflare HTTP headers](https://developers.cloudflare.com/fundamentals/reference/http-headers/)）
- Rails（`ActionDispatch::RemoteIp`）は `X-Forwarded-For` を右から見て、信頼するプロキシ（既定では
  ループバックとプライベートアドレス）を飛ばし、最初に出てきた IP を利用者の IP にする
- cloudflared はサーバー上から `localhost:3000` に接続するので、Mastodon から見た接続元は信頼する
  プロキシの範囲に入る
- 本番の `.env.production` に `TRUSTED_PROXY_IP` はない。設定すると信頼する範囲が変わるので、
  設定するときはこの前提を見直す

Cloudflare は `CF-Connecting-IP` を使うよう勧めていますが、Mastodon は読みません（読ませるには
上流のコードの変更が要る）。Tunnel 経由でも `X-Forwarded-For` が付くことは Cloudflare のドキュメントに
明記されていないため、cloudflared を更新したら [setup.md](setup.md) の「クライアント IP の確認」を
行います。

## DNS

- 本体の CNAME は Proxied で、TTL は Cloudflare が 300 秒に固定する
- `ika.queloud.net` には Google Search Console のサイト確認用の TXT レコードがある（管理画面で管理）。
  Proxied の CNAME と同じ名前でも引ける
- このゾーンでは SOA を変更できない（API が `Custom SOA records are not available to this account or zone`
  を返す）

## DB のバックアップ置き場

DB（koba-lab/ikatodon-db）のダンプを置く R2 のバケット `ikatodon-db-backup` も、ここの
Terraform（`cloudflare/backup.tf`）で作っています。Cloudflare のリソースをまとめて 1 か所で管理する
ためです。ダンプの取り方は koba-lab/mastodon の `ikatodon/docs/backup.md` にあります。

- ダンプとその `.ok` は 30 日で消える（ライフサイクルルール）
- 書き込みに使う API トークンは Terraform では作らず、管理画面で作る（[setup.md](setup.md) の
  「DB のバックアップ置き場」）。Terraform のトークンにトークンを作る権限を持たせたくないのと、
  作ったトークンの値を GitHub の secrets へ運ぶ手段が要るため

## 使い捨てメールの登録の停止

使い捨てメールで登録したアカウントを、Worker `ikatodon-signup-check`（`cloudflare/signup_check.tf`、
`cloudflare/workers/signup-check.mjs`）が自動で停止（サスペンド）します。

```
メール確認が完了 → Mastodon の Webhook（account.approved）→ Worker → DeBounce（ドメインだけを送る）
                                                                └ 使い捨てなら管理 API で停止
```

- 判定するのはメール確認が済んだ登録だけ。`account.approved` は、開放登録と招待ではメール確認の
  完了時に、承認が必要な登録では確認と承認の両方が済んだときに 1 回だけ飛ぶ
- Webhook の署名（`X-Hub-Signature`）が合わないリクエストは 403 で捨てる
- 使い捨てかどうかは [DeBounce の無料 API](https://debounce.com/free-disposable-check-api/) の判定だけで決め、
  ドメインの一覧は持たない。API は登録もキーも要らない。回数の上限は公開されていない
- SimpleLogin と addy.io の転送用アドレスも、DeBounce が使い捨てと判定するものは停止する
- 停止したアカウントのデータは 30 日後に Mastodon が削除する。それまでは管理画面で解除できる。
  本人への通知メールは送らない
- DeBounce がエラーか想定外の応答を、または Mastodon がエラーを返したときは、停止せずに 503 を返す。Mastodon の
  Sidekiq が時間をおいて再送する
- ログに残すのはアカウント ID と結果だけ。登録者が自由に決められる文字列（メールアドレス、
  ドメイン、ユーザー名）は残さない
- 停止は専用アカウントで行う。手動の停止と監査ログで区別でき、ロールの権限を絞れるので、トークンが
  漏れてもモデレーターや管理者は停止できない
- Secret は管理画面で登録し、Terraform では扱わない（state と公開ログに載せないため）。
  `keep_bindings` で、コードを更新しても消えないようにしている

## Web サーバー側の状態

このリポジトリの外で設定しているものです。サーバーを足したり作り直したりするときは合わせます。

- nginx は停止し、自動起動も無効にしてある
- Let's Encrypt の証明書の更新は止めてある（`certbot.timer` を無効にし、crontab の `certbot renew` の行を
  コメントアウト）。crontab の行は `service nginx restart` を含むので、戻すと nginx が起動する
- ConoHa の接続許可ポートは SSH だけ（80 / 443 は開けない）
- Docker は自動起動が有効。cloudflared は `restart: always` なので、サーバーを再起動しても上がる
