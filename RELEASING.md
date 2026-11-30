# Releasing Janus

Janus releases use Developer ID signing, Apple notarization, and Sparkle EdDSA signatures. The release command stops rather than publishing an artifact that misses any of those checks.

## One-time setup

1. Install a valid `Developer ID Application` certificate in the login keychain.
2. Create a Janus-specific `notarytool` profile:

   ```bash
   xcrun notarytool store-credentials Janus-Notary
   ```

3. Preserve the Sparkle private key stored in the login keychain under account `com.janusapp.Janus`. The matching public key is embedded in the Janus app bundle.

   Back it up somewhere outside the Mac, such as a password manager:

   ```bash
   .build/artifacts/sparkle/Sparkle/bin/generate_keys --account com.janusapp.Janus -x /path/to/janus-sparkle-private.key
   ```

   Store that file's contents, then delete the file. Restore it on another Mac with `generate_keys --account com.janusapp.Janus -f <file>`. If this key is lost, installed copies can't verify new updates, and everyone has to install the next release by hand. That happened at 0.3.4, when the key was rotated to the public key `9H2tVW4QonIcVIPJnfx+sUfgv/edDkDB9GCwTymUdZ4=`.

Never commit or print the private Sparkle key or Apple credentials.

## Build release assets

Choose a monotonically increasing semantic version, then run from the release commit:

```bash
JANUS_APP_VERSION=0.1.7 \
JANUS_NOTARY_PROFILE=Janus-Notary \
JANUS_RELEASE_NOTES_PATH=/absolute/path/to/release-notes.md \
./script/build_and_run.sh --release
```

The script derives the build number from the release commit count. `JANUS_RELEASE_NOTES_PATH` is optional. When supplied, its Markdown is embedded in the Sparkle feed.

The command produces and validates:

- `dist/Janus-<version>-<architecture>.dmg`
- `dist/appcast.xml`

The appcast is generated after notarization and stapling, so its EdDSA signature covers the exact DMG uploaded to GitHub.

## Publish

Create the matching `v<version>` tag and GitHub release from the release commit. Upload both the DMG and `appcast.xml` without renaming them. Installed copies read the feed from:

```text
https://github.com/jvaudio/Janus-Expansion/releases/latest/download/appcast.xml
```

After publication, verify that both asset URLs work without authentication and that the appcast enclosure points to the immutable tagged-release DMG URL.
