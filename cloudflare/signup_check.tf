# 新規登録のメールのドメインが使い捨てなら、アカウントを停止する Worker

resource "cloudflare_workers_script" "signup_check" {
  account_id         = var.cloudflare_account_id
  script_name        = "ikatodon-signup-check"
  main_module        = "signup-check.mjs"
  content_file       = "${path.module}/workers/signup-check.mjs"
  content_sha256     = filesha256("${path.module}/workers/signup-check.mjs")
  compatibility_date = "2026-12-01"

  # 管理画面で登録した Secret を、コードの更新で消さない
  keep_bindings = ["secret_text"]

  observability = {
    enabled = true
    logs = {
      enabled         = true
      invocation_logs = false
    }
  }
}

resource "cloudflare_workers_script_subdomain" "signup_check" {
  account_id       = var.cloudflare_account_id
  script_name      = cloudflare_workers_script.signup_check.script_name
  enabled          = true
  previews_enabled = false
}
