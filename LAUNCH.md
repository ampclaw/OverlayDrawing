# OverlayDrawing — Zero-Sleaze Launch Playbook

You don't need to "be good at selling." For Mac utilities, selling is just:
1. Showing a 20-second video of the app solving an obvious problem.
2. Giving people a clean download link.
3. Measuring whether anyone actually uses or wants it before spending $99 on Apple Developer.

---

## Step 1: Ship the Repo & Beta Release (15 min)

1. Push this repo to `https://github.com/ampclaw/OverlayDrawing` (make it public).
2. Create a GitHub Release (`v0.2.0-beta`) and attach `OverlayDrawing.dmg`.
3. Enable **GitHub Pages** for `docs/`:
   - Open your repo on GitHub → **Settings → Pages**
   - Under **Build and deployment → Source**, pick **Deploy from a branch**
   - Select **Branch: `main`** and **Folder: `/docs`**, then click **Save**
   - Your site will go live at `https://ampclaw.github.io/OverlayDrawing/` in ~1 minute.

---

## Step 1.5: Validate Save Note (10 min)

Run these checks before publishing the beta:

1. Press **`⌘⇧S`** with no drawing mode active. The first run should ask for a notes folder, defaulting to `~/Documents/OverlayDrawing Notes`, and remember the choice. If macOS asks for **Screen Recording** access, grant it and click **Relaunch** (or reopen the app); a denied grant must show a failure card with **Open Settings…** and **Relaunch**, not save an annotations-only image. Save again: no picker or progress window should appear, and drawing should remain responsive.
   - Test the DMG copy in `/Applications`, not an ad-hoc Xcode build. Ad-hoc builds get a new code identity on every rebuild, so macOS forgets the Screen Recording and Accessibility grants. If you already granted access to another copy, run `tccutil reset ScreenCapture com.ampclaw.OverlayDrawing` and `tccutil reset Accessibility com.ampclaw.OverlayDrawing`, then launch the DMG copy and grant both once.
2. On a Safari article, highlight two adjacent paragraphs and box one term. Confirm the saved note contains:
   - the composited annotated image at `assets/<stem>.png`,
   - a sentence-case title and, when Apple Intelligence is on, a summary, key points, terms, and any genuine open questions,
   - the highlight text reproduced exactly from OCR,
   - a **References** section with the visible page title and/or URL, and no app/display Source section,
   - a rectangle/annotation description,
   - a collapsible OCR transcript split into the annotated window and other visible windows.
   - The note and image appear immediately with a **Saved** confirmation; if enrichment is still running, **Adding summary…** appears briefly and the same Markdown file is updated in place.
3. Repeat on a code editor or terminal screen with a highlighter. Exact quotations must match the screen; key points and terms must stay grounded in the focused text and must not invent quote text.
4. Repeat on a slide with an arrow and a circle, then on a handwriting note or simple diagram.
5. Try a screen with no readable text: the note should still save with a "no text recognized" notice.
6. Disable Apple Intelligence and save again. The note must still save deterministically with `ai: "none"`, a key-points section, a References section with detected links/paths when present, an unavailable-summary notice, and no app/display Source section.
7. Verify the filename timestamp matches the Mac's local clock and time zone.
8. Verify the old **`💾` / Save Drawing to Desktop** PNG path still produces the same composited PNG as before.
9. Check dark mode, a secondary display, and a scaled Retina display. The captured image should match the screen region under the overlay without any HUD, cursor, or progress panel.
10. Open a book or PDF with a visible title, then a page with a URL and a file path. Confirm the References section labels the book/article/document/web/file reference, links URLs, and never shows an invented title or a generic Source block.
11. On a busy screen, time a save from ⌘⇧S to the **Saved** pill. The deterministic note/image should appear quickly; the summary stage may finish later. Confirm a second save still works while the first summary is being added.

**SDK note:** the deterministic note and text-only macOS 26 enrichment build at the macOS 13 deployment target. The optional image-attachment path (handwriting/diagram reading on macOS 27+) requires the **macOS 27.2+ SDK** and the `OVERLAY_IMAGE_ENRICHMENT` compile flag. Building that path with the Xcode 27.0 beta SDK is not supported in this environment. Keep the flag off for the beta release unless you have verified the 27.2 SDK build and runtime.

---

## Step 2: Record a 20-Second Demo Clip (10 min)

