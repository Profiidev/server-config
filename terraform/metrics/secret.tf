locals {
  lgtm_s3 = {
    loki  = ["loki-admin", "loki-chunk", "loki-ruler"]
    mimir = ["mimir-alert", "mimir-blocks", "mimir-ruler"]
    tempo = ["tempo"]
  }
}

module "lgtm_s3" {
  source   = "../modules/garage-key"
  for_each = local.lgtm_s3

  name      = "${each.key}-s3"
  namespace = var.metrics_ns
  buckets   = each.value

  secret_template = {
    accessKeyIdKey     = "GRAFANA_${upper(each.key)}_S3_ACCESS_KEY"
    secretAccessKeyKey = "GRAFANA_${upper(each.key)}_S3_SECRET_KEY"
    hostKey            = "GRAFANA_S3_ENDPOINT"
    endpointKey        = "GRAFANA_S3_URL"
    schemeKey          = "GRAFANA_S3_SCHEME"
    regionKey          = "GRAFANA_S3_REGION"
  }
}
