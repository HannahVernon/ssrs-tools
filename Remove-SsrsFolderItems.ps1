<#
.SYNOPSIS
    Removes selected Reports and Datasets from a single folder on a specific SSRS site,
    after showing the site, the folder, and the full list of items to be removed,
    and requiring an explicit confirmation.

.DESCRIPTION
    Uses the SQL Server Reporting Services REST API v2.0 (SSRS 2016+ / Power BI
    Report Server).  Connects with the current Windows identity by default, or with
    an explicit -Credential.  Only immediate children of the target folder are
    affected (the operation is NOT recursive) and only items whose Type is in
    -Type (default: Report, DataSet) are removed.  DataSource items are left alone
    unless you explicitly add 'DataSource' to -Type.  Use -Name to limit the
    operation to one or more exact, case-insensitive item names.

    The script prints:
      - the SSRS site (portal URL and host) it is connected to,
      - the affected folder,
      - every item that will be removed,
    then requires the operator to type the folder name to confirm.  Supports
    -WhatIf and -Confirm; use -Force to skip all confirmation prompts in
    automation.

.PARAMETER PortalUrl
    The SSRS web portal base URL, e.g. https://qa-mb-db.corp.teranet.ca/reports
    (do NOT include /api/v2.0 - it is appended automatically).

.PARAMETER FolderPath
    The catalog folder whose Reports and Datasets will be removed,
    e.g. /MBPPRReports.

.PARAMETER Type
    Catalog item types to remove.  Defaults to Report and DataSet.

.PARAMETER Name
    One or more exact item names to remove.  Matching is case-insensitive.  When
    omitted, all items matching -Type are removed.

.PARAMETER Credential
    Optional PSCredential for the SSRS site.  When omitted, the current Windows
    identity is used (-UseDefaultCredentials).

.PARAMETER Force
    Skip all confirmation prompts.  Deletion still honours -WhatIf.

.EXAMPLE
    .\Remove-SsrsFolderItems.ps1 -PortalUrl https://qa-mb-db.corp.teranet.ca/reports -FolderPath /MBPPRReports -WhatIf

    Lists the site, folder, and every Report/Dataset that WOULD be removed, without
    deleting anything.

.EXAMPLE
    .\Remove-SsrsFolderItems.ps1 -PortalUrl https://qa-mb-db.corp.teranet.ca/reports -FolderPath /MBPPRReports

    Shows the preview, prompts for the typed folder-name confirmation, then removes
    all Reports and Datasets from /MBPPRReports.

.EXAMPLE
    .\Remove-SsrsFolderItems.ps1 -PortalUrl https://qa-mb-db.corp.teranet.ca/reports -FolderPath /MBPPRReports -Type Report -Name AccountSummary -Force

    Removes only AccountSummary without prompting for confirmation.

.NOTES
    Author : Hannah Vernon
    The DELETE calls cannot be undone.  Re-deploy from source (Visual Studio / Azure
    DevOps release) to restore removed items.
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param (
    [Parameter(Mandatory)]
    [string] $PortalUrl,

    [Parameter(Mandatory)]
    [string] $FolderPath,

    [ValidateSet('Report', 'DataSet', 'DataSource')]
    [string[]] $Type = @('Report', 'DataSet'),

    [ValidateNotNullOrEmpty()]
    [string[]] $Name,

    [System.Management.Automation.PSCredential] $Credential,

    [switch] $Force
)

$ErrorActionPreference = 'Stop'
if ($Force) { $ConfirmPreference = 'None' }

# --- Normalize inputs ---------------------------------------------------------
$portal = $PortalUrl.Trim().TrimEnd('/')
if ($portal -notmatch '^(?i)https?://') { $portal = "https://$portal" }
if ($portal -match '(?i)/api/v2\.0$') { $portal = $portal -replace '(?i)/api/v2\.0$', '' }
$apiBase = "$portal/api/v2.0"

$folder = '/' + $FolderPath.Trim().Trim('/')

# --- Auth splat ---------------------------------------------------------------
$auth = @{}
if ($Credential) { $auth['Credential'] = $Credential } else { $auth['UseDefaultCredentials'] = $true }

