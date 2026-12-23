terraform {
  required_providers {
    http = {
      source = "hashicorp/http"
    }
  }
}

data "http" "v4" {
  url = "https://www.cloudflare.com/ips-v4"

  lifecycle {
    postcondition {
      condition     = self.status_code == 200
      error_message = "Fetching Cloudflare IPv4 ranges failed."
    }
  }
}

data "http" "v6" {
  url = "https://www.cloudflare.com/ips-v6"

  lifecycle {
    postcondition {
      condition     = self.status_code == 200
      error_message = "Fetching Cloudflare IPv6 ranges failed."
    }
  }
}

locals {
  cloudflare = compact(split("\n", "${data.http.v4.response_body}\n${data.http.v6.response_body}"))
}

output "trusted_proxies" {
  description = "TRUSTED_PROXIES of centaurus apps behind Cloudflare and Traefik: the private ranges plus the Cloudflare edge, so the client IP is the entry Cloudflare appended"
  value       = join(",", concat(["10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "127.0.0.0/8", "::1/128", "fc00::/7"], local.cloudflare))
}
