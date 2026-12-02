# Recording the demo with the Windows screen recorder

A step-by-step script for recording the demo video with the **Snipping Tool**
screen recorder that ships with Windows 11, and editing it in **Clipchamp**
(also built in). Setup must be finished first (`DEMO.md`, section 1).

The plan: record **seven short clips**, one per scene, without sound. Then
record the narration separately and put everything together in Clipchamp.
Short clips are easier: a mistake costs one clip, not the whole video.

| Clip | Scene | Final length |
|---|---|---|
| 1 | Hook: the invoice and the workflow | 0:12 |
| 2 | How it works: the n8n canvas | 0:18 |
| 3 | Scene 1: auto-approved invoice | 0:30 |
| 4 | Scene 2: unknown supplier, approved on Telegram | 0:40 |
| 5 | Scene 3: over the limit | 0:12 |
| 6 | Scene 4: the assistant | 0:38 |
| 7 | Close: GitHub | 0:15 |
|  | **Total** | **≈ 2:45** |

---

## Part A. Prepare (once, about 20 minutes)

### A1. Learn the recorder

1. Press **Win + Shift + R**. If nothing happens, open **Snipping Tool** from
   the Start menu and click the **video camera** icon, then **+ New**.
2. Drag a rectangle over the area to record.
3. In the bar at the top, turn **off** the microphone and system audio
   (both icons crossed out). The narration is added later.
4. Click **Start**. A 3-second countdown follows.
5. Click **Stop** (the red square) when the scene is done. The video opens
   in a preview window and is saved to
   `Videos\Screen Recordings` (on older versions, click **Save**).

Do one 10-second test recording now and play it back, so you know where the
file goes.

### A2. Make the screen look clean

- **Resolution:** Settings → System → Display → **1920 × 1080**, scale 100 % or 125 %.
- **Notifications off:** click the bell in the taskbar → **Do not disturb**.
- **Browser:** use the browser profile where the demo Google account is
  signed in. Hide the bookmarks bar (**Ctrl + Shift + B**), close other tabs,
  zoom to **110–125 %** (Ctrl + plus) so text is readable in the video.
- **Desktop:** close everything else. Personal email, chats and file names
  must not appear.
- **Your own email:** the invoices are sent from it, but it should **not**
  appear in the video. Send them from your phone, or from a window you keep
  outside the recording area. The video shows them arriving in the demo inbox.

### A3. Open these windows and tabs

