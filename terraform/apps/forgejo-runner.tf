resource "kubectl_manifest" "forgejo_runner_secret" {
  for_each = { for vm in ["node1", "node2", "node3"] : vm => vm }

  yaml_body = <<YAML
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata:
  name: forgejo-runner-secret-${each.key}
  namespace: ${var.forgejo_ns}
spec:
  refreshInterval: 5m
  secretStoreRef:
    name: ${var.cluster_secret_store}
    kind: ClusterSecretStore
  target:
    name: forgejo-runner-secret-${each.key}
    template:
      engineVersion: v2
      data:
        "config.yaml": |
          server:
            connections:
              forgejo:
                url: http://forgejo-http:3000/
                token: {{ index . "${each.key}-token" }}
                uuid: {{ index . "${each.key}-uuid" }}
          runner:
            name: ${each.key}
            capacity: 2
            labels:
              - nixos-latest:docker://nixos/nix
              - ubuntu-latest:docker://catthehacker/ubuntu:act-latest
              - rust-latest:docker://catthehacker/ubuntu:rust-latest
              - node-latest:docker://catthehacker/ubuntu:js-latest
              - gh-latest:docker://catthehacker/ubuntu:gh-latest
          cache:
            enabled: true
            secret: {{ index . "CACHE_SECRET" }}
            external_server: "http://forgejo-runner-s3-cache.forgejo.svc.cluster.local:8000"
          container:
            docker_host: 'automount'
  dataFrom:
  - extract:
      key: tools/forgejo-runner
  YAML

  depends_on = [kubernetes_namespace_v1.forgejo]
}

resource "kubernetes_service_v1" "forgejo_runner" {
  metadata {
    name      = "forgejo-runner"
    namespace = var.forgejo_ns
  }

  spec {
    cluster_ip = "None"

    selector = {
      "app" = "forgejo-runner"
    }
  }

  depends_on = [kubernetes_namespace_v1.forgejo]
}

resource "kubernetes_stateful_set_v1" "forgejo_runner" {
  metadata {
    name      = "forgejo-runner"
    namespace = var.forgejo_ns
  }

  spec {
    service_name = "forgejo-runner"
    replicas     = 3

    selector {
      match_labels = {
        "app" = "forgejo-runner"
      }
    }

    template {
      metadata {
        labels = {
          "app" = "forgejo-runner"
        }
      }

      spec {
        affinity {
          pod_anti_affinity {
            required_during_scheduling_ignored_during_execution {
              topology_key = "kubernetes.io/hostname"

              label_selector {
                match_expressions {
                  key      = "app"
                  operator = "In"
                  values   = ["forgejo-runner"]
                }
              }
            }
          }
        }

        # Init Container matches the local node name to the specific generated secret
        init_container {
          name              = "config-setup"
          image             = "busybox:latest@sha256:a46257e06c82ad85242d0d38077d0a52d9896389ca60a1a59d3463db586e5fa4"
          image_pull_policy = "IfNotPresent"

          command = [
            "sh", "-c", <<EOF
            cp /secrets/$NODE_NAME/config.yaml /forgejo/config/config.yaml
            chown 1000:1000 /forgejo/config/config.yaml
            chown 1000:1000 /data
            mkdir -p /data/.cache
            chown 1000:1000 /data/.cache
            EOF
          ]

          # Inject the Host's node name into an environment variable
          env {
            name = "NODE_NAME"
            value_from {
              field_ref {
                field_path = "spec.nodeName"
              }
            }
          }

          volume_mount {
            name       = "storage"
            mount_path = "/data"
            sub_path   = "cache"
          }

          volume_mount {
            name       = "config"
            mount_path = "/forgejo/config"
          }

          # Mount all discrete node secret volumes to pick at runtime
          dynamic "volume_mount" {
            for_each = ["node1", "node2", "node3"]
            content {
              name       = "secret-${volume_mount.value}"
              mount_path = "/secrets/${volume_mount.value}"
              read_only  = true
            }
          }
        }

        container {
          name              = "runner"
          image             = "data.forgejo.org/forgejo/runner:13.2.2@sha256:a8543a45fe62bebef0534d5c223cf485d3294e6dd2e42a82dbcbfd40c54a6a22"
          image_pull_policy = "IfNotPresent"

          env {
            name  = "DOCKER_HOST"
            value = "unix:///forgejo/run/docker.sock"
          }

          command = ["/bin/sh", "-c"]
          args    = ["sleep 2; forgejo-runner daemon --config /forgejo/config/config.yaml"]

          security_context {
            run_as_user  = 1000
            run_as_group = 1000
          }

          volume_mount {
            name       = "config"
            mount_path = "/forgejo/config"
          }

          volume_mount {
            name       = "storage"
            mount_path = "/data"
            sub_path   = "cache"
          }

          volume_mount {
            name       = "socket"
            mount_path = "/forgejo/run"
          }
        }

        container {
          name              = "dind"
          image             = "docker:dind@sha256:788c403e819858c41171119a6fa32ac79431d3ea5b50596a9712a5a7db5a1679"
          image_pull_policy = "IfNotPresent"

          security_context {
            privileged = true
          }

          command = [
            "dockerd",
            "-H",
            "unix:///forgejo/run/docker.sock",
            "-G",
            "1000"
          ]

          volume_mount {
            name       = "storage"
            mount_path = "/var/lib/docker"
            sub_path   = "dind"
          }

          volume_mount {
            name       = "socket"
            mount_path = "/forgejo/run"
          }
        }

        volume {
          name = "config"
          empty_dir {}
        }

        volume {
          name = "socket"
          empty_dir {}
        }

        dynamic "volume" {
          for_each = ["node1", "node2", "node3"]
          content {
            name = "secret-${volume.value}"
            secret {
              secret_name = "forgejo-runner-secret-${volume.value}"
            }
          }
        }
      }
    }

    volume_claim_template {
      metadata {
        name = "storage"
      }

      spec {
        access_modes = ["ReadWriteOnce"]
        resources {
          requests = {
            storage = "30Gi"
          }
        }
      }
    }
  }

  depends_on = [kubernetes_namespace_v1.forgejo, terraform_data.forgejo_runner_register, module.forgejo_runner_secrets]
}

