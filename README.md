# OpenBook Mobile

A native SwiftUI client for OpenBook, built for iPhone and iPad with a shared macOS app. Connect to a compatible OpenBook instance, browse your timeline, and interact with people and posts.

The project is in early development and follows an evolving, experimental REST API. The interface follows the system’s app language preference and supports English (fallback), Italian and Finnish. It uses Swift 6 and Apple frameworks, with no third-party package dependencies.

## Features

- Personal Timeline and World feeds, with infinite scrolling and pull to refresh.
- Profiles, personal posts, shared posts, followers and following.
- Unified profile and hashtag search, followed hashtags and trending tags.
- Follow/unfollow, pending follow state, and approval or rejection of incoming follow requests.
- Post details, likes and manual boosts, with shared state across screens.
- Quoted post previews and **Cita post** in the sharing menu for public and unlisted posts outside private communities. Older servers may publish the text without the quote.
- Save posts and profiles to collections, and browse collections shared by other profiles.
- Private conversations with recipient search, profile shortcuts, paginated history, text messages, private sharing of posts, profiles and hashtags, and read tracking. Conversations with deleted participants are read-only and show the remaining history.
- Notifications with an unread badge, links to posts, comments, profiles and private messages, and individual or bulk read controls.
- Paginated comments and nested replies, with Markdown, custom emoji and existing attachments; edit or delete your own comments.
- Post creation with public, unlisted or followers-only visibility, optional location, photo/video/audio attachments, alternative descriptions and attachment ordering.
- Deferred video-publication status, foreground monitoring and cancellation when the server allows it; basic editing and deletion of your own posts.
- Native Markdown rendering, clickable links, content warnings and custom emoji in posts and profiles.
- Full-screen images and profile photos, with zoom and dismissal gestures on iOS; a modal viewer on macOS.
- Relative post timestamps for the first 24 hours, then local date and time.
- Instance-name branding, system appearance, Dynamic Type and accessibility support.

Authentication uses the system browser with OAuth Authorization Code and PKCE. The app does not collect your password; access and refresh tokens are stored in the device Keychain.

## Requirements

- iOS 17 or later, or macOS 14 or later.
- For development: a Mac with full Xcode, Swift 6 support and the relevant platform SDKs. Command Line Tools alone do not include the iOS Simulator.
- An account on an OpenBook instance that exposes the compatible REST API and supports public OAuth client registration.

## Run the app

1. Clone this repository and open `OpenBook.xcodeproj` in Xcode.
2. Select the **OpenBook** scheme and an iPhone/iPad simulator, or **My Mac**.
3. Run with **⌘R**. A simulator normally does not require a paid Apple Developer membership.
4. Enter the instance address, such as `social.example.org`, without an API path. HTTPS is assumed when the scheme is omitted.
5. Complete login and authorization in the system browser.

For a physical device or distribution, configure your own Team, bundle identifier and signing settings in the OpenBook target. The checked-in project includes the maintainer's signing configuration; it does not include signing credentials or provisioning profiles. See [Identity and distribution](#identity-and-distribution) before changing the app identity.

Instances should use HTTPS with a trusted certificate. HTTP is accepted only for loopback development addresses. On a physical phone, `localhost` refers to the phone itself; the instance must be reachable from the device. The app does not disable TLS verification or add a global ATS exception.

