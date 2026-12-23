# Nibble

A small, fast notes app for macOS. Every note is a plain Markdown file in a folder you choose.

![Nibble's main window with a note open](docs/images/nibble.jpg)

- **Your files, on your disk.** There is no account and no cloud service. Other apps can read and edit the same files.
- **Markdown that looks finished as you type.** Headings, lists, checkboxes, quotes, links and highlighted code are styled in place.
- **In the menu bar too.** Click the icon for a quick note or your recent ones.
- **Workspaces.** Keep separate folders of notes, each with its own color.
- **Columns.** Split one note into up to four columns.

The [user guide](docs/GUIDE.md) covers every feature and shortcut.

## Requirements

- macOS 26 or later
- Xcode with Swift 6.2 or later, to build it

There are no third-party packages to download.

## Build and install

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

## Share it with other people

A normal build is signed only for your own use. On another Mac, macOS blocks it because it can't tell who made it. To avoid that, sign it with a Developer ID certificate and have Apple check it ("notarize" it). This needs a paid [Apple Developer Program](https://developer.apple.com/programs/) membership.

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

The build runs only on Macs with the same kind of chip as yours.

## Credits

Nibble includes the JetBrains Mono Nerd Font, under the [SIL Open Font License](Resources/Fonts/OFL.txt).
