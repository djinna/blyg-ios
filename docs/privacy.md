---
title: Blyglet privacy policy
---

# Blyglet privacy policy

*Last updated 2026-12-09: opening a post on a blyg you've connected asks your Studio which replies it has checked, and fetches each one you don't already have saved, 20 at a time, so they list under the post (from build 15). The new Apple Watch app sends the words you post, and the address and title of your connected blygs, between your watch and your iPhone, which posts them; the watch holds no token. Also: a post can carry up to four photos, each sent to your own blyg's Studio when you post, from the app or the Share extension. Also: opening a post that quotes a post you haven't saved may fetch the quoted post, so the line under the quote opens its page, and a link to a withdrawn post may fetch that post (from build 15). Updated 2026-12-01: opening a reply may fetch the post it answers, so "Replying to" opens that post's page, and a post's own address and Open in Safari now open Safari (from build 14). Updated 2026-11-29: searching for a blyg by name reads blygger.com's public directory, an address that doesn't answer leads to a look one domain up, and the app also follows plain RSS and Atom feeds, fetching each feed you follow and asking whether it has changed (since build 13). Updated 2026-11-28: following a blyg's blogroll fetches the blogroll and the blygs it lists (since build 12). Updated 2026-11-27: the blygs the app fetches from include those added by keeping in step with your Studio, and its later tries at any it couldn't reach (since build 11). The app was renamed from Blyg to Blyglet on 2026-11-22.*

**Blyglet collects nothing about you.** There are no accounts, analytics, advertising or tracking, and no server run by the developer. The developer receives no data from the app.

## What stays on your phone

- **The blygs and feeds you follow, and copies of their posts**, so the app opens instantly and works offline. Unfollowing a blyg deletes its copy, and deleting the app deletes everything.
- **Posting tokens**, one for each blyg you connect, kept in the iPhone's Keychain. They're tied to this phone: not synced to iCloud, and they can't be restored onto a different phone. Disconnecting a blyg, or unfollowing it, deletes its token.

## What the app sends, and to whom

- **To the blygs and feeds you follow,** whether you added them, followed them from a blogroll, or keeping in step with your Studio did (below): requests for their public files (`blyg.json`, their archive index and their posts), or for a plain RSS or Atom feed, the feed itself. When you add an address that isn't a blyg, the app may fetch that page to find its feed. A blyg from your Studio's list that can't be reached is tried again on up to two later launches. Like any website, a blyg's server can see your IP address when you fetch from it.
- **To blygger.com, when you search for a blyg by name:** once you type two characters in **Add a blyg**, the app fetches blygger.com's public list of blygs (`blygs.json`), keeps it for an hour, and searches it on your phone. What you type isn't sent to blygger.com. blygger.com is a directory run by the Blygger project, not by Blyglet's developer; like any website, it can see your IP address.
- **To the domain above an address you typed, if nothing answers there:** when you add `blyg.example.com` and no server responds, the app looks for a blyg at `example.com`, and asks before adding one it finds. That server, like any website, can see your IP address.
- **To a blyg whose blogroll you follow:** when you tap **Follow their blogroll** on a blyg's page, the app fetches that blyg's public `blogroll.opml`. Once you confirm, it tries each feed the list names, as if you'd added it by hand, plain feeds included. Each of those servers, like any website, can see your IP address.
- **To blygs that a post links to:** when you open a post that links to a post on another blyg, or to a withdrawn post, the app fetches two public files from that blyg (its `blyg.json` and the linked post), to show the linked post's opening words under it. It does this for up to three links per post, and only for links that point to blyg posts. That blyg's server can see your IP address, as when you tap a link.
- **To the blyg a reply answers:** when you open a reply that doesn't give the answered post's page, and you haven't saved that post, the app fetches the same two public files from that blyg, so that **Replying to** opens the post's page. That blyg's server can see your IP address.
- **To the blyg a quote comes from:** when you open a post that quotes a post you haven't saved, and the quote doesn't give that post's page, the app fetches the same two public files from that blyg, so that the **From** line under the quote opens the post's page. That blyg's server can see your IP address.
- **To your own blyg, for a post's replies:** when you open a post on a blyg you've connected, a request with your token for the replies your Studio has checked for that post (read only; nothing is written). Opening the post is the trigger, before you tap any reply: for each checked reply you don't already have saved (whether or not you follow its blyg), the app fetches that blyg's public `blyg.json` and the reply, the first 20 at once and 20 more each time you tap **Show more**, to show its opening words and open it in the app. Those blygs' servers can see your IP address, as when you tap a link. The app never reads the "Responses" list a blyg shows on its own web page.
- **To other websites that posts point to:** posts can include images or media hosted elsewhere, and the app loads them when you read the post, like a web browser would. Links you tap open in Safari, except links to posts on blygs you follow, which open in the app. The address under a post, and **Open in Safari**, always open Safari. Posts from plain feeds open in Safari.
- **To your own blyg when you post:** your text, link and photos (up to four), sent to your blyg's Studio with your token. Photos are re-encoded before upload, which removes their location and camera details.
- **To your own blyg, if you turn on "Follow what this Studio follows":** a request, with your token, for the list of blygs and feeds your Studio follows, when you turn it on and when the app refreshes your blyg. Nothing is written to your Studio.

- **Apple Watch app (posting only):** the iPhone tells the watch the address and title of each blyg you have connected, never a token. When you post from the watch, it sends the words to your iPhone over Apple's watch connection, and the iPhone posts them to your blyg as above. The watch remembers which blyg you last posted to.

The Share extension ("Post to blyg") reads only what you choose to share, and sends it only to the blyg you post to.

## Children

Blyglet isn't directed at children and collects no information from anyone.

## Changes and contact

If this policy changes, this page will say so, with a new date. The page's history is public on GitHub, so you can see every change. Questions: [open an issue on GitHub](https://github.com/djinna/blyg-ios/issues).
