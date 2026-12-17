# App updates come from Sparkle and the latest published release

EvniaOSS installs App updates with Sparkle 2, the package's only dependency, pinned to an exact version and raised on purpose. Installed copies read the feed at `releases/latest/download/appcast.xml`, so only the newest published GitHub release is offered: drafts and pre-releases never are, and publishing a release is what ships it. Every release carries its own `appcast.xml`, generated and signed by `scripts/release.sh`.

The feed and each download are signed with one EdDSA key. The private key lives only in Jason's keychain (account `evniaoss`) and the `SPARKLE_ED_PRIVATE_KEY` Actions secret, never in the repository; `SUPublicEDKey` in `Info.plist` holds the public half. Losing the private key means shipping one release with a new public key that users install by hand, as 0.4.0 users already must.

Only builds meant for users run the updater: release and paused builds. Debug builds start it only with `--updates`, so an agent's build never offers an update or replaces itself. Sparkle asks on the second launch before it checks on a schedule. A scheduled alert floats until the user first focuses it, because macOS doesn't let a menu bar app without a Dock icon bring itself to the front; checks the user starts use Sparkle's own activation.

Updating never talks to the Monitor. Installing quits the app; a Change in flight at that moment ends as an Unconfirmed change and is never replayed (ADR 0001).

## Considered Options

- **Check GitHub releases with our own code.** Rejected: we would write download, signature checking and replacing the running app ourselves, the parts Sparkle has already hardened.
- **Mac App Store.** Rejected: the app needs private IOAVService calls and IOKit access outside the sandbox.
- **Host the appcast on GitHub Pages or the main branch.** Rejected: a merge could offer an update before its release is published, and the feed would drift from the release it describes.
- **Gentle reminders instead of a floating alert** (a dot on the menu bar icon and an "Update available" row, with Sparkle's window shown on click). Not chosen for now; it is a UI choice that can replace the floating alert without changing anything else here.
