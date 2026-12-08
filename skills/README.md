# Claude skills

This folder keeps the Claude skills used with the MOSE reports, one folder per skill. GitHub holds the reference version (the baseline): every computer installs it from here, and a change made on one computer reaches the others through a commit.

| Skill | What it does |
|---|---|
| `health-check-summary` | Writes the executive summary of a recurring client health check (hardware, VMware, storage, Veeam, Commvault, licences...) by comparing today's report with the previous one, with the same structure every time, an Action Follow-up table for the report plugin (`mose-actions`) and a health history per client. Its icons are written as HTML codes (`&#x1F7E2;`), because WordPress deletes emoji when a report is saved. |

A skill is a folder with a `SKILL.md` (its name, when to use it and its instructions) and the files it reads (`assets\`, `references\`). Claude reads the skills of a Windows user from `$HOME\.claude\skills\<skill>\`.

## Install on a computer

On a technician's computer, as the Windows user that uses Claude (Claude Code or the Claude desktop app).

**MOSE is already installed** (`$HOME\Mose` or another folder):

```powershell
cd $HOME\Mose
.\Start.ps1 -Skills
```

If PowerShell answers that no parameter matches `-Skills`, the computer still has a Start.ps1 from before the skills: run `.\Start.ps1 -UpdateOnly` once, then `.\Start.ps1 -Skills`.

**MOSE is not installed yet:** install it with the one-liner of the [main README](../README.md#install-on-a-computer), close the Script Manager it opens, then run the two lines above. While the repository is private, Start.ps1 asks for a GitHub token the first time (see [While the repository is private](../README.md#while-the-repository-is-private)).

`.\Start.ps1 -Skills` downloads `Install-Skills.ps1` and every file listed under `Skills` in `updater.config.json`, then runs `Install-Skills.ps1`, which copies each skill to `$HOME\.claude\skills\<skill>\`:

```
health-check-summary: installed in C:\Users\<user>\.claude\skills\health-check-summary (4 files).
Claude reads the skills when a new session starts.
```

Then it connects Claude Code to the report site, so `health-check-summary` can read a report from its link (`https://gi.grassone.be/?report=<slug>`): the first time, it asks for the WordPress user name and an application password of an Administrator or Editor, checks them on the site and registers the site's MCP server `mose-reports` for this Windows user. How and where the sign-in is kept: [Claude skills](../README.md#claude-skills) in the main README.

**Check it worked:** start a new Claude session and ask it which skills it has, or give it a health check report and ask for the executive summary. The folder `$HOME\.claude\skills\health-check-summary` must contain `SKILL.md`, `assets\summary-template.md`, `references\health-rules.md` and `references\action-followup.md`.

The client computers never get the skills: only `-Skills` downloads them, and the normal runs download them only where `Install-Skills.ps1` is already present.

## Updates

Once installed, every run of `Start.ps1` on that computer (the report, `-Gui`, `-UpdateOnly`...) also checks the skills on GitHub. When it downloads a newer version, it installs it at once:

```
Updated: skills/health-check-summary/SKILL.md
health-check-summary: updated (changed: SKILL.md).
  The previous copy is in C:\Users\<user>\.claude\skills-backup\health-check-summary_2026-12-04_183000
```

`.\Start.ps1 -Skills` does the same on demand, and also puts back a skill that was changed or deleted on the computer.

**Nothing is lost:** before replacing a skill that differs from GitHub's, `Install-Skills.ps1` copies it to `$HOME\.claude\skills-backup\<skill>_<yyyy-MM-dd_HHmmss>\`. The backups are outside the skills folder on purpose: Claude would read a copy left inside it as a second skill with the same name. To go back to a backup, copy its content over `$HOME\.claude\skills\<skill>\`, or collect it (below) if the change should become the baseline.

## Change a skill

Change it where it is easiest: in Claude ("update the health-check-summary skill so that..."), or by editing the files in `$HOME\.claude\skills\<skill>\`. Then, in the developer's clone of the repository, copy it back into `skills\` and commit it:

```powershell
cd "<developer's clone>"
.\Install-Skills.ps1 -Collect                         # every skill of skills\
.\Install-Skills.ps1 -Collect -Name health-check-summary   # or only this one
git diff skills                                       # check the change
git add skills
git commit -m "health-check-summary: <what changed>"
git push
```

The other computers get it on their next run of `Start.ps1`. Until it is pushed, a newer version that `Start.ps1` downloads from GitHub replaces the change on this computer (into a backup, so it is not lost), and `.\Start.ps1 -Skills` puts GitHub's version back: collect and push it soon.

In the developer's clone, `.\Start.ps1 -Skills` installs `skills\` as it is in the clone, uncommitted changes included: git updates a clone, not Start.ps1.

## Add a file or a skill

1. Put the skill in its own folder under `skills\`, with its `SKILL.md`. For a skill made in Claude, `.\Install-Skills.ps1 -Collect -Name <skill>` copies it from `$HOME\.claude\skills\<skill>`.
2. List every file of it under `Skills` in `updater.config.json`, with forward slashes, e.g. `"skills/health-check-summary/references/health-rules.md"`. The other computers download only the files listed there; `Install-Skills.ps1` warns about a file of `skills\` that isn't listed.
3. Add it to the table at the top of this page, then commit and push.

To remove a file, delete it from `skills\` and from `updater.config.json`. `Install-Skills.ps1` removes it from the installed skill on the next install (the backup keeps it).

## Rules for a skill in this repository

- **No client data**, like the rest of the repository: no client name, server or host name, IP address or user name, not even in an example. Use `contoso`, `fabrikam-sa` or `SRV-APP01` instead.
- **No path of one computer**: write `$HOME\...` rather than `C:\Users\<name>\...`, so the skill works for every Windows user.
- **No passwords or tokens.** The pre-commit hook blocks what looks like one.

## Install-Skills.ps1

| Parameter | Default | What it does |
|---|---|---|
| `-Name` | every skill of `skills\` | Only these skills, by folder name, e.g. `-Name health-check-summary`. |
| `-Destination` | `$HOME\.claude\skills` | Where to install them. |
| `-Collect` | | The other way round: copy the installed skills from `-Destination` back into `skills\`, to commit them. |
| `-ReportSite` | | Also connect Claude Code to the report site (`.\Start.ps1 -Skills` passes it): asks for the WordPress sign-in when none is stored, or whether to keep the stored one, registers the `mose-reports` MCP server in `$HOME\.claude.json` and checks the sign-in. |

It runs on Windows PowerShell 5.1 and PowerShell 7, copies only the files that changed, and removes from the installed skill the files that `skills\` no longer has.
