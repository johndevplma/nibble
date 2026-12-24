---
description: Build, test and release Nibble from source.
---

# Build Nibble yourself

You need Xcode with Swift 6.2 or later. There are no third-party packages to download.

```bash
CONFIG=release ./scripts/build-app.sh
```

This creates `build/Nibble.app`. Drag it to your Applications folder and open it. If you are updating, quit the old copy first. Your notes and settings stay as they are.

If the build reports that `actool` is missing, point the command line tools at Xcode:

```bash
sudo xcode-select -s /Applications/Xcode.app
```

The first launch copies the settings from Jot, the app's former name, if this Mac has them.

## Develop

| Task | Command |
| --- | --- |
| Debug build of the app | `./scripts/build-app.sh` |
| Run all tests | `./scripts/test.sh` |
| Run some tests | `./scripts/test.sh --filter ShortcutTests` |

The code has three parts, each building on the one before:

| Folder | What is in it |
| --- | --- |
| `Sources/NibbleCore` | Markdown rules, editing commands, and reading and saving notes. No user interface. |
| `Sources/NibbleEditor` | The text editor: styling, folding, columns and pasting. |
| `Sources/Nibble` | The app: windows, menu bar popover and settings. |

To try a build without touching your own notes or settings, give it its own identity and sample folder:

```bash
OUT=build-test BUNDLE_ID=local.nibble.test ./scripts/build-app.sh
```

```bash
mkdir -p /tmp/nibble-notes
```

```bash
NIBBLE_DEFAULTS_SUITE=nibble.test NIBBLE_FIXTURE_WORKSPACES=/tmp/nibble-notes build-test/Nibble.app/Contents/MacOS/Nibble
```

## The website

The site is in `docs/`. To preview it:

```bash
cd docs && npm install && npm run dev
```

The promo video has its own project in `promo/`.

## Share it with other people

A normal build has no verified developer. On another Mac, macOS blocks it until the person chooses Open Anyway. To avoid that, sign it with a Developer ID certificate and have Apple check it ("notarize" it). This needs a paid [Apple Developer Program](https://developer.apple.com/programs/) membership.

**Once per Mac**

1. In Xcode, open Settings → Accounts, add your Apple Account, and select your team.
2. Choose Manage Certificates → **+** → **Developer ID Application**. Only the team's Account Holder can create one.
3. Find the certificate's full name, which looks like `Developer ID Application: Your Name (TEAMID)`:

   ```bash
   security find-identity -v -p codesigning
   ```

4. Create an app-specific password at [account.apple.com](https://account.apple.com), then store it in your keychain. The command asks for your Apple Account, team ID and that password:

   ```bash
   xcrun notarytool store-credentials nibble-notary
   ```

**For each release**

1. Raise the version in `Resources/Info.plist`, then build with your certificate's name:

   ```bash
   CONFIG=release SIGN_ID="Developer ID Application: Your Name (TEAMID)" ./scripts/build-app.sh
   ```

2. Zip the app and send it to Apple. This waits for the answer, which should be `Accepted`:

   ```bash
   ditto -c -k --keepParent build/Nibble.app build/Nibble.zip
   ```

   ```bash
   xcrun notarytool submit build/Nibble.zip --keychain-profile nibble-notary --wait
   ```

3. Attach Apple's approval to the app and check the result:

   ```bash
   xcrun stapler staple build/Nibble.app
   ```

   ```bash
   spctl -a -vv build/Nibble.app
   ```

4. Zip it again, so the download includes the approval, and share that zip:

   ```bash
   ditto -c -k --keepParent build/Nibble.app build/Nibble.zip
   ```

Build on an Apple silicon Mac; the app runs only on the kind of chip it was built on.
