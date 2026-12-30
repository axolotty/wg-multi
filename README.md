# WG-Multi

**English** | [Français](README.fr.md)

macOS menu bar app that turns on **several WireGuard tunnels at the same time**, which the official app does not do (one tunnel at a time).

- macOS 14 or later, Apple Silicon (arm64).
- The tunnels are run by a locked-down root helper; the administrator password is asked for only when installing the helper, when updating it (“Update Helper…”), for each import, and to edit, export or delete a tunnel.
- Interface in English, French, Spanish, Italian, German, Simplified Chinese and Japanese: the app follows the language of macOS, English otherwise. The Spanish, Italian, German, Chinese and Japanese translations have not been reviewed by native speakers yet: corrections are welcome.
- MIT License.

## Installation

1. Download `WG-Multi-X.Y.Z.zip` from the [Releases](https://github.com/axolotty/wg-multi/releases) page and unzip it.
2. Drag `WG-Multi.app` to `/Applications`. Updates from the app need to write to the folder it is in.

Nothing else to install: no Homebrew, no bash. The tools it needs (`bash`, `wg`, `wg-quick`, `wireguard-go`) are inside the app.

### First launch (Gatekeeper)

The app is signed “ad hoc” and is not notarized by Apple. On macOS 15 and later, the first launch is blocked:

1. Launch the app once (it is refused).
2. Open System Settings > Privacy & Security, scroll down to the message about WG-Multi and click “Open Anyway”.

Alternative in the terminal:

```
xattr -dr com.apple.quarantine /Applications/WG-Multi.app
```

This command removes the quarantine attribute: macOS no longer checks where the app comes from. Use it only on an app downloaded from this Releases page.

### Installing the helper

On first launch, the menu offers “Install Helper…”. The administrator password is asked for once. The installation creates:

- `/usr/local/libexec/wg-multi/` (root:wheel, 755): `helper` and `bin/` with `bash`, `wg`, `wg-quick`, `wireguard-go`, copied from the app;
- `/etc/wireguard` (root, 700), the configurations folder; what it already holds is left unchanged;
- `/etc/sudoers.d/wg-multi` (0440, checked by `visudo`).

The sudoers rule looks like this (`user` is your account):

```
user ALL=(root) NOPASSWD: /usr/local/libexec/wg-multi/helper list, ... status, ... version, ... show *, ... up *, ... down *, ... keyid, ... challenge, ... signed *
```

Only these helper subcommands run without a password: `list`, `status`, `version`, `show NAME`, `up NAME`, `down NAME`, plus `keyid`, `challenge` and `signed` (Touch ID, see “Security”: `keyid` only prints the fingerprint of a public key, and `signed` acts only when shown a valid signature).

`import` is left out of the rule on purpose: it writes to `/etc/wireguard` and so always asks for the password. The helper also refuses `import` when it is run through `sudo`.

When the installed helper or tools differ from the app's (for example after an update), the menu shows “Update Helper… (administrator password)”. The installer records the version of the app that installed them (`/usr/local/libexec/wg-multi/app-version`, root-owned). The installer also keeps a copy of itself there (`install.sh`), compared like the helper and the tools. If the files differ while the app is not newer than that version (compared as versions; an unknown version or 0.0.0 never counts as newer), they were not changed by an update: the app's files were modified after the install. The menu then shows “WG-Multi Files Modified…” instead, which warns that WG-Multi should be reinstalled from the official page before the helper is updated; updating anyway takes an explicit second button. This check is a heuristic against accidental or naive changes, not a defense against malware aimed at WG-Multi: such software, running as you, can also change the version written in the app.

While the installed helper is older than the app (or the app's files were modified), the actions that need the new helper are blocked: import (files and official app), saving in the editor (and renaming), export, deletion, turning Touch ID on and off. Each shows “Update the Helper First”, with a button that starts the helper update. Turning tunnels on and off keeps working. At launch, an older helper is reported once, in an alert that offers the update (it contains security fixes).

## Usage

The menu lists the tunnels of `/etc/wireguard`: `● name  address  ↓received ↑sent` for an active tunnel, `○ name  address` otherwise. A click turns the tunnel on or off. The icon changes when at least one tunnel is active.

Other menu items:

- “Manage Tunnels…”: opens the tunnel management window (see below)
- “Import Configurations…”
- “Import from the WireGuard App…”
- “Open the Configs Folder”
- “Launch at Login”
- “Check for Updates” (becomes “Update X.Y.Z Available…” when a newer version exists)
- “Quit” (see “Quitting” below)

### Importing configurations

Two ways to take over the tunnels of the official WireGuard app:

- **ZIP export**: in the official app, File menu > “Export Tunnels to Zip…” (« Exporter les tunnels en Zip… » in French), also in the action menu of the tunnel list, then “Import Configurations…” and choose the ZIP.
- **Direct import**: “Import from the WireGuard App…”. The official app stores each tunnel in your login keychain (a “generic password” item, service `com.wireguard.macos`). WG-Multi lists these items without reading their content, then shows the names with a checkbox (all checked). For each checked tunnel, macOS asks for your login password, sometimes several times, because the item belongs to the other app. “Always Allow” adds WG-Multi to the apps allowed for that item only (one tunnel at a time), and this permission is tied to the app's exact signature: without an Apple developer signature, each WG-Multi update loses it. For several tunnels, the ZIP export is therefore simpler (no login password). Either way, the import is needed only once: the tunnels then stay in WG-Multi. A refused tunnel is skipped, the others go on. If no tunnel is found, a message says so.

In both cases, the rules below apply (corrected names, whitelist, a single administrator password for the batch). The content of the configurations is neither logged nor kept by the app. It never goes on a command line (visible to every user of the Mac with `ps`): the app writes it to a private temporary folder (700, files 600), the helper reads it with your rights (`sudo -u` your account, never as root), then the folder is deleted. The administrator command itself is passed to `osascript` on its standard input. Do not turn on the same tunnel in both apps at the same time.

- Several `.conf` files and/or `.zip` archives at once (the official WireGuard app's export is a ZIP of `NAME.conf` files). At most 64 files per import, a single administrator password for the batch.
- Each file: at most 65,536 bytes, UTF-8 text, with an `[Interface]` section holding `PrivateKey` (an empty or incomplete configuration is refused, by the helper too).
- In a ZIP, only regular `.conf` files are taken, at any depth; symbolic links, hidden files and the `__MACOSX` folder are skipped. The archive is unpacked with your rights into a private temporary folder, deleted afterwards. An archive with more than 256 items or more than 1 MB once unpacked is refused; since an archive can lie about its own sizes, the limits are also enforced while it is unpacked.
- The tunnel name is the file name without `.conf`: letters, digits and `_=+.-`, at most 15 characters, no leading dot. Otherwise it is corrected (accents removed, other characters replaced by `-`, cut to 15 characters); a name already in use gets `-2`, `-3`… The corrected names and the skipped files are listed before the import, which can be cancelled.
- A failed file does not prevent the others from being imported; the result gives the imported tunnels and the failures.
- Only these keys are accepted (case and spaces around `=` ignored):
  - `[Interface]`: `PrivateKey`, `Address`, `DNS`, `MTU`, `ListenPort`, `Table`
  - `[Peer]`: `PublicKey`, `PresharedKey`, `AllowedIPs`, `Endpoint`, `PersistentKeepalive`
- Any other key or section is refused, in particular `PostUp`, `PreUp`, `PostDown`, `PreDown` and `SaveConfig`. Reason: `wg-quick` runs these commands as root; a tampered configuration could therefore run anything with administrator rights. The helper checks the whitelist again each time a tunnel is turned on or off.
- The values are checked too, by the app and again by the helper:
  - control characters are refused (all but tab, and a CR at the end of a line for CRLF files);
  - `*`, `?`, `(` and `)` are refused in every value, and `[` everywhere except in `Endpoint` (an IPv6 endpoint is written `[address]:port`): `wg-quick` splits some values unquoted, so the shell would expand them;
  - in `Address`, `DNS` and `AllowedIPs`, a word (separated by commas or blanks) that starts with `-` is refused: it would become an option of `ifconfig`, `route` or `networksetup`;
  - a file that starts with a UTF-8 byte order mark (BOM) is refused: save it as UTF-8 without a BOM.
- `wg-quick` never reads the file itself. For each up and down, the helper gives it a canonical copy built from what the whitelist accepted: the `[Interface]` and `[Peer]` sections and `Key = value` lines with the usual spelling of each key, without comments or blank lines. The copy is in a folder only root can read, deleted afterwards.
- If an active tunnel's configuration is changed by hand and no longer passes, turning it off is refused too (`wg-quick` would run it): the message says so and names the bad line.

### Editing, exporting, deleting

“Manage Tunnels…” opens a window (the same one if it is already open) with a table of the tunnels: name, state (`● active` / `○ inactive`), address and, for an active tunnel, the traffic `↓ received ↑ sent`. While the window is open and visible, the state and traffic are refreshed every 2 seconds (`helper status`, no password); refreshing stops when it is closed. The window neither shows nor reads any key: it is filled like the menu, without exporting any configuration. Double-clicking a row (or pressing Return) turns that tunnel on or off, exactly as its menu item does, with the same conflict checks and warnings; with several rows selected it does nothing.

Several tunnels can be selected (⌘ or ⇧ click). Buttons: “Import…” (the same import as the menu), “Edit…” (one tunnel), “Export…” (one tunnel) and “Delete…” (one or more). Each action, except the import which has its own rules, asks for the administrator password, because `/etc/wireguard` is readable by root only, or for your fingerprint if Touch ID is on (see “Touch ID”). “Edit…” and “Delete…” are greyed out as soon as an active tunnel is selected (“Turn the tunnel off to change it”): turn it off first. “Export…” also works for an active tunnel.

- **Edit…**: opens a window with the tunnel's name and its configuration as text (monospaced font, without autocorrection or smart quotes, which would damage the keys). The name and the configuration are checked while typing (the same rules and the same whitelist as the import; a name already taken, case ignored, is refused) and “Save” stays greyed out while there is an error. Renaming and new content go through a single password, and the content takes the same path as for the import (private file, never on a command line); the content is replaced only if the rename succeeded. On failure, the window stays open with the message. The text is neither logged nor written to disk, and it is cleared when the window closes.
- **Export…**: saves the full configuration, **private key included**, to the file of your choice (`NAME.conf` by default), readable by you only (permissions 600). Keep this file safe.
- **Delete…**: after a single confirmation listing the chosen tunnels, erases their configurations for good, with a single password or a single fingerprint for the whole batch (at most 64 tunnels). A failure does not stop the other deletions; a message gives the number of tunnels deleted and the reason for each failure. To keep a configuration, export it first.

### Configurations folder

`/etc/wireguard` is readable by root only: the Finder cannot show it. “Open the Configs Folder” explains this and offers to open `/etc`; to add a tunnel, use the import.

### Quitting

Each active tunnel runs on its own, as a root process, independent of the app. When tunnels are active, “Quit” asks first:

- “Turn Off and Quit” turns every active tunnel off (no password), then checks the state again and quits. If a tunnel is still active (it could not be turned off, did not answer within 30 seconds, or came up meanwhile), the app stays open and says which one and why.
- “Leave On and Quit” quits and leaves the tunnels connected.
- “Cancel” keeps the app open.

Unless you choose to turn them off, the tunnels keep running after WG-Multi quits. Restarting the Mac turns them all off. When you open WG-Multi again, it shows the tunnels that are still active, and you can turn them off from the menu. Only the menu's “Quit” asks. Logging out, shutting down and the restart after an update never do: during an update, the tunnels stay connected.

Quit, and the restart after an update, first wait for a tunnel being turned on or off to finish (at most a minute; past it, you choose whether to quit anyway), so the app never dies under a `wg-quick` it started. The update menu item is greyed out meanwhile.

## Touch ID

Touch ID can replace the administrator password for the actions on configurations.

- **Turning on**: “Turn On Touch ID…” in the menu. The helper must be installed and up to date (otherwise, first use “Install Helper…” or “Update Helper…”), and the Mac must have Touch ID with at least one fingerprint enrolled. The app creates a key in the Mac's Secure Enclave, usable only after a fingerprint read, then saves its public key in the helper; this enrollment asks for the administrator password once. The public key is written into the administrator script itself, never into a temporary file that another program could swap while the password window is open. Right after, the app asks the helper which key it holds (`helper keyid`, see below) and checks that it is its own. The menu then shows “Touch ID: On”.
- **What is protected**: importing configurations (files, ZIP or the official WireGuard app), exporting, opening in the editor, saving a change and deleting tunnels ask for your fingerprint instead of the password. One fingerprint is enough per action, even for an import or a deletion of several tunnels, or a rename with new content; each action asks for its own fingerprint, even right after unlocking the Mac with Touch ID. Turning a tunnel on and off never asked for a password and still does not.
- **Falling back to the password**: if you cancel the fingerprint request, the action is dropped without changing anything. If Touch ID is unavailable (locked after too many attempts, no sensor, or Mac lid closed) or another error prevents the signature, the app explains it, without turning Touch ID off, and offers “Use Password” or “Cancel”. If the fingerprint request offers “Use Password”, this button leads straight to the administrator password.
- **Key check**: before each action, and before asking for your fingerprint, the app asks the helper for the fingerprint of the key it holds (`helper keyid`: the SHA-256 of the public key, no password needed) and compares it with its own key's. If they differ, nothing is signed and the app warns: “The Touch ID key saved in the helper is not WG-Multi's. Turn Touch ID off, then on again.” This means a key other than the app's was saved in the helper (by another program, or by a leftover enrollment): turn Touch ID off (which erases that key, administrator password), then turn it on again. The app never saves a key again on its own. The same check follows a refused signature: if the key is still the app's, the refusal is reported as an anomaly and the key is kept.
- **Changed fingerprints**: adding or removing a fingerprint makes the key unusable (on purpose: a fingerprint added later does not give access to the actions). The app detects it by comparing the fingerprint state saved when Touch ID was turned on with the current one; it says so, turns Touch ID off and moves to the password if you choose to; turn Touch ID on again with “Turn On Touch ID…”. The same happens if the helper no longer holds a key. A refused signature or an expired challenge never turns Touch ID off by itself.
- **Turning off**: “Turn Off Touch ID” erases the public key from the helper (administrator password), then the app's key.
- **Installing or updating the helper** always asks for the administrator password. Touch ID stays on across helper updates: the public key is kept in `/etc/wireguard`, not in the helper's folder.
- The app's key is kept encrypted in `~/Library/Application Support/WG-Multi/touchid.key` (readable by you only); it only works with this Mac's Secure Enclave. The fingerprint state saved when Touch ID was turned on (not secret) is in `touchid.state`, next to it.

## Conflict rules

Checked when a tunnel is turned on, against the tunnels already active.

**Blocking** (the tunnel is not turned on):

- a second tunnel with `DNS` (counts even with `Table = off`);
- a second default route in the same family: `0.0.0.0/0` for IPv4, `::/0` for IPv6, in a peer's `AllowedIPs`.

**Warning** (you can turn it on anyway):

- overlapping `AllowedIPs` (default routes excluded);
- the same interface address (compared without the prefix);
- a tunnel connected in the official WireGuard app (detected with `scutil --nc list`);
- an IPv4 default route on one side and an IPv6 one on the other: IPv4 goes through the tunnel with the IPv4 route, IPv6 through the one with the IPv6 route.

With `Table = off` (lowercase, as `wg-quick` requires), `wg-quick` installs no route: that tunnel's `AllowedIPs` are ignored for the default route rule and for the overlaps.

## Updates

- The app asks GitHub at launch, then every 24 h, and offers the new version in the menu. It installs nothing without your click.
- Each update is checked before replacing the app: Ed25519 signature of the archive (public key built into the app), bundle identifier `io.github.axolotty.wg-multi`, a version equal to the release's and newer than the installed one, then `codesign --verify`. On failure, the installed app is left untouched.
- Downloads come from `github.com/axolotty/wg-multi` only. The only data sent is the request itself, with the header `User-Agent: WG-Multi`.
- The app must be able to write to its folder (hence `/Applications`).

## Uninstalling

1. Turn off every tunnel from the menu (no `●`), uncheck “Launch at Login” if needed, then “Quit”.
2. Delete the helper, its tools and the sudoers rule (administrator password):

   ```
   sudo rm -rf /usr/local/libexec/wg-multi
   sudo rm -f /etc/sudoers.d/wg-multi
   ```

3. If Touch ID was on, also delete its public key and the app's key:

   ```
   sudo rm -rf /etc/wireguard/.touchid.pem /etc/wireguard/.touchid-state
   rm -f ~/Library/Application\ Support/WG-Multi/touchid.key ~/Library/Application\ Support/WG-Multi/touchid.state
   ```

4. Delete the app:

   ```
   sudo rm -rf /Applications/WG-Multi.app
   ```

5. Optional, **careful**: `/etc/wireguard` holds your configurations, private keys included, and is also used by `wg-quick` without the app. Delete it only if you no longer need it or have a copy:

   ```
   sudo rm -rf /etc/wireguard
   ```

## Security

- The tools are copied to `/usr/local/libexec/wg-multi/` as root:wheel, because `wg-quick` runs as root: it must not use files the user can modify (such as a Homebrew installed under your account).
- Before any action, the helper checks that itself, `bin/` and its content, `/etc/wireguard` and all their parent folders belong to root and are writable neither by the group nor by others. Otherwise it stops (exit code 3) and the menu offers to reinstall. It runs the tools with an empty environment, except `PATH`.
- Tunnel names are validated (exit code 2 otherwise) and configurations go through the whitelist above.
- Touch ID: `import`, `export`, `replace`, `rename` and `delete` ask for the administrator password, or a Touch ID signature. Enrollment (`helper enroll`, administrator password) saves the app's P-256 public key (private key in the Secure Enclave, usable only with your fingerprint) in `/etc/wireguard/.touchid.pem` (root, 600); `helper unenroll` erases it, along with the `.touchid-state` folder. Enrollment puts the PEM inline in the administrator script, after a strict check (armor and base64 lines only), so no file is read while the password window is open. `helper keyid` (no password) prints the SHA-256 of the enrolled public key in DER form (SubjectPublicKeyInfo), or `none`; the app compares it with the SHA-256 of its own key's DER after enrolling and before each action, so a key enrolled by someone else is never used. For an action, the app gets a random nonce from `helper challenge` (32 bytes, single use, valid for 60 seconds), signs the command, its arguments, the nonce and the SHA-256 digest of the content, then calls `helper signed COMMAND ARGS…`. Each nonce has its own file in `/etc/wireguard/.touchid-state` (root, 700), named after the nonce; at most 16 are pending (a few more for a moment when challenges run at the same time; the next one trims back), and a new challenge drops expired ones, then the oldest, so a flood of challenges can neither block a new one nor wear out the app's key. A local process that keeps asking for challenges can still drop the app's nonce before it is used, and so make Touch ID actions fail (the app retries once); the administrator password still works. The nonce and then the signature go on standard input, as the first two lines before the content, never on the command line (visible to everyone with `ps`). The helper consumes the nonce named there before any other check, atomically, keeps the input in that private folder, verifies the signature with `/usr/bin/openssl` and only then runs the command, with the same checks as with the password. A wrong signature, one from another key, or one covering another command, other arguments or other content is refused without changing anything (“signature refusée”); an unknown, used or expired nonce gets its own error (“défi inconnu ou expiré”), after which the app asks for a new nonce once, without a new fingerprint. `enroll` and `unenroll` stay out of the sudoers rule. Touch ID protects against another user or an action without a fingerprint, not against malware already running in your session: such software could use the app's key by showing its own fingerprint request.

What WG-Multi does not protect against: a program already running under your account can modify `WG-Multi.app` itself (in `/Applications` for example), including the helper and the tools it contains. A reinstall of the helper copies as root what the app holds at that moment: trust rests on the app you downloaded and on the folder where it is installed.

## Alternative in the terminal

Without the app:

```
brew install wireguard-tools
sudo wg-quick up <file.conf>
```

`wg-quick` can also turn on several tunnels at once. The official WireGuard app, on the other hand, turns on only one at a time.

## Building from source

Requirements: macOS arm64, Command Line Tools or Xcode with Swift 6 or later, and Go 1.23.1 or later to build wireguard-go.

```
swift test
bash Tests/helper/test-helper.sh        # likewise for the other Tests/helper/*.sh
scripts/build-app.sh X.Y.Z
```

`scripts/build-app.sh` builds the tools from the sources pinned in `scripts/tools.lock` (checked by sha256 or by commit), then produces `build/WG-Multi.app` and `build/WG-Multi-X.Y.Z.zip`. Without Go, `scripts/build-app.sh X.Y.Z --incomplete` builds the app without wireguard-go, for local use: no zip is produced and the helper cannot be installed.

## Bundled third-party software

| Software | Version | License |
| --- | --- | --- |
| bash | 5.3 + 20 official patches (001 to 020) | GPL v3 or later |
| wireguard-tools: `wg-quick` | v1.0.20260223 | GPL-2.0 |
| wireguard-tools: `wg` | v1.0.20260223 | GPL-2.0 OR MIT |
| wireguard-go | 0.0.20250522 | MIT |
| Go standard library and runtime, built into `wireguard-go` | Go toolchain of the build (named in `SOURCES.txt`) | BSD-3-Clause |
| `golang.org/x/crypto`, built into `wireguard-go` | v0.37.0 | BSD-3-Clause |
| `golang.org/x/net`, built into `wireguard-go` | v0.39.0 | BSD-3-Clause |
| `golang.org/x/sys`, built into `wireguard-go` | v0.32.0 | BSD-3-Clause |

The license texts are in [`Resources/licenses/`](Resources/licenses) and in the app. The Go licenses are collected at build time by `scripts/build-tools.sh`: the toolchain's, and those of the modules listed in the build info of the `wireguard-go` binary (`go version -m`), exactly the ones linked in; the build fails if one is missing. In the app they are `licenses/go-LICENSE` and `licenses/go-module-*-LICENSE`, and `licenses/SOURCES.txt` gives each module's version. The sources of bash (with its patches) and of wireguard-tools are attached to each release.

## Trademarks and license

"WireGuard" and the "WireGuard" logo are registered trademarks of Jason A. Donenfeld.

WG-Multi is not affiliated with WireGuard or Jason A. Donenfeld, and is not endorsed by them.

WG-Multi is distributed under the MIT License: see [LICENSE](LICENSE).
