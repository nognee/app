# Spotweb and SABnzbd

Open **Settings > Usenet > Spotweb & SABnzbd**. Enter each server's base URL
(including any reverse proxy subpath) and API key, test the connections, then
save. The SABnzbd key must be the full API key, not the NZB-only key.
Connections are stored in the device's Keychain and do not sync through iCloud.
Use **Forget Connections** to remove them.

Spotweb accepts a base URL such as `https://example.test/spotweb/` without
requiring `/api` rewrite rules. An explicit `/api` or `index.php` URL also works.
**Browse Spots** shows recent spots and supports searching and loading more
results. Sending a spot passes an authenticated NZB URL to SABnzbd, so SABnzbd
must be able to reach the Spotweb address you entered. The category must exist
in SABnzbd, or use `*` for the default.

**Manage Downloads** shows the queue and paginated history. Refresh to fetch
updates. You can pause/resume the entire queue or individual jobs and remove
queue/history items after confirmation. Removal keeps downloaded files.
This version supports one connection per service; Spotweb comments, watchlists,
server administration, and automatic refresh are outside this first version.

## Validation

`Tests/UsenetAPITests.swift` covers URL construction, query encoding, XML feeds,
API error feeds, and queue/history response formats. Run the existing shared
`Ruddarr` Xcode scheme tests on macOS, as documented in `AGENTS.md`.

Before using against a production server, use a test NZB to verify:

1. Both connection tests, including wrong API keys and an unreachable host.
2. Recent spots, search, an empty result, and loading another page.
3. Sending a spot and seeing it appear in SABnzbd with the selected category.
4. Pause/resume queue and job, followed by refresh.
5. Removal of queue/history entries while preserving downloaded files.
6. Saved connections after relaunch and removal with Forget Connections.

## References

- [Spotweb Newznab implementation](https://github.com/spotweb/spotweb/blob/develop/lib/page/SpotPage_newznabapi.php)
- [SABnzbd API reference](https://sabnzbd.org/wiki/advanced/api)
- [SABnzbd TypeScript client example](https://github.com/zordtk/sabnzbd-api)

The implementation uses Foundation and SwiftUI, without copying third-party
client code or adding dependencies.
