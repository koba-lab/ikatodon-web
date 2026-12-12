# DB（koba-lab/ikatodon-db）の毎日のダンプの置き場。
# ダンプは koba-lab/mastodon の .github/workflows/ikatodon-db-backup.yml が、DB サーバーから直接ここへ流す。
# 方式は koba-lab/mastodon の ikatodon/docs/backup.md。
#
# 書き込みに使う R2 の API トークンは Terraform では作らず、管理画面で作る（docs/setup.md）。

resource "cloudflare_r2_bucket" "db_backup" {
  account_id = var.cloudflare_account_id
  name       = "ikatodon-db-backup"
  location   = "apac"
}

resource "cloudflare_r2_bucket_lifecycle" "db_backup" {
  account_id  = var.cloudflare_account_id
  bucket_name = cloudflare_r2_bucket.db_backup.name

  rules = [
    {
      id         = "expire-db-dumps"
      enabled    = true
      conditions = { prefix = "" }
      # ダンプとその .ok を 30 日で消す
      delete_objects_transition = {
        condition = { type = "Age", max_age = 30 * 24 * 60 * 60 }
      }
      # 途中で止まったアップロードの断片を 1 日で破棄する
      abort_multipart_uploads_transition = {
        condition = { type = "Age", max_age = 24 * 60 * 60 }
      }
    },
  ]
}
