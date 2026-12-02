<#
.SYNOPSIS
    Downloads selected Reports and Datasets from a folder on a specific SSRS site to a
    local directory, after showing the site, the source folder, the destination,
    and the full list of items to be downloaded, and requiring an explicit
    confirmation.

.DESCRIPTION
    Rounds out the toolkit alongside Remove-SsrsFolderItems.ps1 and
    Deploy-SsrsFolderItems.ps1.  Downloads report definition files from a SQL
    Server Reporting Services (SSRS 2016+) or Power BI Report Server folder to a
    local folder using the REST API v2.0.

    Item type mapping (server -> local file extension):
      Report  -> .rdl
      DataSet -> .rsd

    The download is not recursive (immediate children of the source folder only).
    Files are written with their exact server bytes (BOM preserved).  Existing
    local files are overwritten only when -Force is supplied; otherwise they are
    skipped.  Connects with the current Windows identity by default, or with an
    explicit -Credential.  Supports -WhatIf and -Confirm.  Use -Force to overwrite
    existing files and skip all confirmation prompts.

.PARAMETER PortalUrl
    The SSRS web portal base URL, e.g. https://qa-mb-db.corp.teranet.ca/reports
    (do NOT include /api/v2.0 - it is appended automatically).

.PARAMETER FolderPath
    The source catalog folder to download from, e.g. /MBPPRReports.

.PARAMETER DestinationPath
    The local directory to write the downloaded files to.  Created if it does not
    exist.

.PARAMETER Type
    Catalog item types to download.  Defaults to Report and DataSet.

.PARAMETER Name
    One or more exact item names to download, without file extensions.  Matching
    is case-insensitive.  When omitted, all items matching -Type are downloaded.

.PARAMETER Credential
    Optional PSCredential for the SSRS site.  When omitted, the current Windows
    identity is used (-UseDefaultCredentials).

.PARAMETER Force
    Overwrite existing local files and skip all confirmation prompts.
    Download still honours -WhatIf.

.EXAMPLE
    .\Download-SsrsFolderItems.ps1 -PortalUrl https://qa-mb-db.corp.teranet.ca/reports -FolderPath /MBPPRReports -DestinationPath C:\Temp\MBPPRReports -WhatIf

    Lists the site, source folder, destination, and every Report/Dataset that WOULD
    be downloaded, without writing any files.

.EXAMPLE
    .\Download-SsrsFolderItems.ps1 -PortalUrl https://qa-mb-db.corp.teranet.ca/reports -FolderPath /MBPPRReports -DestinationPath C:\Temp\MBPPRReports -Force

    Downloads all Reports and Datasets from /MBPPRReports into the local folder,
    overwriting existing files, without the typed confirmation.

.EXAMPLE
    .\Download-SsrsFolderItems.ps1 -PortalUrl https://qa-mb-db.corp.teranet.ca/reports -FolderPath /MBPPRReports -DestinationPath C:\Temp\MBPPRReports -Type Report -Name AccountSummary -Force

    Downloads only AccountSummary.rdl, overwrites an existing local file, and does
    not prompt for confirmation.

.NOTES
    Author : Hannah Vernon
    Shared Data Sources (.rds) are not downloaded by this script.
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
param (
    [Parameter(Mandatory)]
    [string] $PortalUrl,

    [Parameter(Mandatory)]
    [string] $FolderPath,

    [Parameter(Mandatory)]
    [string] $DestinationPath,

    [ValidateSet('Report', 'DataSet')]
    [string[]] $Type = @('Report', 'DataSet'),

    [ValidateNotNullOrEmpty()]
    [string[]] $Name,

    [System.Management.Automation.PSCredential] $Credential,

    [switch] $Force
)

$ErrorActionPreference = 'Stop'
if ($Force) { $ConfirmPreference = 'None' }

# --- Type -> extension mapping ------------------------------------------------
$extMap = @{ 'Report' = '.rdl'; 'DataSet' = '.rsd' }

# --- Normalize inputs ---------------------------------------------------------
$portal = $PortalUrl.Trim().TrimEnd('/')
if ($portal -notmatch '^(?i)https?://') { $portal = "https://$portal" }
if ($portal -match '(?i)/api/v2\.0$') { $portal = $portal -replace '(?i)/api/v2\.0$', '' }
$apiBase = "$portal/api/v2.0"
$folder  = '/' + $FolderPath.Trim().Trim('/')

# --- Auth splat ---------------------------------------------------------------
$auth = @{}
if ($Credential) { $auth['Credential'] = $Credential } else { $auth['UseDefaultCredentials'] = $true }

