# Wattch updates

Open **⋯ → Wattch Settings… → Updates**. Checks are off by default. **Check for Updates…** runs a check now. Automatic checks run roughly daily while Wattch is running. **Include prereleases** opts into alphas, betas and release candidates in addition to stable versions. The widget never checks. No sensor readings or app lists are sent to GitHub.

- **Development / test DMG:** No signing key is embedded. Wattch checks the 100 most recent public GitHub Releases, ignores drafts and unrecognized tags, and compares numeric version components and prerelease stages. A newer release is announced once per tag during automatic checks. The only action opens the official [Releases](https://github.com/MatthewS65537/Wattch/releases) page. No asset is downloaded or installed by Wattch. The existing `v0.1.0-alpha.1` is older than test build `0.1.0-alpha.2`.
- **Update-enabled distribution:** Sparkle 2.11 checks the signed `updates` branch feed, filters the `preview` channel and compares increasing `CFBundleVersion` build numbers. It verifies Ed25519 signatures on the feed and archive before extraction, checks the feed bundle ID, and handles installation and relaunch with user approval. Missing or invalid signatures fail closed. The Releases link is always available. Install the initial trusted build manually in a writable Applications folder, not on the mounted disk image.

The updater signature is separate from Apple signing. These builds are ad hoc, **not** Developer ID signed or notarized. macOS can block installation or launch. Do not remove quarantine or disable Gatekeeper. Build locally from reviewed source if necessary. A trusted initial installation matters: never trust a key supplied by an unverified download.

For local ad hoc builds, pass `WATTCH_ADHOC_ENTITLEMENTS=App/AdHoc.entitlements` alongside `CODE_SIGN_IDENTITY=-`. Without a Team ID, hardened runtime can reject the embedded Sparkle framework even when `codesign --verify` succeeds. This exception relaxes library validation for the host app only. Omit it for Developer ID builds and sign the app and framework with the same team.

## Prepare a release on a trusted Mac

Use a clean checkout of the reviewed commit with Xcode 16+, Python 3.9+ and GitHub CLI. Only the maintainer performs these steps. The build script does not publish, tag, change credentials or upload anything.

1. Once, resolve the pinned Sparkle package and create the dedicated **Wattch** key in the login Keychain:

   ```sh
   dd=$(mktemp -d)
   xcodebuild -resolvePackageDependencies -project Wattch.xcodeproj -scheme Wattch \
     -derivedDataPath "$dd" -onlyUsePackageVersionsFromResolvedFile
   tools="$dd/SourcePackages/artifacts/sparkle/Sparkle/bin"
   "$tools/generate_keys" --account Wattch
   "$tools/generate_keys" --account Wattch -p
   ```

   Record the public key independently. Protect and back up the private key securely outside the checkout. Never put it in Git, build settings, chat, shell arguments or CI. Never regenerate it for an existing channel. If lost, distribute a newly trusted build manually.

2. Choose a strictly increasing build number and version across **both** channels. Tags are `vX.Y.Z` or `vX.Y.Z-alpha.N`, `-beta.N`, `-rc.N` (positive N). Build 2 is reserved for the test DMG. For the **first signed feed only**, for example:

   ```sh
   python3 scripts/release.py 0.1.0-alpha.3 3 /tmp/wattch-alpha3 --first
   ```

   Thereafter, fetch the current feed directly from the branch, **not** a cached browser copy, and use `--previous`:

   ```sh
   git fetch origin updates
   git show FETCH_HEAD:appcast.xml > /tmp/previous.xml
   python3 scripts/release.py 0.1.0 4 /tmp/wattch-stable --previous /tmp/previous.xml
   ```

   The output directory must not exist. The script verifies the previous feed with the same Keychain account, builds a universal app and widget, checks ad hoc signatures and metadata, signs the ZIP and feed, and verifies both. A preview retains all previous entries. A newer stable replaces them. CI uses `--self-test` with a throwaway key, tests tampering, and never uploads those packages. **Never distribute self-test output.**

3. Before publishing, independently inspect the ZIP, compare its embedded `SUPublicEDKey` to the recorded public key, verify the checksum and test launch on macOS. Check both channels on a test installation. Confirm the tag, commit, archive file name, preview flag and generated URLs match. Avoid concurrent publishers.
4. **Only with release approval**, create a GitHub Release at that commit and attach the exact generated `Wattch-<version>-universal.zip`. Mark prereleases as such. Publish the asset first, download it again and compare SHA-256. Only then commit the generated `appcast.xml` unchanged at the root of the dedicated `updates` branch (create an orphan branch for the first feed; use a separate checkout). Never force-push. Verify the raw feed byte-for-byte at `https://raw.githubusercontent.com/MatthewS65537/Wattch/updates/appcast.xml` after cache expiry. Do not edit the XML after signing. Verify **Check for Updates…** on a previously trusted build, accept and confirm restart into the new version.
5. For a broken release, publish a corrected **higher** version/build, never a downgrade. If publication stops after uploading the ZIP, existing signed clients remain on the last signed feed.

Run `python3 -m unittest discover -s Tests` for feed checks. On macOS run `swiftc App/Release.swift Tests/Updates/main.swift -o /tmp/update-check && /tmp/update-check` for the fallback comparator. See [Sparkle documentation](https://sparkle-project.org/documentation/) for the signing and installation model.
