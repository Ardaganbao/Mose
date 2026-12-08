param ($server, $user, $pass, $Client , $Site)
# Save current directory
$SaveCurrentDir = (get-location).Path

$file = "$(Get-Date -format 'yyyy-MM-dd'   )_$($Client )_$($Site  )"
$rvtoolfile = "$file"
$root = "C:\Temp"


$bstr = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($pass)
$pass = [System.Runtime.InteropServices.Marshal]::PtrToStringAuto($bstr)
 
# PowerCLI, by its module with all the commands used here: an install that stopped halfway leaves others.
if (-not (Get-Module -ListAvailable -Name VMware.VimAutomation.Core)) {
  Write-Host "Installing VMware PowerCLI on this computer, which takes a few minutes..."
  [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 
  Install-Module PowerShellGet -RequiredVersion 2.2.4 -SkipPublisherCheck -Force

  # AllowClobber: the Hyper-V module, when this computer has it, has commands of the same names (Get-VM...).
  Install-Module -Name VMware.PowerCLI -Scope CurrentUser -Force -AllowClobber
}
# So that those names are VMware's here, whichever module PowerShell would find first.
Import-Module VMware.VimAutomation.Core
 

#$cmdArgList = @( 
#	"-s","$server", 
#	"-u","$user",
#	"-p","$pass",
#	"-c","ExportAll2xlsx",
#	"-d","$root\rvtool",
#	"-f","$rvtoolfile"
#	
#) 
#$cmdArgList
#Start-Process -FilePath "C:\Program Files (x86)\Dell\RVTools\RVTools.exe" -ArgumentList $cmdArgList -Wait
#$cmdArgList
 

function Convert-Bytes {
  param(
    [long]$bytes,
    [bool]$unit = $true
  )
  
  if (($bytes / 1TB) -gt 1) {
    $check = "{0:N2}" -f ($bytes / 1TB)
    $unit_s = " TB"
  }
  else {
    if (($bytes / 1GB) -gt 1) {
      $check = "{0:N2}" -f ($bytes / 1GB)
      $unit_s = " GB"
    }
    else {
      $check = "{0:N2}" -f ($bytes / 1MB)
      $unit_s = " MB"
    }
  }
  if ($unit) {
    $check += $unit_s
  }
  return $check
}
# The operating system shortly: "Microsoft Windows Server 2019 Standard" is Windows 2019, "Microsoft
# Windows 10 (64-bit)" Windows 10, "CentOS Stream 9 (64-bit)" CentOS 9.
function Get-ShortOsName {
  param(
    [string]$Name
  )

  if ([string]::IsNullOrWhiteSpace($Name)) {
    return 'Unknown'
  }
  if ($Name -match 'Windows Server (\d{4})') {
    return "Windows $($Matches[1])"
  }
  if ($Name -match 'Windows (\d+)') {
    return "Windows $($Matches[1])"
  }
  if ($Name -match '(?i)centos\D*(\d+)') {
    return "CentOS $($Matches[1])"
  }
  return ($Name -replace '^Microsoft\s+', '' -replace '\s*\((32|64)-bit\)', '').Trim()
}

# $Part in % of $Whole; n/a when that is 0, as for a datastore that is not accessible, a guest disk
# without a size or a disconnected host, which must not stop the report.
function Get-Percent {
  param(
    $Part,
    $Whole
  )

  if (-not $Whole) {
    return 'n/a'
  }
  return [Math]::Round($Part * 100 / $Whole)
}

#Set-PowerCLIConfiguration -Scope User -ParticipateInCEIP $true
$connected = $false
try {
Write-Progress -Id 10 -Activity "VMware report: $Site" -Status 'Connecting' -PercentComplete 0
# A standalone ESXi host (and many vCenters) presents a self-signed certificate: accept it for this
# session only, without changing the saved PowerCLI configuration. Guarded so an older PowerCLI that
# does not know the setting cannot stop the report.
try { Set-PowerCLIConfiguration -Scope Session -InvalidCertificateAction Ignore -Confirm:$false | Out-Null } catch { }
$viServer = Connect-VIServer -Server $server -User $user -Password $pass -Force
$connected = $true
# The report runs against a vCenter ('vpx') or a single ESXi host ('embeddedEsx'). Everything it reads
# works on both; on a standalone host it adds a note that there is no vCenter (no VM folders).
$isStandaloneEsx = ("$($viServer.ProductLine)" -eq 'embeddedEsx')
Write-Progress -Id 10 -Activity "VMware report: $Site" -Status 'Loading inventory' -PercentComplete 5
#Import-Module -Name ImportExcel #-Scope CurrentUser -Force 

# import excel file and show in gridview (make sure file exists!)
#$Path = "$root\rvtool\$rvtoolfile.xlsx"
#$hostList = Import-Excel -Path $Path  -WorksheetName "vHost"
$hostlist = Get-VMHost | Sort-Object -Property "Name"
$datastoreList = Get-Datastore| Sort-Object -Property "Name"
#$datastoreList = Import-Excel -Path $Path  -WorksheetName "vDatastore"
#$vInfoList = Import-Excel -Path $Path  -WorksheetName "vInfo"|Sort-Object VM
$vInfoList = Get-VM| Sort-Object -Property "Name"

#$vMemoryList = Import-Excel -Path $Path  -WorksheetName "vMemory"
#$vPartitionList = Import-Excel -Path $Path  -WorksheetName "vPartition"|Sort-Object VM, Disk

 

$Body = "### VMware`n"
if ($isStandaloneEsx) {
  $Body += "`n> Read directly from the ESXi host, without a vCenter: there are no VM folders, so every VM is listed under the host.`n"
}
else {
  # The vCenter itself: its version here, and a line of the report's Software table (Report.ps1).
  $Body += "`n| vCenter Server | Version | Build |`n|---|---|---|`n| $server | $($viServer.Version) | $($viServer.Build) |`n"
  [pscustomobject]@{ MoseInventory = 'Software'; Name = 'VMware vCenter Server'; Version = "$($viServer.Version) (build $($viServer.Build))"; Purpose = "Management of the VMware hosts ($server)"; Server = $server }
}
#$Body += "> :warning: You are running HPE Customized Image ESXi 6.0.0 Update 2 version 600.9.5.0.48 released on April 2016 and based on ESXi 6.0.0 Update 2 Vmkernel Release Build 3620759.`n"


$hostListMD = "### Check Host Esx`n"
$hostListMD += "| Host                      | CPU Model                                 | Speed | # Cores | CPU usage % | # Memory GB | Memory usage % |`n"
$hostListMD += "|---------------------------|-------------------------------------------|-------|---------|-------------|----------|----------------|`n"

$Body += "`n### ESXi hosts`n"
$hostIndex = 0
foreach ($esxi in $hostList) { 
  $hostIndex++
  Write-Progress -Id 11 -ParentId 10 -Activity 'Collecting ESXi hosts' -Status $esxi.Name -PercentComplete ([math]::Round($hostIndex * 100 / [math]::Max(1, $hostList.Count)))
  $esxi = Get-VMHost $esxi.name
  $object = New-Object -TypeName PSObject
  $object | Add-Member -type NoteProperty -name HostName -value $esxi.Name
  $object | Add-Member -type NoteProperty -name Model -value $esxi.ExtensionData.summary.hardware.CPuModel
  $object | Add-Member -type NoteProperty -name CpuMhz -value $esxi.ExtensionData.summary.hardware.CpuMhz
  $object | Add-Member -type NoteProperty -name CpuSockets -value $esxi.ExtensionData.summary.hardware.NumCpuPkgs 
  $object | Add-Member -type NoteProperty -name CpuCores -value $esxi.ExtensionData.summary.hardware.NumCpuCores
  $object | Add-Member -type NoteProperty -name CpuThreds -value $esxi.ExtensionData.summary.hardware.NumCpuThreads

  $info = Get-VmHost $esxi.Name | Get-View 
  $Body += "`n#### $($esxi.ExtensionData.summary.config.name ) `n"

  $Body += "| Hardware            |                                                       |`n"
  $Body += "|---------------------|-------------------------------------------------------|`n"
  $Body += "| Manufacturer        | $($esxi.Manufacturer )                                                    |`n"
  $Body += "| Model               | $($esxi.Model )                                 |`n"
  $Body += "| CPU                 | $($object.CpuCores ) ( $(if ($object.CpuSockets) { $object.CpuCores/$object.CpuSockets } else { 'n/a' }) x $($object.CpuSockets) )  CPUs  x $( $esxi.ProcessorType ) |`n"
  $Body += "| Memory              | $( ([Math]::Round($esxi.MemoryTotalGB, 0)))  GB                                              |`n"
  $Body += "| Networking          | $($esxi.name )                            |`n"
  $Body += "| Overall  Status     |  $($info.OverallStatus)                                                      |`n"
  $Body += "| Storage             |                                                       |`n"
  $Body += "| - Nic | $(( $esxi | Get-VMHostNetworkAdapter).count )                                                      |`n"
  $Body += "`n"

  $Body += "| Configuration    |                                         |`n"
  $Body += "|------------------|-----------------------------------------|`n"
  $Body += "| ESX Version      | $($esxi.Version ) - $($esxi.Build ) |`n"
  $Body += "| vMotion          | $($esxi.ExtensionData.summary.config.VmotionEnabled)                           |`n"
  $Body += "`n"

  $Body += "| System Information |                                        |`n"
  $Body += "|--------------------|----------------------------------------|`n"

  $serviceTag = $($info.Hardware.SystemInfo.OtherIdentifyingInfo | Where-Object { $_.IdentifierType.Key -eq "ServiceTag"}).IdentifierValue


  $Body += "| Service tag        | $($serviceTag )                             |`n"
  $Body += "| BIOS version       | $($info.Hardware.BiosInfo.BiosVersion )                                    |`n"
  $Body += "| BIOS release date  | $($info.Hardware.BiosInfo.releaseDate)      |`n"
  $Body += "| Boot time          | $($Info.runtime.BootTime)     |`n"

  # For the report's Physical System table (Report.ps1): the host and its ESXi.
  [pscustomobject]@{ MoseInventory = 'Machine'; Source = 'VMware'; Name = "$($esxi.Name)"; Brand = "$($esxi.Manufacturer)"; Model = "$($esxi.Model)"
    Serial = "$serviceTag"; ProductId = ''; Bios = "$($info.Hardware.BiosInfo.BiosVersion)"; Server = $server
  }
  [pscustomobject]@{ MoseInventory = 'Service'; Machine = "$($esxi.Name)"; MachineSerial = "$serviceTag"; Name = 'Host VMware'; Version = "$($esxi.Version), $($esxi.Build)"
    Product = 'ESXi'; ProductVersion = "$($esxi.Version)"; Build = "$($esxi.Build)"; Server = $server
  }

  $object | Add-Member -type NoteProperty -name "CPU usage %" -value (Get-Percent $esxi.CpuUsageMhz $esxi.CpuTotalMhz)
  $object | Add-Member -type NoteProperty -name "Memory usage %" -value (Get-Percent $esxi.MemoryUsageGB $esxi.MemoryTotalGB)
    
  $hostListMD += "|$($esxi.ExtensionData.summary.config.name )|$( $object.Model )|$( $object.CpuMhz )|$($object.CpuCores)|$($object."CPU usage %" )|$([Math]::Round($esxi.MemoryUsageGB) )|$($object."Memory usage %" )|`n"

}
Write-Progress -Id 11 -ParentId 10 -Activity 'Collecting ESXi hosts' -Completed
Write-Progress -Id 10 -Activity "VMware report: $Site" -Status 'Collecting datastores' -PercentComplete 30

$Body += "`n"

$Body += $hostListMD

$datastoreListMD = "### Datastore Capacity`n"
$datastoreListMD += "| Name       | # VMs total | Capacity MiB | Provisioned GB | In Use MiB | Free MiB | Free % |`n"
$datastoreListMD += "|------------|-------------|--------------|-----------------|------------|----------|--------|`n"


 

# One graph for all the datastores: a column per datastore, a row of free %.
$datastoreGraphL1 = "| Disk % |"
$datastoreGraphL2 = "|--------|"
$datastoreGraphL3 = "| Free   |"
$datastoreGraphCount = 0
# Those without any capacity: in the table with a warning, not in the graph.
$datastoresNoCapacity = @()
$datastoreIndex = 0
foreach ($datastore in $datastoreList) {
  $datastoreIndex++
  Write-Progress -Id 12 -ParentId 10 -Activity 'Collecting datastores' -Status $datastore.Name -PercentComplete ([math]::Round($datastoreIndex * 100 / [math]::Max(1, $datastoreList.Count)))
  $VMs = $datastore | Get-VM
  $provisionGB = 0
  Foreach ($VM in $VMs) {
    $provisionGB += $VM.ProvisionedSpaceGB 

  }
  $datastoreListMD += "| $( $datastore.Name ) | $( ($datastore|get-vm).count  )         |  $( $datastore.CapacityMB )      |  $( [Math]::Round($provisionGB,2)  )         |  $( $datastore.CapacityMB- $datastore.FreeSpaceMB )    |  $($datastore.FreeSpaceMB  )   |  $( Get-Percent $datastore.FreeSpaceMB $datastore.CapacityMB )     |`n"

  if (-not $datastore.CapacityMB) {
    $datastoresNoCapacity += "$($datastore.Name)"
    continue
  }
  $datastoreGraphCount++
  $datastoreGraphL1 += " $( $datastore.Name ) |"
  $datastoreGraphL2 += "------------|"
  $datastoreGraphL3 += "  $( Get-Percent $datastore.FreeSpaceMB $datastore.CapacityMB )        |"
}
if ($datastoresNoCapacity.Count -gt 0) {
  $datastoreListMD += "`n- :warning: No capacity reported, probably not accessible: $($datastoresNoCapacity -join ', ')`n"
}
$Volbarstacked = ""
if ($datastoreGraphCount -gt 0) {
  $Volbarstacked = "``````Volbarstacked`n$datastoreGraphL1`n$datastoreGraphL2`n$datastoreGraphL3`n```````n`n"
}
Write-Progress -Id 12 -ParentId 10 -Activity 'Collecting datastores' -Completed
Write-Progress -Id 10 -Activity "VMware report: $Site" -Status 'Collecting virtual machines and disks' -PercentComplete 45
$Body += "`n"

$Body += $datastoreListMD
$Body += "`n"
$Body += $Volbarstacked


$vInfoListMD = "### Vm Info`n" 
$vInfoListMD += "| Name       | Power state         | CPU         | RAM GB | Provisioned RAM GB |   Consumed RAM  MiB | Consumed RAM  % | OS|`n"
$vInfoListMD += "|------------|-------------|-------------|--------|--------------------|---------------------|-----------------|----|`n"

$vPartitionListMD = "### Vm Storage $(Get-Date -format 'dd/MM/yyyy'   )`n"
$vPartitionListMD += "| Disk   | Capacity GB |Free GB |Free %|`n"
$vPartitionListMD += "|------------|-------------|---------------------|------|`n"

$VolbarstackedL1 = "|Disk (%) | "
$VolbarstackedL2 = "|--------|"
$VolbarstackedL3 = "| $(Get-Date -format 'dd/MM/yyyy'   )  |"
# For the report's Virtual System table (Report.ps1): every VM with its folder and operating system.
$virtualSystems = New-Object System.Collections.Generic.List[object]
$vmIndex = 0
foreach ($vInfo in $vInfoList) {
  $vmIndex++
  Write-Progress -Id 13 -ParentId 10 -Activity 'Collecting virtual machines' -Status $vInfo.Name -PercentComplete ([math]::Round($vmIndex * 100 / [math]::Max(1, $vInfoList.Count)))
  $extra = Get-VMGuest $vInfo

  if ( $vInfo.Powerstate -eq "poweredOn") { 
    $Powerstate = "ON"
    # $vMemory = Get-Stat -Entity  $vInfo   -Memory   -IntervalMins 148  | Select-Object * -first 1
    # Realtime memory stats come from the host itself. Guard them so a VM or host that does not serve
    # them (seen on some standalone ESXi hosts) leaves the figures at 0 instead of stopping the report.
    try {
      $usage = ($vInfo | Get-Stat -Realtime -MaxSamples 1 -Stat "mem.usage.average" -ErrorAction Stop).Value
      $active = ($vInfo | Get-Stat -Realtime -MaxSamples 1 -Stat "mem.active.average" -ErrorAction Stop).Value
      $granted = ($vInfo | Get-Stat -Realtime -MaxSamples 1 -Stat "mem.granted.average" -ErrorAction Stop).Value
    }
    catch {
      $usage = 0
      $active = 0
      $granted = 0
    }
  }
  else {
    $usage = 0
    $active = 0
    $granted = 0
    $Powerstate = "OFF"
  }
  # RAM in GB (MemoryGB, not MemoryMB); the memory counters are in KB: granted / 1MB is GB, active / 1024 MiB.
  $vInfoListMD += "| $( $vInfo.Name )               |  $( $Powerstate  ) | $( $vInfo.NumCpu  )  |  $( [Math]::Round($vInfo.MemoryGB, 1) ) |   $( [Math]::Round(($granted / 1MB), 1) )          |  $( [Math]::Round(($active/1024  ) ) )  |  $( [Math]::Round(($usage ) ) )       | $( $extra.OSFullName  )                |`n"

  # vSphere's own cluster VMs are left out. The OS as VMware Tools reports it, else as configured.
  if ($vInfo.Name -notlike 'vCLS*') {
    $osName = if ($extra.OSFullName) { $extra.OSFullName } else { $vInfo.ExtensionData.Config.GuestFullName }
    $folderName = if ($vInfo.Folder -and $vInfo.Folder.Name -ne 'vm') { $vInfo.Folder.Name } elseif ($vInfo.Folder) { 'No folder' } else { 'vApp' }
    # Host: where a StorMagic VSA runs, for the Physical System table.
    $virtualSystems.Add([pscustomobject]@{ MoseInventory = 'VM'; Name = $vInfo.Name; Folder = $folderName; Os = Get-ShortOsName $osName; Host = "$($vInfo.VMHost.Name)"; Server = $server })
  }


  $vPartitionList = $extra.Disks
  foreach ($vPartition in $vPartitionList) { 
  
    $vPartitionListMD += "| $( $vInfo.Name   ) $( $vPartition.Path   )   |$(  [Math]::Round( $vPartition.CapacityGB   )) | $([Math]::Round(  $vPartition.FreeSpaceGB   )) | $( Get-Percent $vPartition.FreeSpaceGB $vPartition.CapacityGB ) |`n"

    # Not in the graph without a size.
    if (-not $vPartition.CapacityGB) {
      continue
    }
    $VolbarstackedL1 += "$( $vInfo.Name   ) $( $vPartition.Path   )  |"
    $VolbarstackedL2 += "--------|"
    $VolbarstackedL3 += "  $( Get-Percent $vPartition.FreeSpaceGB $vPartition.CapacityGB )       |"

  }
}
Write-Progress -Id 13 -ParentId 10 -Activity 'Collecting virtual machines' -Completed
Write-Progress -Id 10 -Activity "VMware report: $Site" -Status 'Checking snapshots' -PercentComplete 90
$Body += "`n"

$Body += $vInfoListMD
$Body += "`n"
$Body += "- (1) guest Memory usage`n"
$Body += "- (2) Esxi Memory usage`n"


$Volbarstacked = "``````Volbarstacked`n" 
$Volbarstacked += "$VolbarstackedL1`n"
$Volbarstacked += "$VolbarstackedL2`n"
$Volbarstacked += "$VolbarstackedL3`n"
$Volbarstacked += "```````n`n"
$Body += "`n"

$Body += $vPartitionListMD
$Body += "`n"
$Body += $Volbarstacked
 

$vSnapshotListMD = "### Snapshot $(Get-Date -format 'dd/MM/yyyy'   )`n"
Write-Progress -Id 14 -ParentId 10 -Activity 'Checking snapshots' -Status 'Querying vCenter' -PercentComplete 0
$vsnapshotlist = get-vm | get-snapshot | Select-Object -property VM, Name, Created, @{Name='SizeGB';Expression={[math]::Round($_.SizeGB, 2)}}
$snapshotIndex = 0
if ($vsnapshotlist -eq $null) {$vSnapshotListMD += "No snapshot`n"}

else {

$vSnapshotListMD += "| VM   | Name |Created |Size (GB)|`n"
$vSnapshotListMD += "|------------|-------------|---------------------|------|`n"

  foreach ($vSnapshot in $vSnapshotlist) { 
    $snapshotIndex++
    Write-Progress -Id 14 -ParentId 10 -Activity 'Checking snapshots' -Status $vSnapshot.VM -PercentComplete ([math]::Round($snapshotIndex * 100 / [math]::Max(1, $vsnapshotlist.Count)))
  
    $vSnapshotListMD += "| $( $vSnapshot.VM   ) | $( $vSnapshot.Name   )   | $($vSnapshot.Created) | $($vSnapshot.sizeGB) | `n"
    
 }
 }
$Body += "`n"
$Body += $vSnapshotListMD

$outfile = "$root\$file.md"
# The VMs go to the report's Virtual System, a table per VM folder (Production, Acceptance...).
$virtualSystems
$Body
Write-Progress -Id 10 -Activity "VMware report: $Site" -Status 'Report complete' -PercentComplete 100
}
finally {
  Write-Progress -Id 11 -Activity 'Collecting ESXi hosts' -Completed
  Write-Progress -Id 12 -Activity 'Collecting datastores' -Completed
  Write-Progress -Id 13 -Activity 'Collecting virtual machines' -Completed
  Write-Progress -Id 14 -Activity 'Checking snapshots' -Completed
  Write-Progress -Id 10 -Activity "VMware report: $Site" -Completed
  if ($connected) {
    Disconnect-VIServer -Force -Server $server -Confirm:$false
  }
}
