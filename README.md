# Blyglet

A little iPhone and Apple Watch app for [Blygger](https://blygger.org): post to your blyg from your phone, including from the Share sheet and, on an Apple Watch, with a few spoken or typed words ("Post to Blyglet" in Siri, Shortcuts or the Action button), and read the blygs you follow, and plain RSS and Atom feeds too.

Blyglet was called Blyg until 2026-11-22. The app's name is Blyglet, but the repo, bundle ID, Xcode targets, scheme and folders still say Blyg, on purpose: renaming them would break links and installs and gain nothing. See the naming decision in `BUILD.md`.

Built during the Blygger hackathon (2026-11-20 to 11-27). Work in progress: reading, posting and the Share extension work; testing on TestFlight. See `BUILD.md` for status and decisions.

- SwiftUI, Swift 6, iOS 18+, Apple frameworks only.
- No accounts, analytics or servers of its own. It fetches the blygs and feeds you add, plus any images or media their posts link to, which may be hosted elsewhere. When a post links to a post on another blyg, it also fetches that blyg's `blyg.json` and the linked post, to show the linked post under it. When a reply doesn't give the page of the post it answers, opening it fetches the same two files, so "Replying to" can open that page. When a post quotes a post you haven't saved and the quote doesn't give that post's page, opening it fetches the same two files, so the "From" line under the quote can open that page. When you open a post on a blyg you've connected, it asks that blyg's Studio (read only) which replies it has checked, and, at once and before you tap any reply, fetches the `blyg.json` and item of each reply it doesn't already have saved, 20 at a time (more only when you tap Show more), to list them under the post. When you follow a blyg's blogroll, it fetches that blyg's `blogroll.opml` and then each blyg or feed it lists, as if you'd added them by hand. Searching for a blyg by name fetches blygger.com's public directory (`blygs.json`) and searches it on the phone; what you type isn't sent.
- Posting uses Blygger Studio's owner API. Tokens stay in the iOS Keychain.

## Build it yourself

You need a Mac with **Xcode 27.2 or later**. The project uses Xcode 27's JSON project format, which older versions can't open.

1. Clone this repo.
2. Point it at your own Apple developer team and a bundle ID of your own (Apple ties bundle IDs to one team):
   ```sh
   scripts/use-my-team.sh <YOUR_TEAM_ID> com.example.blyg
   ```
   Your team ID is the 10-character code in Xcode → Settings → Accounts. A free Apple ID's personal team works for running on your own phone; builds expire after 7 days.
3. Open `Blyg.xcodeproj` and run the **Blyg** scheme on a simulator or your phone. Or from the terminal:
   ```sh
   xcodebuild -scheme Blyg -destination 'platform=iOS Simulator,name=iPhone 18 Pro' test
   scripts/phone.sh   # build, install and launch on a connected iPhone
   ```

To try posting without touching a real blyg, run your own [Blygger Studio](https://github.com/blygger/blygger-studio) and make a Client-access token there (More → Client access → REST API, with the read, draft and publish permissions).

How it's built, and why it looks the way it does: [`BUILD.md`](BUILD.md). Notes for coding agents: [`CLAUDE.md`](CLAUDE.md).

MIT license.