Use `⌘⇧5` (macOS built-in screen recorder) to record 20 seconds:
1. Open code or slides.
2. Press `⌘⇧D` → draw a red arrow and circle (`5` then `4`).
3. Hold `⌥` (show the HUD switching to `⌥ Pass-through`) and scroll the page underneath.
4. Toggle **Auto-fade** ON and draw one more circle that vanishes after a few seconds.
5. Tap `Esc` to exit.

Attach that MP4/GIF directly to your posts (native video gets ~5x more views than text links).

---

## Step 3: Set Up a $0+ / $9 Pre-Order Link (Optional, 10 min)

Create a **Lemon Squeezy** or **Gumroad** product (both are free until you make a sale):
- **Product Name:** OverlayDrawing for macOS (Early Access)
- **Pricing:** `$0+` (Pay What You Want) OR `$9` pre-order for Signed & Notarized v1.0.
- **Short Description:**
  > Draw on top of any Mac app during Zoom calls, Looms, and live demos.
  >
  > - Global toggle (`⌘⇧D`) & `Esc` to exit
  > - Hold `⌥ Option` anytime to temporarily click/scroll through
  > - Auto-fade strokes like a laser pointer (1–60s)
  > - Pen, line, rectangle, circle, arrow, eraser + PNG screenshot export
  > - 100% native Swift & AppKit
  >
  > Note: v0.2 is a beta that is signed but not yet notarized (build from source or open via System Settings → Privacy & Security → Open Anyway). Backing v1.0 funds Apple notarization and gets you lifetime updates.

Update the two `href` links in `docs/index.html` once your Release & Gumroad URLs are live.

---

## Step 4: Copy-Paste Launch Posts

### Post A: Reddit (`r/macapps`)
**Title:**
> I built a tiny native Swift screen-annotation overlay for live demos (with Option-key click-through & auto-fading strokes) — Free Beta

**Body:**
> When screen sharing on Zoom/Loom, I wanted a lightweight way to draw arrows and circles over any app without losing the ability to scroll.
>
> So I built **OverlayDrawing** in ~1,200 lines of native Swift + AppKit (no Electron, menu-bar only):
> - **⌘⇧D** to toggle drawing from anywhere (**Esc** to exit)
> - **Hold ⌥ Option** while drawing is ON to temporarily click/scroll the window underneath, then release to keep drawing
> - **Auto-fade mode** (1–60s) so strokes disappear automatically like a laser pointer
> - **1–6** shortcuts for Pen, Line, Rect, Circle, Arrow, and Eraser
> - **1-click PNG export** that composites your annotations with the screen below
>
> *(Attach 20s video)*
>
> Demo & GitHub: https://github.com/ampclaw/OverlayDrawing
> Website: https://ampclaw.github.io/OverlayDrawing/
>
> Honest note: the v0.2 `.dmg` is signed but not notarized (or you can build directly in Xcode). Would love blunt feedback—what's missing before you'd actually use this daily?

---

### Post B: Hacker News (`Show HN`)
**Title:**
> Show HN: OverlayDrawing – Native AppKit screen annotation with Option-key pass-through

**Text:**
> I built a small menu-bar macOS app (~1,200 lines of Swift, zero external dependencies) for annotating over any window during presentations and screen shares.
>
> Highlights:
> - Transparent `NSPanel` at `screenSaverWindow + 1` with Catmull-Rom stroke smoothing
> - Hold `⌥` while drawing is active to temporarily pass clicks/scrolls through to the app beneath
> - Optional auto-fade timer (1–60s) for ephemeral pointer strokes
> - Screen-composite PNG export via `CGWindowListCreateImage`
>
> Source & beta v0.2 download: https://github.com/ampclaw/OverlayDrawing
> Landing page (interactive canvas preview): https://ampclaw.github.io/OverlayDrawing/
>
> Curious what features or workflow gaps would make this genuinely useful for technical demos.

---

## Step 5: The "$99 Decision Rule"

Wait 7 days after posting:
- **If < 10 people download/star or nobody asks for a signed build:** Do NOT buy Apple Developer ($99). You learned quickly for $0. Move on to testing `Spending Agent` or `I Ching` + ebook.
- **If 20+ people star/download or 5+ people ask for / pre-order the signed app:** Now buy the $99 Apple Developer account, notarize v1.0, and ship it for $9–$15 (and use that same account to publish `Spending Agent` on iOS!).
