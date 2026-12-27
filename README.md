<p align="center">
  <img src="App/Assets.xcassets/AppIcon.appiconset/AppIcon-128.png" width="88" alt="">
</p>

<h1 align="center">OpenBook Mobile</h1>

<p align="center">
  A native SwiftUI client for OpenBook on iPhone, iPad and Mac.<br>
  <code>Swift 6</code> · <code>iOS 17+</code> · <code>macOS 14+</code>
</p>

<p align="center">
  <a href="https://apps.brancatelli.it/openbook/">Website</a> ·
  <a href="docs/USER_GUIDE.md">User guide</a> ·
  <a href="https://apps.brancatelli.it/openbook/support/">Support &amp; FAQ</a> ·
  <a href="https://apps.brancatelli.it/openbook/privacy/">Privacy</a>
</p>

<p align="center">
  <img src="AppStore/1.0.0/Screenshots/iPhone/en/01-feed-en-Medium.png" width="31%" alt="Timeline with a lake illustration and the Finland hashtag">
  <img src="AppStore/1.0.0/Screenshots/iPhone/en/03-compose-en-Medium.png" width="31%" alt="Post editor with a photo, alternative text and audience controls">
  <img src="AppStore/1.0.0/Screenshots/iPhone/en/05-chat-en-Medium.png" width="31%" alt="Private conversation with a shared post in dark mode">
</p>

## About

OpenBook is part of the Fediverse, a network of independently run servers.
OpenBook Mobile connects to the OpenBook server where you have an account.
That server, also called an *instance*, determines which people, posts and
communities you can discover, including those on other servers.

The app is an independent client. You sign in through your instance in the
system browser. Your password stays with the instance, and the app stores
its access and refresh tokens in the device Keychain.

## Features

- **Discover and explore.** Switch between your personal Timeline and World
  to see what’s happening across your instance. Search for people and
  hashtags, follow a topic or browse trending tags.
- **Publish and interact.** Format a post in the visual editor, attach
  photos, videos or audio, and choose your audience. Join a thread, like
  a post, boost it or share it with a quote. Select the bell to catch up
  on notifications.
- **Private messages.** Start a conversation from a profile. Share a post,
  profile or hashtag privately and open shared items directly from the chat.
- **Collections.** Save a post or profile to several collections. Open
  someone’s profile to browse the collections they share.
- **Privacy and safety.** Add a content warning, choose when to reveal
  sensitive media, report a post or comment, and manage blocked accounts.
- **Language and accessibility.** Use English, Italian or Finnish, with
  system light and dark appearances, Dynamic Type and VoiceOver support.

Some features depend on your instance. The [user guide](docs/USER_GUIDE.md)
explains how to use them and covers [current limitations](docs/USER_GUIDE.md#current-limitations).

## Getting started

You need an account on an OpenBook instance that supports the REST API and
public OAuth client registration. To build the app, use a Mac with full
Xcode, Swift 6 and the SDK for your target platform. The project uses Apple
frameworks and has no third-party package dependencies.

1. Clone this repository and open `OpenBook.xcodeproj` in Xcode.
2. Select the **OpenBook** scheme and an iPhone or iPad simulator, or **My Mac**.
3. Press **⌘R**. For a physical device, [configure signing](docs/DEVELOPMENT.md#identity-and-distribution) first.
4. Enter your instance’s hostname, such as `social.example.org`. The app assumes HTTPS.
5. Choose **Sign in with OpenBook** and authorize the app in the browser.

## Documentation

| Guide | What you’ll find |
| --- | --- |
| [User guide](docs/USER_GUIDE.md) | Sign-in, feeds, publishing, messages and account safety |
| [Development](docs/DEVELOPMENT.md) | Project layout, API contract, localization and signing |
| [Validation](docs/VALIDATION.md) | Automated tests, platform builds and manual checks |
| [Architecture](docs/ARCHITECTURE.md) · Italian | Session management, state, navigation and media |
| [API coverage](docs/API_COVERAGE.md) · Italian | Supported operations and compatibility with older instances |
| [App Store](AppStore/README.md) | Screenshot generation and release records |

## Contributing

Keep changes focused and include relevant tests. For API work, check the
upstream contract first. Follow the [repository conventions](AGENTS.md)
for shared views and session security. In your pull request, distinguish
automated checks from simulator, device and live-server testing.

## Privacy, support and license

| Language | Website | Help | Privacy |
| --- | --- | --- | --- |
| English | [OpenBook Mobile](https://apps.brancatelli.it/openbook/) | [Support & FAQ](https://apps.brancatelli.it/openbook/support/) | [Privacy policy](https://apps.brancatelli.it/openbook/privacy/) |
| Italiano | [OpenBook Mobile](https://apps.brancatelli.it/it/openbook/) | [Assistenza e FAQ](https://apps.brancatelli.it/it/openbook/support/) | [Informativa privacy](https://apps.brancatelli.it/it/openbook/privacy/) |
| Suomi | [OpenBook Mobile](https://apps.brancatelli.it/fi/openbook/) | [Tuki ja usein kysytyt kysymykset](https://apps.brancatelli.it/fi/openbook/support/) | [Tietosuojaseloste](https://apps.brancatelli.it/fi/openbook/privacy/) |

For account access or moderation, contact your instance administrator.
For help with the app, use the support links above.

OpenBook Mobile is licensed under the [GNU General Public License, version 2](LICENSE).