resource "random_password" "runner_secret" {
  length  = 16
  special = false
}

# Offline registration: the 40 hex char secret is the runner token, its first 16 chars identify the runner.
resource "random_id" "runner_registration" {
  for_each    = toset(["node1", "node2", "node3"])
  byte_length = 20
}

locals {
  # Forgejo's runner uuid is the ASCII hex encoding of the 16 char identifier, grouped 8-4-4-4-12
  ascii_hex = { "0" = "30", "1" = "31", "2" = "32", "3" = "33", "4" = "34", "5" = "35", "6" = "36", "7" = "37", "8" = "38", "9" = "39", "a" = "61", "b" = "62", "c" = "63", "d" = "64", "e" = "65", "f" = "66" }
  runner_registration = {
    for node, id in random_id.runner_registration : node => {
      token = id.hex
      uuid = join("-", [for r in [[0, 8], [8, 4], [12, 4], [16, 4], [20, 12]] : substr(
        join("", [for c in split("", substr(id.hex, 0, 16)) : local.ascii_hex[c]]), r[0], r[1]
      )])
    }
  }
}

# Re-registering with the same secret is a no-op, so a new secret or a rebuilt Forgejo database only needs a replace
resource "terraform_data" "forgejo_runner_register" {
  for_each = local.runner_registration

  triggers_replace = [sha256(each.value.token)]
  input            = { ns = var.forgejo_ns, node = each.key, uuid = each.value.uuid }

  provisioner "local-exec" {
    command = <<-EOT
      set -euo pipefail
      kubectl rollout status -n ${self.input.ns} deploy/forgejo --timeout=10m
      UUID=$(kubectl exec -n ${self.input.ns} deploy/forgejo -c forgejo -- \
        forgejo forgejo-cli actions register --name ${self.input.node} --secret "$SECRET" | tail -n1)
      [ "$UUID" = "${self.input.uuid}" ] || { echo "Forgejo returned uuid $UUID, expected ${self.input.uuid}" >&2; exit 1; }
    EOT

    environment = { SECRET = sensitive(each.value.token) }
  }

  depends_on = [helm_release.forgejo]
}

module "forgejo_runner_secrets" {
  source = "../modules/vault-push"

  name = "forgejo-runner"
  path = "tools/forgejo-runner"
  values = merge(
    { CACHE_SECRET = random_password.runner_secret.result },
    { for node, r in local.runner_registration : "${node}-token" => r.token },
    { for node, r in local.runner_registration : "${node}-uuid" => r.uuid },
  )
}
