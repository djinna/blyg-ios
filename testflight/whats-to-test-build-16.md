# What to Test: build 16

Build 16 has two new things to try.

- **Size on each photo.** When you add photos to a post, a Size control sits under each one: Full, Medium or Small. Full is the default and posts the photo at full width, as before. Medium and Small post it narrower. The control shows only for a blyg whose Studio can scale photos (Studio 0.78 or later); on an older Studio the photos post at full width and the control stays hidden. To try it, connect a blyg whose Studio is 0.78 or later and whose token can make drafts, add a photo, and pick Small: the photo should post narrower. If the control is missing, the blyg's Studio can't scale photos (an older Studio, or its check didn't confirm sizing), and photos post at full width; that's expected. A token that can't make drafts is a different problem: posting fails before any photo is sent, so check the token rather than the size.
- **Follow from the share sheet.** Share a web page on a blyg's own site to Blyglet, such as the blyg's front page. If the page belongs to a blyg you don't follow yet, the sheet offers Follow in Blyglet at the top. Tap it, then open Blyglet: the blyg should be followed. A blyg you already follow says so.

Tell me if either goes the wrong way, and which blyg or page it was.
