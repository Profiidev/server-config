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
cloudflare_setup_token = "<Cloudflare API token with Zone > SSL and Certificates > Edit for profidev.io, buerger.sh and the extra app domain>"
cloudflare_dns_token = "<Cloudflare API token with Zone > Zone > Read and Zone > DNS > Edit for the same zones> (token requires ip whitelist)"
```

The storage stage issues the Origin CA certificates with `cloudflare_setup_token` and pushes them to `certs/cloudflare*`
in Vault. The network stage pushes `cloudflare_dns_token` to `certs/cert-manager`. Both tokens are created by hand: a
Cloudflare token allowed to create tokens can grant any permission of the user, so Terraform does not create the DNS
token.

## Initial deployment order

1. crd: Install Custom Resource Definitions (CRDs), cert-manager and monitoring tools.
2. storage: Set up storage solutions required for the cluster.
3. db: Deploy database services. (buckets, access keys and databases are created by operators)
4. network: Configure networking components and services. (CrowdSec LAPI uses the db stage's Postgres)
5. tools: Install auxiliary tools and services.
6. metrics: Set up monitoring and metrics collection services.
7. sso: Configure Single Sign-On (SSO) services and authentication mechanisms.
8. apps: Deploy application services.

## Destory

Confirm flags: 2. storage: Confirm longhorn deletion

## Required secrets in Vault

### After Storage setup (step 2)

Back up `storage/certs/keys.json` outside the repository.

docker/ghcr:

- profidev: <GHCR_PAT>

docker/inf-git:

- profidev: <Password or token for the registry inf-docker.fh-rosenheim.de>

tools/tailscale:

- client_id: <Tailscale OAuth client ID>
- client_secret: <Tailscale OAuth client secret>

### After apps setup (step 8)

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

### Webhooks

- GitHub: add a webhook to each repository Argo CD watches, URL `https://argocd.profidev.io/api/webhook`, content type
  `application/json`, secret = `github_webhook` from `secrets.tfvars`.
