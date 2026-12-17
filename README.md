# LinkFork

A small macOS menu-bar app that becomes the default web browser, shows a picker when you click a link in another app, and opens the link in the Chrome profile you choose. It is not distributed: each person builds their own copy on their own Mac.

## Build

Run `scripts/build-app.sh` from the checkout. It needs the Swift 6.2 toolchain (or later) and fails with a message when the installed one is older. The app icon step also needs the full Xcode 26 or later, not only the command line tools. The script leaves an ad-hoc signed bundle at `build/LinkFork.app`.

## Install

Move the bundle rather than copying it, so only one copy with the identifier `local.LinkFork` is left for Launch Services. Remove an older copy in `/Applications` first:

```
rm -rf /Applications/LinkFork.app
mv build/LinkFork.app /Applications/
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/LinkFork.app
```

Then open `/Applications/LinkFork.app` once. The welcome window shows on the first open; after Quit, reopen the app from `/Applications`, and the menu-bar menu has a Welcome item to show the window again. A later rebuild makes a new `build/` copy, so repeat the same steps on every install.

Never install the copy in `build/test/`. It exists only for the checks, has its own identifier and its own name, LinkFork Test, and must never be added under Full Disk Access. It claims http and https only so the checks can send it links, so it may show under Default web browser in System Settings while a check runs, or after a check stopped before its cleanup. Never choose it there. `scripts/unregister-test-bundle.sh` or the next build removes it from that list.

## First open

The app is ad-hoc signed and built on your own Mac, so Gatekeeper may stop the first open. This applies only to this app, built by `scripts/build-app.sh`. To open it anyway, either:

- Control-click the app in `/Applications`, choose Open, and confirm Open in the dialog; or
- open System Settings, Privacy & Security, scroll to the message about LinkFork and choose Open Anyway.

You then see an icon in the menu bar and no Dock icon, and the welcome window.

### Profile access

macOS may block the app from reading Chrome's profiles, because Chrome keeps them in a folder that macOS protects. When that happens the picker shows a note that access is denied, with a row that opens the setting, and the welcome window shows the same state with a button for it. Links still open in Chrome with the first row, but the profile list is missing.

To turn the app on, open System Settings, Privacy & Security, Full Disk Access, and switch LinkFork on (add `/Applications/LinkFork.app` with the plus button if it is not listed). Then click the link again.

Be aware of what this grants: Full Disk Access lets the app read any of your files. The app reads only Chrome's Local State file and the profile pictures, and it records no links. A newly built copy may need the grant again, so switch it off and on, or add the new copy, after you reinstall. The app is signed with the hardened runtime, so no other program can load code into it to use the grant.

## Default browser

Choose Make default browser in the menu-bar menu, or press the Make default browser button in the welcome window. macOS asks you to confirm the change; confirm it. Alternatively, open System Settings, Desktop & Dock, and set Default web browser to LinkFork. After that, a link clicked in another app shows the picker.

## Rules

A rule sends the links it covers to one Chrome profile, with no picker. The rules live in one file you edit yourself:

```
~/Library/Application Support/LinkFork/rules.json
```

In the menu-bar menu, choose Open rules file to open it in your editor (the app creates it with one harmless example rule if it is missing), or Show rules file in Finder to see where it is.

The file holds a `rules` list. Each rule has a `match` and a `profile`. A `match` is a host, optionally followed by a path, in one of these forms:

- an exact host, such as `example.com`: that host only;
- a `*` label, such as `*.example.com`: exactly one label in that place, so `www.example.com` but not `example.com` or `a.b.example.com`;
- a `**.` domain, such as `**.example.com`: `example.com` and every subdomain of it, at any depth;
- an exact path, such as `code.example/team/repo`: that host and that path only;
- a path prefix, such as `code.example/team/*`: that host and every path under `/team/`.

The old `host` field still works: `"host": "example.com"` is an exact host, and `"host": "*.example.com"` means the same as `**.example.com`.

Letter case does not matter in the host; a path is compared exactly as written. The port, the scheme, the query and the fragment of the link are ignored. `profile` is the Chrome profile's directory name (such as `Default` or `Profile 1`) or its display name (such as `Work`).

The most specific rule wins, wherever it is in the file. The order is: an exact path, then a longer path prefix before a shorter one, then an exact host, then a `*` label, then a `**.` domain; among equals, the host with more fixed labels. For the link `https://code.example/team/repo` with the example file below, `code.example/team/repo` wins over `code.example/team/*`, which wins over `code.example`, which wins over `**.code.example`.

Example, using only reserved example domains:

```json
{
  "rules": [
    { "match": "code.example/team/repo", "profile": "Profile 1" },
    { "match": "code.example/team/*", "profile": "Work" },
    { "match": "code.example", "profile": "Default" },
    { "match": "**.code.example", "profile": "Profile 2" },
    { "match": "*.example.com", "profile": "Work" },
    { "host": "www.example.org", "profile": "Profile 1" }
  ]
}
```

### Save a rule from the picker

With the picker open, select a profile and press Cmd+S (the Save rule row). A window lists the rules that would cover the link, numbered 1 to 5, from the exact host to the whole domain, each with a line in plain words. Press a number to choose one, Tab to move to the profile pop-up, Return to save, and Esc to cancel. The rule is added to the file and the link opens in the chosen profile. The save window never offers the catch-all rule below.

### Catch-all rule

Write `"match": "**"` by hand to send every link that no other rule matches to one profile:

```
{ "match": "**", "profile": "Default" }
```

The picker then no longer shows for those links. More specific rules still win, and file links still show the picker. Remove the rule to bring the picker back. `**/**` is refused: the rules file is read as broken, and the message tells you to write `"match": "**"`. The catch-all is never in the example file above.

### Errors and checking a rule

If the file has a mistake (for example a trailing comma), no rule is applied: the picker shows as normal with a short message that the rules file has an error, and the menu names the line and column. Fix the file and save it; the next link reads it again. A rule whose profile Chrome does not have also shows the picker.

To check a rule, run the built app in its resolve mode with a link. It prints one line and opens nothing:

```
LinkFork.app/Contents/MacOS/LinkFork --resolve https://code.example/team/repo/pulls
```

A line starting with `rule` names the match and the profile directory the link would open in, such as `rule code.example/team/* Profile 1`. A line starting with `picker` means the picker would show; `rules-broken` followed by a line and column means the file has an error.

## License

MIT. See [LICENSE](LICENSE).
