# DB の毎日のバックアップの置き場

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
      # 途中で止まったアップロードを 1 日で破棄する
      abort_multipart_uploads_transition = {
        condition = { type = "Age", max_age = 24 * 60 * 60 }
      }
    },
  ]
}
