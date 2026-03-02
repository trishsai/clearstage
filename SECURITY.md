# Security

Clearstage can be given Accessibility and Screen Recording access, so please take security problems seriously, and privately.

## Report a problem

Use [private vulnerability reporting](https://github.com/trishsai/clearstage/security/advisories/new). Please don't open a public issue. This is a one-person project, so replies may take a few days.

Useful things to include: the version from Settings, your macOS version, and steps to reproduce. Leave out personal window titles.

## Supported versions

Only the newest release gets fixes.

## Worth knowing

- The release is signed ad hoc and not notarised. Apple has not checked it. You can confirm that GitHub built a download from this source with `gh attestation verify <zip> --repo trishsai/clearstage`.
- The app has no network code. [Privacy and permissions](docs/PRIVACY_AND_PERMISSIONS.md#network) shows how to check.
- `session.json` and `last-session.json` contain window titles and are not encrypted.
- The lab build (`build-app.sh lab`) uses a weak signature on purpose. Don't install it for daily use, and remove its entries from Accessibility and Screen Recording when you finish.
- There has been no independent security review.
