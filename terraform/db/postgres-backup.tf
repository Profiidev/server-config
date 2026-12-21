module "postgres_backup_s3" {
  source = "../modules/garage-key"

  name      = "postgres-backup-s3"
  namespace = var.pg_ns
  buckets   = ["postgres"]

  secret_template = {
    accessKeyIdKey     = "RCLONE_CONFIG_S3_ACCESS_KEY_ID"
    secretAccessKeyKey = "RCLONE_CONFIG_S3_SECRET_ACCESS_KEY"
    endpointKey        = "RCLONE_CONFIG_S3_ENDPOINT"
    regionKey          = "RCLONE_CONFIG_S3_REGION"
  }

  depends_on = [kubectl_manifest.garage_bucket, kubectl_manifest.garage_key_grant, kubernetes_namespace_v1.pg]
}

# One dump per database every night, kept for 7 days. Longhorn backs up the whole volume every 4 hours.
resource "kubernetes_cron_job_v1" "postgres_backup" {
  metadata {
    name      = "postgres-backup"
    namespace = var.pg_ns
  }

  spec {
    schedule                      = "30 2 * * *"
    concurrency_policy            = "Forbid"
    successful_jobs_history_limit = 1
    failed_jobs_history_limit     = 1

    job_template {
      metadata {}

      spec {
        backoff_limit           = 2
        active_deadline_seconds = 3600

        template {
          metadata {}

          spec {
            restart_policy = "Never"

            init_container {
              name  = "dump"
              image = "postgres:18.7-alpine@sha256:8b91ad9fee480dd9c050dd82285299bd6922db2a7cf19afb00fdb936ec561ce5"

              command = ["sh", "-euc", <<-EOF
                rm -f /dumps/*
                psql -Atc "SELECT datname FROM pg_database WHERE datallowconn AND NOT datistemplate AND datname <> 'postgres'" > /tmp/databases
                test -s /tmp/databases
                while read -r db; do
                  pg_dump -Fc -f "/dumps/$db.dump" "$db" < /dev/null
                done < /tmp/databases
                ls -l /dumps
                EOF
              ]

              env {
                name  = "PGHOST"
                value = "postgres-postgresql.${var.pg_ns}.svc"
              }

              env {
                name  = "PGUSER"
                value = "postgres"
              }

              env {
                name = "PGPASSWORD"
                value_from {
                  secret_key_ref {
                    name = "postgres-postgresql"
                    key  = "postgres-password"
                  }
                }
              }

              volume_mount {
                name       = "dumps"
                mount_path = "/dumps"
              }
            }

            container {
              name  = "upload"
              image = "rclone/rclone:1.76.1@sha256:62dae32d3bf7a5d665b6bdb184ae8a154f94a4ef3481de0172d9f25768166134"

              # old dumps are only deleted after a successful upload
              command = ["sh", "-euc", <<-EOF
                rclone copy /dumps "s3:postgres/$(date -u +%Y-%m-%dT%H%M%S)"
                rclone delete --min-age 7d s3:postgres
                EOF
              ]

              env {
                name  = "RCLONE_CONFIG_S3_TYPE"
                value = "s3"
              }

              env {
                name  = "RCLONE_CONFIG_S3_PROVIDER"
                value = "Other"
              }

              # the key may not create buckets
              env {
                name  = "RCLONE_CONFIG_S3_NO_CHECK_BUCKET"
                value = "true"
              }

              env_from {
                secret_ref {
                  name = module.postgres_backup_s3.secret_name
                }
              }

              volume_mount {
                name       = "dumps"
                mount_path = "/dumps"
              }
            }

            volume {
              name = "dumps"
              empty_dir {}
            }
          }
        }
      }
    }
  }

  depends_on = [helm_release.postgres]
}
