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
```

## Initial deployment order

1. crd: Install Custom Resource Definitions (CRDs), cert-manager and monitoring tools.
2. storage: Set up storage solutions required for the cluster. (add cloudflare cert to vault)
3. db: Deploy database services. (create buckets, dbs and access keys after this)
4. network: Configure networking components and services. (CrowdSec LAPI uses the db stage's Postgres)
5. tools: Install auxiliary tools and services.
6. metrics: Set up monitoring and metrics collection services.
7. sso: Configure Single Sign-On (SSO) services and authentication mechanisms.
8. apps: Deploy application services.

## OAuth clients

Positron runs a controller for the `positron.profidev.io` custom resources. `modules/positron-oidc` creates the groups,
the OAuth client and its access. The client ID and secret are in the Secret `positron-<app>` in the namespace of the app,
not in Vault. Keys listed in `generate`, such as the cookie secrets of the Traefik middlewares, get a random value in the
same Secret. Apps from the stages before sso are in `sso/oidc.tf`, the others are next to the app in the apps stage.

To rotate a client secret delete the Secret. Positron creates a new one within 5 minutes, then restart the app. Vault and
the Pelican Panel store a copy, update it with `terraform apply -replace=terraform_data.vault_oidc_credentials` (sso) or
`-replace=terraform_data.pelican_oidc` (apps).

## Destory

Confirm flags: 2. storage: Confirm longhorn deletion 5. tools: Remove finalizer from cdi resource

Remove resource modules (app-secrets, app-resources):

1. Set `enabled = false` in the respective module blocks in terraform
2. Run `terraform apply` to update the infrastructure and remove the resources associated with these modules
3. After the resources are removed, you can optionally delete the module blocks from terraform if they are no longer needed.

## Required secrets in Vault

### After Storage setup (step 2)

docker/ghcr:

- profidev: <GHCR_PAT>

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
- DISCORD_WEBHOOK_URL: <optional, Discord webhook for notifications>

## Additional setup steps

### SSO Client

- Cloudflare
- Tailscale
