# Terraform Configuration

## Required secrets

secrets.tfvars file with the following variables:

```hcl
smtp_password = "<SMTP server password>"
apod_api_key = "<NASA APOD API Key>"
discord_token = "<Discord bot token for Auto Clean Bot>"
discord_alert_webhook = "<Discord webhook URL for alerts>"
github_webhook = "<GitHub webhook secret for Argo CD>"
node1 = "<node1 IP or hostname>"
node2 = "<node2 IP or hostname>"
node3 = "<node3 IP or hostname>"
extra_app_domain = "<Domain of the extra app>"
extra_app_filter = "<CrowdSec AppSec filter expression for requests of the extra app that skip the bot challenge>"
```

## Initial deployment order

1. crd: Install Custom Resource Definitions (CRDs), cert-manager and monitoring tools.
2. storage: Set up storage solutions required for the cluster. (add cloudflare cert to vault)
3. db: Deploy database services. (buckets, access keys and databases are created by operators)
4. network: Configure networking components and services. (CrowdSec LAPI uses the db stage's Postgres)
5. tools: Install auxiliary tools and services.
6. metrics: Set up monitoring and metrics collection services.
7. sso: Configure Single Sign-On (SSO) services and authentication mechanisms.
8. apps: Deploy application services.

## Still scripted

Parts that run scripts (`local-exec`, `external`) instead of using a CRD or provider, and what could replace them:

| What                                                    | Where                                                                        | Now                                                  | Possible replacement                                     |
| ------------------------------------------------------- | ---------------------------------------------------------------------------- | ---------------------------------------------------- | -------------------------------------------------------- |
| App secrets in Vault                                    | `modules/app-resources/secret.tf`, `modules/app-secrets/secret.tf`           | `vault kv put`/`patch`                               | `vault` provider or External Secrets `PushSecret`        |
| Vault OIDC policy, group, alias, config and role        | `sso/vault.tf`                                                               | `vault write`                                        | `vault` provider                                         |
| Vault `kv` engine                                       | `storage/vault.tf`                                                           | `vault secrets enable`                               | `vault` provider                                         |
| Vault TLS key and CSR                                   | `storage/vault-tls.tf`                                                       | `openssl`                                            | cert-manager `Certificate` or the `tls` provider         |
| Forgejo SSH key                                         | `sso/secrets.tf`                                                             | `ssh-keygen`                                         | `tls_private_key` (import the existing key)              |
| Restarts after SSO changes                              | `sso/restart.tf`                                                             | `kubectl rollout restart`                            | Stakater Reloader                                        |
| Pelican plugin, users, node and OIDC provider           | `apps/pelican.tf`                                                            | `php artisan`                                        | None known                                               |
| Argo CD token for Radar                                 | `tools/radar.tf`                                                             | `argocd account generate-token`                      | `argocd` provider (needs its own admin login)            |
| Bootstrap: Vault init, unseal and global token          | `storage/vault.tf`, `storage/vault-token.tf`                                 | `vault operator init`/`unseal`, `vault token create` | bank-vaults operator, or auto-unseal for the unseal step |
| Bootstrap: cluster CA for the Vault TLS Secret          | `storage/vault-tls.tf`                                                       | `kubectl config view`                                | Keep, small local helper                                 |
| Waits for Positron, its CRDs and clients, and databases | `sso/positron.tf`, `modules/positron-oidc/oidc.tf`, `modules/app-db/main.tf` | `kubectl get`/`wait`                                 | Keep, they only order the stages                         |

## Destory

Confirm flags: 2. storage: Confirm longhorn deletion

### Remove resource modules (app-secrets, app-resources):

1. Set `enabled = false` in the respective module blocks in terraform
2. Run `terraform apply` to update the infrastructure and remove the resources associated with these modules
3. After the resources are removed, you can optionally delete the module blocks from terraform if they are no longer needed.

## Required secrets in Vault

### After Storage setup (step 2)

docker/ghcr:

- profidev: <GHCR_PAT>

docker/inf-git:

- profidev: <Password or token for the registry inf-docker.fh-rosenheim.de>

certs/cert-manager:

- cloudflare: <Cloudflare API Token with DNS edit permissions for profidev.io, buerger.sh and the extra app domain> (token requires ip whitelist)

certs/cloudflare:

- ca.crt: <Cloudflare Origin CA Certificate>
- tls.crt: <Cloudflare Origin CA TLS Certificate>
- tls.key: <Cloudflare Origin CA TLS Key>

certs/cloudflare-buerger:

- ca.crt: <Cloudflare Origin CA Certificate for buerger.sh>
- tls.crt: <Cloudflare Origin CA TLS Certificate for buerger.sh>
- tls.key: <Cloudflare Origin CA TLS Key for buerger.sh>

certs/cloudflare-extra-app:

- ca.crt: <Cloudflare Origin CA Certificate for the extra app domain>
- tls.crt: <Cloudflare Origin CA TLS Certificate for the extra app domain>
- tls.key: <Cloudflare Origin CA TLS Key for the extra app domain>

tools/tailscale:

- client_id: <Tailscale OAuth client ID>
- client_secret: <Tailscale OAuth client secret>

### After apps setup (step 8)

tools/forgejo-runner:

- node1-token: <Forgejo runner token for node1>
- node1-uuid: <Forgejo runner UUID for node1>
- node2-token: <Forgejo runner token for node2>
- node2-uuid: <Forgejo runner UUID for node2>
- node3-token: <Forgejo runner token for node3>
- node3-uuid: <Forgejo runner UUID for node3>

tools/gluon:

- main-key.pem: <PEM private key of the profidev-commit-bot GitHub App>

apps/gitlab-webhook-th:

- GITLAB_URL: <GitLab instance URL>
- GITLAB_TOKEN: <GitLab personal access token with api scope>
- WEBHOOK_SECRET: <Secret token set in the GitLab webhook>
- ADMIN_TOKEN: <random string, required or the app crashes on start>
- TRIGGER_PHRASE: <Phrase in a GitLab comment that triggers the bot>

## Additional setup steps

### SSO Client

- Cloudflare
- Tailscale
