# Contributing

Thanks for looking. Clearstage moves people's windows around minutes before they present, so changes here should be small, tested and honest about what they can't do.

## Test it in a real call

Nobody has done this yet, and it needs no code. You need a second person or device. Follow the [manual call script](docs/VERIFICATION.md#manual-call-script), then open a [meeting test report](https://github.com/trishsai/clearstage/issues/new?template=meeting-test.yml). A failure is as useful as a pass.

Second displays, Intel Macs and macOS 14 also need testing.

## Report a problem

Use the [bug report](https://github.com/trishsai/clearstage/issues/new?template=bug.yml). Settings shows the version. Please don't attach `session.json` or `last-session.json` without reading them first: they contain your window titles.

## Change the code

```sh
cd app && swift test
```

Xcode 16 or later. On an exFAT drive, add `--scratch-path ~/Library/Caches/clearstage-test`.

To try the app without touching your own windows, start the stand-in apps and limit Clearstage to them:

```sh
app/scripts/fixtures.sh start
app/scripts/build-app.sh lab
CLEARSTAGE_ONLY_BUNDLE_PREFIX=app.clearstage.fixture. CLEARSTAGE_DATA_DIR=/tmp/clearstage \
  ~/Library/Caches/clearstage-out/lab/Clearstage.app/Contents/MacOS/Clearstage
app/scripts/fixtures.sh stop
```

Never give the lab build to anyone. Its signature lets any app with the same identifier reuse its permissions, which is handy for development and unsafe otherwise.

### Rules the code depends on

1. Write the journal entry before making a change. If the write fails, don't make the change.
2. Read the result back from macOS. Don't trust the return value.
3. Anything Prepare can do, Restore must undo, with a test in `EngineTests.swift`.
4. If something can't be known or undone, say so in the interface.
5. No network code and no private APIs.

### Pull requests

- One change per pull request, with a test when behaviour changes.
- Say what you ran, on which Mac and macOS version, and what you did not test.
- Interface changes need a screenshot and should follow [DESIGN.md](docs/DESIGN.md).
- `python3 app/scripts/check-links.py` checks links and images in the docs and website.

By contributing you agree that your work is released under the [MIT licence](LICENSE).

## Releasing

1. Update `VERSION`, `LABEL` and `TAG` in `app/scripts/build-app.sh`, the [changelog](CHANGELOG.md), and add notes in `docs/releases/`.
2. Push a tag that matches `TAG`, such as `v0.1.0-alpha.1`. GitHub builds it, records its origin and leaves a draft release.
3. Download the draft's zip, open it on a Mac, then publish.
4. Update the download link and SHA-256 in `site/index.html`.