| Window | What to open |
|---|---|
| Browser, tab 1 | The demo Gmail inbox (signed in as the demo account) |
| Browser, tab 2 | n8n → workflow **Invoice processing** (http://localhost:5678) |
| Browser, tab 3 | The Google Sheet, `Invoices` tab |
| Browser, tab 4 | The assistant chat: http://localhost:5678/webhook/invoice-assistant/chat. It asks for a login: user `accounting`, password = `ASSISTANT_PASSWORD` in `.env`. Log in now so the prompt doesn't appear in the video. |
| Browser, tab 5 | https://github.com/furkanbati/documents-intelligence-agent |
| Telegram Desktop | The chat with your bot |
| Edge | `demo\invoices\1-abc-gida-auto-approved.pdf` |
| On your phone | Three emails drafted to the demo address, one per invoice (see below) |

**The three emails** (draft them on your phone, don't send yet):

| # | Subject | Attachment |
|---|---|---|
| 1 | `Invoice ABC2026000318426` | `1-abc-gida-auto-approved.pdf` |
| 2 | `Invoice DNZ2026000427153` | `2-deniz-ambalaj-needs-approval.pdf` |
| 3 | `Invoice ABC2026000318431` | `3-abc-gida-over-limit.pdf` |

The PDFs are in `C:\dev\documents-intelligence-agent\demo\invoices\`. To get
them onto your phone, email them to yourself or use OneDrive. Attach the PDF
file itself, not a Drive link.

---

## Part B. Before every take (5 minutes)

1. **Warm up the models.** Send any one invoice to the demo inbox and ask the
   assistant one question. Wait for both to finish. Cold, the first invoice
   takes about 50 seconds and the first answer up to 80; warm, much less.
2. **Reset the data:**
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\demo\reset-demo.ps1
   ```
   After this, the next invoices get the numbers **#7, #8 and #9**.
3. **Google Sheet:** delete every row below the header.
4. **Telegram:** in the bot chat, **⋮ → Clear history**.
5. **Gmail:** select all emails in the demo inbox and **delete** them (so the
   inbox in the video only shows the demo invoices).
6. **Assistant chat:** reload the tab, so the old conversation is gone.

---

## Part C. Record the clips

General rules:

- Move the mouse **slowly**, and pause for 2 seconds on everything the
  viewer should read.
- **Waiting is fine.** Keep recording while the system works; you'll cut the
  wait in Clipchamp. Don't stop and restart in the middle of a scene.
- If something goes wrong, stop, redo Part B, and record the clip again.
- Under each clip is the narration it goes with. You don't speak while
  recording, but knowing the words helps you time the mouse.

### Clip 1 · Hook (≈ 12 s)

**Record:** the whole screen.

1. Start with the invoice PDF in Edge. Scroll slowly down once.
2. Switch to the browser tab with n8n's **Invoice processing** workflow.
3. Hold still for 3 seconds. Stop.

> "Accounting teams spend hours typing supplier invoices into spreadsheets and
> chasing approvals. This n8n automation reads every invoice, checks it, and
> only asks a human when something looks wrong."

### Clip 2 · How it works (≈ 18 s)

**Record:** the n8n tab.

1. Start on the left of the workflow. Press **Shift + 1** (or the "fit to
   view" button) so the whole flow is visible.
2. Move the mouse slowly along the nodes from left to right, hovering each
   for about a second: *Invoice received → Extract fields → Check →
   Supplier and duplicates → Decide → Save record → Needs approval? →
   Send to Telegram → Wait for decision*.
3. Stop.

> "An invoice arrives by email. A document AI service reads the supplier, tax
> number, invoice number and amounts — from a PDF, a photo, or a Turkish
> e-invoice. Then the workflow runs the checks an accountant would: are all
> fields there, does subtotal plus VAT equal the total, is the supplier on our
> approved list, have we seen this invoice before, and is it under the
> auto-approval limit."

### Clip 3 · Scene 1: auto-approved (≈ 30 s)

**Record:** the whole screen.

1. Show the demo **Gmail inbox** (empty).
2. On your phone, **send email 1** (ABC Gıda).
3. Wait until it appears in the inbox (up to a minute; Gmail may need a
   refresh). **Don't open it.** The workflow only takes unread emails.
4. Switch to the **n8n** tab → **Executions** (top of the workflow). Wait for
   the new run to turn green. Refresh if needed.
5. Switch to the **Google Sheet**. The row appears: invoice 7, ABC Gıda,
   4,200.00, `auto_approved`. Hover over the row for 3 seconds. Stop.

> "Here's an invoice from a known supplier, ABC Gıda, for 4,200 lira. I just
> email it in. A few seconds later every field has been read, every check
> passed, and it's in the sheet — approved, with nobody touching it."

**Caption:** `Read from the PDF · all checks passed · auto-approved`

### Clip 4 · Scene 2: needs approval (≈ 40 s)

**Record:** the whole screen.

1. On your phone, **send email 2** (Deniz Ambalaj).
2. Show the **Gmail inbox** until it arrives (don't open it).
3. Switch to **Telegram Desktop** and wait. The message *Invoice #8 needs
   approval … Supplier not registered (tax ID 4567890123)* arrives.
4. Hold still for 4 seconds so the message can be read.
5. **Approve:** Telegram shows the links as plain text, because they point to
   `localhost`. **This is Telegram's rule:** it only allows https addresses in
   message buttons, and Telegram Desktop doesn't make `localhost` links
   clickable. With an external https link in `PUBLIC_URL` (a server or a
   Cloudflare Tunnel / ngrok address, see [DEMO.md](DEMO.md) 1.5) you get real
   **✅ Approve** and **❌ Reject** buttons and just click one. On localhost,
   select the whole **Approve** URL (from `http://` to
   `decision=approve`), copy it, paste it into a new browser tab and press
   Enter. The page says **Invoice #8 approved ✅**. Hold for 2 seconds.
   *(In editing you'll cut the copy-paste and show only the message and the
   approved page.)*
6. Switch to the **Google Sheet**. The second row appears with `approved`.
   Hover for 3 seconds. Stop.

> "Now an invoice from a supplier we've never worked with. The amount is fine,
> but the supplier isn't on the approved list — so instead of booking it, the
> approver gets a Telegram message with the reason. One click to approve, and
> it's recorded with who decided and when, then added to the sheet."

**Caption:** `Unknown supplier → approval request on Telegram`

### Clip 5 · Scene 3: over the limit (≈ 12 s)

**Record:** the Telegram window.

1. On your phone, **send email 3** (ABC Gıda, 18,840 TL).
2. Wait for the Telegram message: *Total 18,840.00 TL is over the
   auto-approval limit (10,000.00 TL)*.
3. Hold for 4 seconds. **Don't approve it** (the assistant scene asks about it).
   Stop.

> "A known supplier, but 18,840 lira — over the 10,000 limit. That one waits
> for a manager."

### Clip 6 · Scene 4: the assistant (≈ 38 s)

**Record:** the assistant chat tab.

Type each question, press Enter, and wait for the answer. Keep recording while
it thinks (15–80 seconds); you'll cut the wait. Let each answer sit on screen
for 3 seconds before the next question.

| Type this | Expected answer |
|---|---|
| `How much did we approve for ABC Gıda in November?` | 2 invoices, 10,800.00 TL, both auto-approved |
| `Which invoices are still waiting for approval, and why?` | ABC2026000318431, 18,840.00 TL, over the 10,000 TL limit |
| `According to our approval policy, who has to approve that one?` | Between 10,000 and 100,000 TL → the accounting manager |
| `What are the payment terms in our contract with ABC Gıda?` | 30 days; 2 % discount if paid within 10 days |

Type the questions at normal speed. To type "ı" in *Gıda* on an English
keyboard, copy it from this file. If an answer is wrong or very different,
reload the tab and ask again.

> "And because everything is recorded, the team can just ask. Numbers come
> straight from the invoice database — the AI can only run fixed, read-only
> queries, so it can't make figures up. Contract and policy answers come from
> the company's own documents, even though those documents are in Turkish.
> And it remembers the conversation: 'that one' is the invoice from the
> previous answer."

### Clip 7 · Close (≈ 15 s)

**Record:** the GitHub tab.

1. Start at the top of the README. Scroll slowly down to the architecture
   diagram. Hold for 3 seconds. Stop.

> "It runs on n8n with Docker, and can run fully on your own server with local
> AI models, so invoices never leave the company — or on OpenAI for speed. It
> works in English or Turkish, plugs into Gmail, Telegram and Google Sheets,
> and can be adapted to Outlook, WhatsApp or your accounting software. If your
> team still types invoices by hand, let's talk."

---

## Part D. Record the narration

1. Open the **Sound Recorder** app (Start menu → "Sound Recorder").
2. Sit in a quiet room. A phone headset or earbud mic is fine; keep it a hand's
   width from your mouth.
3. Record **one file per clip**, reading the narration lines above. Speak a
   little slower than normal. If you stumble, pause one second and say the
   sentence again; you'll cut the bad take.
4. The files are saved in `Documents\Sound recordings`.

---

## Part E. Put it together in Clipchamp

1. Open **Clipchamp** → **Create a new video**. Choose **16:9**.
2. **Import:** drag the 7 clips (`Videos\Screen Recordings`) and the 7
   narration files into *Your media*.
3. **Timeline:** drag the clips onto the timeline in order 1 to 7, and each
   narration file underneath its clip.
4. **Cut the waits.** In each clip, move the playhead to where waiting starts,
   press **S** to split, move to where it ends, press **S** again, select the
   middle part and press **Delete**. Cut in particular:
   - waiting for the email to arrive and the execution to finish (clip 3, 4, 5);
   - the copy-paste of the Approve URL (clip 4): keep the Telegram message, then
     jump straight to the "approved" page;
   - the assistant's thinking (clip 6). Never speed it up; cut it.
5. **Match the voice.** Make each clip about as long as its narration: trim the
   picture, or slow a still part slightly (*Speed* → 0.8×).
6. **Zoom in** on the Telegram message (clip 4, 5) and the new sheet rows
   (clip 3, 4): select the clip → **Crop/Zoom**, or *Effects → Zoom*.
7. **Captions:** *Text* → choose a simple style → add the captions written
   under clips 3 and 4, and one short caption for each assistant question.
   Optionally, *Captions → Turn on auto captions* creates subtitles from your
   narration; check them for spelling.
8. **End card:** *Text* on a plain background for 4 seconds:
   your name · `n8n · Document AI · RAG · Python` ·
   `github.com/furkanbati/documents-intelligence-agent`.
9. **Export:** **Export → 1080p**. The MP4 is saved to `Downloads`.

**Before publishing,** watch it once with the sound off. The captions alone
should tell the story. Then upload it to YouTube as **Unlisted**, and add the
link to your Upwork portfolio and the README.

---

## If something goes wrong

| Problem | What to do |
|---|---|
| Email doesn't appear or nothing happens | Gmail is checked once a minute; wait 2 minutes. The email must be unread and have the PDF attached. |
| No Telegram message | n8n → *Executions*: open the red run to see the failing node. |
| Approve page says the execution is finished | You ran the reset after the message arrived. Reset, then send the invoice again. |
| Invoice numbers aren't #7, #8, #9 | You sent an invoice after the reset. Reset again. |
| Assistant answers in Turkish or gets a number wrong | Reload the chat tab and ask again. |
| Recording has no picture / black window | Record the whole screen instead of a single window. |

More troubleshooting: `DEMO.md`, section 5.
