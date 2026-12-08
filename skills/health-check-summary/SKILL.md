---
name: health-check-summary
description: Use when given a client health check or maintenance report (VMware, iLO/iDRAC, NAS, Veeam, Commvault) to write its executive summary, compared with the previous report, with an Action Follow-up.
---

# Health check summary

Turn today's health check report, plus the previous one, into an executive summary with **the same structure every time**, and store each area's health so the next report can be compared.

## When to use

The description above is short because claude.ai allows 200 characters. In full: write the executive summary of a recurring client health check (VMware / ESXi, HPE iLO or Dell iDRAC hardware, StorMagic / vSAN, Synology NAS, Veeam backup, backup copy, SureBackup, replication, Commvault / M365 cloud backup, licences, VM disk space) by comparing today's report with the previous one. It always uses the same fixed structure with 🟢🟠🔴 health statuses, includes an Action Follow-up table (mose-actions block for the report plugin) carried over from one report to the next, and keeps a health history per client. Use it whenever the user gives a health check, backup health check, maintenance or intervention report (PDF or Markdown) and asks for a summary, executive summary, status, "what changed since last time" or a comparison with a previous report, even if they don't say "summary" or name this skill.

## Why the rules below exist

The user had a Copilot prompt for this whose output structure changed from run to run, and summaries written by hand had skipped warnings that were in the data. The three things that prevent this are: one fixed template, one set of health rules, and a stored history. Follow them even when a report looks unusual. Unusual data goes inside the fixed structure, not into a new one.

## Ground rules

- **Only the provided content.** Every fact comes from today's report, the previous report, the user's message, or this client's health-history file. Don't use memory files, earlier conversations or general knowledge to add facts (for example a product's end-of-support date that isn't in the report). The summary is sent to the client, and an outside fact there can't be checked against the report.
- **Don't invent.** If a value isn't in the reports, write "Not in the report". If it is there but can't be read reliably, write "Unclear" and list it under *Missing or Unclear Data*. Never fill a gap with a plausible value.
- **State missing data explicitly.** Never drop a row or section that has data in today's or the previous report. Leave out only what neither report covers (see step 4).
- **Icons as HTML codes, never as emoji.** The user's WordPress site deletes emoji when a report is saved, so every icon in the summary is written as its HTML code: 🟢 `&#x1F7E2;`, 🟠 `&#x1F7E0;`, 🔴 `&#x1F534;`, ⚪ `&#x26AA;`, ⚠️ `&#x26A0;&#xFE0F;`. The page shows the code as the icon. This applies to any other emoji too (e.g. ✅ `&#x2705;`, 🛠️ `&#x1F6E0;&#xFE0F;`): uppercase hex, one code per character, the `FE0F` part included when the emoji has it. Plain symbols that survive, such as → and —, stay as they are. The rules in this skill show the emoji for readability; the summary itself only contains the codes. Exception: the `mose-actions` block has no icons and no codes at all (see `references/action-followup.md`).
- **Output:** the finished summary in a single Markdown code block so it can be copied in one click, plus one short line about where files were saved. No other commentary. The summary contains a ```` ```mose-actions ```` block, so open the outer block with **four** backticks (````` ````markdown `````) and close it with four. With three, the inner block would end it early.

## Inputs

| Input | Required | Notes |
|---|---|---|
| Today's report | Yes | PDF, Markdown, or a link to the report site (`https://gi.grassone.be/?report=<slug>`), read through the `mose-reports` MCP server (step 1). Ask for it if it's missing. |
| Previous report | Strongly recommended | Same client. When today's report is on the report site and the previous one isn't given, look for it there with `ardareport/list-reports` (step 1). If not given, use the latest date in the history file and say so in *Compared with*. If neither exists, set *Compared with* to "no previous report provided" and use "—" for every previous value. |
| Client name and report date | From the report cover / title | Ask only if the reports don't show them. |
| Actions performed, notes | Optional | Take them from the user's message or from an "Actions performed" section of today's report. |
| Previous action follow-up | Automatic | Read from the client's history folder (`action-followup.md`), or from the previous report or the user's message. See `references/action-followup.md`. |

## Workflow