function Invoke-Ssrs {
    param (
        [Parameter(Mandatory)] [string] $RelativeOrAbsolute,
        [string] $Method = 'Get'
    )
    $uri = if ($RelativeOrAbsolute -match '^https?://') { $RelativeOrAbsolute } else { "$apiBase$RelativeOrAbsolute" }
    $irmArgs = @{ Method = $Method; Uri = $uri } + $auth
    Invoke-RestMethod @irmArgs
}

# --- Confirm connectivity and resolve the folder ------------------------------
try { $serverHost = ([Uri]$portal).Host } catch { throw "PortalUrl '$PortalUrl' is not a valid URL." }

Write-Host ''
Write-Host 'SSRS site   : ' -NoNewline; Write-Host $portal -ForegroundColor Cyan
Write-Host 'Server host : ' -NoNewline; Write-Host $serverHost -ForegroundColor Cyan

try {
    $folderItem = Invoke-Ssrs "/CatalogItems(Path='$folder')"
} catch {
    throw "Could not read folder '$folder' on '$portal'. $($_.Exception.Message)"
}
if ($folderItem.Type -ne 'Folder') { throw "Path '$folder' is a '$($folderItem.Type)', not a Folder." }

Write-Host 'Source folder: ' -NoNewline; Write-Host "$($folderItem.Path)" -ForegroundColor Cyan
Write-Host 'Destination : ' -NoNewline; Write-Host $DestinationPath -ForegroundColor Cyan
Write-Host ("Item types  : {0}" -f ($Type -join ', '))
if ($Name) { Write-Host ("Item names  : {0}" -f ($Name -join ', ')) }
Write-Host ("Overwrite   : {0}" -f [bool]$Force)

# --- Gather the items to download (immediate children only) -------------------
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

Write-Host ("The following {0} item(s) will be DOWNLOADED from '{1}' to '{2}':" -f $targets.Count, $folder, $DestinationPath) -ForegroundColor Yellow
$targets | ForEach-Object { '  {0,-9} {1}{2}' -f $_.Type, $_.Name, $extMap[$_.Type] } | Write-Host

# --- Confirmation -------------------------------------------------------------
if (-not $Force -and -not $WhatIfPreference) {
    Write-Host ''
    $answer = Read-Host "Type the folder name '$($folderItem.Name)' to confirm downloading $($targets.Count) item(s) (anything else cancels)"
    if ($answer -ne $folderItem.Name) {
        Write-Host 'Cancelled - nothing was downloaded.' -ForegroundColor Green
        return
    }
}

# --- Ensure destination exists ------------------------------------------------
if (-not (Test-Path -LiteralPath $DestinationPath)) {
    if ($PSCmdlet.ShouldProcess($DestinationPath, 'Create destination directory')) {
        New-Item -ItemType Directory -Path $DestinationPath -Force | Out-Null
    }
}

# --- Download -----------------------------------------------------------------
$downloaded = 0
$skipped    = 0
$failed     = @()
foreach ($item in $targets) {
    $targetFile = Join-Path $DestinationPath ("{0}{1}" -f $item.Name, $extMap[$item.Type])
    if ((Test-Path -LiteralPath $targetFile) -and -not $Force) {
        $skipped++
        Write-Host ("  skipped (exists): {0,-9} {1}" -f $item.Type, $item.Name) -ForegroundColor DarkYellow
        continue
    }
    if ($PSCmdlet.ShouldProcess($targetFile, "Download $($item.Type) '$($item.Path)'")) {
        try {
            $dlArgs = @{ Method = 'Get'; Uri = "$apiBase/CatalogItems($($item.Id))/Content/`$value"; OutFile = $targetFile } + $auth
            Invoke-WebRequest @dlArgs | Out-Null
            $downloaded++
            Write-Host ("  downloaded: {0,-9} {1}" -f $item.Type, $item.Name) -ForegroundColor DarkGray
        } catch {
            $failed += [pscustomobject]@{ Name = $item.Name; Type = $item.Type; Error = $_.Exception.Message }
            Write-Warning ("  FAILED : {0,-9} {1} - {2}" -f $item.Type, $item.Name, $_.Exception.Message)
        }
    }
}

Write-Host ''
Write-Host ("Done. Downloaded {0}, skipped {1} of {2} item(s) from '{3}' on {4} to '{5}'." -f `
        $downloaded, $skipped, $targets.Count, $folder, $serverHost, $DestinationPath) -ForegroundColor Green
if ($failed.Count -gt 0) {
    Write-Host ("{0} item(s) failed to download:" -f $failed.Count) -ForegroundColor Red
    $failed | Format-Table -AutoSize | Out-String | Write-Host
}
