---
title: Blyglet privacy policy
---

# Blyglet privacy policy

*Last updated 2026-12-16: the composer can take a photo with the camera and saves a copy of it to your photo library (in builds after 15). Also: when you share a web page to Blyglet, the Share extension now asks that page's own site whether it's a blyg, before you tap anything, so it can offer to follow it; the app and the extension keep your Follow requests and the addresses you follow in the iPhone's Keychain. Also: from the build after 15, opening the composer asks your blyg's Studio for its address book, with your token, to suggest people when you type @; the names aren't saved on your phone. Updated 2026-12-10: when a post has photos, the app sends your blyg's Studio one trial render of a made-up sample line, with your token, to learn whether it can show smaller photos; it holds none of your text, link or photos. Updated 2026-12-09: the new Apple Watch app sends the words you post, and the address and title of your connected blygs, between your watch and your iPhone, which posts them; the watch holds no token. Also: a post can carry up to four photos, each sent to your own blyg's Studio when you post, from the app or the Share extension. Also: opening a post that quotes a post you haven't saved may fetch the quoted post, so the line under the quote opens its page, and a link to a withdrawn post may fetch that post (from build 15). Updated 2026-12-01: opening a reply may fetch the post it answers, so "Replying to" opens that post's page, and a post's own address and Open in Safari now open Safari (from build 14). Updated 2026-11-29: searching for a blyg by name reads blygger.com's public directory, an address that doesn't answer leads to a look one domain up, and the app also follows plain RSS and Atom feeds, fetching each feed you follow and asking whether it has changed (since build 13). Updated 2026-11-28: following a blyg's blogroll fetches the blogroll and the blygs it lists (since build 12). Updated 2026-11-27: the blygs the app fetches from include those added by keeping in step with your Studio, and its later tries at any it couldn't reach (since build 11). The app was renamed from Blyg to Blyglet on 2026-11-22.*

**Blyglet collects nothing about you.** There are no accounts, analytics, advertising or tracking, and no server run by the developer. The developer receives no data from the app.

## What stays on your phone

- **The blygs and feeds you follow, and copies of their posts**, so the app opens instantly and works offline. Unfollowing a blyg deletes its copy. Deleting Blyglet removes its local library, but photos saved to Photos stay there.
- **The addresses of the blygs you follow, and any you've asked to follow from the share sheet,** kept in the iPhone's Keychain so the Share extension and the app can tell each other. Not synced to iCloud. iOS may keep Keychain entries after you delete the app.
- **Posting tokens**, one for each blyg you connect, kept in the iPhone's Keychain. They're tied to this phone: not synced to iCloud, and they can't be restored onto a different phone. Disconnecting a blyg, or unfollowing it, deletes its token.

## The camera and your photo library

- **Add photos** uses the system's photo picker, which gives the app only the photos you choose.
- **Take photo** uses the camera. When you keep a shot, the app saves a full-size copy to your photo library right away, whether or not you then post it. It asks only for permission to add photos, and can't read your library. If you say no, the photo still goes in your post. The system camera records no location.

## What the app sends, and to whom

- **To the blygs and feeds you follow,** whether you added them, followed them from a blogroll, or keeping in step with your Studio did (below): requests for their public files (`blyg.json`, their archive index and their posts), or for a plain RSS or Atom feed, the feed itself. When you add an address that isn't a blyg, the app may fetch that page to find its feed. A blyg from your Studio's list that can't be reached is tried again on up to two later launches. Like any website, a blyg's server can see your IP address when you fetch from it.
- **To blygger.com, when you search for a blyg by name:** once you type two characters in **Add a blyg**, the app fetches blygger.com's public list of blygs (`blygs.json`), keeps it for an hour, and searches it on your phone. What you type isn't sent to blygger.com. blygger.com is a directory run by the Blygger project, not by Blyglet's developer; like any website, it can see your IP address.
- **To the domain above an address you typed, if nothing answers there:** when you add `blyg.example.com` and no server responds, the app looks for a blyg at `example.com`, and asks before adding one it finds. That server, like any website, can see your IP address.
- **To a blyg whose blogroll you follow:** when you tap **Follow their blogroll** on a blyg's page, the app fetches that blyg's public `blogroll.opml`. Once you confirm, it tries each feed the list names, as if you'd added it by hand, plain feeds included. Each of those servers, like any website, can see your IP address.
- **To blygs that a post links to:** when you open a post that links to a post on another blyg, or to a withdrawn post, the app fetches two public files from that blyg (its `blyg.json` and the linked post), to show the linked post's opening words under it. It does this for up to three links per post, and only for links that point to blyg posts. That blyg's server can see your IP address, as when you tap a link.
- **To the blyg a reply answers:** when you open a reply that doesn't give the answered post's page, and you haven't saved that post, the app fetches the same two public files from that blyg, so that **Replying to** opens the post's page. That blyg's server can see your IP address.
- **To the blyg a quote comes from:** when you open a post that quotes a post you haven't saved, and the quote doesn't give that post's page, the app fetches the same two public files from that blyg, so that the **From** line under the quote opens the post's page. That blyg's server can see your IP address.
- **To other websites that posts point to:** posts can include images or media hosted elsewhere, and the app loads them when you read the post, like a web browser would. Links you tap open in Safari, except links to posts on blygs you follow, which open in the app. The address under a post, and **Open in Safari**, always open Safari. Posts from plain feeds open in Safari.
- **To your own blyg when you post:** your text, link and photos (up to four), sent to your blyg's Studio with your token. Photos are re-encoded before upload, which removes their location and camera details.
- **To your own blyg, when you write a post or reply in the app:** a request, with your token, for your Studio's address book, so the composer can suggest people when you type @. The answer is kept in memory while the app is open and is never saved, and nothing you type is sent to get it. When you post, Studio itself turns a known @handle into a link.
- **To your own blyg, when a post has photos:** before you post, a trial render of one fixed sample line (a made-up image with a width), sent to your blyg's Studio with your token, to learn whether its Studio can show smaller photos. It holds none of your text, link or photos, and Studio saves nothing from it. The app remembers each completed check for that blyg while the composer or share sheet is open, so it asks again only if a check didn't finish.
- **To your own blyg, if you turn on "Follow what this Studio follows":** a request, with your token, for the list of blygs and feeds your Studio follows, when you turn it on and when the app refreshes your blyg. Nothing is written to your Studio.

- **Apple Watch app (posting only):** the iPhone tells the watch the address and title of each blyg you have connected, never a token. When you post from the watch, it sends the words to your iPhone over Apple's watch connection, and the iPhone posts them to your blyg as above. The watch remembers which blyg you last posted to.

- **To the site of a web page you share to Blyglet:** as soon as the sheet opens, before you tap anything, the Share extension fetches from the shared page's own site to see whether it's a blyg: the page itself, the usual places a blyg's files are, and whatever address on that same site the page names for them. It follows no link or redirect to another site. It does this whether or not you post or follow. That server, like any website, can see your IP address. If you tap **Follow in Blyglet**, the app fetches that blyg when you next open it, like any blyg you follow.

The Share extension ("Post to blyg") reads only what you choose to share. What you write and attach is sent only to the blyg you post to.

## Children

Blyglet isn't directed at children and collects no information from anyone.

## Changes and contact

If this policy changes, this page will say so, with a new date. The page's history is public on GitHub, so you can see every change. Questions: [open an issue on GitHub](https://github.com/djinna/blyg-ios/issues).
