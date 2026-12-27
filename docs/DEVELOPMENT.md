# Developing OpenBook Mobile

[Project home](../README.md) · [Validation](VALIDATION.md) · [Repository conventions](../AGENTS.md)

## Local setup

Install full Xcode with Swift 6 and the platform SDKs. Command Line Tools
alone do not include the iOS Simulator. Open `OpenBook.xcodeproj`, select
the **OpenBook** scheme and run with **⌘R** on an iPhone or iPad simulator
or **My Mac**. Deployment targets are iOS 17 and macOS 14. A simulator
normally does not require a paid Apple Developer membership. For a physical
device, [configure signing](#identity-and-distribution).

To exercise login, use a reachable OpenBook instance with the compatible
REST API, public OAuth client registration and a test account. Follow the
[sign-in instructions](USER_GUIDE.md#sign-in). Use HTTPS with a trusted
certificate. HTTP is accepted only for loopback development addresses.
On a physical phone, `localhost` points to the phone itself. Keep TLS
verification enabled and avoid global App Transport Security exceptions.

Authentication uses the system browser and OAuth Authorization Code with
PKCE. The instance handles the password. Store access and refresh tokens in
Keychain. See [Architecture](ARCHITECTURE.md) for session boundaries and
[API coverage](API_COVERAGE.md) for feature-specific behavior, both in Italian.

## Repository layout

| Path | Purpose |
| --- | --- |
| [App](../App/) | SwiftUI views, session coordination, browser authentication and Keychain |
| [OpenBookCore](../Sources/OpenBookCore/) | Models, HTTP client, OAuth primitives and UI-independent state |
| [Core tests](../Tests/OpenBookCoreTests/) | Contract, transport and state tests with bundled fixtures |
| [Localization](../Localization/) | Shared interface and permission catalogs |
| [Scripts](../Scripts/) | Contract checks, localization validation and icon generation |
| [Xcode project](../OpenBook.xcodeproj/) | Shared iOS and macOS application and core framework |
| [App Store](../AppStore/README.md) | Screenshot tooling, synthetic demo and submission records |
| [Documentation](./) | User guide, development, architecture, API coverage and validation |
| [AGENTS.md](../AGENTS.md) | Repository conventions for coding agents |

Keep platform integration in App and SwiftUI out of OpenBookCore. Reuse
the shared feed and navigation components. When adding or removing source
files, update Xcode references and build phases. SwiftPM discovers files
automatically.

## API contract

The upstream OpenAPI document is authoritative. By default the checker
looks for `../openbook/docs/api/openapi.json` relative to the repository.
Only the contract check needs the upstream checkout. Run these commands
from the mobile repository root.

```sh
python3 Scripts/check_api.py
swift test
```

For a different checkout layout, specify the document explicitly.

```sh
python3 Scripts/check_api.py --spec /path/to/openapi.json
```

The checker compares the content hash and operations with the
[reviewed baseline](api-baseline.json). Review changed operations, fields,
errors, security and pagination. Update implementation and tests before
recording the reviewed contract. Run the following command only when
intentionally updating the baseline and official example fixtures.

```sh
python3 Scripts/check_api.py --spec /path/to/openapi.json --record
```

Inspect the resulting diff and repeat the checks. Never record a new
baseline merely to silence a mismatch.

## Builds and tests

SwiftPM runs the automated tests with simulated HTTP transport and bundled
fixtures. The shared Xcode scheme has no separate test target. See the
[platform compilation commands](VALIDATION.md#platform-compilation) for
unsigned iOS Simulator and macOS builds.

`swift build --product OpenBookDesktop` also compiles the shared views.
Use the normally signed Xcode app bundle to check browser authentication,
Keychain and sandbox behavior. Follow the [interactive checklist](VALIDATION.md#interactive-smoke-tests)
and distinguish automated, simulator, device and live-server results.

## Localization

Use semantic keys such as `composer.publish` with `L10n.text` and
`L10n.count`. Edit the manual entries in [Localizable.xcstrings](../Localization/Localizable.xcstrings)
for English (fallback), Italian and Finnish. Use `%@` for text arguments
and `%lld` for counts with singular and plural variants. Keep API values,
instance data and user content separate from UI copy.

Permission prompts live in [InfoPlist.xcstrings](../Localization/InfoPlist.xcstrings)
with English defaults in the [app plist](../App/Info.plist). Xcode compiles
both catalogs. The SwiftPM build tool plugin invokes Xcode’s `xcstringstool`
for the shared library.

```sh
python3 Scripts/check_localizations.py
```

This checks keys, translations and format arguments. Test each language
using the scheme’s **App Language** setting.

## Identity and distribution

The project includes the maintainer’s signing configuration. Set your own
Team, bundle identifier and signing settings on the OpenBook target when
building a fork for a device or distribution. Keep the following aligned.

- App bundle identifier in the Xcode project
- OAuth callback scheme and redirect URI in [OAuth.swift](../Sources/OpenBookCore/OAuth.swift)
- URL types in [Info.plist](../App/Info.plist)
- Keychain service in [KeychainStore.swift](../App/KeychainStore.swift)

Changing the Keychain namespace requires signing in again. Keep certificates,
private keys, provisioning profiles and account credentials out of Git.

For TestFlight, increment the build number for each upload, archive the iOS
app in Xcode and distribute through App Store Connect with your own Apple
Developer account and matching provisioning profile. Provide a reachable
instance and a dedicated demo account for review. Check the
[distribution checklist](VALIDATION.md#distribution-checks) and
[App Store records](../AppStore/README.md) before submitting.

### App icon

Regenerate the icon with Apple frameworks on macOS only when updating the
asset. Review the generated files before committing.

```sh
swift Scripts/generate_app_icon.swift
```