function Invoke-Ssrs {
    param (
        [Parameter(Mandatory)] [string] $RelativeOrAbsolute,
        [string] $Method = 'Get'
    )
    $uri = if ($RelativeOrAbsolute -match '^https?://') { $RelativeOrAbsolute } else { "$apiBase$RelativeOrAbsolute" }
    Invoke-RestMethod @auth -Method $Method -Uri $uri
}

# --- Confirm connectivity and resolve the folder ------------------------------
try {
    $serverHost = ([Uri]$portal).Host
} catch {
    throw "PortalUrl '$PortalUrl' is not a valid URL."
}

Write-Host ''
Write-Host 'SSRS site   : ' -NoNewline; Write-Host $portal -ForegroundColor Cyan
Write-Host 'Server host : ' -NoNewline; Write-Host $serverHost -ForegroundColor Cyan

try {
    $folderItem = Invoke-Ssrs "/CatalogItems(Path='$folder')"
} catch {
    throw "Could not read folder '$folder' on '$portal'. $($_.Exception.Message)"
}
if ($folderItem.Type -ne 'Folder') {
    throw "Path '$folder' is a '$($folderItem.Type)', not a Folder."
}

Write-Host 'Folder      : ' -NoNewline; Write-Host "$($folderItem.Path)" -ForegroundColor Cyan
Write-Host ("Item types  : {0}" -f ($Type -join ', '))
if ($Name) { Write-Host ("Item names  : {0}" -f ($Name -join ', ')) }

# --- Gather the items to remove (immediate children only) ---------------------
$nameFilter = @($Name | ForEach-Object { $_.Trim() })
$children = (Invoke-Ssrs "/Folders(Path='$folder')/CatalogItems").value
$targets  = @($children |
    Where-Object {
        $Type -contains $_.Type -and
        ($nameFilter.Count -eq 0 -or $nameFilter -contains $_.Name)
    } |
    Sort-Object Type, Name)

Write-Host ''
if ($targets.Count -eq 0) {
    if ($nameFilter.Count -gt 0) {
        Write-Host "No matching items (types: $($Type -join ', '); names: $($nameFilter -join ', ')) found in '$folder'. Nothing to do." -ForegroundColor Yellow
    } else {
        Write-Host "No matching items ($($Type -join ', ')) found in '$folder'. Nothing to do." -ForegroundColor Yellow
    }
    return
}

Write-Host ("The following {0} item(s) will be REMOVED from '{1}':" -f $targets.Count, $folder) -ForegroundColor Yellow
$targets | ForEach-Object { '  {0,-9} {1}' -f $_.Type, $_.Name } | Write-Host

# --- Confirmation -------------------------------------------------------------
if (-not $Force -and -not $WhatIfPreference) {
    Write-Host ''
    $answer = Read-Host "Type the folder name '$($folderItem.Name)' to confirm removal of $($targets.Count) item(s) (anything else cancels)"
    if ($answer -ne $folderItem.Name) {
        Write-Host 'Cancelled - no items were removed.' -ForegroundColor Green
        return
    }
}

# --- Delete -------------------------------------------------------------------
$removed = 0
$failed  = @()
foreach ($item in $targets) {
    if ($PSCmdlet.ShouldProcess("$($item.Type) '$($item.Path)' on $serverHost", 'Delete')) {
        try {
            Invoke-Ssrs "/CatalogItems($($item.Id))" -Method 'Delete' | Out-Null
            $removed++
            Write-Host ("  removed: {0,-9} {1}" -f $item.Type, $item.Name) -ForegroundColor DarkGray
        } catch {
            $failed += [pscustomobject]@{ Name = $item.Name; Type = $item.Type; Error = $_.Exception.Message }
            Write-Warning ("  FAILED : {0,-9} {1} - {2}" -f $item.Type, $item.Name, $_.Exception.Message)
        }
    }
}

Write-Host ''
Write-Host ("Done. Removed {0} of {1} item(s) from '{2}' on {3}." -f $removed, $targets.Count, $folder, $serverHost) -ForegroundColor Green
if ($failed.Count -gt 0) {
    Write-Host ("{0} item(s) failed to remove:" -f $failed.Count) -ForegroundColor Red
    $failed | Format-Table -AutoSize | Out-String | Write-Host
}
