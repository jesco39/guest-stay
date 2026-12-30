# guest-stay — agent notes

Quick reference for AI assistants.

A guest house booking management system for sharing a property with friends and family. Guests authenticate with a shared password, select dates from an interactive calendar, and submit booking requests. Admins approve or deny requests from a dashboard.

## Build & Run

```bash
go build -o guest-stay .
./guest-stay
```

Listens on `http://localhost:8080`. Requires a `.env` file with at minimum `GUEST_PASSWORD`, `ADMIN_USERNAME`, and `ADMIN_PASSWORD`.

## Architecture

| File | Purpose |
|------|---------|
| **main.go** | Server entry point; initializes DB, templates, Google Calendar service; defines HTTP routes; starts server on port 8080 |
| **handlers.go** | Guest-facing handlers: login, calendar view, booking form, confirmation, status lookup |
| **admin.go** | Admin handlers: login, dashboard, approve/deny booking actions |
| **middleware.go** | Auth middleware: `requireGuest()` and `requireAdmin()` route guards via session validation |
| **auth.go** | Session management: token creation/validation in SQLite, 24hr session cookies |
| **db.go** | SQLite schema and queries for `bookings` and `sessions` tables |
| **calendar.go** | Google Calendar integration: fetches blocked dates (5-min cache), adds approved bookings as events |
| **email.go** | SMTP notifications to admins (new booking) and guests (approval/denial); gracefully degrades if SMTP not configured |
| **config.go** | Loads environment variables from `.env`; validates required credentials |

## Key Dependencies

- **SQLite**: `modernc.org/sqlite` (no CGO required)
- **Google Calendar API**: `google.golang.org/api` (optional — app works without it)
- **SMTP**: Standard library `net/smtp` (optional)

## Life calendar conventions

Availability is derived from all-day events on the Google calendar named by
`GOOGLE_LIFE_CALENDAR_ID`. Their titles are load-bearing — the app reads meaning out of
them in `classifyEvent` (`calendar.go`), and both the blocked-dates read and the
host-availability read go through that one function so they cannot disagree.

| Event title | Meaning |
|-------------|---------|
| Starts `Guest Stay:` or `Cat Sitting:` | An approved booking. **The only thing that blocks dates.** Written by the app on approval; do not create by hand |
| Names Jesse **and** Allison | Both hosts away — available for cat sitting |
| Names only Jesse, or only Allison | That host away, the other home — available as a regular guest stay |
| Names neither host | Both hosts away — available for cat sitting |

Two consequences worth knowing before adding events to that calendar:

- **Any all-day event that is not a booking opens the dates.** An event naming neither
  host reads as travel, so a hold that is not travel — "contractors in", a visitor
  staying over — would make those dates bookable rather than blocking them. Guest stays
  belong in the app, which writes its own blocking event on approval.
- **Host matching is substring-based** on "jesse" and "allison", case-insensitive. A
  mistitled event silently misclassifies the day.

Timed (non-all-day) events are ignored entirely.

## Deploy

### Automatic deploy (GitHub Actions + GCP OIDC)

Merging to `main` automatically deploys `guest-stay` to `dunnage` via the `deploy` job in `.github/workflows/ci.yml` once the `build` job passes. It can also be triggered manually from the Actions tab via `workflow_dispatch` on `main`.

- **Authentication:** GCP Workload Identity Federation (OIDC) — **zero GitHub secrets** are stored.
- **Scope:** The `github-actions` WIF pool/provider is owner-scoped (`jesco39`) so sibling apps (`nhl-stats`, `cask`, `whisky`) can reuse it, while the `guest-stay-deployer` SA binding is strictly restricted to `jesco39/guest-stay` on `refs/heads/main`. Instance metadata write permissions (`guestStayDeployerInstance`) are bound only on `dunnage`, and project-level permissions (`guestStayDeployer`) are limited to read-only metadata and `compute.zoneOperations.get` polling.
- **Binary & assets:** Cross-compiles `GOOS=linux GOARCH=amd64 go build -ldflags "-X main.Version=${GITHUB_SHA::7}"`, stages the binary, `templates/`, and `static/` in `~/guest-stay-staging/` (avoiding `/tmp` collisions with manual `./deploy.sh` and required because `guest-stay` loads templates and static files from disk rather than `//go:embed`), atomically installs the binary and replaces `templates/` and `static/` with `guest-stay:guest-stay` ownership (preserving `guest-stay.db`, `.env`, and `credentials.json`), restarts `guest-stay`, and runs a health check against `https://guest-stay.jesco39.com/` (following redirects).
- **One-time GCP setup:** Run `bash deploy/setup-oidc.sh` (idempotent). Do **not** enable `enable-oslogin=TRUE` on `dunnage` without migrating existing local SSH keys used by `nhl-stats`, `cask`, `whisky`, and `guest-stay` (accepted trade-off: metadata-based SSH grants `guest-stay-deploy` membership in `google-sudoers` on `dunnage`).

### Manual deploy (fallback)

```bash
./deploy.sh https://guest-stay.jesco39.com
```

The script accepts a URL, hostname, or IP and figures out the rest:

- **URL / hostname:** resolved to an IP via `dig +short`. We always connect by IP because `~/.ssh/known_hosts` has the VM's host key pinned to its IP, not its DNS name — passing a hostname to plain `ssh` triggers host-key verification failure.
- **SSH user:** defaults to `jesco` (matches the project-level SSH key in the GCP project metadata). Override via the second positional arg if needed.
- **SSH key:** the script auto-runs `ssh-add ~/.ssh/google_compute_engine` before deploying. That key is gcloud-managed and isn't a default SSH identity, so plain `ssh`/`scp` won't try it unless it's in the agent.

### Finding the VM

If the DNS record is ever missing or stale:

```bash
gcloud config set project jesco39-com
gcloud compute instances list
```

The VM is named `dunnage` in zone `us-central1-a`, in GCP project `jesco39-com`. It hosts multiple apps (guest-stay, cask). Its external IP is what you pass to `deploy.sh`.

### What deploy.sh does

1. Cross-compiles the Go binary for `linux/amd64`.
2. `scp`s the binary, `templates/`, `static/`, `deploy/`, and (if present) `credentials.json` to `/tmp` on the VM.
3. `sudo mv`s them into `/opt/guest-stay`, fixes ownership to `guest-stay:guest-stay`.
4. `sudo systemctl restart guest-stay` and prints the service status.

The systemd unit is at `/etc/systemd/system/guest-stay.service` on the VM.
