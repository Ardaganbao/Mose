## Executive Summary

**Client:** {client} · **Report date:** {DD/MM/YYYY} · **Compared with:** {DD/MM/YYYY of previous report, or "no previous report provided"}
**Overall status:** {&#x1F7E2; Healthy | &#x1F7E0; Attention needed | &#x1F534; Action required}

{2–4 sentences: the overall state, the most important problem or problems, and what changed since the previous report. Facts only.}

### Actions Performed

- {action, as written in the report or in the request}
- {product} upgraded from {old version} to {new version} (seen in the reports)

### Health Status by Area

| Area | Status | Previous | Trend | Key facts |
|---|:-:|:-:|:-:|---|
| Hardware (servers, iLO / iDRAC) | | | | |
| Virtualisation (hosts, vCenter) | | | | |
| Host resources (CPU / memory) | | | | |
| Storage (datastores, vSAN / StorMagic, NAS) | | | | |
| VM disk space | | | | |
| Backup jobs | | | | |
| Backup copy / off-site | | | | |
| Replication | | | | |
| Restore tests (SureBackup) | | | | |
| Cloud backup (M365 / Commvault) | | | | |
| Licensing and support | | | | |
| Updates and maintenance | | | | |
| Snapshots | | | | |

### &#x26A0;&#xFE0F; Points of Attention

1. {&#x1F534; or &#x1F7E0; item: what, where, value, since when}

### Backup & Recovery

| Job | Result | VMs processed | Warnings | Errors | Previous |
|---|:-:|:-:|:-:|:-:|:-:|
| {job name} | | | | | |

**Backup copy:** {job, result, VM count, duration, unhealthy or stale objects}
**Restore tests (SureBackup):** {job, result, tasks OK / total, last run date}
**Replication:** {jobs, result, incidents}
**Cloud backup:** {product, status, usage, subscription end}

### Storage & Capacity

| Component | Previous | Current | Change | Status |
|---|:-:|:-:|:-:|:-:|
| {datastore / NAS volume / repository} | {free} | {free} | {±pp or ±TB} | |

### Host Resources

| Host | CPU previous | CPU now | Memory previous | Memory now | Status |
|---|:-:|:-:|:-:|:-:|:-:|
| {host} | | | | | |

### Low Free Space (VM disks under 25% free)

| System / disk | Free now | Previous | Change | Status |
|---|:-:|:-:|:-:|:-:|
| {VM C:\} | | | | |

### Snapshots

| VM | Snapshot date | Age (days) | Size |
|---|:-:|:-:|:-:|
| {VM} | | | |

### Licensing & Support

| Product | Edition / version | Expiry | Days left | Previous | Status |
|---|---|:-:|:-:|:-:|:-:|
| {product} | | | | | |

### Changes Since {DD/MM/YYYY of previous report}

**Better**
- {item: from → to}

**Worse**
- {item: from → to}

**New**
- {item not in the previous report}

**Resolved**
- {problem in the previous report that is gone now}

**Removed / switched off**
- {item in the previous report that is missing today, or VM now powered off}

<!--LANDSCAPE-->

### Action Follow-up

```mose-actions

| Issue | Solution | Owner | Due date | Status | Comments |
|---|---|---|---|---|---|
| {issue} | {solution} | {owner or empty} | {DD/MM/YYYY or empty} | {Red / Orange / Green} | {facts: current value, earlier values, what blocks it, "Completed."} |
```

<!--PORTRAIT-->

### Health History

| Area | {date} | {date} | {previous} | {today} |
|---|:-:|:-:|:-:|:-:|
| {area} | | | | |

### Missing or Unclear Data

- {what is missing or could not be read, and where it should have been}