Open **Settings** from the avatar menu (or press ⌘, on macOS) for your profile, instance details and app version. Instance rules, privacy policy and administrator contact options appear when supplied by the server. The sign-in screen and the OpenBook Mobile section of Settings link directly to the [app privacy policy](https://apps.brancatelli.it/openbook/privacy/) and [support page](https://apps.brancatelli.it/openbook/support/) in the app’s language. Disconnecting from Settings removes the local session. It does not revoke the token remotely. A definitive token-refresh rejection clears the saved session and asks you to sign in again; temporary failures remain retryable. The current screen and draft stay in memory until you explicitly disconnect.

Choose **Menu account → Cerca** to search profiles by name, username or handle and discover hashtags. Start the query with `#` to search hashtags only. Results appear as you type in a panel above the iOS keyboard or a popover on macOS. With the iPhone keyboard open, the panel shows up to three results at a time and scrolls through the rest. The instance searches profiles it already knows, including remote accounts, and sets the result limit. Select a result to open the profile or hashtag feed and go back to return to your search.

Open the bell in the home toolbar to see recent notifications. Unread rows are highlighted. Tap a row to mark it as read and open its destination if available. The unread count refreshes once per minute while the app is active.

Tap a `@user@server` mention in a post, comment or profile biography to open the matching profile in the app. The profile must be visible in the connected instance’s search results.

Tap a `#hashtag` in any of those places to open its feed. It shows posts visible to you on the connected instance, newest first. Follow a hashtag from its feed or explore **Menu account → Hashtag**, with **Seguiti** and **Tendenze**. The server includes relevant public posts in your timeline. Older instances retain profile search and hashtag feeds where available.

On iPhone, pull down to refresh the home feed or choose **Menu account → Aggiorna**.

**Aggiungi località al post** is off for each new draft. Turning it on requests a one-time location reading while the app is in use. The coordinates are sent to the connected instance when you publish so it can associate a nearby city. You can turn the switch off to remove them from the draft.

On supported instances, block an account from the profile, post, comment or conversation menu. Manage outgoing blocks in **Settings → Blocked accounts**. Blocking removes follows and pending requests in both directions. Unblocking does not restore them. Previous messages remain readable.

Use the **…** menu on another person's post or comment to report it to your instance's moderation team. Choose a reason and optionally add up to 1,000 characters of context. Reporting does not hide the content or block the author.

Comments appear under the post in its detail screen and load more as you scroll. On instances without the comment endpoints, the app shows a non-blocking availability message and hides comment creation/replies; a manual retry can detect support after a server upgrade. Use **Scrivi un commento** or **Rispondi**; the comment inherits the post’s visibility. The menu on your own comments offers editing and deletion. Deleting a parent preserves its published replies, and unavailable parents are not hidden or treated as empty conversations. Post and comment creation require a verified account email; if verification is needed, the app preserves the draft and explains how to proceed on the instance website. The existing login remains usable after verification.

On iOS, **Foto o video** opens the photo library and **Audio da File** opens Files. On macOS, **Allega file** opens the system dialog for image, video and audio files. Preview selected media, reorder or remove it, and optionally add an alternative description (up to 1,000 characters). An attachment-only post can have empty text; whitespace-only text is rejected. **Limiti di caricamento** shows the instance’s upload limits. The app restricts selection to supported media types and checks file count, individual sizes and the complete multipart request size before uploading. Text and alternative descriptions count toward the total; known request limits also apply to text-only posts. Limits are refreshed before sending attachments; the server remains authoritative for formats, duration and any lower infrastructure limits.

Posts containing only images or audio publish immediately when accepted. A submission containing video is accepted for processing as a whole, including its text and other attachments. The home screen shows **Invii multimediali** until processing completes; no numerical progress or deadline is available. You can refresh the status, open the resulting post, or cancel a pending/failed submission after confirmation. Processing submissions cannot be cancelled. A status-check error never resends the post. Instances that omit upload limits are treated as supporting zero attachments: media selection is unavailable, while text-only posts remain available. Failed limit refreshes block media submission and preserve the draft.

Use **Sensitive content** to hide a post and its attachments until a reader chooses to reveal them. The optional warning can be up to 255 characters. When editing an eligible post, clearing the reason keeps the warning enabled. The instance may also apply its own warnings.

Videos in posts and comments play inline automatically without sound while visible, with native playback controls, an audio toggle and fullscreen playback. They stop outside the viewport or when leaving the screen; loading failures offer an explicit retry. Content warnings also protect video loading.

To delete the signed-in account, open **Settings → Delete account**. Review the consequences, request an email code, enter its eight digits and confirm permanent deletion. Disconnecting only removes local access. Deletion ends all sessions and removes local content on the instance. Remote copies may remain.

## Current limitations

This is an early client, not a complete implementation of every OpenBook feature:

- Profile editing is not implemented. Profile search requires an instance that exposes the search endpoint.
- Comment likes are displayed as server-provided state/counts; the API does not yet expose comment-like actions. Comments and sibling replies are shown oldest first. Replies are grouped under their parent with indentation and a thread line; visual indentation is capped on deep threads to keep text readable.
- Comment attachments and polls cannot be created. Basic post editing does not change attachments; unsupported post types may be rejected by the server.
- Remote profiles and relationship lists contain what the authenticated instance knows and may be incomplete.
- Biographies support native Markdown rendering. Custom emoji are static; unknown or unavailable emoji retain their shortcode. Author references in lists do not include an emoji map.
- Markdown images appear as linked alternative text. Code and link labels retain literal emoji shortcodes. Tables have no dedicated table layout.
- Draft text and video-monitoring records remain in memory and are not restored after the app exits. Selected media and multipart bodies use private temporary files, released when no longer needed; the server can continue processing an accepted video after the app closes. An uncertain publication requires checking the timeline or comments before explicitly retrying.

See [API coverage](docs/API_COVERAGE.md) for supported operations and [architecture](docs/ARCHITECTURE.md) for behavioral details. These detailed documents are currently in Italian.

## Development

### API contract

The upstream OpenAPI document is the source of truth. By default, the contract checker expects a sibling OpenBook checkout:

```text
workspace/
├── openbook/docs/api/openapi.json
└── openbook-mobile/
```

From this repository's root:

```sh
python3 Scripts/check_api.py
swift test
```

An upstream checkout is only needed for checking the current API contract; the tests use bundled fixtures and make no requests to a live instance. To use a specification in another location:

```sh
python3 Scripts/check_api.py --spec /path/to/openapi.json
```

The checker compares the document's content hash and operations with the reviewed baseline in `docs/api-baseline.json`. When upstream changes, review the affected contract, adapt code and tests, then record the reviewed version:

```sh
python3 Scripts/check_api.py --spec /path/to/openapi.json --record
```

This refreshes the baseline and official example fixtures. Review the resulting diff; recording a new baseline is not a substitute for implementing a contract change.

### Build checks

Compile the iOS app without distribution signing:

```sh
xcodebuild -project OpenBook.xcodeproj -scheme OpenBook \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

Compile the macOS app:

```sh
xcodebuild -project OpenBook.xcodeproj -scheme OpenBook \
  -destination 'generic/platform=macOS' CODE_SIGNING_ALLOWED=NO build
```

Unsigned builds check compilation only. Use normal Xcode execution with local simulator signing to test the app, including Keychain access. `swift build --product OpenBookDesktop` also checks the shared views, but that helper executable does not replace the Xcode app bundle for browser authentication or sandbox testing.

### Localization

Use semantic keys such as `composer.publish` with `L10n.text` and `L10n.count`. Edit the manual entries in [Localizable.xcstrings](Localization/Localizable.xcstrings) for all three languages. Use `%@` for text arguments and `%lld` for counts with singular and plural variants. Keep instance data, user content and API values separate from UI copy. Permission prompts live in [InfoPlist.xcstrings](Localization/InfoPlist.xcstrings) with English defaults in the app plist.

Xcode compiles both catalogs. The SwiftPM build tool plugin invokes Xcode’s `xcstringstool` for the shared library. Run `python3 Scripts/check_localizations.py` to validate keys, translations and format arguments. Test each language via the scheme’s App Language setting.

The [validation guide](docs/VALIDATION.md) describes automated checks and manual smoke tests. Automated tests run through SwiftPM; the Xcode scheme currently has no separate test target.

### Repository layout

| Path | Purpose |
| --- | --- |
| `App/` | SwiftUI screens, session orchestration, browser authentication and Keychain storage |
| `Sources/OpenBookCore/` | Models, HTTP client, OAuth primitives and UI-independent state |
| `Tests/OpenBookCoreTests/` | Contract, transport and state tests with bundled fixtures |
| `Scripts/` | API contract checking and app-icon generation |
| `OpenBook.xcodeproj` | Shared iOS/macOS application and core framework |
| `docs/` | Architecture, API coverage and validation guidance |
| `AGENTS.md` | Repository conventions for coding agents |

## Identity and distribution

Forks should use their own app identity and signing configuration. Keep the app bundle identifier, OAuth callback scheme and redirect URI in `Sources/OpenBookCore/OAuth.swift`, URL types in `App/Info.plist`, and Keychain service in `App/KeychainStore.swift` aligned. Changing the Keychain namespace requires signing in again.

For TestFlight, archive the iOS app in Xcode and distribute through App Store Connect using your own Apple Developer account and matching provisioning profile. Increment the build number for each upload. Provide reviewers with a reachable instance and a dedicated demo account when login is required. Keep certificates, private keys, provisioning profiles and account credentials out of Git.

The placeholder app icon is generated with Apple frameworks. To regenerate it on macOS:

```sh
swift Scripts/generate_app_icon.swift
```

## Contributing

Keep changes focused, check the current API contract for integrations, and include relevant tests. Preserve shared feed/navigation components and the security boundaries described in [AGENTS.md](AGENTS.md). Report automated checks separately from simulator, device and live-server testing.
