# Validation guide

[Project home](../README.md) · [Development](DEVELOPMENT.md) · [Release records](../AppStore/README.md)

Validation has four separate layers: automated core tests, platform compilation, interactive app checks, and distribution checks. A successful result in one layer does not establish the others.

## Automated checks

Run from the repository root with a Swift 6 toolchain:

```sh
python3 Scripts/check_api.py
python3 Scripts/check_localizations.py
swift test
```

The API checker needs the upstream OpenAPI document. Its default location is `../openbook/docs/api/openapi.json`; pass `--spec /path/to/openapi.json` when using another layout. Review contract changes and update implementation/tests before recording a new baseline.

The localization checker validates catalog coverage, translations and format arguments. See [Localization](DEVELOPMENT.md#localization) for editing instructions.

SwiftPM tests use bundled examples and simulated HTTP transport. They cover OAuth primitives and callback validation, controlled terminal-token errors and refresh coordination (concurrent callers, terminal versus temporary failures, storage invalidation and stale-session results), model decoding, request serialization, origin/cursor validation, feed state, reactions, post and comment management, comment pagination/replies/ownership, uncertain publication and email-verification errors, follow relationships and requests, Markdown/custom emoji parsing, image geometry, timestamp presentation, file-backed multipart construction/cleanup, media draft retention, and deferred-publication state/cancellation. They must not use real accounts or mutate a live instance.

These tests do not exercise the full `AppStore` session lifecycle, the actual browser authentication session, OS Keychain behavior, UI gestures or VoiceOver.

## Platform compilation

With full Xcode and the relevant SDKs installed:

```sh
xcodebuild -project OpenBook.xcodeproj -scheme OpenBook \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build

xcodebuild -project OpenBook.xcodeproj -scheme OpenBook \
  -destination 'generic/platform=macOS' CODE_SIGNING_ALLOWED=NO build
```

These commands check compilation without distribution credentials. For interactive checks, run the application normally in Xcode with local simulator signing or the appropriate device signing. A completely unsigned app may not have working Keychain access. The SwiftPM desktop helper is a compile aid, not a replacement for the application bundle.

## Interactive smoke tests

Open individual photos in posts and comments on both platforms. Check that
**ⓘ** appears only for photos with usable EXIF data. Compare full and partial
metadata, close the panel and verify zoom, pan and dismissal. Check large text
and a narrow viewport for wrapping and scrolling. Verify that opening another
photo does not carry over the previous photo’s details.

Use a dedicated test account and record the platform/OS, relevant API revision and observed result. Only perform live mutations when authorized.

- Connect to a reachable instance, complete browser authorization, relaunch to restore the session, and disconnect. Exercise canceled login and expired/revoked sessions.
- Verify the home shows both Timeline and World below the instance name and VoiceOver identifies the active source. Check rounded post backgrounds and centered actions in light and dark appearance, including narrow widths and large Dynamic Type. Verify the content-warning box with long or missing warning text, Dynamic Type and VoiceOver. Reveal and hide must protect text, images, custom emoji and video loading. Profile feed headings remain visible.
- Switch Timeline/World, paginate, refresh and retry failures. Verify that switching sources resets pagination and returning from a detail preserves the original feed.
- On iPhone, verify that **Account menu → Refresh** and pull to refresh both reload the selected home feed. Check that macOS and profile toolbars still offer their refresh button.
- On macOS, return from the composer after a confirmed publication and check that the first post sits directly below the source bar.
- Open authors, profiles, followers/following and your own posts. Check scrolling, remote-list caveats, profile margins, long names and large Dynamic Type.
- Open search from the account menu. Check keyboard focus and positioning on iOS and the popover and Escape on macOS. Type a name, username, handle or hashtag, change it rapidly, and verify that results match the current term. Check empty results, rejected queries and an instance without the search endpoint. Open a result, go back, and verify that the search reopens with the same term and results.
- Open the notification bell on iOS and macOS. Check the unread count, read and unread rows in light and dark appearance, long messages, and a row without an actor or destination. Open a post, a referenced comment and a profile. Check individual and bulk mark-read, an expired cursor and an older instance. Confirm count polling every 60 seconds while active and paused in the background.
- With the iPhone software keyboard open, check queries with one, two and more than three matches. Scroll to a fourth match with the keyboard still visible. Repeat at a large Dynamic Type size.
- Exercise likes, boosts, follow states and incoming requests. Verify shared state across screens, disabled concurrent actions, authoritative counts and read-only recovery after a confirmed write.
- Save a post to two collections and remove it from each in turn. Verify the checkmarks and bookmark, including after returning to the feed. Create a private collection from the picker. Open a collection from a profile, page through profiles and posts, and test restarting after the server rejects a stale cursor.
- Check inline videos in home/profile feeds, post details and comments: poster/loading/error/retry, muted autoplay at half visibility, scroll-off stop, manual pause/seek/audio, fullscreen preserving position, close and background/foreground. Verify content-warning protection, narrow widths, VoiceOver and both platforms with playable and unsupported media.
- On iOS, import photos and videos from Photos and audio from Files. On macOS, use **Attach file** to select all three media types from outside the app container. Preview, reorder, describe and remove attachments. Test audio-only posts, missing/zero instance limits, per-file limits, complete multipart limits (including text and descriptions), limits changing before submission, failed limit refresh, interrupted upload and deferred video success/failure/cancellation. Verify background/foreground polling and draft/session cleanup.
- Check that a new draft starts with the location switch off. Turn it on and test allowing and declining access, switching off while waiting, and publishing with and without attachments. On an older instance, verify that a rejected location leaves the draft available for a manual retry without coordinates.
- Create/edit/delete dedicated test posts and comments, including nested replies and a deleted/missing parent; check visibility, confirmation, draft retention and uncertain-outcome handling.
- Check an instance without comment endpoints: unavailable message, no creation/reply actions, distinct handling of an inaccessible post, and recovery after server upgrade.
- Check unverified-email creation errors for posts/comments, preserved drafts and retry after email confirmation.
- Verify Markdown links and literal code, custom emoji loading/fallback/wrapping, and relative-date transitions including the 24-hour boundary.
- Tap a full `@user@server` mention in the home feed, a post detail and a nested comment reply, then go back to the source. Check a profile unavailable in search, punctuation and emphasis around a mention, and adjacent email and Markdown links. Verify that inline and fenced code stay literal and a comment covered by a content warning remains hidden until revealed.
- Open a hashtag from a post and a nested reply. Check a mixed-case or accented tag, scroll past the first page, and go back to the original feed or discussion. Check that an unavailable tag shows an error and a visible empty feed shows its empty state.
- Open **Hashtags** and switch between followed and trending tags on both platforms. Check alphabetic pagination, usage counts, following/unfollowing in lists and details, stale anchors, a valid unknown tag, and a tag named trending. Return to the timeline after following and check the server-confirmed feed. Verify old instances and temporary errors, plus a mixed search and a `#tag`-only search.
- Tap a mention and a hashtag in a profile biography, then go back to the profile. Check that custom emoji, line breaks and literal Markdown and HTML markers keep their appearance.
- Confirm content-warning protection before text/media downloads. Open attachments and avatars; check zoom, pan bounds, double tap, swipe/X, rotation and error retry.
- Check light/dark appearance, VoiceOver metadata/actions, Reduce Motion, keyboard navigation and macOS Back/Escape behavior.

### Messaging, moderation and account safety

- Open a conversation, scroll back and wait for a refresh. Check for duplicate messages or flicker. Test shared previews and a read-only conversation with a deleted participant.
- Preview a quote and check the audience before publishing. Verify how an unavailable quoted post appears.
- Check reporting on both posts and replies. Use dedicated accounts to verify blocking and unblocking across feeds, notifications and conversations. Unblocking should leave previous follows removed.
- Inspect the deletion confirmation flow without deleting a real account. Reserve end-to-end deletion tests for explicitly authorized disposable accounts.

## Distribution checks

Distribution requires the maintainer's own Apple account, signing credentials and App Store Connect setup. Keep these outside Git. Validate an archive separately from compilation, increment the build number, and provide review access when authentication is required. Uploads and invitations are explicit release actions, not routine tests.

Run `plutil -lint App/PrivacyInfo.xcprivacy`. Check the packaged manifest at the root of the iOS app and under `Contents/Resources` on macOS. Compare parsed property lists because Xcode can convert XML to binary. For a distribution archive, generate the privacy report in Xcode Organizer and reconcile it with the current server retention policy, the privacy policy and App Store Connect responses. Repeat when introducing SDKs or changing data flows.

With tracking disabled, keep `NSPrivacyTracking` false and omit `NSPrivacyTrackingDomains` as described in [Apple TN3181](https://developer.apple.com/documentation/technotes/tn3181-debugging-invalid-privacy-manifest). A plist syntax check alone cannot verify these conditions.

## Reporting results

Report the commands and outcome for the change being delivered. State unavailable SDKs, failed checks and untested interaction paths explicitly. Keep machine-specific commands, temporary logs, device names and historical test-session notes in ignored `LOCAL.md`, not in this guide.
