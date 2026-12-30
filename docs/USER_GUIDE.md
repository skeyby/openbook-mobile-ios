# OpenBook Mobile user guide

[Project home](../README.md) · [Support and FAQ](https://apps.brancatelli.it/openbook/support/) · [App privacy policy](https://apps.brancatelli.it/openbook/privacy/)

The interface follows your system’s app language preference. It supports
English (the fallback), Italian and Finnish, along with light and dark
appearances, Dynamic Type and VoiceOver.

[Sign in](#sign-in) · [Explore](#find-people-and-posts) · [Publish](#publish-a-post) · [Read and respond](#read-and-respond) · [Save and share](#save-and-share-privately) · [Safety](#safety-and-account-settings) · [Limitations](#current-limitations)

## Sign in

Use an existing account on a compatible OpenBook instance. Enter the server
name alone, such as `social.example.org`, without a profile or API path.
OpenBook Mobile assumes HTTPS. Choose **Sign in with OpenBook** and authorize
access in the system browser. Your instance handles your password.

The instance name appears at the top of the home screen. Open your avatar
menu for your profile, messages, search, hashtags, collections and settings.
On Mac you can also open **Settings** with **⌘,**.

## Find people and posts

- **Timeline** shows posts from people you follow. On supported instances,
  it also includes public posts matching the hashtags you follow.
- **World** lets you explore posts known to your instance. A remote profile
  or follower list can be incomplete because each server has its own view
  of the network.

Scroll for older posts. On iPhone, pull down or choose **Refresh** from
the account menu. On Mac, use the toolbar refresh button. Post timestamps
are relative for the first 24 hours, then show the local date and time.

### Search and follow

Choose **Search** from the account menu. Type a name, username or full
handle. Start with `#` to search only for hashtags. Your instance determines
the result limit and which remote profiles it can find.

Suggestions come from your instance. To find an unlisted profile or one
your instance doesn't know yet, enter `@user@domain` or `user@domain`
and press **Search** or Return. If there are no suggestions, you can
also select **Look up full address**. Your instance may contact the
remote server. This also works when choosing a message recipient.

Results appear as you type. On iPhone, scroll above the keyboard to see
more than the first three results. On Mac, use the search popover. Open a
result and go back to return to the same search.

Select an `@user@server` mention in a post, comment or biography to open
the profile if your instance can find it. Profiles show posts, boosts,
followers and following. You can follow or unfollow someone from their
profile. Some profiles require approval. You can also accept or decline
incoming follow requests.

Select a `#hashtag` in the same places to see visible posts, newest first.
Follow a tag from its feed or open **Hashtags** to see followed and trending
tags. Older instances may still support profile search and hashtag feeds
without offering tag discovery or following.

### Notifications

Select the bell to see recent activity. Unread notifications are highlighted.
The badge refreshes once a minute while the app is active. Select a name to
open the profile, or the notification text to mark it as read and open the
related post, comment, profile or private message when available. Use
**Mark all as read** to clear the badge without opening each notification.

## Publish a post

Open **New post** and use the visual editor to format your text. The app
sends Markdown to your instance. Before publishing, choose **Everyone**,
**Everyone (not in World)** or **Followers only**.

- **Add location to post** starts off for every new draft. Turning it on
  requests a one-time location reading while you use the app. You can
  turn it off to remove the coordinates from the draft. If enabled when
  you publish, the instance receives the coordinates to find a nearby city.
- **Sensitive content** hides the text and attachments until a reader
  chooses to reveal them. Add an optional warning of up to 255 characters.
  When editing, clearing the explanation leaves the switch on. Your
  instance can also apply warnings.

A post can contain attachments without text. Whitespace alone is insufficient.
Posts and comments require a verified account email. If prompted, verify
your address on the instance website, then return to the draft. Your current
sign-in remains valid.

### Attachments and limits

On iPhone or iPad, choose **Photo or video** for the photo library or
**Audio from Files** for audio. On Mac, choose **Attach file** for any of
the three. Preview the files, reorder or remove them, and add an optional
description of up to 1,000 characters per attachment.

Open **Upload limits** using the information button. The app checks file
types, file count, individual sizes and the complete upload size, including
text, descriptions and multipart overhead. Known request limits also apply
to text-only posts. The server has the final say on formats, duration and
any lower infrastructure limits.

The app refreshes limits before uploading attachments. If that check fails,
it keeps the draft for another attempt. If the instance supplies no limits,
you can still publish text, but media selection is unavailable.

### Uploading and processing

The percentage shows upload progress. A spinner indicates that the app is
waiting for publication. Accepted photo and audio posts publish immediately.
If you include video, the server processes the whole post together, including
text and other attachments.

While the app is active, check **Media uploads** on the home screen to
track video processing. There is no processing percentage or estimated completion time.
Refresh the status or open the finished post. You can cancel pending uploads
or remove failed ones after confirmation when the server allows it. Processing
uploads cannot be cancelled. A failed status check never resends your post.

**If publication is unconfirmed, check your timeline or the comment thread
before retrying.** The server may already have accepted the submission.

## Read and respond

Open a post for details and comments. You can like or boost a post, or use
**Share with quote** for public and unlisted posts outside private communities.
Check the quoted preview before sending. Older servers may publish your text
without the quote. Likes and boosts stay in sync across screens.

Comments and replies load as you scroll. They appear oldest first within
each thread. A line connects nested replies, with limited indentation for
readability. Choose **Write a comment** or **Reply**. Comments inherit the
post’s visibility. Use the **…** menu to edit or delete your own posts and
comments. Removing a parent comment preserves published replies.

If an instance lacks comment support, the app explains why the thread is
unavailable and hides the reply controls. Retry after a server upgrade.

### Images, video and formatting

Open an image or profile photo for a closer look. On iOS, double-tap or pinch
to zoom, drag to pan and swipe to dismiss when zoomed out. On Mac, images open in a separate viewer.

For photos in posts and comments, select **ⓘ** to see camera, lens and exposure
details. The button appears only when the instance shares shooting data for
that photo. Tap it again on iPhone or click outside the popover on Mac to close it.

Visible videos in posts and comments play inline muted. Use the controls for
sound, playback and full screen. Videos stop when you scroll away or leave
the screen. Retry explicitly if loading fails. A content warning keeps
protected media from loading until you reveal it.

Posts, comments and biographies support Markdown, links and custom emoji.
Unknown emoji keep their shortcode. Code and link labels preserve literal
shortcodes. Markdown images appear as linked alternative text.

## Save and share privately

Select the bookmark on a post or **Save** on a profile. Choose one or more
collections, or create one. A filled bookmark means the item belongs to at
least one collection. Open the picker again to change memberships. Shared
collections on profiles show people first, then posts.

Open **Messages** to search for a recipient, or start a conversation from
a profile. Scroll back for earlier messages. The app tracks read status.
Use **Send privately** to share a post, profile or hashtag with an optional
message. Sharing leaves the original visibility unchanged. Conversations
with a deleted participant stay readable but no longer accept new messages.

## Safety and account settings

**Settings** shows your profile, instance details and app version. Instance
rules, privacy policy and administrator contacts appear when supplied by
your server. App support and privacy links are also available on the sign-in
screen and under **OpenBook Mobile** in Settings.

### Report or block

- To report someone else’s post or comment, open **…**, choose a reason
  and optionally add up to 1,000 characters of context. Your instance’s
  moderation team receives the report. Reporting alone leaves the content
  visible and the author unblocked.
- On supported instances, block an account from a profile, post, comment
  or conversation. Review or undo blocks in **Settings → Blocked accounts**.
  Blocking removes follows and pending requests in both directions.
  Unblocking does not restore them. Previous messages remain readable.

### Disconnect or delete your account

Disconnecting in **Settings** removes local access. The server token is
not revoked remotely. If your instance permanently rejects a session
refresh, the app clears the saved session and asks you to sign in again.
Temporary errors let you retry. The current screen and draft can remain
in memory until you explicitly disconnect.

**Account deletion is permanent.** Under **Settings → Delete account**,
review the consequences, request an email code, enter its eight digits
and confirm. This ends all sessions and removes local content on your
instance. Copies on remote servers may remain.

## Current limitations

- Profile editing, poll creation and new comment attachments are unavailable.
  Existing comment attachments are visible. Comment likes show the state
  and counts supplied by the server, without a like action.
- Editing a post leaves attachments unchanged. The server may reject edits
  to unsupported post types. Search requires a compatible instance endpoint.
- Custom emoji are static. Author names in lists may show shortcodes.
  Markdown tables have no dedicated layout.
- Drafts and video monitoring records are held in memory and disappear when
  the app exits. The app releases temporary media and upload files when no
  longer needed. The server may keep processing an accepted video after exit.
