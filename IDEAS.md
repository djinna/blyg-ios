# IDEAS

Ideas not yet planned, newest first. When one is built, it moves to `BUILD.md` (a version entry, and a decision if one was made) and leaves this list.

## Next pass: switching keeping in step off and on mid-fetch (Jenna, 2026-11-29)

**The problem:** a refresh asks for the Studio's list; you switch "Follow what this Studio follows" off and on, and the new import fetches a newer list and follows a blyg only it has. Then the old answer arrives and is saved as what's seen, without that blyg. Unfollow it, and the next refresh finds it new and follows it again: rule 1 of "The rules about following" in `BUILD.md`. It needs the Studio to follow that blyg in the seconds between the two fetches, so it's rare. Found by reading on 2026-11-29; not reproduced.

**A likely fix:** a count that goes up each time keeping in step is switched, taken when the list is asked for; an answer whose count is out of date is dropped. About 1–2 hours, with a test that holds the old fetch (`FakeTransport.delay`) across the switch.

## Keep the followed blygs in step with your own blyg's Studio (Jenna, 2026-11-23)

**The idea:** follow a blyg once, in Studio or in Blyglet, and it's followed in both. Today you add feeds in both places.

**What exists:** build 6's "Follow the blygs this Studio follows" on a connected blyg's page. It copies Studio's list (`GET /api/subscriptions`) once. Since build 13 it follows plain feeds too, and skips hopper subscriptions.

**What Studio allows** (sandbox, Studio 0.65, from its `openapi.json`): `GET` and `POST /subscriptions`, `GET`, `PATCH` and `DELETE /subscriptions/{id}`. So both directions are possible in principle.

**Built in build 9:** Studio to Blyglet, add only ("Follow what this Studio follows" is a switch; see `BUILD.md`).

**Still open, smallest first:**
2. **Studio to Blyglet, with removals:** unfollow in the app when a blyg leaves Studio's list. Medium: the app must remember which blygs came from Studio, so it never drops one you added only in the app.
3. **Both ways:** following in Blyglet also subscribes in Studio. Medium to large: it writes to your blyg, so it needs a token with Studio's `owner:manage` permission (checked in Studio's `openapi.json` on 2026-11-28: adding a subscription is `POST /subscriptions`, a two-step propose-then-confirm; today's tokens have read, draft and publish). Asking for more than posting needs is the step-up a tester warned about, so make it an opt-in switch on a connected blyg that asks for a manage token only when turned on. It also needs a rule for conflicts, and a clear setting, since it changes your blyg.

**Fit:** Blyglet is posting first; reading comes second. Options 2 and 3 make Blyglet a reader that manages your blyg, which is a bigger step. Decide after the hackathon.
