# bwdc-container

Custom container image for the [Bitwarden Directory Connector](https://github.com/bitwarden/directory-connector) CLI (`bwdc`), designed to run as a long-lived Deployment in Kubernetes.

## What it does

- Downloads the official `bwdc` Linux binary from Bitwarden's GitHub releases
- Wraps it in a Debian-slim container with an entrypoint script
- On startup: configures LDAP, logs in to Vaultwarden, then syncs users and groups in a loop
- Configuration via environment variables and a `data.json` template

## Usage

### Build locally

```bash
podman build --build-arg BWDC_VERSION=2026.11.0 -t bwdc .
```

### Environment variables

| Variable | Required | Default | Description |
|---|---|---|---|
| `BW_CLIENTID` | ✅ | — | Organisation API client_id |
| `BW_CLIENTSECRET` | ✅ | — | Organisation API client_secret |
| `BW_URL` | ✅ | — | Vaultwarden URL (e.g. `https://bw.kuchem.com`) |
| `LDAP_HOST` | ✅ | — | AD/LDAP server hostname |
| `LDAP_PORT` | ✅ | — | LDAP port (usually `389`) |
| `LDAP_ROOT_PATH` | ✅ | — | LDAP search base DN |
| `LDAP_BIND_DN` | ✅ | — | Bind user (UPN format for AD) |
| `LDAP_BIND_PASSWORD` | ✅ | — | Bind password |
| `LDAP_USER_PATH` | — | `""` | Relative user OU under root path |
| `LDAP_GROUP_PATH` | — | `""` | Relative group OU under root path |
| `LDAP_USER_FILTER` | — | `""` | LDAP user filter |
| `LDAP_GROUP_FILTER` | — | `""` | LDAP group filter |
| `SYNC_INTERVAL` | — | `300` | Seconds between sync runs |

### Customizing sync behavior

Override the `data.json` template by mounting a ConfigMap at `/config/data.json.tmpl`. The entrypoint uses `envsubst` to inject environment variables before starting.

Key setting: `inviteUsersAfterProvisioning` in the template controls whether synced users receive email invitations (`true`) or are staged silently (`false`).

## Updating bwdc

1. Check the [latest release](https://github.com/bitwarden/directory-connector/releases)
2. Create a new git tag matching the bwdc version: `git tag v2026.12.0 && git push --tags`
3. GitHub Actions builds and pushes `ghcr.io/bitwuehler/bwdc-container:<version>`
4. Update the image tag in the K8s Deployment manifest

Alternatively, trigger the workflow manually via `workflow_dispatch` with the desired version.