### 1. Read the reports
- **Link to the report site** (`https://gi.grassone.be/?report=<slug>`): the reports are private posts, so the page shows nothing without a WordPress login. Read it through the `mose-reports` MCP server instead (set up by `.\Start.ps1 -Skills`). Its tool `mcp-adapter-execute-ability` runs the site's abilities, with `ability_name` and `parameters`:
  - `ardareport/get-report` with `{"slug": "<slug>", "format": "markdown"}`: the report as written. Use `"format": "text"` (the page as shown, blocks filled in, tables as tab-separated rows) when the Markdown has blocks whose values you can't read in it.
  - `ardareport/list-reports`, newest first, e.g. with `{"client": "<client>"}`: to find the previous report of the same client, the one before today's, then read it with `ardareport/get-report`.
  - If the `mose-reports` tools aren't there, say that the report site isn't connected on this computer (`.\Start.ps1 -Skills`, then a new session) and ask for the report as a file. Don't open the page in a browser.
- Markdown or text: read the file directly.
- PDF: extract the text with `pdftotext -layout "<file>.pdf" "<scratchpad>/<name>.txt"` (it comes with Git for Windows and runs in the Bash tool), then read the whole text file. If a table comes out scrambled, also try without `-layout`. Never open a PDF in Edge or Chrome.
- PDF tables often lose their alignment: a value can end up next to the wrong VM or the wrong column. Only use a value if you can tie it to its item with confidence. Otherwise it is "Unclear".
- **Dates:** the reports mix formats. Veeam and VMware tables are often MM/DD/YYYY, while text and maintenance tables are DD/MM/YYYY. Decide per table: a day above 12, or a date that would fall after the report date, tells you which format it is. If you can't tell, mark the date "Unclear".
- **Icon codes:** previous summaries and reports may write icons as HTML codes. Read `&#x1F7E2;` as 🟢, `&#x1F7E0;` as 🟠, `&#x1F534;` as 🔴 and `&#x26AA;` as ⚪. Older ones may have lost their emoji instead (an empty table cell or a double space where an icon was): treat that as missing, never as 🟢.
- **Names:** treat small spelling differences between the two reports (`_SRV03` vs `-SRV03`, "Contoso- SA" vs "Contoso - SA") as the same item. For the client name, use the spelling on the report cover.

### 2. Collect the facts from the data sections
Take values from the **data sections** of both reports (hardware tables, datastore tables, job results, licence lines), not from the executive summary of the previous report. An old summary may have left things out, and today's statuses must come from the same kind of source as the previous ones.

For each area in the template, list the items with their values:
- hardware components per server
- host status and CPU / memory
- each datastore, NAS volume and repository: free space
- each VM volume: free %
- each backup job: result, VMs processed, warnings, errors, and which VM gave the warning
- backup copy: result, VM count, stale objects
- replication results and incidents
- SureBackup: result and last run date
- cloud backup
- each licence or support contract: expiry date and days left
- updates and maintenance plans
- snapshots: VM, date, size
- any system reported offline

### 3. Apply the health rules
Read `references/health-rules.md` and give a status to every item, today and previous, with the same rules. Area status is the worst item status in that area. Work out the trend for each area and for each table row.

