# Module tests

Every module runs once against a real server before a release candidate is tagged, and again after its script changes. A module is validated when its report section and its rows in the [inventory tables](README.md#inventory-tables) came out right.

Write no client name, server name or address here: the repository holds no client data.

✅ validated · 🔁 to test again after a change · ⬜ not tested yet

| Module | Script | Status | Last tested | To check |
|---|---|---|---|---|
| HPE iLO | `iloreport.ps1` | ⬜ | | Health and storage; the server in Physical System. |
| Dell iDRAC | `IDRAC.ps1` | ✅ | 2026-11-04 | Health; the server in Physical System. |
| Lenovo BMC | `BMCreport.ps1` | ⬜ | | Health; the server in Physical System. |
| Synology NAS | `nas2.ps1` | ✅ | 2026-11-04 | Volumes, disks and the DSM version mark; the NAS in Physical System. With a 2-step verification account: the code asked once, then the next reports sign in without it. |
| StorMagic SvSAN | `stormagicHealth.ps1` | ⬜ | | VSA and witness state; the VSAs and the witness in Physical System. |
| VMware vCenter / ESXi | `vmwarereport.ps1` | ⬜ | | Hosts and VMs; the hosts in Physical System, the VMs in Virtual System. Both a vCenter and a standalone ESXi host (no vCenter): the host's self-signed certificate is accepted, VMs are listed under the host, and the memory figures fill in or stay 0 without failing. |
| Microsoft Hyper-V | `hypervreport.ps1` | ✅ | 2026-11-04 | Hosts or cluster nodes and VMs; the hosts in Physical System, the VMs in Virtual System. |
| Veeam (PowerShell module) | `VeeamReport.ps1` | ⬜ | | Jobs, Backup Copy, SureBackup and licence; Veeam in Software. The full build under Veeam version (not the module's 1.0), the latest-version line, and on 13.1 or later the Veeam Updater line: run on the server, over remoting, and through the console of another computer. |
| Veeam (REST API) | `VeeamRestReport.ps1` | 🔁 | 2026-11-04 | Passed: licence, backup jobs, Backup Copy with the restore points counted, repositories; Veeam in Software. To fix: a failover cluster agent job, refused by the API, is not shown ("no session of it was found"); an Azure Blob repository shows -1,024.00 MB for its capacity and free space instead of n/a. To check (added 2026-12-11): the latest-version line and the Veeam Software mark; on 13.1 or later the Veeam Updater line read over remoting, its service, its last activity, and whether its settings file gives the automatic installation switch. |
| Commvault Cloud | `CommvaultCloud report.ps1` | ✅ | 2026-11-04 | The licenses from the Subscriptions CSV (asked once, then reused), SLA and job history; its lines and `Commvault API time:` on screen and in the debug log. |
| Commvault on-premises | `CommvaultCloud report.ps1` | ⬜ | | The same report with a Command Center access token. |
| SQL Server maintenance plans | `sqlmaintenance.ps1` | ⬜ | | Configuring it lists the server's maintenance plans; ticking some (and a number of days) saves the choice in the vault; the report shows only those plans over those days; re-adding the server in `.\Start.ps1 -Configure` re-checks the plans; a server with no plan, and one unreachable (kept with "all plans"). SQL Server in Software. |

## IT audit

`tests\Test-Audit.ps1` tests the audit on one computer, with fake devices and made-up computers, and `tests\Test-AuditDevices.ps1` the device-reading engine with stand-in modules (see [Test the audit](README.md#test-the-audit)): their 233 + 31 checks passed on 2026-11-13. What still needs a real client network:

| Part | Script | Status | Last tested | To check |
|---|---|---|---|---|
| Network | `AuditNetwork.ps1` | ⬜ | | A full scan of a client network; real switches, UPS and printers over SNMP (models, VLANs, LLDP/CDP neighbours, battery); UPnP and WS-Discovery devices (printers, cameras); the other networks offered and scanned behind the firewall; the diagram opened in draw.io. |
| Device details | `AuditDevices.ps1` | ⬜ | | A real iLO, iDRAC, Lenovo BMC, Synology NAS, standalone ESXi, vCenter and Veeam read in depth with their module, from the console and from the window's Devices tab (logins by type and by address, a mix); a Hyper-V host and a SQL Server added by hand; a wrong login or a missing component (PowerCLI, the Veeam module) loses only that device. |
| Speed test | `AuditNetwork.ps1` | ⬜ | | `librespeed-cli` downloaded, checked and run (`-RunSpeedTest` of the tests, or a real audit); not blocked by the antivirus. |
| Active Directory | `AuditAD.ps1` | ⬜ | | A real domain, from a computer in it and from one outside it (`-ADServer`). |
| Servers and computers | `AuditInventory.ps1` | 🔁 | 2026-11-07 | Read this computer over DCOM; its findings checked with made-up computers. To check: servers over WinRM (roles, software, SQL Server, a UPS on USB), computers over DCOM from outside the domain, and a computer refusing the account. |
| Microsoft 365 | `AuditM365.ps1` | ⬜ | | A real tenant with a Global Reader of the client; and with a partner (CSP) account through GDAP: refused with `AADSTS90099` (and the audit saying what to do) before the client's consent, then reading the client's tenant after it. |
| Domains and e-mail | `AuditDomain.ps1` | ✅ | 2026-11-03 | Public domains. |

### The first audit on a real client network

What no test on one computer can show. Tick each item, note what went wrong in the To do list below, and write no client name or address here.

- [ ] Agreed on the scan with the client beforehand; its firewall or intrusion detection said nothing, or what it said is noted.
- [ ] A network of a few hundred devices: how long the scan took, and no device missed that is known to be there.
- [ ] Switches, UPS and printers of several makers over SNMP: their model, serial number, firmware, VLANs, LLDP/CDP neighbours and UPS battery are right (compare with their web page). Note the makers that gave nothing.
- [ ] UPnP and WS-Discovery answered through this computer's firewall: printers and cameras show their maker and model.
- [ ] The other networks offered after the scan are the client's VLANs (not this computer's VPN), and scanning one behind the firewall finds its devices.
- [ ] The speed test ran: not blocked by the antivirus or SmartScreen, through the client's proxy if any, and close to the line's speed when this computer is wired.
- [ ] Servers read over WinRM with a domain administrator: roles, installed software, SQL Server and a UPS on USB are right.
- [ ] Computers read over DCOM from a computer outside the domain; one refusing the account says why.
- [ ] A large domain (hundreds of computers): the inventory ends in reasonable time.
- [ ] Device details: a real iLO, iDRAC, Lenovo BMC, Synology NAS, standalone ESXi, vCenter and Veeam read in depth with their module, from the console (a login asked per device) and from the window's **Devices** tab (logins by type and by address, a mix); a Hyper-V host and a SQL Server added by hand with an address; the module's section appears in the audit, and a wrong login or a missing component (PowerCLI, the Veeam module) loses only that device, not the audit.
- [ ] Active Directory read from outside the domain with `-ADServer` and a domain account.
- [ ] Microsoft 365: the consent the first time in the tenant, then a Global Reader's sign-in; and a partner (CSP) account with the client's tenant given: the refusal before the consent explained, the client's tenant (not the partner's) read after it. The sign-in window opening from the part's own PowerShell, from the console and from the audit window; a sign-in page left open for 3 minutes: only Microsoft 365 lost, the rest of the audit written.
- [ ] The diagram opened in draw.io: readable, and a useful start to draw the real network.
- [ ] The prompts in a console (`.\Start.ps1 -Audit`): the SNMP community typed hidden, the Get-Credential windows, each question clear.
- [ ] The audit window (`.\Start.ps1 -Audit`, the default now, or the Script Manager's **IT audit** button; `-Console` for the terminal): readable on this screen and its scaling, the whole audit run from it, the Devices tab's logins used, Microsoft 365's sign-in window opening from it, and its on-site checklist completed on site (the ticks, skips and notes in the audit handed over).
- [ ] The audit read by a technician: each finding true, its severity fair, nothing important missing.
- [ ] Once on a French or Dutch Windows: the Wi-Fi labels read, and a refused computer says "access denied".

## Update Veeam

`Update-Veeam.ps1` was tested on 2026-12-11 with Veeam's real KB pages (KB2680, KB4696, KB4738) and with Veeam, the download and the installer stood in: the file chosen, the checks, the answer file, the order of the steps and the exit codes (93 checks), the diagnosis of a failed run on the log of a real one, and a download interrupted then resumed from a local web server. `-DisableJobs` was tested on 2026-12-16 with Veeam's job cmdlets stood in (25 checks): the jobs listed with their flags, the file written before anything is disabled, only those jobs enabled again, Veeam still starting, a run stopped halfway, the wait, the question before stopping, a module that does not work. `-RepairPowerShell` was tested the same day with `pwsh.exe`, msiexec and the download stood in (39 checks; the MSI's address checked on GitHub): the crash read, the files missing from `pwsh.deps.json`, what Defender removed, `msiexec /fa`, then the MSI downloaded, its signature, and installed over it, the question. What only a real Veeam server can show:

- [ ] `-AnalyzeOnly` on a 12.3.2 server and on a 13.x server: the build read, the target and the file named are right.
- [ ] A 12.3.2 patch (.exe) installed with `-Silent`: the configuration backup ran first (its result read), the build after it is the new one, the components upgraded.
- [ ] A 13.x ISO upgrade: the ISO mounted, the answer file accepted (no error 102 or 105), the setup's result file read, the ISO dismounted.
- [ ] Veeam jobs running and a pending restart stop a `-Silent` run without `-DisableJobs`; a failed configuration backup too.
- [ ] The running jobs named by the script are the ones the console shows (backup, copy, agent, tape), and the ISO setup no longer answers "Some jobs are still running".
- [ ] `-DisableJobs` on a 13.x server: the jobs listed are those of the console, of every kind (backup, copy, agent, SureBackup, tape...); the enabled ones are disabled and written to `disabled-jobs.json`; a running one ends, or is stopped after `-JobWaitMinutes`; the setup installs; the same jobs are enabled again after it, and a job disabled before stays disabled.
- [ ] `-DisableJobs` run stopped during the installation (window closed): the next run enables the jobs first, and `-Diagnose` names them meanwhile.
- [ ] `-Diagnose` after a failed run: the cause comes first, and the zip file holds the setup's logs.
- [ ] `-RepairPowerShell` on the server whose PowerShell 7 crashes (Newtonsoft.Json.dll): the files missing named, `msiexec /fa` puts them back (or the MSI of the same version is downloaded and installed over it), `pwsh` starts again, and `-AnalyzeOnly` then names the running jobs.
- [ ] A server without Internet: the file given with `-IsoPath`.

## Veeam antivirus exclusions

`Set-VeeamAvExclusions.ps1` was tested on 2026-12-11 against Veeam KB1999 (modified 2026-04-29), with Microsoft Defender, the registry, the services, Veeam's repository list and PowerShell remoting stood in. The 58 checks covered: the list for a 13 backup server, a 12.3 proxy, Enterprise Manager and an unknown version; folders inside others left out; patterns and variables matched; added, refused, not kept, hidden and policy-managed exclusions; other security software; servers named twice or not reachable; the exit codes. The Script Manager's **Silent tools** box was tested with the real window built but not shown. What only real servers can show:

- [ ] `-AnalyzeOnly` on a 13 backup server and on a 12.3 one: the components, the catalog, vPower NFS and PostgreSQL folders, and the repositories read from Veeam (`Get-VBRBackupRepository`: their path and server) are right.
- [ ] The exclusions added to Defender (`Get-MpPreference`), and kept by a Defender with tamper protection; the patterns (`C:\Users\*\AppData\Local\Veeam\Backup`, `...\VeeamForeignSessionContext*\`) shown as added.
- [ ] `-ManagedServers` from the backup server: its Windows proxies and repositories found (`Get-VBRServer -Type Windows`) and set over WinRM, each with its repository folders.
- [ ] A server with ESET, Sophos or SentinelOne: named, and its list file right for that console.

## Commvault antivirus exclusions

`Set-CommvaultAvExclusions.ps1` was tested on 2026-12-15 against Commvault's "Antivirus Exclusions for Windows" (11.44), with Commvault's registry, services and products and Microsoft Defender stood in, and its folders real ones (24 checks): a CommServe and MediaAgent found by its services; its version; the install path above `ContentStore`; an Index Cache and an Updates Cache moved, read from the registry; Job Results inside the install folder not listed twice; a disk library and a deduplication database found on a "volume", not one 5 folders deep nor one under `Windows`; the programs as `ContentStore\Base\*` and the console's Java as process exclusions; a process exclusion one folder above not counted; other security software named; `-AnalyzeOnly`, `-Silent`, the list saved, the exit codes; a computer without Commvault. The registry value names Commvault uses are guessed from their name (`dGALAXYHOME`, `...INDEXCACHE...`, `...JOBRESULT...`): what only real servers can show:

- [ ] `-AnalyzeOnly` on a CommServe: the roles and version right, the install folder (`dGALAXYHOME`), the Updates Cache and the DR backup folder found or said.
- [ ] `-AnalyzeOnly` on a MediaAgent: its Index Cache, its disk libraries (`CV_MAGNETIC`) and deduplication databases (`CV_SIDB`) found, also on a mount point, in a few seconds.
- [ ] The exclusions added to Defender: the process exclusion `...\ContentStore\Base\*` shown in `Get-MpPreference` (`ExclusionProcess`), and backups no slower than before.
- [ ] A client only (File System agent): only the install folders and the programs.

## Windows activation

`Repair-WindowsActivation.ps1` was tested on 2026-12-16 with the licensing service stood in (37 checks): the error codes and channels read (a COM error, a code in a message, a signed or unsigned HRESULT), a KMS client whose KMS host is not found (activation tried, why said, the event explained, exit 1), the key of the firmware installed then activated when it fits the edition, not offered for Home on Pro, a key typed after a failed activation (installed, activated, never shown whole), `-ProductKey` not valid or refused (0xC004F050), `-KmsServer` with a port and `auto`, a disabled `sppsvc` and an ESU add-on, `-AnalyzeOnly`, a KMS host in DNS that does not answer; and `-Phone`: the Installation ID shown grouped, the Confirmation ID typed and deposited (`DepositOfflineConfirmationId`, never computed), a Confirmation ID that is not 48 digits re-asked, `slui.exe 4` offered, `-AnalyzeOnly` and `-Silent` not depositing, already activated, a KMS client key with no Installation ID, a Confirmation ID Windows refuses. Its diagnosis ran on one real computer (Windows 11 Pro, retail key, activated; an OEM key in the firmware; Microsoft 365 apps). What only real computers show:

- [ ] A computer not activated with a KMS client key, in a domain with a KMS host: the host found in DNS, port 1688 tested, the activation works (or its error explained).
- [ ] A computer whose firmware holds an OEM key and that runs a generic key (reinstalled): the firmware's key offered, installed, Windows activated.
- [ ] A MAK typed when asked: not shown, absent from the log in `C:\ProgramData\MOSE\Repair-WindowsActivation`, activated.
- [ ] A Windows 10 with an ESU key: its add-on listed, activated.
- [ ] The error code of a real failed activation read from the licensing service (its CIM error), not only the words of the error.
- [ ] `-Phone` on an offline computer: the Installation ID matches `slmgr /dti` and `slui 4`, the Confirmation ID from Microsoft's line is accepted (`slmgr /atp`), and Windows activates.
## Winget updates

`Update-WingetApps.ps1` was tested on 2026-12-16 with winget's lists stood in (29 checks): English and French headers, a version `< x`, a Microsoft Store app, a name of wide characters (its columns moved), the table of the packages updated only when named and the sentence after it; all of them with `-Silent`, `-Id` by id, name and `*`, `-Exclude`, Enter, numbers and N typed, `-AnalyzeOnly`, without winget (installed with `-Silent`, not with `-AnalyzeOnly`), an older winget without `--disable-interactivity`, the results of winget's exit codes. The list of the real winget 1.30 of one computer was read right (10 updates, names of 60 characters). What only real updates show:

- [ ] `-AnalyzeOnly`, then all of them on a test computer: each one's result right, the transcript in `C:\ProgramData\MOSE\Winget-Updates`.
- [ ] An application running during its update (e.g. Notepad++): said, the others updated, exit code 1.
- [ ] A server without winget, with `-Silent`: winget installed first, then the updates.
- [ ] From the Script Manager: **Update-WingetApps.ps1** downloaded the first time, `-Id` typed in its options window.
- [ ] The first real run (2026-12-16, a server): Teams updated, Chrome refused by winget (its installer changed before winget's catalog: 0x8A150011), Windows Terminal failed on a dependency (Microsoft.UI.Xaml, 0x8A150110). Since: these said in plain words with winget's own line, "restart the application" said. To check again on the next run.

## The tools' logs in Notepad

Each tool opens its log in Notepad when it ends, unless `-Silent` or nobody is at the computer. Tested on 2026-12-16 with Notepad stood in (26 checks): `Clean-WU-Backup.ps1`, `Test-UpgradeReadiness.ps1` and `Repair-Windows.ps1` (stopped at once, not run as administrator: their log written, says why, opened; with `-Silent` not opened), `Update-WingetApps.ps1 -AnalyzeOnly` with the real winget, and the code of the eleven tools read for it.

- [ ] A tool run from the Script Manager without **Silent tools**: Notepad opens with its log when its window closes; with **Silent tools**, it doesn't.

## Script Manager

The tools' options window was tested on 2026-12-15 with the real `Manager.ps1` and the real tools, each window opened off-screen, its fields set and its **Run** button clicked (42 checks): every tool's window opens; the options read from each `param()` and its help; a switch, a yes/no (`-DeepReset` at No gives `-DeepReset:$false`), a number (refused when it is not one), a text with a quote, a list; a credential not settable; **Other**; a list entry's options preset (`Update-Veeam.ps1 -Diagnose`); **Silent tools**; Cancel; a report still run without a window. The options it gave were bound by a copy of each tool's `param()`. The way tools are run was tested on a tool that keeps its own transcript: each `Write-Host` line and each error once in that transcript (they were twice), the same lines in the Script Manager's output as before, and its window in its colors (✓ and é included). What only use shows:

- [ ] The options window on a real screen and its scaling: readable, and it scrolls when a tool has many options.
- [ ] The MOSE icon in the title bar and the taskbar, and **Settings** > Create / update: the shortcut on the desktop of the user signed in (also when the Script Manager runs as another account), with the icon, opening it as administrator (UAC asked), Remove. Tested on 2026-12-16 off-screen (the icon written at 8 sizes and looked at on light and dark, the shortcut made in a test folder: its target, arguments, icon, start folder, the administrator flag set and cleared, one of another folder seen, the signed-in desktop read from the registry, the window with and without `-AutoClean`: 10 checks).
- [ ] `Force-Online-WU.ps1` with **-DeepReset** at No: it updates without resetting the cache (no new `SoftwareDistribution.bak_*` folder).
- [ ] A tool's own log after a run from the Script Manager (`C:\ProgramData\WU-Force-Online\`, `C:\ProgramData\MOSE\Update-Veeam\`): each line once; its window in colors while it runs.
- [ ] On a server whose security software refused `-EncodedCommand` ("Access is denied"): the Script Manager's tools start (they now run from a script file in the temporary folder), and a refusal says "PowerShell could not be started" instead of an error window.
- [ ] **Audit.ps1 -Gui** on a computer without the audit scripts: they are downloaded, then its options window opens, and **Run** opens the audit window.
- [ ] The one-liner with `-DebugLog -AutoClean -Gui`: the Script Manager opens with **Debug log (reports)** ticked, the report started there writes its debug log, and it is left with `Start.ps1` and the report when the Script Manager is closed. Tested on 2026-12-16 (8 checks: the one-liner lets it through, Start.ps1 gives -DebugLog to the Script Manager and still opens an older one without it, the box ticked, a report started with and without it, `-Gui -DryRun` still refused).
- [ ] **Force-WSUS-Client.ps1** on a computer of a WSUS (GPO): its options window has the server, port, HTTPS and target group of the GPO filled in, and the run keeps the computer on it. Tested on 2026-12-15 with the policy stood in (15 checks: filled in and said, HTTPS without a port gives 443, `http://wsus01` gives 80 instead of 8530, a field of the list entry kept, no WSUS server said, `-ProposedOptions` hidden).
- [ ] A new install (the one-liner): no tool downloaded, each tool listed as **Downloaded when started**; its first start downloads it with the files it needs, then opens its window; `.\Start.ps1 -UpdateVeeam` on a computer without `Update-Veeam.ps1` downloads it, then runs it. Tested on 2026-12-15 with GitHub stood in by a copy of the repository (12 checks: a first install without the tools, `-Tool` and a tool's switch, also with `-SkipUpdate`, a tool here kept up to date, a name that is not a tool, a tool GitHub does not give, `-AutoClean`) and in the Script Manager (5 checks: `Start.ps1 -Tool` first, also for a file a tool needs, once only, the status in the list).

Also tested on 2026-12-15 (52 checks with the other options window checks, 14 of the way tools run): the audit as a tool, its options' help from `HelpMessage`, `-DeviceLogin` (DontShow) hidden, `-Skip` typed with commas and its choices in its help; a tool of the `Audit` group not here yet downloaded first with `Start.ps1 -Audit -UpdateOnly`, then started; the tools run from a file, deleted when they end, not an encoded command.

## Clean up after a run, and the one-liner's parameters

`Start.ps1 -AutoClean` was tested on 2026-12-15 in a folder laid out as an install (every file of `updater.config.json`, the settings, a token, caches, results and files that are not MOSE's), with the temporary folder and ProgramData redirected (22 checks): `-Gui` waiting for a script the Script Manager started, then only `Start.ps1`, the results and the other files left; the temporary files of a stopped run and a kept Veeam ISO deleted, the Veeam logs kept; a report written by the run kept; a failing run cleaned too; nothing deleted without `-AutoClean` or in a git clone; `-UpdateOnly` refused. The one-liner's parameters were forwarded to the installed `Start.ps1` (its real `param()`): none (the Script Manager), report options, a `[bool]` `$false`, a credential and a list, and its parameters file deleted. The search of Windows Update searched again after 0x80244010 was tested with a stand-in searcher (8 checks: again until it succeeds, at most 10 times, not for another error or a download). What only a real run shows:

- [ ] The one-liner with `-DebugLog -AutoClean` on a client's server: only the report and its debug log left (`Start.ps1` deleted too), and the one-liner run again later runs the report without asking for the configuration again.
- [ ] `-AutoClean` in a folder whose Script Manager made a desktop shortcut: the shortcut and `MOSE.ico` deleted, a shortcut to another MOSE folder kept. Tested on 2026-12-16 with the desktops redirected (a PowerShell 7 MSI left by `-RepairPowerShell` deleted too, the logs kept).
- [ ] As administrator, a `-AutoClean` run whose window is closed halfway: the task "MOSE AutoClean ..." in the Task Scheduler (at startup, the system), and after a restart the folder cleaned, the task and its script in `C:\ProgramData\MOSE\AutoClean` gone. Tested on 2026-12-16 without administrator, its RunOnce entry really written (16 checks: a crash leaves it planned, its script outside the folder cleans and deletes itself, a run that ends cancels it, `Start.ps1` deleted, a folder with nothing left removed, a run without `-AutoClean` cancels it, one started by the `-AutoClean` session doesn't, nothing in a git clone).
- [ ] The one-liner on the server whose security software refused it ("Access is denied", 2026-12-15): `Start.ps1` now started as a file with `-ParameterFile`, or else in the one-liner's PowerShell (tested with a PowerShell that can't be started: 23 checks with the clean-up ones).
- [ ] `Force-Online-WU.ps1` after a reset on a computer that got 0x80244010: it searches again by itself and finds the updates.
- [ ] A download that gets nothing (a server whose firewall stops the download servers): after 5 minutes, the cause named (a server not reachable, the proxy or a disabled service), and no "No active Delivery Optimization download or upload jobs" lines. Tested on 2026-12-15 on one computer (the servers reached) and with a proxy, a WSUS server and a disabled service stood in (9 checks).

## To do

- Commvault Cloud: how the storage used evolved over one year.
- Commvault Cloud: the other licenses.

## Client vaults

`tests\Test-ClientVaults.ps1` tests `-MultiClientMode` with a stand-in vault: its 41 checks passed on 2026-11-09. What it cannot show, to check once with the real SecretStore on a technician's computer:

- [ ] `.\Start.ps1 -MultiClientMode`: the client vaults listed with their client, the default one first; a new one created, configured with `-Configure`, then its report.
- [ ] The configuration and logins of the new one under `MOSE:<name>:` (`Get-SecretInfo -Vault SecretStore1`), the default one unchanged, and `P` listing only those of the client vault in use.
- [ ] A computer with one client, without `-MultiClientMode`: nothing asked about client vaults, the report as before.
- [ ] The weekly Commvault token renewal with Commvault Cloud tokens in two client vaults: both renewed.
