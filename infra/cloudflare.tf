locals {
  www_host    = "www.${var.domain_name}"
  origin_host = azurerm_storage_account.site.primary_web_host # <account>.zNN.web.core.windows.net
}

resource "cloudflare_dns_record" "apex" {
  zone_id = var.cloudflare_zone_id
  name    = var.domain_name
  type    = "CNAME"
  content = local.origin_host
  proxied = true
  ttl     = 1 # automatic; required when proxied
  comment = "Resume static site (managed by Terraform)"
}

resource "cloudflare_dns_record" "www" {
  zone_id = var.cloudflare_zone_id
  name    = local.www_host
  type    = "CNAME"
  content = var.domain_name
  proxied = true
  ttl     = 1
  comment = "Redirected to apex (managed by Terraform)"
}

# --- Origin Worker -----------------------------------------------------------
# Azure Storage only answers to its own hostname. Origin Rules can't rewrite
# Host/SNI below the Enterprise plan, so a Worker proxies the apex to the
# storage web endpoint instead. Its subrequest carries the storage hostname,
# so the origin accepts it and the certificate matches (SSL mode stays strict).
#
# Zone cache rules don't apply to a Worker's subrequest to another host, so
# edge caching is set on the fetch itself. Purge with "purge everything".

data "cloudflare_zone" "site" {
  zone_id = var.cloudflare_zone_id
}

resource "cloudflare_workers_script" "origin" {
  account_id         = data.cloudflare_zone.site.account.id
  script_name        = "resume-origin"
  main_module        = "worker.js"
  compatibility_date = "2026-12-01"
  content            = <<-JS
    export default {
      async fetch(request) {
        const url = new URL(request.url);
        url.hostname = "${local.origin_host}";
        return fetch(new Request(url, request), {
          cf: { cacheEverything: true, cacheTtl: 86400 },
        });
      },
    };
  JS
}

resource "cloudflare_workers_route" "apex" {
  zone_id = var.cloudflare_zone_id
  pattern = "${var.domain_name}/*"
  script  = cloudflare_workers_script.origin.script_name
}

# --- Redirect www -> apex ----------------------------------------------------

resource "cloudflare_ruleset" "redirects" {
  zone_id     = var.cloudflare_zone_id
  name        = "Resume redirects"
  description = "Canonical host"
  kind        = "zone"
  phase       = "http_request_dynamic_redirect"

  rules = [{
    ref         = "www_to_apex"
    description = "www -> apex, keep path and query"
    expression  = "(http.host eq \"${local.www_host}\")"
    action      = "redirect"
    action_parameters = {
      from_value = {
        status_code           = 301
        preserve_query_string = true
        target_url = {
          expression = "concat(\"https://${var.domain_name}\", http.request.uri.path)"
        }
      }
    }
  }]
}

# --- Zone TLS settings ---------------------------------------------------------

resource "cloudflare_zone_setting" "ssl" {
  zone_id    = var.cloudflare_zone_id
  setting_id = "ssl"
  value      = "strict"
}

resource "cloudflare_zone_setting" "always_use_https" {
  zone_id    = var.cloudflare_zone_id
  setting_id = "always_use_https"
  value      = "on"
}

resource "cloudflare_zone_setting" "min_tls_version" {
  zone_id    = var.cloudflare_zone_id
  setting_id = "min_tls_version"
  value      = "1.2"
}

resource "cloudflare_zone_setting" "tls_1_3" {
  zone_id    = var.cloudflare_zone_id
  setting_id = "tls_1_3"
  value      = "on"
}

# HSTS: turn on once the site has been stable on HTTPS for a while. Browsers
# remember it for max_age, so a mistake here is slow to undo.
# resource "cloudflare_zone_setting" "security_header" {
#   zone_id    = var.cloudflare_zone_id
#   setting_id = "security_header"
#   value = {
#     strict_transport_security = {
#       enabled            = true
#       include_subdomains = false
#       max_age            = 15552000
#       nosniff            = true
#       preload            = false
#     }
#   }
# }