### 4. Fill the template
Read `assets/summary-template.md` and fill it in. Keep every heading, its level, its order, every table and every column exactly as they are.
- **Headings:** *Executive Summary* is the only level-2 heading (`##`). Every other heading is level 3 (`###`), *Action Follow-up* included. Headings have no icon, except ⚠️ on *Points of Attention*, written `### &#x26A0;&#xFE0F; Points of Attention`. (Status icons inside tables and bullets stay, written as their HTML codes, e.g. `| &#x1F7E2; |`.)
- *Health Status by Area* keeps the template's order of areas, but **leave out an area that neither today's report nor the previous one covers**. The user doesn't want rows that only say "Not in the report" on both sides. Don't mention such an area anywhere else either (not in *Health History*, not in *Missing or Unclear Data*). An area covered by only one of the two reports keeps its row, with ⚪ on the side that has no data.
- **Always present:** *Executive Summary*, *Actions Performed*, *Health Status by Area*, *Points of Attention*, *Changes Since*, *Action Follow-up*, *Health History*, *Missing or Unclear Data*.
- **Data sections** (*Backup & Recovery*, *Storage & Capacity*, *Host Resources*, *Low Free Space*, *Snapshots*, *Licensing & Support*): leave the whole section out when neither report has data for it. Keep it when either report has data, and write "Not in today's report" where today's values are missing.
- Inside *Backup & Recovery*, the same applies to the **Backup copy / Restore tests / Replication / Cloud backup** lines: drop a line that neither report covers.
- When a report shows there is nothing (e.g. "no snapshots"), that is data: keep the section with "None.".
- Dates as DD/MM/YYYY, percentages without a space ("14%", as in the user's reports), free-space changes in pp (percentage points), sizes with their units as in the report.
- After a Windows path, always put a space or the end of the cell (`C:\ 14%`, not `C:\,` or `C:\|`). In Markdown a backslash before punctuation swallows that character, and before `|` it breaks the table.
- *Actions Performed*: first the actions from the user's message or from an "Actions performed" section, as given. Then the version changes visible between the two reports, each as "{product} upgraded from {old} to {new} (seen in the reports)". Never describe work that neither source shows.
- *Points of Attention* lists every 🔴 item, then every 🟠 item. When two items are the same space (a NAS volume and the Veeam repository on it), write them as one entry.
- *Changes Since* compares today with the previous report. Every line gives "from → to". Keep it readable:
  - **Better / Worse:** every item whose status changed, then items whose free space moved by 5 pp or more and that are under 40% free now or were before. End with a count for the rest: "and 12 other volumes changed by 5 pp or more".
  - **New:** items not in the previous report.
  - **Resolved:** problems in the previous report that are gone today.
  - **Removed / switched off:** items in the previous report that are missing today, and VMs that were on and are now powered off.
- *Action Follow-up*: read `references/action-followup.md` and follow it exactly. It carries the previous follow-up forward, updates each row from today's data and adds new rows. The `<!--LANDSCAPE-->` and `<!--PORTRAIT-->` comments and the `mose-actions` block are for the user's report plugin, so keep them character for character.
- *Health History* shows the area statuses for the last 4 report dates in the history file (after this run is added). With fewer dates, show only the columns that exist. Leave out an area that is ⚪ in every column shown.
- Write short, factual bullets in English unless the user asks for another language.

### 5. Check before replying
- Every 🔴 or 🟠 in today's data appears in *Points of Attention* and has a row in *Action Follow-up*. In particular, check each PSU, disk and backup-job warning.
- Every row of the previous follow-up is still there, except "Completed." rows dropped by the rule.
- Every number in the summary is in one of the reports or in the history file, or is calculated from them (a change in pp, an age in days, days left before an expiry date).
- Previous values come from the previous report or from the history file, never from memory.
- The 8 sections that are always present are there, in the template's order.
- Every area and data section covered by today's or the previous report is there. Nothing in the summary is empty or ⚪ on both sides.
- The summary contains no emoji characters: every icon is an HTML code (`&#x1F7E2;`, `&#x1F7E0;`, `&#x1F534;`, `&#x26AA;`, `&#x26A0;&#xFE0F;` …), and the `mose-actions` block contains neither. Every status cell holds a code, never a blank where an icon should be.

### 6. Store the health
History folder: `$HOME\OneDrive - On IT Belgium\Desktop\Health history\<client-slug>\`, where `$HOME` is the Windows user's folder (`C:\Users\<user name>`), so the same skill works on every computer. The slug is the client name in lowercase with hyphens (e.g. `contoso`, `fabrikam-sa`, `ville-de-exemple`). Reuse an existing folder whose name matches the client, even if it is spelt slightly differently, and create the folder if none exists.

1. **`health-history.csv`**: semicolon-separated, UTF-8, so it opens directly in Excel. Columns:
   ```
   report_date;area;item;metric;value;status;note
   ```
   - `report_date` as YYYY-MM-DD.
   - `area`: exactly one of the 13 area names from the template.
   - For each area, one row with `item` = `(area)`, `metric` = `area_status` and the area status. *Health History* is built from these rows.
   - Then one row per item, e.g. `2026-11-02;VM disk space;SRV-APP01 C:\;free_pct;14;Warning;`. Metrics: `status`, `free_pct`, `free_tb`, `cpu_pct`, `mem_pct`, `result`, `warnings`, `errors`, `days_left`, `expiry`, `age_days`.
   - `status`: OK, Warning, Critical or NoData (words, no emoji, so Excel shows them correctly).
   - No semicolons inside values; use a comma instead.
   - If rows for this `report_date` already exist, replace them (re-run), don't duplicate them.
   - If the file is new and a previous report was given, also write the previous report's rows under its own date, so the history starts with two points.
2. **`<YYYY-MM-DD>_summary.md`**: the finished summary (the content of the Markdown block), with the icons as HTML codes exactly as in the reply.
3. **`action-followup.md`**: the *Action Follow-up* block, saved as `references/action-followup.md` describes.

### 7. Reply
Send the summary in one ````` ````markdown ````` block (four backticks). After it, add one line naming the history folder, how many history rows were added, how many follow-up rows are Red / Orange / Green, and the number of items under *Missing or Unclear Data*. Nothing else.
