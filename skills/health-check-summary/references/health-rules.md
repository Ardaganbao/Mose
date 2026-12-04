# Health rules

Apply these rules to every item, for today's report and the previous one, so the same facts always get the same status. When a client needs different numbers, change them here; don't improvise new thresholds inside a summary.

## Status values

| Symbol | Written in the summary as | Word in the history file | Meaning |
|:-:|---|---|---|
| 🟢 | `&#x1F7E2;` | OK | Healthy, nothing to do |
| 🟠 | `&#x1F7E0;` | Warning | Plan an action or keep an eye on it |
| 🔴 | `&#x1F534;` | Critical | Act now |
| ⚪ | `&#x26AA;` | NoData | Not in the report, or not readable |

The summary never contains the emoji itself, only the code in the second column: the user's WordPress site deletes emoji on save, and the page shows the code as the icon.

- **Area status** = the worst item status in that area.
- **Overall status** = the worst area status, ignoring ⚪: 🟢 Healthy, 🟠 Attention needed, 🔴 Action required.
- ⚪ never counts as OK. Every ⚪ that matters goes under *Missing or Unclear Data*.
- A ⚪ item inside an area that has other data (e.g. one blank line in an iLO table) doesn't change the area status. List the gap under *Missing or Unclear Data*.
- An area that today's report doesn't cover but the previous one did gets ⚪ and "Not in today's report" in *Key facts*, followed by the previous value. Don't guess whether the client simply has no such system.
- An area that neither report covers is left out of the summary (no row, no mention). It is still written to the history file as `NoData`.

## Thresholds

### Hardware (servers: iLO, iDRAC, XClarity)
NAS disks and volumes belong to *Storage*, not here.

- 🔴 a component is Failed, Critical or Degraded; a disk failed or reports predictive failure; RAID degraded or rebuilding
- 🟠 a component reports Warning; power-supply redundancy lost or "N/A" while the server has two PSUs; SMART warning
- 🟢 every component OK

Check every line of every hardware table. A summary line such as "General Health: OK" does not cancel a Warning on one PSU or disk further down.

### Virtualisation (ESXi hosts, vCenter)
- 🔴 host or vCenter Red, disconnected or not responding
- 🟠 host or vCenter Yellow; host unexpectedly in maintenance mode
- 🟢 Green

### Host resources
- 🔴 CPU or memory ≥ 90 %
- 🟠 CPU or memory ≥ 80 %
- 🟢 below 80 %

### Storage (datastores, vSAN / StorMagic, NAS volumes, backup repositories)
- 🔴 free < 10 %; vSAN / StorMagic not synchronised; witness offline; NAS volume degraded or crashed; a NAS disk failing, crashed or with SMART not normal
- 🟠 free 10–20 %; a NAS disk with a warning
- 🟢 free > 20 %
- A NAS disk that is unused, a hot spare or not initialised (e.g. status `not_use`) with SMART normal is not a fault: 🟢, mentioned in *Key facts* ("Drive 11 not in use").
- When the report gives only used and available space, work out free % as available ÷ (used + available).

### VM disk space (each VM volume)
- 🔴 free < 10 %
- 🟠 free 10–20 %
- 🟢 free > 20 %
- The *Low Free Space* table lists every volume under 25 % free, so a drift is visible before it turns orange.
- **Excluded from free-space checks.** These volumes get no status and are left out of *Low Free Space*, *Points of Attention*, *Changes Since* and *Action Follow-up*, because they run near full by design:
  - vCenter Server (VCSA) `/storage/archive`
- A drop of 5 pp or more since the previous report goes under *Worse*, whatever the status.

### Systems not answering
- 🔴 a VM, host or appliance reported offline, unreachable or "no sign of life"
- It counts in *Virtualisation* for a VM or host, and in *Storage* for a NAS or storage appliance.
- A VM that was powered on in the previous report and is powered off today gets no status. It is listed under *Changes Since → Removed / switched off*, because it may be intentional (a lab VM, a decommissioned server).

### Backup jobs
- 🔴 job Failed or Error, or a daily job whose last run is more than 2 days before the report date
- 🟠 job Warning. Name the VM or VMs that caused it.
- 🟢 Success

### Backup copy / off-site
- 🔴 job Failed
- 🟠 job Warning; an object's copy health not OK; last copy of an active VM more than 7 days old
- Objects whose last copy is years old but whose health is OK are listed as "to review (legacy?)", not 🔴.

### Replication
- 🔴 replication job failed; replica corrupted or deleted
- 🟠 replica rebuilding or reseeding, completion not yet confirmed
- 🟢 Success

### Restore tests (SureBackup)
- 🔴 a task Failed
- 🟠 a task Warning; the last successful run is more than 35 days before the report date
- ⚪ no SureBackup result in the report

### Cloud backup (Microsoft 365 / Commvault / other)
- 🔴 job Failed; subscription expired
- 🟠 job Warning; subscription ends within 90 days
- 🟢 Success and subscription valid

### Licensing and support (Veeam, VMware, StorMagic, Windows, hardware support)
- 🔴 expired, or 30 days left or fewer
- 🟠 31–90 days left
- 🟢 more than 90 days left
- A warranty or support contract missing from today's report, whose last known expiry date (from the previous report or the history) is before today's report date: 🟠 "expired as last known, to verify". Don't leave it ⚪, because an expired warranty that nobody sees is the risk.

### Updates and maintenance
- 🟠 updates failed or pending; reboot pending; a maintenance plan (e.g. SQL) failed or did not run
- 🟢 updates and maintenance reported done
- "Reboot needed: yes" together with a reboot date before the report date means the reboot was done: 🟢.

### Snapshots
- 🟠 any snapshot older than 7 days on the report date
- 🟢 no snapshots, or all 7 days old or less

## Trend (today compared with the previous report)

| Trend | When |
|---|---|
| Better | Status improved, or same status with the metric clearly better (≥ 2 pp free space, ≥ 2 % resource use, a warning gone) |
| Worse | Status got worse, or same status with the metric clearly worse |
| Same | No meaningful change |
| New | Item not in the previous report |
| Resolved | A problem in the previous report is gone today |
| — | No previous data |

For free space, more free space is *Better*. For resource use and for warnings or errors, a lower number is *Better*. For licence days, *Worse* only when the status changes (the count always goes down).
