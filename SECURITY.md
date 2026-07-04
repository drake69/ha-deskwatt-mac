# Security Policy

## Supported versions

This is a small single-script utility. Only the latest commit on `main` is
supported; fixes are applied there.

## Reporting a vulnerability

Please report security issues **privately** — do not open a public issue for
anything that could expose a running setup.

- Use GitHub's **"Report a vulnerability"** (Security → Advisories) if enabled, or
- contact the maintainer directly.

Include: affected file/version, a description, and reproduction steps. You can
expect an acknowledgement within a reasonable time; please allow a fix before
public disclosure.

## Secrets and configuration

This project is designed so that **no secret ever reaches the repository**:

- Broker credentials live in `~/.mqtt_credentials` and dynamic configuration in
  `~/.scripts/.secrets` — both **outside** the repo. Only `.secrets.template`
  (placeholders, no real values) is committed.
- Restrict permissions on those files: `chmod 600 ~/.mqtt_credentials ~/.scripts/.secrets`.
- `.gitignore` excludes `.secrets`, `.mqtt_credentials`, `.env*`, `secrets/` and
  runtime logs. Verify nothing sensitive is staged before committing:

  ```bash
  git diff --cached --name-only | grep -E '\.secrets$|\.mqtt_credentials|\.env'
  ```

If a credential is ever committed by mistake, treat it as compromised: rotate the
MQTT password and purge the file from history before pushing.

## Runtime notes

- The script publishes over MQTT on the LAN. If your broker is reachable beyond a
  trusted network, enable TLS and authentication on the broker and restrict topic
  ACLs to the device's topics.
- The script only reads local state (`tmutil`, `pmset`) and publishes it; it does
  not accept remote input.
