# MOSE

Monthly infrastructure reports (MOSE), kept up to date from GitHub.

Each computer installs this folder once. Every run downloads only the scripts that changed on GitHub, then builds the report of the client configured on that computer. No more zip files to copy by hand, except on a computer that can't reach GitHub ([below](#a-computer-without-github-access)).

It is built on the [powershellRepo](https://github.com/Ardaganbao/powershellRepo) updater (`Start.ps1`, `Manager.ps1`, `Update-FromGitHub.ps1`).

## No client data in this repository

The scripts are the same for every client. Everything about a client (its name, servers, IP addresses, user names, passwords and API tokens) is entered once on its computer and saved in that Windows user's SecretStore vault, never in a file of this repository.

Keep it that way: never commit a client name, IP address, host name or user name. Reports (`*_Report_*.md`), audits (`*_Audit_*`) and saved passwords or tokens are listed in `.gitignore`.

## Files

| File | What it does |
|---|---|
| `Start.ps1` | Entry point. Updates every file from GitHub, then runs `Report.ps1`. |
| `Configure.ps1` | Asks for the client: its name, the servers of each module, their credentials and the report layout. Saves everything in the vault. |
| `LayoutWindow.ps1` | The report layout in a window (`G` in the client configuration), used by `Configure.ps1`. |
| `Report.ps1` | Runs every configured module and writes `<Client>_Report_<yyyy-MM-dd>.md`, with the client's report layout. Starts `Configure.ps1` when nothing is configured yet. |
| `Manager.ps1` | Script Manager window: configure the client, turn reports on/off and run them, and run the tools with their options. |
| `Update-FromGitHub.ps1` | Manual updater (whole project, or the latest release). |
| `updater.config.json` | Repository, files every computer updates (`Files`), module scripts updated only where the client uses them (`Modules`), audit scripts updated only where audits are run (`Audit`), the Keeper scripts, downloaded only with `-Keeper` or once present (`Keeper`), the [Claude skills](#claude-skills), downloaded only with `-Skills` or once `Install-Skills.ps1` is present (`Skills`), the tools, each with the files it needs, downloaded only where they are used (`ToolFiles`), reports shown in the Script Manager (`Scripts`) and [scripts that only run when started there](#add-a-script-to-the-script-manager) (`Tools`). |
| `Keeper.ps1` | Imports or exports Keeper entries over its API, independent of the report: `.\Start.ps1 -Keeper` asks its questions in the console, `.\Start.ps1 -Keeper -Gui` or **Keeper import/export** in the Script Manager opens a window with the same steps as fields and buttons (connect, export, pick the CSV and the IDs, preview the changes, write them). Export: lists the Keeper Connection Managers used on this computer to pick one, or asks for a new one's address and data source (kept in `keeper.local.json`), then asks for the `Guacamole-Token` of a session signed in in the browser (F12, Network; never saved) and writes its RDP connections with their drive settings (drive redirection, upload and download) to `KCM-RDP-Drive-Report_<yyyy-MM-dd_HHmmss>.csv` and opens it. Import: lists the CSVs laid out like the export next to the scripts, in the folder above and in the current folder, newest first, to pick one by number (or give its path), then writes it to the connections of its `ID` column, all of them or only the IDs given at its question or with `-Id` (`44`, or `40-50,60`). The ID says which connection a row is; every other column is written to it: `Name` renames it, `ParentID` moves it to that folder, the others are its settings (an empty `Name`, `ParentID` or `Hostname` is left as it is). The export writes every setting of the connections: `Name`, `ID`, `ParentID`, `Hostname` and the drive columns first, then the secrets (`password`, `private-key`...) as their vault token (`${KEEPER_SERVER_PASSWORD}`...), or `(stored here, not from the vault)` for a secret stored in Keeper itself, a misconfiguration it also warns about, never the secret itself; then every other parameter under Keeper's own name (`port`, `security`...), then the attributes (`attr:max-connections`...). The import writes the columns named that way too, with Excel's `TRUE` as `true`; a column named otherwise (`Notes`...) or holding a secret is ignored. It shows the changes, then writes all of them, or the first connection only to check it in Keeper, after a backup of the connections in `KCM-RDP-Backup_<yyyy-MM-dd_HHmmss>.json`, and reads each one again to check it. |
| `Install-Skills.ps1` | Installs the [Claude skills](#claude-skills) of `skills\` in this Windows user's Claude folder (`$HOME\.claude\skills`), run by `.\Start.ps1 -Skills`; `-Collect` copies them back from there into `skills\` to commit a change. With `-ReportSite` (which `-Skills` passes), it also [connects Claude Code to the report site](#claude-skills) through MCP, sign-in included. |
| `skills\` | The Claude skills, one folder per skill, e.g. `skills\health-check-summary` (the executive summary of a health check). [How to deploy them](skills/README.md). Not copied to the client computers. |
| `Audit.ps1` | [IT audit](#it-audit) of a client, independent of the report: runs the audit scripts below and writes `<Client>_Audit_<yyyy-MM-dd>.md` and `.json`. |
| `AuditNetwork.ps1`, `AuditAD.ps1`, `AuditInventory.ps1`, `AuditM365.ps1`, `AuditDomain.ps1`, `AuditCommon.ps1` | The parts of the audit: the network and its devices, Active Directory, the Windows servers and computers, Microsoft 365, the public domains and e-mail; and their shared helpers. |
| `AuditDevices.ps1` | Reads a discovered device (iLO, iDRAC, NAS, ESXi...) in depth with the MOSE report module that knows it, in a PowerShell of its own. |
| `AuditWindow.ps1` | The audit window (the default, `.\Start.ps1 -Audit`): the answers in one place (with a Devices tab for the logins), then the audit runs there. |
| `helper.ps1` | SecretStore helpers, the client configuration and the list of modules. |
| `latest-versions.json` | The latest ESXi, StorMagic, DSM, Windows Server and Veeam versions, for the [inventory tables'](#inventory-tables) check marks when they can't be read online. |
| `VeeamReleases.ps1` | What Veeam publishes about its releases (the builds of KB2680, the files and hashes of each release's KB) and the state of Veeam Updater on a Veeam server; used by the report and `Update-Veeam.ps1`. |
| `Update-Veeam.ps1` | [Updates Veeam Backup & Replication](#update-veeam) on a Veeam server: its newest patch or release, downloaded from Veeam and checked, installed silently. |
| `Set-VeeamAvExclusions.ps1` | [Checks the antivirus exclusions Veeam needs](#veeam-antivirus-exclusions) (Veeam KB1999) on a Veeam server and its other Veeam servers, and adds the missing ones to Microsoft Defender. |
| `Set-CommvaultAvExclusions.ps1` | [Checks the antivirus exclusions Commvault needs](#commvault-antivirus-exclusions) on a Commvault server on premises (CommServe, MediaAgent, client), and adds the missing ones to Microsoft Defender. |
| `Repair-WindowsActivation.ps1` | [Windows activation](#windows-activation): the licence of Windows (its channel, status and why it is not activated, the key of the firmware, KMS, ESU, Office), what stops its activation, then its activation. |
| `iloreport.ps1`, `IDRAC.ps1`, `BMCreport.ps1` | Modules: HPE iLO, Dell iDRAC, Lenovo BMC. |
| `nas2.ps1` | Module: Synology NAS. |
| `stormagicHealth.ps1` | Module: StorMagic SvSAN. |
| `vmwarereport.ps1` | Module: VMware vCenter. |
| `hypervreport.ps1` | Module: Microsoft Hyper-V host or failover cluster, over PowerShell remoting. |
| `VeeamReport.ps1` | Module: Veeam Backup & Replication, with the Veeam PowerShell module (on the Veeam server, or there over PowerShell remoting). |
| `VeeamRestReport.ps1` | Module: Veeam Backup & Replication over its REST API; SureBackup through `VeeamReport.ps1`. |
| `CommvaultCloud report.ps1` | Module: Commvault Cloud and on-premises. |
| `sqlmaintenance.ps1` | Module: SQL Server maintenance plans (the runs of the plans chosen in the configuration, over the chosen number of days, from msdb), and the SQL Server version. |
| `Renew-CommvaultToken.ps1` | Weekly renewal of the Commvault Cloud tokens (scheduled task). |
| `tests\Test-ClientVaults.ps1` | [Tests of the client vaults](#several-clients-on-one-computer) (`-MultiClientMode`), with a stand-in vault. Not copied to the client computers. |
| `TESTING.md` | Which modules were tested against a real server, and when. Not copied to the client computers. |
| `tests\Test-Audit.ps1`, `tests\FakeSnmpAgent.ps1`, `tests\Test-AuditDevices.ps1` | [Tests of the IT audit](#test-the-audit) on one computer, with fake devices, and of the device-reading engine with stand-in modules. Not copied to the client computers. |

## Install on a computer

Run this in PowerShell as the Windows user that will run the reports:

```powershell
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12; irm https://raw.githubusercontent.com/Ardaganbao/Mose/main/Start.ps1 | iex
```

It installs to `$HOME\Mose`, downloads every script and opens the Script Manager. To install to another folder:

```powershell
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12; & ([scriptblock]::Create((irm https://raw.githubusercontent.com/Ardaganbao/Mose/main/Start.ps1))) -InstallPath C:\script
```

The first part turns on TLS 1.2, which GitHub requires and Windows PowerShell 5.1 does not always offer on a server: without it, `irm` fails with "Could not create SSL/TLS secure channel". Start.ps1 turns it on itself for everything after.

`irm ... | iex` takes no parameters. The second form does: any parameter of `Start.ps1` after it runs the installed `Start.ps1` with them, as `.\Start.ps1` would, instead of opening the Script Manager. For example, install, run the report with its debug log, then [clean up](#clean-up-after-a-run):

```powershell
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12; & ([scriptblock]::Create((irm https://raw.githubusercontent.com/Ardaganbao/Mose/main/Start.ps1))) -DebugLog -AutoClean
```

When security software refuses the new PowerShell the one-liner starts ("Access is denied"), Start.ps1 runs in the PowerShell of the one-liner instead, its execution policy set for that PowerShell only. Once installed, `cd C:\script; .\Start.ps1 -Gui` (the install folder) runs it without the one-liner.

### Desktop shortcut

The Script Manager has the MOSE icon (a navy square, a white M, a teal line), drawn by `Manager.ps1` into `MOSE.ico` next to the scripts. Its **Settings** button puts a **MOSE Script Manager** shortcut with that icon on a desktop, or removes it: it runs `Start.ps1 -Gui` from the install folder (the scripts updated, then the Script Manager), as administrator unless unticked. The desktop is that of the Windows user signed in at the screen, also when the Script Manager runs under another account (an administrator's, with Run as another user), that account's, or every user's (Public, which needs the Script Manager run as administrator). The window says when the shortcut on that desktop opens MOSE from another folder: **Create / update** points it here. With `-AutoClean` it is not made, as the folder is deleted when MOSE ends.

### Clean up after a run

`-AutoClean`, with any run of `Start.ps1` (the report, `-DryRun`, `-DebugLog`, a tool, `-Audit`, `-Gui`...), cleans the folder when the run ends, also when it failed or was stopped with Ctrl+C. A run that ends without it (a crash, its window closed, a restart of the computer) is cleaned at the next start of Windows: as it starts, `-AutoClean` plans the same clean-up then, a scheduled task at startup (as administrator) or a RunOnce entry at the next sign-in of this Windows user, whose script, outside the folder, deletes itself when done. A run that ends cancels it, and so does a run of `Start.ps1` in that folder without `-AutoClean` (the folder is used again); the scripts the `-AutoClean` run starts (from its Script Manager) don't.

- **Deleted:** what MOSE downloaded or made there to work: every script of `updater.config.json`, `Start.ps1` included, and the file itself, the settings of the computer (`scripts.local.json`, `modules.local.json`, `keeper.local.json`, `installed-version.txt`), the GitHub token (`github-token.xml`), the Commvault vault password and its log, the Subscriptions exports, `audit-cache` and `skills-upload`, `MOSE.ico` and the desktop shortcut the Script Manager made to that folder (on this Windows user's desktop or every user's); what a stopped run left in the temporary folder; and a Veeam ISO or patch, or a PowerShell 7 MSI, kept in `C:\ProgramData\MOSE\Update-Veeam` after a failed installation (a new run downloads it again).
- **Kept:** the reports (`.md`, `.rtf`), the debug logs, the audits, the Keeper exports, the tools' own logs (`C:\ProgramData\WU-Force-Online`, `C:\ProgramData\MOSE\Update-Veeam`), and any file MOSE does not use: only the names above are deleted. A folder with nothing left goes too (not while a PowerShell window is in it).
- **Not touched:** the client's configuration and passwords, which are in this Windows user's vault, not in the folder, and the PowerShell modules installed for the reports. So the one-liner installs MOSE again and runs as before.

With `-Gui`, it waits for the scripts started from the Script Manager to end: `-Gui -AutoClean` opens the Script Manager and cleans when it is closed. `-Gui -DebugLog -AutoClean` opens it with **Debug log (reports)** ticked: the reports started there write their debug log, which stays. `-Gui` only opens the window, so it doesn't go with another run (`-DryRun`, `-Only`, `-Choose`, `-Configure`, a tool): Start.ps1 says so before downloading anything; those are buttons and tools of the Script Manager. It deletes nothing in a git clone, and doesn't go with `-UpdateOnly`. It ends by listing what is left in the folder.

You can also copy `Start.ps1` alone into any folder and run it: the first run there downloads every file.

### While the repository is private

GitHub then needs a token that can read it: a fine-grained token with **Repository access: only `Mose`** and **Permissions: Contents → Read-only**. A first run asks for it when GitHub refuses the files without one, or take it with `-GitHubToken`:

```powershell
.\Start.ps1 -GitHubToken <token> -Gui
```

The token is saved to `github-token.xml`, encrypted so only this Windows user on this computer can read it. When it expires, save a new one with `.\Start.ps1 -SaveToken -UpdateOnly`.

### A computer without GitHub access

Each release (`v1.0.0-rc.15`...) has a zip, `Mose-<version>.zip`, with every script and `installed-version.txt` naming its commit. Unzip it and copy the content of its `Mose` folder over the install folder (e.g. `C:\script`): the configuration, the vault and the reports stay as they are. Then run `.\Start.ps1 -SkipUpdate`, so it doesn't wait for GitHub; without it, the local scripts run after a warning that GitHub can't be reached.

## Configure the client

The first report on a computer asks for the client. To change it later, run `.\Start.ps1 -Configure`, or click **Configure client** in the Script Manager.

1. Enter the client name. It is the report title and file name. It is asked only the first time; `C` in the menu changes it.
2. Pick a module by its number (iLO, iDRAC, NAS, vCenter, Hyper-V, Veeam, Commvault...), then how many servers to add.
3. For each server, enter its IP address or host name and its login. Servers of the same module can share one login.
4. Repeat for every module, `R` to remove a server, `L` for the [report layout](#report-layout) (`G` for the same in a window), then `S` to save.

The vault password is asked first. Logins are saved as `MOSE:<module>:<server>` and the configuration as `MOSE:Config`, in the vault `SecretStore1`.

`I` in the menu holds what the report's [inventory tables](#inventory-tables) cannot read. `A` adds a line; its number changes it (Enter keeps a value, `-` empties it) or removes it.

- `S`, Software: the lines no module reads, e.g. Microsoft Defender, with a version and a purpose.
- `M`, Physical System: a machine by the name the report shows (e.g. `esxi01`) or its serial number, with its warranty end date (`yyyy-MM-dd`) and a note, the service to show (e.g. `NAS store for Veeam backup`), and for a machine no module reads (e.g. the StorMagic witness) its brand, model, Product ID and BIOS.

`P` in the menu lists every login and token in the vault with the servers that use it. Pick one to edit it: the user name and password, or the Commvault tokens and ring or URL (Enter keeps each value). Or remove it: only a login or token no server uses can be removed, and it leaves the vault when you save with `S`.

`V` in the menu changes the vault password: the current one, then the new one twice. It changes at once, not on `S`, and everything in the vault stays. SecretStore has one password per Windows user and computer, so it is the password of that user's every vault there. When the weekly Commvault token renewal is set up (`Renew-CommvaultToken.ps1 -Register`), its copy of the password is saved again with the new one. A forgotten vault password cannot be recovered: `Reset-SecretStore` empties the vault, and the client is configured again.

A computer only downloads the module scripts its client uses. Saving downloads the modules just added, and every run of `Start.ps1` checks them for updates. They are listed in `modules.local.json` (file names only), so `Start.ps1` knows them without opening the vault.

Commvault tokens already in the vault (for example saved by an older report script) are offered for reuse, so a Commvault Cloud token chain keeps going.

### Several clients on one computer

A computer usually has one client. A technician's laptop can keep several, each in a client vault of its own: add `-MultiClientMode` to the report or the configuration.

```powershell
.\Start.ps1 -MultiClientMode              # pick a client vault, then its report
.\Start.ps1 -MultiClientMode -Configure   # pick a client vault, then its configuration
.\Start.ps1 -MultiClientMode -DryRun      # also with -DebugLog, -Only and -Choose
```

After the vault password, it lists the client vaults found, with their client, and `N` for a new empty one, named for example after the client (letters, digits, spaces, `.`, `_` and `-`). A new one is empty until its configuration is saved; its report starts with its configuration. The client vault picked is used for that run only: the next run asks again.

- The client vault without a name, `(default)`, is that of a computer with one client: `MOSE:Config` and `MOSE:<module>:<server>`, as without `-MultiClientMode`. A named one keeps its configuration as `MOSE:<name>:Config` and its logins and tokens as `MOSE:<name>:<module>:<server>`.
- They are all in the vault `SecretStore1`, so they share its password: SecretStore keeps one store per Windows user. `P` in the menu lists only the logins and tokens of the client vault in use.
- The modules of every client vault are downloaded and kept up to date.
- The weekly Commvault token renewal renews the tokens of every client vault.
- The Script Manager uses the default client vault.
- An older `Start.ps1` doesn't know the option (`A parameter cannot be found that matches parameter name 'MultiClientMode'`): update it first with `.\Start.ps1 -UpdateOnly`.

After a change, `powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-ClientVaults.ps1` tests the client vaults in a few seconds: those found, the names refused for a new one, a new one configured (its configuration, login and modules), one with spaces in its name and Commvault Cloud with new tokens, the logins `P` lists in each, the report of the one picked, and `Start.ps1` with and without `-MultiClientMode`. Its vault is a stand-in of SecretManagement and SecretStore, a file of its test folder, first in the module path of every PowerShell it starts: this user's SecretStore is never read or changed, and it stops if a PowerShell it starts would load the real modules. Its module scripts are stand-ins too, so no server is contacted.

### Hyper-V

Enter a Hyper-V host, or a failover cluster name to report every node of the cluster. The report connects over PowerShell remoting (WinRM) as the current Windows user, or as another account when asked. On the hosts, PowerShell remoting must be enabled (`Enable-PSRemoting`), and an IP address or a host outside the domain must be in this computer's TrustedHosts. Hyper-V cannot see the free space inside a VM, so the VM disks show how full each virtual disk file is.

### Veeam and Hyper-V by IP address

PowerShell remoting only connects to an IP address that is in this computer's TrustedHosts, and only with a login given explicitly. With the server's name in the domain, Kerberos needs neither and checks the server's identity, so prefer the name. For an IP address, the configuration asks for the login, and both the configuration and the report offer to add the address to TrustedHosts. Windows asks for administrator rights for that. The report also shows the server's name when DNS knows it. By hand, as administrator: `Set-Item WSMan:\localhost\Client\TrustedHosts -Value '<IP>' -Concatenate -Force`. Add an address only on a network you trust: Windows does not check the identity of a server in TrustedHosts.

### SQL Server maintenance plans

Enter the SQL Server: the cluster or host name, `HOST\INSTANCE` for a named instance, with `,port` if it is not the default one. The configuration then lists the maintenance plans on the server, and you tick the ones to show on the report (numbers like `1,3`, or `A`/Enter for all) and over how many days (16 by default). The choice is saved with the client configuration in the vault, so the report shows only those plans without asking again. The report reads the chosen plans' runs from `msdb` (the Maintenance Plans log of the Management Studio log viewer): one row per plan and day, `Success` when every run of the plan that day succeeded, else one `error` row per failed subplan (`plan - subplan`). A subplan that runs every few hours adds no rows while it succeeds.

To change the plans or the period later, run `.\Start.ps1 -Configure`, pick the SQL Server module and enter the same server: it offers to re-check its maintenance plans. (That is the only place they are re-read; a report run never re-lists them.)

It connects as the Windows account running the report, or with a SQL Server login, or as another Windows account (`DOMAIN\user`, the query then runs in a process of that account). The account needs to read `msdb`, for example through its `db_datareader` role.

### Synology NAS with 2-step verification

When the NAS account has 2-step verification, the report asks for its code (from the authenticator app) once every server ran, then runs that NAS again. The NAS then trusts this computer, as `MOSE report <computer>`, and gives it a device ID, saved with the NAS in the client configuration: the next reports need no code. When the NAS no longer trusts the computer, e.g. after its trusted devices were removed in DSM, the report asks again. A report run without a window, such as a scheduled task, cannot ask: run it once in a window first.

### Veeam over the REST API

**Veeam Backup & Replication (REST API)** reads the same report from Veeam's REST API (Veeam 11 or later, HTTPS port 9419 of the Veeam server), with the repositories' free space too. Except for SureBackup (below), it needs no Veeam console, no PowerShell remoting and no Windows administrator rights on the Veeam server: only port 9419 open from this computer, and a Veeam account with a role (Users and Roles in the Veeam console, e.g. Veeam Backup Viewer), entered as `DOMAIN\user`, or `SERVER\user` for an account of the Veeam server itself, `SERVER` being its computer name (not its IP address).

Veeam 13's REST API gives no SureBackup jobs or runs, and Veeam 13.2's gives the runs but not the result of each VM (the report would show a blank status). In both cases the module reads SureBackup through the Veeam PowerShell module (`VeeamReport.ps1 -SureBackupOnly`), with the same Veeam account, which also gives the virtual lab, the linked jobs and a count of the VMs by result. When that fails, the report keeps what the API gave, writes "No result from the Veeam API" for each VM and says why:

- When the Veeam Backup & Replication Console of the same version is installed on this computer, through it, with no PowerShell remoting. When this computer is the Veeam server itself (configured by its name, full name or one of its addresses), it connects to it as `localhost` and accepts its certificate, which Veeam 13 otherwise refuses with no one to accept it ("The remote certificate was rejected"): the connection does not leave this computer.
- Otherwise on the Veeam server, over PowerShell remoting: `VeeamReport.ps1` is copied to a temporary file there, runs there (in PowerShell 7 when the Veeam module needs it, as Veeam 13's does), and its result comes back; the file is removed after. The Veeam account must then be allowed to use PowerShell remoting on the Veeam server: an administrator of it, or a member of its **Remote Management Users** group. An IP address also needs this computer's TrustedHosts, which the report offers to set ([Veeam and Hyper-V by IP address](#veeam-and-hyper-v-by-ip-address)).

A local account of the Veeam server, even in its Administrators group, is refused over remoting ("Access is denied"): Windows removes the administrator rights of local accounts that connect over the network, except the built-in Administrator. Either use a domain account in the server's Administrators group (better), or set `LocalAccountTokenFilterPolicy` to 1 on the Veeam server, which gives every local administrator account its rights over the network. As administrator on the Veeam server:

```powershell
New-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -Name 'LocalAccountTokenFilterPolicy' -Value 1 -PropertyType DWord -Force
```

To check it from this computer, with the Veeam login of the report: `Enter-PSSession <Veeam server> -Credential SERVER\user`. When that opens a prompt on the Veeam server, the report reads SureBackup too. When neither way works, the SureBackup section says why, e.g. that the Veeam server refused the login.

Agent backup jobs and policies (Veeam Agent computers) get no computer details from the REST API: it refuses them for an agent session (HTTP 500, "ESessionType ... AgentManagement"), and lists no session for some agent jobs. Their job table shows the last session, or the last run and result from the job's state. Their details list the computers in the job's backups, with the newest restore point and the number of restore points of each: the backups of the job, else those named after it that are no other job's, such as a policy's backup of each computer. Under Session log come the session's result message and its log as the Veeam console shows it, with what happened on each computer; of a log longer than 50 lines, only its warnings and errors.

Veeam refuses a whole list when one of its items has a type its API version cannot give (HTTP 500, "Job type WindowsAgentBackupFailoverCluster is not supported in this API version", for a failover cluster agent job in Veeam 13). The report then reads that list in halves, down to the refused item, and leaves it out. A refused job is shown from its sessions of the last 31 days, as an agent job: the backup sessions of a job that is not listed, when there are as many such jobs as refused ones; otherwise a line under Backup jobs names the missing type.

The REST API usually has Veeam's own certificate, which this computer doesn't trust. Give its SHA-1 thumbprint when adding the server, or leave it empty: the first report then shows the certificate's thumbprint and offers to trust it for this server, after you checked it on the Veeam server. When Veeam refuses the login, the report offers to enter another one. With `-DebugLog`, every API answer is written to `<Client>_Debug_<date>_VeeamApi_<server>.log`, to adapt the module to another Veeam version.

### Veeam version and Veeam Updater

Both Veeam modules give the build installed (`13.1.2.57`: from the Veeam programs on the server or the console, which every patch updates, else the Veeam PowerShell module's version). Under it, the report says whether it is the latest build of its major version, from [Veeam's list of builds (KB2680)](https://www.veeam.com/kb2680), read once per report, or `latest-versions.json` without Internet:

```
- Veeam version: 13.1.2.57 (REST API 1.3-rev1)
- :warning: Veeam update available: 13.2.0.193 (2026-12-01, [KB4738](https://www.veeam.com/kb4738))
- :white_check_mark: Veeam Updater: service running, last activity 2026-12-11 08:14
```

A server on the latest build of an older major version is up to date, with the newest release named (`Veeam is up to date: 12.3.2.4934 is the latest build of Veeam 12; newest release: Veeam 13.2.0.193`). [Update-Veeam.ps1](#update-veeam) installs either.

Veeam Updater (Veeam 13.1 and later, on Windows) installs Veeam's updates itself: the mandatory ones on its schedule (by default the nearest Sunday at 14:00), the others when started in the web UI. It has no API, so the report reads it on the Veeam server: its service, its setting for automatic installation when its settings file has one, the last time it wrote its logs (it checks for updates every 12 hours), and the account of the Veeam Backup Service (Veeam Updater does not work under another account than LocalSystem). The VeeamReport module reads it where it runs (on the Veeam server, or there through its PowerShell remoting session); the REST API module over PowerShell remoting with the Veeam login, which must then be an administrator of the server. When that fails, the line says why (`:question: Veeam Updater: not read (...)`). Older versions get no line.

## Run the report

```powershell
cd $HOME\Mose
.\Start.ps1              # update, then run the report
.\Start.ps1 -Configure   # update, then change the client configuration
.\Start.ps1 -DryRun      # update, then preview the report with sample data
.\Start.ps1 -DebugLog    # update, then run the report with a debug log
.\Start.ps1 -Only veeam,sql  # update, then a partial report: only these servers
.\Start.ps1 -Choose      # update, then a partial report of servers picked from a list
.\Start.ps1 -OutRTF      # update, then the report, also as RTF for Word (with -DryRun, -Only... too)
.\Start.ps1 -MultiClientMode  # update, then pick a client vault and run its report (several clients here)
.\Start.ps1 -Keeper      # update, then import or export Keeper entries over its API (not the report)
.\Start.ps1 -Keeper -Gui # the same in a window, also opened by Keeper import/export in the Script Manager
.\Start.ps1 -Skills      # update, then install or update the Claude skills and connect Claude Code to the report site (not the report)
.\Start.ps1 -ForceOnlineWU  # as administrator: update, then switch this computer to Microsoft's updates and install them (not the report)
.\Start.ps1 -ForceWSUSWU -WsusServer wsus01  # as administrator: the same from a WSUS server (asked for without -WsusServer)
.\Start.ps1 -CleanWUBackup  # as administrator: update, then delete the Windows Update backups those two leave
.\Start.ps1 -RepairWindows  # as administrator: update, then repair Windows (DISM, then SFC)
.\Start.ps1 -CleanWinSxS    # as administrator: update, then clean the component store (DISM /ResetBase), after a confirmation
.\Start.ps1 -InstallWinget  # update, then install winget or update it to its latest version (as administrator: for every user)
.\Start.ps1 -UpdateVeeam    # as administrator on a Veeam server: update, then install Veeam's newest patch or release of its version (see Update Veeam)
.\Start.ps1 -UpdateVeeam -DisableJobs  # the same, the Veeam jobs disabled right before the installation and the same ones enabled again after it
.\Start.ps1 -VeeamAvExclusions  # as administrator on a Veeam server: update, then check the antivirus exclusions Veeam needs and add the missing ones to Defender
.\Start.ps1 -CommvaultAvExclusions  # as administrator on a Commvault server: the same for the exclusions Commvault lists
.\Start.ps1 -UpdateApps    # update, then update the applications with winget: all of them, or those picked from the list
.\Start.ps1 -WindowsActivation  # update, then Windows activation and licences: why it is not activated, then its activation (see Windows activation)
.\Start.ps1 -RepairWindows -Silent  # any of the tools above without a question: it checks, then fixes what it can (see Silent runs)
.\Start.ps1 -Audit       # update, then the IT audit of a client in a window (see IT audit)
.\Start.ps1 -Audit -Console  # the same in the terminal instead of the window
.\Start.ps1 -Gui         # update, then open the Script Manager
.\Manager.ps1            # open the Script Manager without updating
.\Start.ps1 -DebugLog -AutoClean  # with any of these: when it ends, delete the scripts, keep Start.ps1, the reports and the logs (see Clean up after a run)
.\Start.ps1 -Tool Update-Veeam.ps1 -UpdateOnly  # download a tool now (each one is downloaded the first time it is used)
.\Start.ps1 -UpdateOnly  # update only
.\Start.ps1 -SkipUpdate  # run without checking GitHub
.\Start.ps1 -Version v1.0.0-rc.1  # update to a tag, branch or commit instead of the latest
```

- **The tools are downloaded the first time they are used**, not by the install: a tool's switch below (`-UpdateVeeam`...) or its first start in the Script Manager (its status says **Downloaded when started** until then) downloads it, with the files it needs, and `Start.ps1` keeps it up to date after that. Without GitHub, `.\Start.ps1 -Tool Update-Veeam.ps1 -UpdateOnly` downloads one beforehand.
- `-ForceOnlineWU` runs `Force-Online-WU.ps1` and `-ForceWSUSWU` runs `Force-WSUS-Client.ps1`: they reset the Windows Update cache and install the updates at once, without a confirmation. The search, the download and the installation show their progress: a bar with the update it is on, and lines in the Script Manager (each update's title, and each 10%). A search that ends with error 0x80244010 (more round trips to the update server than one search allows, usual just after the cache was reset) is searched again by itself, up to 10 times, each going on where the last stopped. When a download gets nothing for 5 minutes, they say why they can find: a Windows Update, BITS or Delivery Optimization service disabled, the WinHTTP proxy Windows Update goes through, or the servers it downloads from not reachable (Microsoft's on ports 80 and 443, or the WSUS server): a firewall that lets the search through can still stop the downloads, which use other servers and HTTP. Add `-DeepReset $false` to keep the cache, e.g. to run again after an error; in the Script Manager, set **-DeepReset** to No in the tool's [options window](#add-a-script-to-the-script-manager). Their other parameters (port, SSL, reboot...) are in that window too, or given to the scripts themselves.
- `-ForceWSUSWU` without `-WsusServer` says the WSUS server the computer is set to (by a GPO or locally: its address and target group) and proposes it (Enter keeps it; `-Silent` takes it). In the Script Manager, `Force-WSUS-Client.ps1`'s options window has it filled in, with its port, HTTPS and target group, and says so: change a field to move the computer to another server. An address without a port (`http://wsus01`) keeps port 80 (443 for HTTPS).
- When the updates need a restart, both ask at the end whether to restart the computer (in 60 seconds). `-ForceReboot` restarts it without asking, `-NoReboot` never restarts it; both go with `-ForceOnlineWU` and `-ForceWSUSWU`.
- On client Windows (Windows 10, 11 and the later ones), both first ask for the **target version of Windows**; Windows Server and the LTSC editions, which get no new version through Windows Update, skip it: they show the version the computer has, the one a GPO keeps it on (e.g. 21H2), and the versions it can go to with Windows' own Windows 11 check (ready, or not ready and why), the newest it can take proposed. The choice replaces the GPO's target version, and when it is newer than the computer's, the new version is installed from Windows Update at the end, with its progress (a bar, and a line at each 10% in the Script Manager: the download in GB, then the installation), also on a WSUS computer (WSUS only offers a new version of Windows that was approved on it). `K` keeps the version and the policy as they are. `-TargetVersion 'Windows 11 25H2'` (or `22H2`, or `keep`) answers without asking. In a domain, the GPO puts its own target back at its next refresh: change it there too. The versions offered are listed at the start of `Test-UpgradeReadiness.ps1` (`$windowsVersions`), which both scripts load: keep it next to them.
- When the newest version is **not ready**, both first say what is missing, why Windows 11 needs it, and the solution for this computer (physical, VMware, Hyper-V or another VM), then offer the fixes they can make, each after a confirmation: prepare a TPM that Windows has not, extend C: into free space of its disk, delete old Windows Update backups to free space, convert a legacy BIOS computer's MBR disk to GPT with Microsoft's MBR2GPT (type `CONVERT`; the firmware must then be switched to UEFI before the computer starts again, so it is neither restarted nor upgraded), and have Windows check the computer again (up to 15 minutes). What needs the hypervisor or the firmware setup (a virtual TPM, Secure Boot, memory, a larger disk) or can't be solved (a processor Microsoft does not support, a Hyper-V generation 1 VM, a hold of Microsoft) is explained with its solution. With `-TargetVersion`, they only say it. `Test-UpgradeReadiness.ps1` alone (as administrator, or in the Script Manager's tools) does the same check and fixes without updating; `-Version 25H2` checks another version.
- Each reset leaves a backup of the cache, `C:\Windows\SoftwareDistribution.bak_<date>_<time>` and `C:\Windows\System32\catroot2.bak_<date>_<time>`. Once Windows Update works again, `-CleanWUBackup` (or `Clean-WU-Backup.ps1` in the Script Manager) lists them with their size and deletes them after a confirmation. `.\Clean-WU-Backup.ps1 -OlderThanDays 7` keeps the recent ones, and `-WhatIf` only lists them.
- `-RepairWindows` (or `Repair-Windows.ps1` in the Script Manager) repairs Windows in 3 steps, each with its progress: DISM checks the component store (CheckHealth, ScanHealth), repairs it when it is damaged (RestoreHealth, from Windows Update), then `sfc /scannow` checks the system files, and the script says from CBS.log which files SFC repaired and which it could not. Nothing is restarted. A WSUS computer, or one without Internet, gets no repair files from Windows Update (0x800f081f): mount an ISO of the same version of Windows and run `.\Repair-Windows.ps1 -Source D:` (its drive, its `install.wim`/`install.esd`, or a Windows folder); a mounted ISO is also offered when Windows Update fails. `-ScanOnly` only checks (ScanHealth, `sfc /verifyonly`).
- `-CleanWinSxS` (or `Clean-WinSxS.ps1` in the Script Manager) shows DISM's analysis of the component store (`C:\Windows\WinSxS`: its real size, what can be cleaned), then after a confirmation runs `DISM /Online /Cleanup-Image /StartComponentCleanup /ResetBase` with its progress, and says the space freed on C:. With `/ResetBase`, the updates installed so far can no longer be uninstalled: `-KeepUninstall` cleans without it (it frees less), `-AnalyzeOnly` only analyzes, `-Force` does not ask, and `-Silent` cleans only when DISM recommends it (see Silent runs).
- `-InstallWinget` (or `Install-Winget.ps1` in the Script Manager) installs winget, the Windows Package Manager, or updates it: it shows the winget of the computer and the latest version on GitHub (microsoft/winget-cli), and when they differ downloads it (about 200 MB, with the packages it needs when they are missing: VCLibs and the Windows App Runtime, about 90 MB more), each file with its progress and checked against its SHA-256, then installs it. As administrator it is installed for every user of the computer (provisioned, new users included) and for this one, otherwise for this Windows user only. Windows 10 1809, Windows Server 2019 and later. `.\Install-Winget.ps1 -Force` installs it again even when it is up to date, e.g. to repair it.
- `-UpdateApps` (or `Update-WingetApps.ps1` in the Script Manager) updates the applications of the computer with winget, one by one and silently: it lists the updates winget offers (name, id, version, new version, source), then updates all of them, or, asked, the numbers typed (`1,3-5`). `-Id` names one or several (`Mozilla.Firefox`, `Microsoft.VisualStudio*`, or a name), `-Exclude` leaves some, `-IncludeUnknown` adds those whose version winget can't tell, `-AnalyzeOnly` only lists them. Each update says its result: updated, a restart needed, the application running (close it and run again), blocked by a policy... and one that fails doesn't stop the others. When an installer fails, it gives the installer's exit code and log, whatever winget's language, and names the application's programs that are running, those of another installation of it too: VS Code installed for every user cannot be updated while the VS Code of one user runs. With `-IncludeUnknown`, an application whose version winget can't tell but whose name shows the new one (`wkhtmltox 0.12.6-1`) is not installed again, unless named with `-Id`. A package winget only updates when named is listed apart and updated with `-Id` (or its number). Without winget, it offers to install it with `Install-Winget.ps1` (`-Silent` does). As administrator for the applications installed for every user; a transcript in `C:\ProgramData\MOSE\Winget-Updates`.
- `-UpdateVeeam` (or `Update-Veeam.ps1` in the Script Manager) updates Veeam Backup & Replication on the Veeam server it runs on: see [Update Veeam](#update-veeam). `-TargetVersion newest` (or a build, `13.2.0.193`) goes with it too, and `-DisableJobs`, which disables the Veeam jobs for the installation and enables the same ones again after it.
- `-VeeamAvExclusions` (or `Set-VeeamAvExclusions.ps1` in the Script Manager) checks the antivirus exclusions Veeam needs on the Veeam server it runs on and adds the missing ones to Microsoft Defender: see [Veeam antivirus exclusions](#veeam-antivirus-exclusions).
- `-CommvaultAvExclusions` (or `Set-CommvaultAvExclusions.ps1` in the Script Manager) does the same on a Commvault server on premises (CommServe, MediaAgent, client), with Commvault's list: see [Commvault antivirus exclusions](#commvault-antivirus-exclusions).
- `-WindowsActivation` (or `Repair-WindowsActivation.ps1` in the Script Manager) says the licence of Windows and why it is not activated, then activates it: see [Windows activation](#windows-activation).
- **Their log.** Each tool writes a log of its run (`C:\ProgramData\MOSE\<tool>`, or `C:\ProgramData\WU-Force-Online` and `C:\ProgramData\WSUS-Force` for the two Windows Update ones) and, run without `-Silent` by someone at the computer, opens it in Notepad when it ends, also when it failed (with why). Not in a remote session or a scheduled task.
- **Silent runs.** Each of these tools takes `-Silent`: it asks nothing, for a run nobody watches (a remote session, a scheduled task, many computers). It checks, then fixes what it can, as answering yes would, except what needs a word typed, and it never restarts the computer unless asked to. With `Start.ps1`: `.\Start.ps1 -RepairWindows -Silent` (with `-ForceOnlineWU`, `-ForceWSUSWU`, `-CleanWUBackup`, `-RepairWindows`, `-CleanWinSxS`, `-InstallWinget`, `-UpdateVeeam`, `-VeeamAvExclusions`, `-CommvaultAvExclusions`, `-UpdateApps` or `-WindowsActivation`). In the Script Manager, tick **Silent tools** before starting a tool: its options window then has `-Silent` ticked (a script without `-Silent` runs as usual, and the window says so). The box is unticked each time the Script Manager opens. Next to it, **Debug log (reports)** makes the reports started there (**Run selected**, **Run all turned on**, a double-click) write their debug log, as `-DebugLog`; `.\Start.ps1 -Gui -DebugLog` opens the Script Manager with it ticked.
  - `Force-Online-WU.ps1` and `Force-WSUS-Client.ps1`: the target version is the one proposed (what Enter takes), unless `-TargetVersion` (`keep` stays on the version the computer has); the fixes asked with [y/N] are made; the computer is not restarted unless `-ForceReboot`. `Force-WSUS-Client.ps1` takes the WSUS server this computer is set to (with its port and HTTPS) unless `-WsusServer`, and stops when there is none. Without `-Silent`, it now proposes that server when `-WsusServer` is not given.
  - `Test-UpgradeReadiness.ps1`: the fixes asked with [y/N] are made (TPM prepared, C: extended into free space of its disk, Windows Update backups older than a day deleted), and Windows checks the computer again when its last check is old or the fixes changed something. The MBR2GPT conversion, asked with `CONVERT`, is only said: the firmware must be switched to UEFI before the next start, so it is never done unwatched.
  - `Clean-WU-Backup.ps1`: deletes the backups, as `-Force` (`-OlderThanDays` still applies).
  - `Repair-WindowsActivation.ps1`: a licensing service disabled is set back, the key of the firmware is installed when it fits this edition, and Windows is activated; no key is asked for.
  - `Repair-Windows.ps1`: when Windows Update gives no repair files and a Windows ISO is mounted, repairs from it.
  - `Clean-WinSxS.ps1`: DISM analyzes the store, which is cleaned only when the analysis recommends it (`Component Store Cleanup Recommended : Yes`, read in the language of Windows); otherwise nothing is done.
  - `Install-Winget.ps1` asks nothing anyway: `-Silent` only keeps its log from opening.
  - `Update-WingetApps.ps1`: updates all of them (or `-Id`), and installs winget first when it is missing.
  - `Update-Veeam.ps1`: installs the newest build of the major version installed (or `-TargetVersion`) when every check passes and the configuration backup succeeded. It stops instead, installing nothing, when Veeam jobs are running, Windows waits for a restart, Enterprise Manager is on the server (for an ISO), or the configuration backup fails; `-Force` goes on despite the first three, `-SkipConfigurationBackup` without the backup. With `-DisableJobs`, running jobs no longer stop it: the jobs are disabled, those still running after `-JobWaitMinutes` are stopped, and the same jobs are enabled again after the installation.
  - `Set-VeeamAvExclusions.ps1` and `Set-CommvaultAvExclusions.ps1`: add the missing exclusions to Microsoft Defender wherever Defender applies the exclusions set on the computer (not when a policy manages them).
- The report asks for the SecretStore vault password.
- From the Script Manager, the report and the configuration open in their own window to ask for it. The output also appears at the bottom of the Script Manager.
- The report is saved next to the scripts as `<Client>_Report_<yyyy-MM-dd>.md` and opened in Notepad.
- `-OutRTF` also writes it as `<Client>_Report_<yyyy-MM-dd>.rtf` and opens it in the program that opens `.rtf` files (Word, LibreOffice, WordPad). `ConvertTo-Rtf.ps1` makes it without Word, so it works on any server: the headings are Word headings (navigation pane, table of contents), the tables keep the website's teal header and zebra rows, the icons become coloured symbols, the `<!--LANDSCAPE-->` / `<!--PORTRAIT-->` comments turn the page, and the graph blocks (`Volbarstacked`, `NasVolume`, `SLA`, `CommVaultJob`) are drawn as bars with the website's colours and limits (used over 75 % yellow, over 85 % red). Other graph blocks show as tables. To convert a report already made, e.g. once its executive summary was added: `.\ConvertTo-Rtf.ps1 .\Client_Report_2026-12-08.md` (`-OutputPath` for another file). Git ignores the `.rtf` like the report. If the conversion fails, the Markdown report is still written and a warning says how to retry.
- Each server's module runs in a PowerShell process of its own, so what one changes for its process (such as accepting any certificate of its server, or the TLS versions) can't affect the others. Up to 4 servers run at once; `.\Report.ps1 -ThrottleLimit 8` runs more, `-ThrottleLimit 1` one after the other. Their messages and warnings appear in the report window with the server's name in front, and each server has its own progress bar. Questions (TrustedHosts, a login) come before the servers start, and the offer of a new login after a refused one once they all ended. The report keeps the layout order.
- `-DryRun` (or **Sample report (dry run)** in the Script Manager, or `P` in the report layout menu) writes `<Client>_Report_<yyyy-MM-dd>_sample.md` with sample data, to check the sections, titles and heading levels in a few seconds. No server, API or saved login is used. Without any server configured, it shows one sample server per module.
- Emoji are written as their HTML codes, uppercase, one per character: the green circle as `&#x1F7E2;`, the warning sign as `&#x26A0;&#xFE0F;`. WordPress's Markdown block breaks on the emoji characters themselves and shows the codes as the icons; the PDF of the page (`htmltoPDF.ps1`) turns them back into its icons. This covers the modules' status pills and anything typed in a section text, but not code blocks or `inline code`, where a code would show as text. Plain symbols such as arrows and dashes stay as they are, and the `:white_check_mark:` shortcodes are left to the Markdown block.
- A partial report runs only some servers: `-Only veeam,sql` takes those whose module, module name or server name contains one of the words: `iLO`, `iDRAC`, `BMC`, `NAS`, `StorMagic`, `VMware`, `HyperV`, `Veeam` (both Veeam modules), `VeeamApi` (the REST API one only), `Commvault` (Cloud and on-premises), `CommvaultCloud`, `CommvaultOnPrem`, `SQL`, or a server name or IP address (`*` and `?` also work; Tab completes the module words), and `-Choose` (or **Report of some servers** in the Script Manager) lists the servers to pick them by number (`2,3` or `2-4`) or by words. It is written to `<Client>_Report_<yyyy-MM-dd>_part-veeam-sql.md` (or `_part.md`), with a line saying which servers it has, so the full report of the day stays as it was. It works with `-DebugLog` and `-DryRun` too.
- When a server fails, the report says `Collection failed: <error>` and the console shows the script and line where it stopped. `-DebugLog` (or **Report with debug log** in the Script Manager) runs the report and writes `<Client>_Debug_<yyyy-MM-dd_HHmmss>.log` next to the scripts: for each server how long it took and its warnings and, when it failed, the error, the statement that failed and the call stack, then a summary. When the report itself stops (not a server), the console shows the script and line, and the log the statement and the call stack too. Add `-SkipUpdate` where GitHub can't be reached. The log contains the client's server names and addresses, so git ignores it like the report.
- If GitHub can't be reached, the local scripts run and a warning is shown. On the first run in a folder there are no local scripts yet, so it stops instead.
- In a git clone of the repository (a folder with `.git`, such as a developer's), `Start.ps1` only downloads the files that are missing, e.g. a module just added to the configuration: git (`git pull`, or Sync in VS Code) updates the others, so changes not yet pushed are never replaced by GitHub's.

## Update Veeam

`Update-Veeam.ps1` (`.\Start.ps1 -UpdateVeeam`, or **Update-Veeam.ps1** in the Script Manager) updates Veeam Backup & Replication on the Veeam backup server it runs on, as an administrator:

1. It reads the build installed and [Veeam's list of builds (KB2680)](https://www.veeam.com/kb2680): the newest build of the same major version is the target (`12.3.2.4854` to `12.3.2.4934`). A new major version (12 to 13) is an upgrade, never chosen by itself: `-TargetVersion newest`, or a build (`-TargetVersion 13.2.0.193`), after reading its release notes (the upgrade path, the supported systems, the license, Enterprise Manager and the other Veeam products to upgrade first).
2. The release's KB (KB4696 for 12.3, KB4738 for 13) names its files and their SHA-256: the patch (`..._patch.exe`) when the server is on the same line (12.3.2.x), else the full ISO (about 20 GB for Veeam 13). Veeam serves them at `https://download2.veeam.com/VBR/v<major>/<file>` without a login.
3. Checks: free space for the download (and on C: for an ISO), Veeam jobs running (named; the setup of an ISO refuses to install then: disable every job in the console, let the running ones end, and enable the same jobs again after, which `-DisableJobs` does, see below; looked at again just before the installation), a restart Windows waits for (Veeam's setup refuses to start then), Enterprise Manager on the same server (to upgrade first, with the ISO's wizard), the account of the Veeam Backup Service (an ISO upgrade may need its password: asked, Enter to skip).
4. After a confirmation, the Configuration Backup job of Veeam runs, so the server's configuration can be restored. Veeam 13's module needs PowerShell 7: each one installed is started once first, and a damaged one is skipped, or named when none works (then its repair is offered, see below). When the backup fails, the script asks whether to go on.
5. The file is downloaded to `C:\ProgramData\MOSE\Update-Veeam` (`-DownloadFolder` for another drive), with its progress and a line at each 10%; an interrupted download resumes where it stopped, in the same run or the next one. Its hash must match the KB's, or it is deleted and nothing is installed.
6. The installation is silent: the patch with `/silent /noreboot /log ... VBR_AUTO_UPGRADE="1"`, the ISO mounted and `Setup\Silent\Veeam.Silent.Install.exe /AnswerFile ... /SkipNetworkLogonErrors` with an upgrade answer file made from the ISO's template (`VbrAnswerFile_upgrade.xml`): it accepts Veeam's license agreements, as the wizard asks, upgrades the backup infrastructure's components once the Veeam Backup Service starts (`VBR_AUTO_UPGRADE=1`), and never restarts the server (`REBOOT_IF_REQUIRED=0`). `-LicenseFile` gives a new license with it. The setup's result file is read: its error code is explained (106: its system check found issues, 105: a password it needs...), and the reason Veeam wrote is shown (`Veeam says: ...`).
7. It reads the build installed after it, deletes the download (`-KeepDownload` keeps it; after a failure it stays, and the next run uses it) and says when the server must restart: it never restarts it.

`-DisableJobs` (`.\Start.ps1 -UpdateVeeam -DisableJobs`, or the **DisableJobs** box of the options window) handles the jobs as Veeam asks. Right before the installation (the backups go on during the configuration backup and the download), it writes the jobs that are enabled to `disabled-jobs.json` in `C:\ProgramData\MOSE\Update-Veeam`, then disables them, each with its own cmdlet (backup, replication, backup copy, agent, SureBackup, plug-in, CDP policy, tape). The running ones may end: it looks every minute for `-JobWaitMinutes` (30 by default, 0 does not wait), then asks before stopping those still running (`-Silent` stops them; N installs nothing and enables the jobs again). After the installation, also when it failed, it enables the same jobs again, and only those: a job that was disabled before stays disabled. Veeam's services may still be starting, so it tries again every 30 seconds for 5 minutes. A run that stopped halfway (the window closed, the server restarted) leaves the file: the next run of the script enables those jobs first, and `-Diagnose` names them. Without `-DisableJobs`, the script offers it when jobs run (not with `-Silent`, `-Force` or `-AnalyzeOnly`). It needs Veeam's PowerShell module (PowerShell 7 for Veeam 13): when the module doesn't work, the script says so and checks the running jobs as without it.

`-AnalyzeOnly` stops after the checks. Without Internet on the server, download the file named by the KB elsewhere and give it with `-IsoPath` (an ISO or a patch .exe): its hash is still checked when the KB can be read. Veeam's silent setup refuses to run as SYSTEM, so a scheduled task must run under an administrator's account. A transcript of each run, the setup logs and the patch's log are in `C:\ProgramData\MOSE\Update-Veeam`. On Veeam 13.1 and later, Veeam Updater also installs updates on its own schedule (see [Veeam version and Veeam Updater](#veeam-version-and-veeam-updater)): this script installs now.

`-Diagnose` says why the last installation failed, and installs or changes nothing (except PowerShell 7 when it does not start and its repair, asked after the diagnosis, is accepted). It shows the setup's result and the errors of its logs, the Veeam services, PowerShell 7, the jobs running, a pending restart and Windows' installer errors and crashes, then what to look at first. It writes them to `Diagnose_<date>.txt` and, with the setup's logs, `Diagnose_<date>.zip` in `C:\ProgramData\MOSE\Update-Veeam` (for Veeam support: the logs name servers and accounts). It runs by itself after an installation that failed, and is **Update-Veeam.ps1 -Diagnose** in the Script Manager.

`-RepairPowerShell` repairs PowerShell 7 when it does not start, as when a file of it is missing (`Could not load file or assembly 'Newtonsoft.Json...'`): Veeam 13's PowerShell module needs it, for the configuration backup and `-DisableJobs`. Windows Installer first puts its files back from the copy of the MSI it keeps (`msiexec /fa`). When that fails, the MSI of the same version is downloaded from GitHub (PowerShell/PowerShell releases), its Microsoft signature is checked (else it is deleted), and it is installed over the damaged one; its logs are in `C:\ProgramData\MOSE\Update-Veeam`. Only that is done, without a question: `.\Update-Veeam.ps1 -RepairPowerShell`, or its box in the options window. Without it, the repair is offered when PowerShell 7 does not work: by `-Diagnose`, after its diagnosis, which names the files missing and what Microsoft Defender removed from its folder, and before an update of Veeam 13 (not with `-Silent` or `-AnalyzeOnly`). Without Internet, put the MSI named (`PowerShell-7.4.13-win-x64.msi`) in `C:\ProgramData\MOSE\Update-Veeam`: it is used. Keep PowerShell 7.4: it is the version Veeam 13 installs and needs.

## Veeam antivirus exclusions

`Set-VeeamAvExclusions.ps1` (`.\Start.ps1 -VeeamAvExclusions`, or **Set-VeeamAvExclusions.ps1** in the Script Manager) checks the antivirus exclusions of [Veeam KB1999](https://www.veeam.com/kb1999) on a Veeam server, as an administrator:

1. The Veeam components installed (Programs and Features) give the list: the backup server's folders, the console's, Enterprise Manager's, and those of each package of a proxy or repository (Installer Service, Backup Transport, Mount Service, vPower NFS, WAN accelerator, tape, Threat Hunter...). The paths that differ between versions (`Backup Transport`, the `veeamflr-*.flat` files) follow the version installed. From the registry: the guest catalog (`CatalogPath`), the vPower NFS folder (`RootFolder`), a log folder moved (`LogDirectory`). The local PostgreSQL of the configuration database. On the backup server, the folders of its Windows backup repositories, read with the Veeam PowerShell module. A folder inside another one of the list is left out, as excluded with it.
2. The antivirus: Microsoft Defender (on, passive or off, its exclusions, a policy `DisableLocalAdminMerge` that ignores the ones set on the computer, or `HideExclusionsFromLocalAdmins` that hides them), and other security software, by its running services (ESET, Sophos, SentinelOne, CrowdStrike, Trend Micro, Bitdefender, Kaspersky...).
3. Each exclusion needed, present in Defender (itself, a folder above it, or a pattern matching it) or missing.
4. After a confirmation, the missing ones are added to Defender (`Add-MpPreference -ExclusionPath`), then read again: an exclusion Defender did not keep (tamper protection for exclusions, from Intune or Defender for Endpoint) is said.

Other security software is set in its own console: the script cannot reach it, and saves the list, with why each one is needed, in `C:\ProgramData\MOSE\Veeam-AvExclusions\<computer>.txt`, with a transcript of each run. When a policy (GPO, Intune) manages Defender's exclusions, the script adds nothing and says to add them there.

- `C:\VeeamFLR`, where Veeam mounts the disks of backups for restores, is left out by default: Defender skips an excluded folder even when Veeam asks it to scan it (SureBackup's malware scan, Scan Backup, secure restore). Veeam advises excluding it when those scans are not used: `-IncludeVeeamFlr`.
- `-ComputerName proxy01,repo01` also checks and sets those servers over PowerShell remoting (WinRM), and from the backup server `-ManagedServers` takes every Windows server of the backup infrastructure; their repositories' folders come from the backup server. `-Credential` for another account.
- `-ExtraPath` adds folders the script cannot know: a repository Veeam does not list here, the cache of a WAN accelerator or a CDP proxy, an instant recovery write cache moved elsewhere (by default it is in `C:\ProgramData\Veeam`, already excluded).
- `-AnalyzeOnly` only checks. Exit code 0 when every exclusion needed is in Defender at the end (or Defender is not used there), 1 when some are missing or a server could not be read.
- Not covered: the guest OS of the machines Veeam backs up (KB1999's application-aware processing folders), SQL Server's own exclusions when it holds the configuration database (said when SQL Server runs on the backup server), and Linux servers.

## Commvault antivirus exclusions

`Set-CommvaultAvExclusions.ps1` (`.\Start.ps1 -CommvaultAvExclusions`, or **Set-CommvaultAvExclusions.ps1** in the Script Manager) checks the antivirus exclusions of Commvault's [Antivirus Exclusions for Windows](https://documentation.commvault.com/v11/software/antivirus_exclusions_for_windows.html) on a Commvault server on premises (CommServe, MediaAgent or client), as an administrator:

1. Commvault here: its roles, from its services (Job Manager or Client Manager: CommServe; Media Mount Manager: MediaAgent; Communications Service: client), its version (Programs and Features), and its install folder (`dGALAXYHOME` in its registry, else `C:\Program Files\Commvault`).
2. The folders Commvault lists: its install path (`...\Commvault`, with `ContentStore` and, by default, the Index Cache, Job Results, Updates Cache and logs in it), `C:\ProgramData\Commvault Systems`, and those its registry names elsewhere (Index Cache, Job Results, Updates Cache, DR backups, the Web Server cache of Content Indexing), the web service's `Temporary ASP.NET Files\dm2websvc`, the VMware VDDK folder of the Virtual Server Agent (`C:\Windows\Temp\vmware-SYSTEM`) and the Outlook add-in, when they are there. On a MediaAgent, the disk libraries (`CV_MAGNETIC`) and deduplication databases (`CV_SIDB`) of its local disks and mount points, up to 4 folders deep. Folders whose files Commvault lists by extension are excluded whole: Defender can't limit an extension to a folder and the folders in it.
3. Commvault's programs, as one process exclusion by their folder: `<install>\ContentStore\Base\*`, and the CommCell Console's Java when it is there. Commvault lists them by name (`cvd.exe`... `setup.exe`, `curl.exe`): in Defender a name excludes any program of that name anywhere, a full path only that one.
4. Microsoft Defender and the other security software, each exclusion present or missing, then after a confirmation the missing ones added (`Add-MpPreference -ExclusionPath` or `-ExclusionProcess`) and read again, as for [Veeam](#veeam-antivirus-exclusions). The list, with why each one is needed, is saved in `C:\ProgramData\MOSE\Commvault-AvExclusions\<computer>.txt`.

- `-ComputerName ma01,client01` checks and sets those servers too, over PowerShell remoting (WinRM), each read where it runs; `-Credential` for another account.
- `-ExtraPath` adds what the script cannot find: a library or deduplication database deeper than 4 folders, a DR backup folder outside the install folder, the Solr or CI index folder of Content Indexing, the replication log folder of ContinuousDataReplicator, the Temp folder of the SharePoint agent's service account.
- `-AnalyzeOnly` only checks; `-Silent` adds without asking. Exit codes as for Veeam.
- Commvault warns that exclusions widen what malware can reach, and that no scheduled or on-demand scan should run during backups. A library on a network path (UNC) is to exclude where an antivirus scans network files (Defender does not, by default).

## Windows activation

`Repair-WindowsActivation.ps1` (`.\Start.ps1 -WindowsActivation`, or **Repair-WindowsActivation.ps1** in the Script Manager) says why Windows is not activated and activates it. The diagnosis works without administrator rights; changing anything needs them.

1. **The licence:** the edition, the channel (retail, OEM, volume KMS client or MAK, AVMA, evaluation), the status (activated, grace period and days left, notification) and the error that stopped the activation, explained (`0xC004F074`: no KMS host reached, `0xC004C008`: the key was used too many times, `0xC004F213`: no key for this hardware...), the last 5 characters of the key. The key the computer's maker stored in the firmware (OEM), its edition, and whether it is the one installed. The add-on licences (ESU) and their status. Office's licences; the grace licence that Microsoft 365 apps install is said as such, as they are activated by the account signed in.
2. **What stops an activation:** the licensing services disabled (Software Protection, Client License Service...), the clock compared with Microsoft's, the WinHTTP proxy, the KMS host (set on the computer, or found in DNS as `_vlmcs._tcp.<domain>`) and its port 1688, Microsoft's activation servers on port 443, and the licensing errors of the last 7 days in Windows' events, explained.
3. **The fixes, each asked first:** a licensing service set back to its normal start; the key of the firmware installed when it fits this edition and is not the one installed (a Home key is not offered on Pro); the activation, online or with the KMS host; when it fails, a key typed, which is not shown and stays out of the logs, then the activation again.

- `-ProductKey XXXXX-...` installs that key (a MAK, a retail key, or [the KMS client key of the edition](https://learn.microsoft.com/windows-server/get-started/kms-client-activation-keys)) and activates it. Given so, it is in the command line of the run: typed when asked, it is not.
- `-KmsServer kms01` (or `kms01:1700`) sets the KMS host, then activates; `-KmsServer auto` clears it, and the KMS host is found in DNS again.
- `-Phone` is phone activation, for a computer that cannot reach Microsoft's servers: it shows the **Installation ID** to read to Microsoft's automated line (`slui.exe 4` gives the number for the country, and the script offers to open it), and takes the **Confirmation ID** the line reads back, then deposits it. Microsoft returns the Confirmation ID: the script never computes it, so it activates only what Microsoft confirms. `-ProductKey` installs the key first; `-AnalyzeOnly` shows the Installation ID only; `-Silent` can't be used, as someone must call Microsoft. The same by hand: `slmgr.vbs /dti` gives the Installation ID, `slmgr.vbs /atp <ConfirmationID>` enters the Confirmation ID.
- `-AnalyzeOnly` only diagnoses. Exit code 0 when Windows is activated at the end, 1 when not.
- An evaluation edition is not activated with a key: the script gives the DISM commands to convert it (`/Get-TargetEditions`, then `/Set-Edition`, which restarts the computer). A digital licence of Windows 10 or 11 lost after a hardware change: Settings > System > Activation > Troubleshoot, signed in with the Microsoft account it is linked to.
## Report layout

The report title is `#`. By default the report has these `##` sections, each with its servers or tables in `###` (`<Module> <server>`):

| Section | Servers and tables |
|---|---|
| Infrastructure detail | The [inventory tables](#inventory-tables): Physical System, Virtual System, Software |
| Hardware | iLO, iDRAC, BMC |
| Operating systems | Windows system, Linux system |
| Virtualization and storage | VMware vCenter, Hyper-V, StorMagic |
| Backup | Synology NAS, Veeam, Commvault |
| Databases | SQL Server maintenance plans |

To change it, press `L` in the client configuration (`.\Start.ps1 -Configure`). The menu shows the heading level of each line:

| Key | What it does |
|---|---|
| `N` | New section, or a subsection inside a section, with the servers and tables you put in it (`2,3,4` or `2-4`). |
| `A` | Attach servers, tables or subsections to a section. |
| `M` | Move a section, a server or a table before another one, or to the end of the report. |
| `T` | Change the title of a server, a table or a section. It shows the current and default titles; Enter keeps the title, `-` goes back to the default (`<Module> <server>`, the table's name). Placeholders: `{Label}`, `{Server}`, `{Site}` (servers), `{Client}`, `{Date}`. |
| `W` | Write the text of a section or subsection, shown under its title before its servers: type it here (a line with only `.` ends it) or edit it in Notepad. Markdown is allowed, with `{Client}` and `{Date}`. A section with text is shown even without servers, e.g. a Summary. |
| `H` | Hide or show a server, a table or a section with all it holds. A section whose servers and tables are all hidden is left out too. A hidden server does not run, so the inventory tables get nothing from it either. |
| `X` | Remove a section, keeping its servers and tables in its place. |
| `R` | Report title. |
| `J` | Edit the layout as JSON in Notepad, for wildcards or sections inside sections. |
| `D` | Back to the default layout. |
| `G` | The same in a window (below). |

### In a window

Press `G` in the client configuration, or in the menu of `L`, to arrange the layout with the mouse. The window shows the report as a tree, with the heading level of each line (`##`, `###`...); a section is in bold, and a line is grey when it is hidden or in a hidden section.

- Uncheck a line to hide it (a section with all it holds), check it to show it again (`H`).
- Drag a line onto a section to put it at its end, onto another line to put it before that one, or below the list to put it at the end of the report. The buttons do the same without dragging: **Up** and **Down** in its section, **Into the section above**, **Out of its section**. Dragging needs a single-threaded window, which Windows PowerShell has and PowerShell 7 may not: the hint above the tree says which applies.
- Select a line to change its title on the right (empty for the default title of a server or table), and the text of a section (`T`, `W`).
- **New section** adds one after the line selected, **New section inside** in the section selected; type its title on the right. **Remove section** keeps its servers and tables in its place (`X`).
- The report title is at the top (`R`). **Default layout** (`D`) and **Preview with sample data** (`P`) work as in the menu.

**OK** keeps the changes, saved with `S` like the rest; **Cancel** leaves the layout as it was. The JSON (`J`) stays in the menu of `L`.

The layout is saved with the client configuration in the vault (`S`), since titles can name servers. A server added later goes into its default section with the default layout, or at the end of the report once the layout is changed.

The JSON (`J`) looks like this:

```json
{
    "Title": "{Client} monthly report {Date}",
    "Sections": [
        { "Title": "Infrastructure detail", "Text": "### Schema\n![schema](https://example.com/schema.png)", "Sections": [
            { "Table": "PhysicalSystem" },
            { "Table": "Software", "Title": "Software and purpose" }
        ] },
        { "Table": "VirtualSystem" },
        { "Title": "Backup", "Sections": [
            { "Module": "Veeam" },
            { "Module": "Commvault*", "Title": "{Label}" }
        ] },
        { "Module": "VMware", "Title": "vCenter {Site}" },
        { "Title": "Hardware", "Sections": [
            { "Module": "iLO", "Server": "192.0.2.10", "Hide": true },
            { "Module": ["iLO", "iDRAC", "BMC"], "Title": "Server {Server}" }
        ] }
    ],
    "Unlisted": "End"
}
```

- `Sections` lists the report sections in order. An entry with `Module` adds one `###` per configured server of that module (a name, a wildcard like `Commvault*`, or a list). `Server` keeps only the matching servers (wildcards allowed).
- An entry with `Table` adds one of the [inventory tables](#inventory-tables): `PhysicalSystem`, `VirtualSystem` or `Software`, with its name as title unless it has a `Title`.
- A server goes under the first entry that matches it, and so does a table. `"Hide": true` leaves the servers or the table it matches out of the report, and on a section, the section with all it holds.
- An entry with `Title` and `Sections` is a section: a heading with its servers one level below. Sections can be nested. `Text` adds Markdown under its heading.
- `Title` placeholders: `{Client}` and `{Date}` everywhere, and for a server `{Label}` (module name), `{Module}`, `{Server}` and `{Site}`.
- `Unlisted`: servers that no entry matches are added at the end (`End`, the default) or left out (`Hide`). A server added later then still shows up. Tables that no entry places (a layout saved before there were tables) go at the start, in a section `Infrastructure detail`.

Each module's own headings are moved one level below its server heading, whatever level the module uses and however deep the server is in subsections. The heading that only repeated the server title is removed (`DropTitle` in `$MoseModules`). Markdown stops at `######`, so a deeper heading becomes a bold line.

### Inventory tables

Three tables made from what the modules read, once every server ran. By default they are in the section `Infrastructure detail`, at the start of the report; in the layout each one is a line of its own, placed, renamed or hidden like a server:

| Table | What it holds |
|---|---|
| Physical System | A row per machine: name, brand, model, serial number, Product ID and BIOS, from the iLO, iDRAC or BMC, the VMware or Hyper-V host and the NAS, merged by serial number or name. A serial number also matches another module's Product ID: Dell's iDRAC gives the board's serial number with the service tag as Product ID, and VMware gives either as the serial number. Below each other, the services it runs with their version: the ESXi or Windows of a host, the StorMagic VSA it runs (from the VMware VMs) with its support end and its witness in the first column (`witness SRV-WITNESS-01`), the NAS's DSM. The witness has a row of its own only when a module reads it or a line entered with `I` names it. Then the warranty end entered with `I`; a line can give the serial number or the service tag. A machine with no name anywhere (an iDRAC that reports no host name, for a server no other module reads) is named by the address of its board. The StorMagic module reads its own VSA's version and support: its mirror partners and witness get the same unless they are StorMagic servers of the report too. |
| Virtual System | The VMs of the VMware vCenters, a table per VM folder (Production, Acceptance...), with their operating system as VMware Tools reports it, else as configured: `Windows 2019`, `Windows 11`, `CentOS 9`. vSphere's own cluster VMs (`vCLS`) are left out. |
| Software | Veeam with its version and its mark (both Veeam modules), the vCenter (`VMware vCenter Server`, its version and build, VMware module), msSQL with the SQL Server version (`2019 CU20 (15.0.4298.1)`) and `(with Always On)` when it is on (SQL Server maintenance plans module), then the lines entered with `I` in the configuration. A line with the name of one read (`Veeam`, `msSQL`) gives its purpose, or a version to show instead. Servers with the same version share a line. |

A version gets :white_check_mark: when it is the latest of its product, :warning: with the latest one when it is not, :question: when the latest is not known (a release no list has, like Windows Server 2012 R2):

| Product | The latest version |
|---|---|
| ESXi | The newest build of the host's release (8.0...) on its newest update line (8.0.3), from [virten.net](https://www.virten.net/repo/esxiReleases.json) when this computer can reach it, else from `latest-versions.json`. A newer patch of an older update line (8.0 Update 2) is not the latest. |
| DSM | The newest DSM of the NAS's model in [Synology's release notes](https://www.synology.com/releaseNote/DSM) when this computer can reach them, or an update DSM's own update check offers, else `latest-versions.json` for its major version. DSM's own "no update" proves nothing: it offers no new major DSM. The NAS section's `NAS version` gets the same mark, without `latest-versions.json`. |
| StorMagic | `latest-versions.json`, or a newer version read on a server of the report. |
| Windows (Hyper-V hosts) | The newest monthly security update of the host's release (update type B, `20348.5773` for Windows Server 2022), from [Microsoft's release information](https://learn.microsoft.com/en-us/windows/release-health/windows-server-release-info) when this computer can reach it, else from `latest-versions.json`. A hotpatched server on the latest hotpatch is up to date too. A newer out-of-band update (OOB) does not make a server out of date: it fixes one issue and is often only in the Microsoft Update Catalog, never offered by Windows Update or WSUS. The mark names it with its KB, e.g. `:white_check_mark: (out-of-band 26100.33828, KB5136489: only for the issue it fixes)`. The optional previews (C, D) are ignored. The version shows the release name and the patch level: `Windows Server 2025 Datacenter 24H2 (26100.4349)`. |
| Veeam (Software table) | The newest build of the server's major version (12, 13) in [Veeam's list of builds, KB2680](https://www.veeam.com/kb2680), when this computer can reach it, else `latest-versions.json`. A new major version is an upgrade to plan, so the latest build of 12 is up to date; the mark names the newer one, e.g. `:white_check_mark: (Veeam 13.2.0.193 is out)`. The Veeam section says the same under its version (see [Veeam version and Veeam Updater](#veeam-version-and-veeam-updater)). |

`latest-versions.json` comes with MOSE (and its updates); `Updated` says when it was written. A warranty or support end gets :white_check_mark: more than 60 days before it, :warning: in the last 60 days, :x: once past.

The text of their section (`W`) goes before them, e.g. a schema of the network. A table with nothing to show is left out: a partial report has only the tables of its servers, without the lines entered by hand for other machines or software.

## IT audit

`Audit.ps1` audits a client from nothing, for example a new client. It is independent of the monthly report: no configuration, no vault. Run it on a computer plugged into the client's network:

```powershell
.\Start.ps1 -Audit                                  # update, then audit in a window (the default): the client and logins are entered there
.\Start.ps1 -Audit -Console                         # the same in the terminal instead of the window
.\Audit.ps1 -Client Contoso -Domain contoso.be      # the same without updating (Audit.ps1 runs in the terminal; -Gui for the window)
.\Audit.ps1 -Client Contoso -Subnet 192.0.2.0/24 -ADServer 192.0.2.10 -Skip Microsoft365
.\Audit.ps1 -Client Contoso -AddSubnet 10.0.20.0/24, 10.0.30.0/24 -Skip SpeedTest
.\Start.ps1 -Audit -AddSubnet 10.0.20.0/24 -Skip SpeedTest   # the audit's options also work after -Audit
```

`.\Start.ps1 -Audit` opens the audit window; add `-Console` to run it in the terminal. The speed test runs unless `-Skip SpeedTest`; there is no option to turn it on. An older `Start.ps1` doesn't know the audit's options (`A parameter cannot be found that matches parameter name 'AddSubnet'`): update it first with `.\Start.ps1 -UpdateOnly`.

Or click **IT audit** in the Script Manager, or start **Audit.ps1 -Gui** in its tools: its options window has the audit's options (client, domains, networks, parts to skip...), with `-Gui` ticked, so the audit window opens. The first `-Audit` (or the first start of that tool, which runs `Start.ps1 -Audit -UpdateOnly` first) downloads the audit scripts; later runs of `Start.ps1` keep them up to date.

### The audit window

`.\Start.ps1 -Audit` opens the audit in a window by default (also `.\Audit.ps1 -Gui`, or **IT audit** in the Script Manager); `.\Start.ps1 -Audit -Console` runs it in the terminal instead. The window is like Keeper's. Every answer is entered first: the client and the folder, the parts to run, the networks (instead of or as well as this computer's, and whether to scan the other networks seen), the SNMP community, the domain controller, a domain account and an administrator account, the Microsoft 365 tenant and the public domains. Its **Devices** tab (second) pre-enters the logins to read iLO, iDRAC, NAS, ESXi... in depth (see below). **Run the audit** then runs `Audit.ps1` in the background with these answers (`-NonInteractive`, `-ScanOtherNetworks`, `-Microsoft365`), so it asks nothing more; its messages go to the window's log, its progress to the status line, and **Stop** stops it. Once it is done, **Open the audit**, **Open the diagram** and **Open the folder**. The audit's options given with `-Gui` fill the window in. Nothing typed in the window is saved; the passwords and the community stay in its memory. Microsoft 365's sign-in window opens during the audit (it may open behind the audit window); when the Graph module is missing, the window offers to install it first.

Its **On-site checklist** tab (third) is the "To complete on site" list of an audit: the one just run, another of the folder, or one found with **Browse...**, so that it can be completed on site over several days. Each item is ticked **Done** or **Skip** (not for this client), with a **Note**. Each change is saved in the audit at once: a done item becomes `- [x]`, a skipped one is struck through with `(skipped)`, and its note goes on a line under it (`  - Note: ...`), so that the audit handed over says what is done. **Hide what is done or skipped** only hides them in the window; the counts say how many are done, skipped and left. Close the audit in Notepad before ticking in the window: saving it in Notepad afterwards would write back the old list.

It writes `<Client>_Audit_<yyyy-MM-dd>.md` next to the scripts (or in `-OutputPath`): the findings first, from High (fix now) to Info, then what each part found, then a checklist of what is left to complete on site (each item says what the audit already read and where). `<Client>_Audit_<yyyy-MM-dd>.json` has everything read, for the client's documentation or to compare with the next audit, and `<Client>_Audit_<yyyy-MM-dd>.drawio` a first network diagram to complete in draw.io (diagrams.net, or the Draw.io Integration of VS Code): the Internet, the routers before it, the firewall, then each network with its devices, and the links the switches told. They describe the client's network, and git ignores them. The audit never reads or writes a password: logins go to the password manager.

| Part | Script | Needs | What it reads |
|---|---|---|---|
| Network | `AuditNetwork.ps1` | Nothing (an SNMP community makes devices tell more) | This computer's IP settings, DHCP and DNS servers, Wi-Fi (connected and in range). The Internet line: public address and provider (with whether its name says fixed or dynamic), the routers on the way to the Internet (a provider's router in front of the firewall, CGNAT), and a speed test. Then every address of its networks (or of `-Subnet`) and of `-AddSubnet`: ping, ARP, 42 common TCP ports, DNS and NetBIOS names, MAC vendor, UPnP and WS-Discovery, SNMP (`public`, then `-SnmpCommunity`), and the title and certificate of web pages. From those, each device's type (firewall, switch, access point, NAS, printer, UPS, camera, IP phone, server management, hypervisor, Windows computer...), and from SNMP and UPnP the models, serial numbers and firmware, a UPS's battery and replacement date, a printer's page count, a switch's VLANs and neighbours (LLDP, CDP), and a router's own networks. |
| Active Directory | `AuditAD.ps1` | Any domain account | The domain and its controllers, functional level, password policy, privileged groups (with nested members), users (last logon, password age, risky flags), computers and the end of support of their Windows, LAPS, group policies, Recycle Bin, Entra Connect. On a computer in the domain, as its user. Otherwise the audit offers the domain controllers the scan found and asks for a domain account (or `-ADServer` and `-ADCredential`). |
| Device details | `AuditDevices.ps1` | A login per device | After the scan, reads each device a MOSE report module knows (iLO, iDRAC, Lenovo BMC/XClarity, Synology NAS, VMware ESXi/vCenter, Veeam; Hyper-V and SQL by hand) in depth with that module, in a PowerShell of its own, and adds its report section. |
| Servers and computers | `AuditInventory.ps1` | An administrator account of the computers | The Windows computers Active Directory used in the last 90 days, and those of the scan it doesn't know, over WinRM, else DCOM: model and serial number, processor, memory, disks (and their health) and free space, Windows, its support and licence (type, activation, last 5 characters of the key), server roles, the last update installed and the last restart, the user logged on, the other members of the Administrators group, antivirus (and Defender's signatures), BitLocker, and the remote access, RMM, backup, database and UPS software in the services. For servers also the software installed (not Microsoft's: the business applications), the SQL Server instances with their end of support, and a UPS on USB. |
| Microsoft 365 | `AuditM365.ps1` | An administrator signs in (Global Reader is enough), or a partner (CSP) account through GDAP | The tenant and its domains, licences (bought, assigned, free), users with their licences, MFA methods, last sign-in and roles, security defaults, Conditional Access, and the devices in Entra ID. |
| Domains and e-mail | `AuditDomain.ps1` | Nothing | For each public domain (`-Domain`, plus those of Active Directory and Microsoft 365): the registrar (RDAP, or WHOIS for `.be` and `.eu`), name servers, mail provider, SPF, DKIM, DMARC, the Microsoft 365 tenant and how its users sign in, and the website's certificate, HTTPS redirect, hosting and WordPress version. |

- Each part also runs alone, e.g. `.\AuditDomain.ps1 -Domain contoso.be` or `.\AuditInventory.ps1 -Computer SRV01, SRV02` shows its Markdown and findings. `-Skip Network,Microsoft365` leaves parts out (also `Inventory`, and `SpeedTest` for the speed test only). `-NonInteractive` asks nothing, skips Microsoft 365 (unless `-Microsoft365`, which signs in without asking), and reads the computers as the Windows user running the audit. `-ScanOtherNetworks` scans the other networks seen after the scan (those of at most 1024 addresses) instead of asking which ones.
- The network scan tries every address and port of the network: agree on it with the client first, since a firewall or intrusion detection may report it. A network of more than 1024 addresses is reduced to the /24 of this computer and of its gateway, unless `-Subnet` or `-AddSubnet` names it; at most a /16 at a time.
- Other networks (a server, camera or guest VLAN behind the firewall): give them with `-AddSubnet`, or answer the question after the scan, which lists the networks seen from here (this computer's routes, DNS and DHCP servers elsewhere, a router's own networks over SNMP, the routers on the way to the Internet): their numbers, `A` for all, or other networks. ARP doesn't cross a router, so a device there is found by ping or a common port, and shows no MAC vendor (SNMP and UPnP tell the maker instead).
- The audit asks for the client's SNMP community (from the password manager, typed hidden), or takes `-SnmpCommunity`. It is tried after `public`, kept in memory only, and never written: the audit says only whether a device answered `public`.
- The speed test is LibreSpeed's open-source `librespeed-cli` (LGPL), downloaded once from its GitHub release into `audit-cache` and checked against its SHA-256 before each run; a changed copy is deleted, not run. It tests for about 30 seconds against the nearest LibreSpeed server and shares no result. From this computer: over Wi-Fi or a 100 Mbit/s port it measures that link. A new version: change the version and both SHA-256 in `$speedTest` of `AuditNetwork.ps1` (the zip's is in the release's `checksums.txt`).
- The servers and computers: the audit asks for an administrator account (Enter for the Windows user running it, when this computer is in the domain), or takes `-AdminCredential`. Only the computers that are on are read; the others are listed as not read, with why. WinRM is used where it answers; TrustedHosts is not changed, so a computer given by its address, or read from a computer outside the domain, is read over DCOM (RPC through its firewall). Nothing is changed on them.
- Device details: after the scan, a device a MOSE report module knows (iLO, iDRAC, Lenovo BMC/XClarity, Synology NAS, VMware ESXi/vCenter, Veeam) is read in depth with that module. In the terminal the audit asks for a login per device; in the window the **Devices** tab pre-enters the logins before the run (a module, an optional address — empty: every device of that type, an address: one device or a server given by hand — a user and a password; a mix is fine), and Hyper-V, SQL and a vCenter by name are added there with an address. Each module runs in a PowerShell of its own, so a missing component (PowerCLI, the Veeam module) or a crash loses only that device. `-Skip Devices` leaves it out. The logins stay in memory only, never written.
- Microsoft 365 is read with the module `Microsoft.Graph.Authentication`, which the audit offers to install, in the tenant the audit asks for (one of its domains, or `-Tenant`; Enter for the tenant of the account signing in). The first time in a tenant, a Global Administrator of the client signs in and consents to the read permissions of Microsoft Graph Command Line Tools (**Consent on behalf of your organization**). A partner (CSP) account reads a client's tenant through GDAP (Global Reader given to a security group of the account), but only after that consent: before it, Entra ID refuses the partner account (`AADSTS90099`, the app "has not been authorized in the tenant"), which cannot consent itself, and the audit says what to do. Without the tenant, a partner account would read the partner's own tenant: the audit shows the tenant it signed in to. In Windows PowerShell, Microsoft's Graph module ends the whole PowerShell when its sign-in page is closed or not completed within about 2 minutes; the audit runs this part in a PowerShell of its own (sharing its console or window log), so that only this part is lost, and says why. The sign-in stays in the audit's PowerShell process and ends with it, so the next client's audit can't use it. Without Entra ID P1, the last sign-in and Conditional Access can't be read, and MFA methods are read user by user (the first 300 enabled users).
- DNS is asked of 1.1.1.1, for the public answers, or of this computer's DNS when port 53 is blocked.
- Windows 11 hides the Wi-Fi networks in range from the audit unless location services are allowed for desktop apps.
- The MAC vendors (Wireshark's list), Microsoft's licence names and the speed test are downloaded once and kept in `audit-cache`, which git ignores.
- When Windows support ends is in `AuditCommon.ps1` (`Get-WindowsSupportEnd`). Add each new Windows 11 version to `$windowsSupportEnds` when Microsoft publishes its dates.

### Test the audit

After a change, run from the repository:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-Audit.ps1              # about 3 minutes
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-Audit.ps1 -RunSpeedTest  # and the speed test
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-Audit.ps1 -SkipGitHub    # offline: no update test
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-AuditDevices.ps1          # the device-reading engine (seconds)
```

`tests\Test-AuditDevices.ps1` checks the device-reading engine (`AuditDevices.ps1`) with stand-in modules: the type-to-module map, which devices are chosen (scanned readable ones and the manual logins), the login picked for each (an address beats a type), the parameters built for each module, and the runner reading a device in a PowerShell of its own (the login arrives intact, a module that fails or ends its process loses only that device). No real device is contacted.

It scans no other device of the network: the SNMP device (an APC UPS with VLANs and an LLDP neighbour), the UPnP description and the WS-Discovery camera are fakes on 127.0.0.1, the scans cover this computer's own address and 127.0.0.1, and the inventory reads this computer. It checks:

- the SNMP encoding against known bytes, what each part reads from the fakes, the device types, the other networks offered, the diagram, the speed test's checked download;
- why a computer was not read, from the errors of English, French, Dutch and German Windows;
- why the Microsoft 365 sign-in failed, from the AADSTS codes of Entra ID; then, in the PowerShell of its own where the audit runs that part, a sign-in refusing a partner account (the tenant asked, the refusal explained) and one ending that PowerShell (the audit still written, saying why). A stand-in of the Graph module, first in the module path of every PowerShell the tests start, keeps any test from signing in to a tenant;
- that `Start.ps1` gives the audit its options, and refuses them without `-Audit`;
- the update from GitHub (`-Branch`, by default the branch of this repository) into a new folder: the files of every computer, then the audit scripts with `-Audit` (it says which files GitHub has in another version, when the last changes are not pushed);
- the **IT audit** button of the Script Manager, its window opened out of sight: the script it starts, in its own window;
- the audit window, opened out of sight and filled in by the test: what it refuses (no client, a wrong network, an account without password), the options it gives a stand-in `Audit.ps1` (the Devices tab's logins among them), its log, status and buttons; its on-site checklist ticked, skipped, noted and hidden, what that writes in the audit, and the audit read back; then the real audit run from it (the network part, of this computer's address), with its 16 on-site items;
- the other networks seen, scanned without a question (`-ScanOtherNetworks`), a /16 named but not scanned;
- the findings of made-up servers and computers (no antivirus, old updates and signatures, a full disk, a failing disk, a laptop without BitLocker, Windows not activated, a user as local administrator, two remote access tools, no backup, SQL Server 2014 and 2017), and those of made-up routes to the Internet (double NAT, CGNAT, no answer);
- then the full audit twice in a PowerShell of its own, in strict mode as `Start.ps1` runs it, answering each question: an unexpected question fails it, and no Microsoft 365 sign-in is ever tried. The second run has a stand-in Active Directory, whose computer the inventory is asked to read.

It ends with the number of checks passed and failed; `-Keep` keeps the audits it wrote. A copy of a script changed for a test (the made-up computers, the routes, the Script Manager) stops the tests if the script no longer has the text it replaces. A real client network is still needed for what fakes can't show: see the checklist of the first real audit in [TESTING.md](TESTING.md).

### Add an audit check

A part of the audit dot-sources `AuditCommon.ps1` and writes Markdown strings for its section (`###` headings; `Audit.ps1` adds the `##` title of the part), findings (`New-AuditFinding -Severity High|Medium|Low|Info -Area <part> -Finding <what is wrong> -Recommendation <what to do>`) and its data (`New-AuditData -Name <part> -Value <object>`, saved in the JSON). To add a check, add a finding where the part has the data. To add a part, call it from `Audit.ps1` (`Invoke-AuditPart`) and add it to `Audit` in `updater.config.json`. A part never reads or writes a password.

Windows PowerShell 5.1 reads the scripts: keep them ASCII, and don't write `Key = if (...) { }` in a multi-line hashtable, which 5.1 cannot parse when another key follows. Write `Key = $(if (...) { })`, or set a variable first when the value can be an empty list or a byte array, which `= if ...` and `$(...)` unroll (an empty list becomes `$null`). `Start.ps1 -Audit` runs the audit in its own strict mode, where a missing property or regex group is an error: each audit script starts with `Set-StrictMode -Off`, so test a new part both alone and from `Start.ps1`.

## Commvault Cloud licenses

Commvault's API gives the licenses from its License Summary report, which is for CommCell administrators. Commvault Cloud runs the CommCell, so it refuses them to every tenant account, even an administrator's (HTTP 403). The report then asks, once every server ran, for the Subscriptions page of Commvault Cloud exported as CSV, and shows it as the license table, with the date it was exported. A copy is kept next to the scripts (`Subscriptions_<secret>.csv`, which git ignores), so the next reports reuse it; the report asks for a new export when the copy is older than 25 days. A subscription ending within 45 days is marked :warning:, an ended one :no_entry:.

## Commvault Cloud token renewal

Commvault Cloud deletes a token chain that is not renewed for 14 days. On a computer with a Commvault Cloud, register the weekly renewal once, from the install folder:

```powershell
.\Renew-CommvaultToken.ps1 -Register
```

It renews every Commvault Cloud token saved in the vault.

## Claude skills

`skills\` keeps the Claude skills used with the reports, so every technician's computer has the same version: `health-check-summary` writes the executive summary of a health check from today's report and the previous one. Install them on a computer, as the Windows user that uses Claude:

```powershell
cd $HOME\Mose
.\Start.ps1 -Skills
```

It downloads `Install-Skills.ps1` and `skills\` the first time, then copies each skill to `$HOME\.claude\skills\<skill>`. From then on, every run of Start.ps1 keeps them up to date and installs a newer version as soon as it downloads one. A skill changed on the computer is not lost: its copy goes to `$HOME\.claude\skills-backup\<skill>_<date>` before it is replaced. Claude reads the skills when a new session starts. The client computers never get them: only `-Skills` downloads them.

`$HOME\.claude\skills` is read by Claude Code and local sessions only. The Claude app's chats and Cowork read the skills of your claude.ai account, so `Install-Skills.ps1` also writes `skills-upload\<skill>.zip` (the skill's folder at the top of the zip, as claude.ai wants it), and `-Skills` opens that folder and https://claude.ai/customize/skills: upload the zip there, or replace the skill already there with the new version. Upload it again after each change of the skill; Claude Code signed in with the same account gets it too. claude.ai refuses a description over 200 characters, so a skill whose description is longer is not packaged and a warning says so.

`-Skills` also connects Claude Code to the report site, so Claude reads a report from its link (`https://gi.grassone.be/?report=<slug>`), which a browser only shows to a signed-in user. The reports are private posts: Claude reads them through the site's WordPress MCP Adapter server (`https://gi.grassone.be/?rest_route=/mcp/mcp-adapter-default-server`; the site has plain permalinks, so not `/wp-json/...`) with the abilities of the mose-wordpress plugin, `ardareport/list-reports` and `ardareport/get-report`. The first time, `-Skills` asks for the WordPress user name and an application password of a user who may read the private reports (Administrator or Editor). Create the password in WordPress under **Users → Profile → Application Passwords**, one per computer, so it can be revoked on its own. Then:

- The sign-in goes to `$HOME\.claude\mose-reports\wordpress-login.xml`, encrypted with DPAPI for this Windows user on this computer, like `github-token.xml`. It is never written in clear: not in Claude's config, not in the repository. Another Windows user, or a copy of the file on another computer, can't read it; a program running as you can, as with any password saved for you.
- The server `mose-reports` is added to `mcpServers` in `$HOME\.claude.json` (user scope: every Claude Code session of this Windows user, the desktop app's Code tab included). Claude Code gets its `Authorization` header by running `$HOME\.claude\mose-reports\headers.ps1` (the entry's `headersHelper`), which reads the encrypted sign-in. Only that entry of the file changes, and a copy of the file goes to `$HOME\.claude\mose-reports\claude.json.backup-<date>` first (the last five are kept).
- The sign-in is checked on the site, as Claude will use it: an MCP `initialize`, then one `ardareport/list-reports`. When both work, it shows `Sign-in checked: HTTP 200, MCP server <its name and version>; it reads the reports (ardareport/list-reports answered).`; otherwise a warning says what failed. Start a new Claude session afterwards: it lists `mose-reports` among its MCP servers.

Run `-Skills` again to change the password: it asks whether to keep the stored sign-in (Enter keeps it, `n` asks for a new one) and updates the entry instead of adding a second one. A sign-in that WordPress refuses (wrong user name or password) is asked again and not saved. If the check answers `HTTP 401 rest_forbidden` or `rest_not_logged_in` although the password is right, the web server drops the `Authorization` header before WordPress sees it (with plain permalinks, WordPress writes no block in `.htaccess` that passes it on): add `SetEnvIf Authorization "(.*)" HTTP_AUTHORIZATION=$1` at the top of the site's `.htaccess`, then run `-Skills` again.

To change a skill, change it in Claude (or in `$HOME\.claude\skills`), then in the developer's clone copy it back and commit it:

```powershell
.\Install-Skills.ps1 -Collect
git add skills
git commit -m "health-check-summary: <what changed>"
git push
```

A new file in a skill, or a new skill, must also be added to `Skills` in `updater.config.json`; `Install-Skills.ps1` warns about a file that isn't listed. Like the rest of the repository, a skill holds no client data: no client, server or user names in its examples. Details in [skills/README.md](skills/README.md).

## Add a script to the Script Manager

Put the script next to `Start.ps1`, then add its name to `updater.config.json`: a report in `Files` (so every computer downloads it), a tool in `ToolFiles` with the files it needs (`"Update-Veeam.ps1": ["VeeamReleases.ps1"]`), so that it is only downloaded where it is used; and in one of these:

- `Tools`: it only runs when started in the Script Manager, from its options window. It can't be checked, so neither `.\Start.ps1` nor **Run all turned on** runs it. For scripts that change the computer, such as `Force-Online-WU.ps1`.
- `Scripts`: `.\Start.ps1` also runs it, on every computer where it was not unchecked.

A report runs without parameters, in a window of its own that asks for its mandatory ones. A tool (double-click, or **Run selected**) first opens its **options window**, read from the script without running it: what the tool does (the `.SYNOPSIS` of its help), then each parameter of its `param()` with its `.PARAMETER` help (or its `[Parameter(HelpMessage = ...)]`; a `[Parameter(DontShow)]` one, set by another script, is not shown). A switch is a tick box, a `[bool]` is Not given, Yes or No (e.g. **-DeepReset** at No keeps the Windows Update cache), a `[ValidateSet()]` is a list, and a text or a number is a field (an array takes several, separated by commas, its `[ValidateSet()]` values in its help). **Other** takes anything typed as in PowerShell (`-WhatIf`), and a credential can't be set there. The command it will run is shown at the bottom, and only **Run on this computer** starts it (Esc cancels). So a new tool needs no entry for its options: its `param()` and its help are enough, and **Silent tools** ticks its `-Silent`. A tool that can propose values from the computer it runs on has a hidden `[Parameter(DontShow)] [switch]$ProposedOptions`: run with it, it only returns `Options` (values by parameter name) and a `Note`, and changes nothing; the window fills the fields its list entry left empty with them (`Force-WSUS-Client.ps1`: the WSUS server the computer is set to). A tool can still be listed with options after its name, e.g. `"Update-Veeam.ps1 -Diagnose"` in `Tools` (not in `Files`): the Script Manager shows it as a tool of its own, whose window opens with them set. A tool of the `Audit` or `Keeper` scripts, which a computer only downloads where they are used, is downloaded first (`Start.ps1 -Audit -UpdateOnly`), then its window opens. The tool runs in a window of its own, from a script file in the temporary folder (not an encoded command, which security software often refuses); its output also appears at the bottom of the Script Manager, and a tool that keeps its own log gets each line in it once. A script that needs administrator rights needs the Script Manager started from a PowerShell run as administrator.

## Add a module

1. Add the script to `Modules` in `updater.config.json`.
2. Add it to `$MoseModules` in `helper.ps1`, with `DropTitle = $true` if its Markdown starts with a heading that only names the module or server, and `Uses` for the other scripts it runs.
3. In `Configure.ps1` (`Read-Target`), ask for anything it needs besides the server and login.
4. In `helper.ps1` (`Invoke-MoseModule`), call it with those values. It runs in a process of its own and returns its Markdown as strings.
5. For the [inventory tables](#inventory-tables), it can also return objects with a `MoseInventory` property: `Machine` (Name, Brand, Model, Serial, ProductId, Bios, Source), `Service` (Machine or MachineSerial, Name, Version, and Product for the version check), `VM` (Name, Folder, Os, Host) or `Software` (Name, Version, Purpose). See `vmwarereport.ps1`.
6. In `Report.ps1`, give it sample Markdown for `-DryRun` (`Get-SampleMarkdown`, and `Get-SampleInventory` for its objects), and add its word to the `-Only` completion in `Report.ps1` and `Start.ps1`.

Commit and push to `main`: every computer picks up the change on its next run. Keep the flat folder layout: `Report.ps1` finds the modules next to it.

## Move a computer from an older version

Older versions had one report script per client, with its servers inside.

1. Run `.\Start.ps1 -Configure` and enter the client's servers. Reuse the Commvault tokens when asked.
2. Run the report once and compare it with the last one.
3. Delete the old client script (`mose_<Client>.ps1`) from the folder. It is no longer updated or run.

## Passwords and secrets

Never put passwords or tokens in a script. A pre-commit hook blocks commits that look like they contain a secret. Enable it once in every clone:

```powershell
git config core.hooksPath .githooks
```

## Notes

- `.gitattributes` keeps files byte-identical to GitHub, so the updater's hash check matches. Don't change it.
- If scripts are blocked from running: `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned`.
