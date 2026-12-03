# OverlayDrawing — Zero-Sleaze Launch Playbook

You don't need to "be good at selling." For Mac utilities, selling is just:
1. Showing a 20-second video of the app solving an obvious problem.
2. Giving people a clean download link.
3. Measuring whether anyone actually uses or wants it before spending $99 on Apple Developer.

---

## Step 1: Ship the Repo & Beta Release (15 min)

1. Push this repo to `https://github.com/ampclaw/OverlayDrawing` (make it public).
2. Create a GitHub Release (`v0.1.0-beta`) and attach `OverlayDrawing.dmg`.
3. Enable **GitHub Pages** for `docs/`:
   - Open your repo on GitHub → **Settings → Pages**
   - Under **Build and deployment → Source**, pick **Deploy from a branch**
   - Select **Branch: `main`** and **Folder: `/docs`**, then click **Save**
   - Your site will go live at `https://ampclaw.github.io/OverlayDrawing/` in ~1 minute.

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
  > Note: v0.1 is an unsigned beta (build from source or open via System Settings → Privacy & Security → Open Anyway). Backing v1.0 funds Apple Developer notarization and gets you lifetime updates.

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
> Honest note: I haven't paid for an Apple Developer account yet while validating if people find this useful, so the v0.1 `.dmg` is unsigned (or you can build directly in Xcode). Would love blunt feedback—what's missing before you'd actually use this daily?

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
> Source & unsigned v0.1 beta: https://github.com/ampclaw/OverlayDrawing
> Landing page (interactive canvas preview): https://ampclaw.github.io/OverlayDrawing/
>
> Curious what features or workflow gaps would make this genuinely useful for technical demos.

---

## Step 5: The "$99 Decision Rule"

Wait 7 days after posting:
- **If < 10 people download/star or nobody asks for a signed build:** Do NOT buy Apple Developer ($99). You learned quickly for $0. Move on to testing `Spending Agent` or `I Ching` + ebook.
- **If 20+ people star/download or 5+ people ask for / pre-order the signed app:** Now buy the $99 Apple Developer account, notarize v1.0, and ship it for $9–$15 (and use that same account to publish `Spending Agent` on iOS!).
