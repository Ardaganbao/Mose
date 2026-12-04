# Action Follow-up

The *Action Follow-up* is a running list of actions that carries over from one report to the next for the same client. The user's report plugin renders it, so its format must not change.

## Exact format

~~~
<!--LANDSCAPE-->

### Action Follow-up

```mose-actions

| Issue | Solution | Owner | Due date | Status | Comments |
|---|---|---|---|---|---|
| ... | ... | ... | ... | ... | ... |
```

<!--PORTRAIT-->
~~~

- Keep the `<!--LANDSCAPE-->` and `<!--PORTRAIT-->` comments, the level-3 heading `### Action Follow-up` (no emoji), the `mose-actions` fence with an empty line after it, and the six columns in this order with these exact names.
- **Status** is one of the words `Red`, `Orange` or `Green`, with no emoji. The plugin colours them.
- No icons anywhere in the block: no emoji (the site deletes them) and no HTML codes such as `&#x1F7E2;` either (inside a code block they may show as raw text). Write states in words in Comments too ("was Orange, now Green").
- **Due date** is DD/MM/YYYY or empty.
- No `|` inside a cell; use `/` instead.
- One row per issue. Don't merge unrelated issues; group only items that are handled by one action (e.g. "vCenter, Windows and Veeam updates").

## Where the previous follow-up comes from (first match wins)

1. `action-followup.md` in this client's history folder: the follow-up saved by the last run.
2. An *Action Follow-up* / `mose-actions` table in the previous report, or one pasted in the user's message.
3. None: start a new follow-up from today's report.

## Building today's follow-up

**Carry over every previous row, in the same order.** A stable order lets the reader find the same issue in the same place each time. Then update each row from today's data:

- **Issue / Solution:** keep the wording. Change the Issue only when the problem changed in nature, e.g. "Low free space on X" → "X previously low" once it is fixed.
- **Owner / Due date:** keep them as they were. Change them only if the user's message says so.
- **Status:**
  - **Red**: the issue is 🔴 today (critical, expired, offline, failed), or the action is blocked or past its due date.
  - **Orange**: an action is still open and needed (🟠 issue, or a planned action not yet confirmed done).
  - **Green**: done, resolved, or only monitoring is needed (stable or improving, nothing to do now).
  - When today's data doesn't change the situation, keep the previous status.
  - When a monitored value gets worse and crosses a health-rule threshold, raise the status (Green → Orange → Red).
- **Comments:** start with today's fact (value, version, state), then the earlier values when they help, e.g. "14% free (304,874 MiB). Previously reported at 17%, then 15%. Monitoring continues." Say what blocks the action if the report or the user says it. When the action is confirmed done, write "Completed."
- **Rows that were already `Green` with "Completed." in the previous follow-up are dropped.** They have been reported done once. Everything else stays.

**Then add new rows at the end** for today's items that have no row yet:
- every 🔴 or 🟠 item from the health rules (Status `Red` or `Orange`)
- every VM volume under 25 % free that isn't 🟠 or 🔴 (Status `Green`, Solution "Monitor available capacity")
- every action the user says was done today and that fixes a listed issue (update that row to `Green`, "Completed." instead of adding one)

- every licence, support contract or warranty that is 🟠 or 🔴, including one whose last known expiry date has passed (Solution "Verify current coverage and register or renew support as required")

On a first run (no previous follow-up), order the new rows Red, then Orange, then Green. On later runs, append them at the end.

For a new row, **Owner** stays empty unless the report or the user's message names one. Don't guess who owns an action. **Due date** stays empty too, except for licence, support and warranty rows, where it is the expiry date from the report.

## Checks
- Every 🔴 and 🟠 item in today's data has a row, and its Status is `Red` or `Orange`, or `Green` with a Comment explaining why it is under control.
- Every previous row is still present, except "Completed." rows dropped by the rule above.
- Every number in Comments comes from a report, the history file or the previous follow-up.

## Saving
Save the follow-up block exactly as it appears in the summary (from `<!--LANDSCAPE-->` to `<!--PORTRAIT-->`) to `action-followup.md` in the client's history folder, replacing the previous one. Also copy the previous file, if any, to `action-followup_<previous YYYY-MM-DD>.md` first, so nothing is lost.
