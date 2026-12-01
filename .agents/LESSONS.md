# Lessons

Evidence-backed entries written by `/work` (see `skills/work.md` Step 4a). `/plan` reads them.

## JES-54 — 2026-11-30
- **cue:** Migrating a `google.golang.org/api` client from deprecated `option.WithCredentialsFile` or `option.WithCredentialsJSON` to `option.WithAuthCredentialsFile` / `option.WithAuthCredentialsJSON` to enforce an expected credential type.
- **lesson:** Pair it with `cloud.google.com/go/auth/credentials.NewCredentialsFromFile` (or `NewCredentialsFromJSON`): when `google.golang.org/api` enables the new auth library (`internaloption.EnableNewAuthLibrary()`), `transport/http.newClientNewAuth` discards the `CredentialsType` (`credsFile, _ := ds.GetAuthCredentialsFile()`) and passes the path to `credentials.DetectDefault`, which accepts any credential type.
- **evidence:** Replacing `option.WithCredentialsFile` in `calendar.go` with `option.WithAuthCredentialsFile(option.ServiceAccount, credentialsFile)` alone failed `TestInitCalendarServiceEnforcesServiceAccountType` (`calendar_auth_test.go`) because an `authorized_user` JSON file still initialized without error; adding `credentials.NewCredentialsFromFile(credentials.ServiceAccount, ...)` rejected the `authorized_user` file and passed the test.
