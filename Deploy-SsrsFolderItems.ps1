<#
.SYNOPSIS
    Deploys selected Reports and Datasets from a local folder to a folder on a specific
    SSRS site, after showing the site, the target folder, the source path, and the
    full list of items to be deployed, and requiring an explicit confirmation.

.DESCRIPTION
    The complement of Remove-SsrsFolderItems.ps1.  Uploads report definition files
    from a local directory to a SQL Server Reporting Services (SSRS 2016+) or Power
    BI Report Server folder using the REST API v2.0.

    File type mapping:
      *.rdl -> Report
      *.rsd -> DataSet

    Datasets are uploaded before Reports so a report's shared-dataset references
    resolve.  Shared Data Sources (*.rds) are NOT handled by this script; deploy or
    configure them separately (existing Data Sources in the target folder are left
    untouched and reports/datasets bind to them by name).

    The target folder (and any missing parent folders) is created if it does not
    exist.  Existing items are only replaced when -Overwrite is supplied.  Connects
    with the current Windows identity by default, or with an explicit -Credential.
    Supports -WhatIf and -Confirm; use -Force to skip the typed confirmation.

.PARAMETER PortalUrl
    The SSRS web portal base URL, e.g. https://qa-mb-db.corp.teranet.ca/reports
    (do NOT include /api/v2.0 - it is appended automatically).

.PARAMETER FolderPath
    The target catalog folder to deploy into, e.g. /MBPPRReports.

.PARAMETER SourcePath
    The local directory containing the .rdl / .rsd files to deploy.

.PARAMETER Type
    Catalog item types to deploy.  Defaults to Report and DataSet.

.PARAMETER Name
    One or more exact item names to deploy, without file extensions.  Matching is
    case-insensitive.  When omitted, all items matching -Type are deployed.

.PARAMETER Overwrite
    Replace items that already exist in the target folder.  Without this switch,
    existing items are skipped.

.PARAMETER Credential
    Optional PSCredential for the SSRS site.  When omitted, the current Windows
    identity is used (-UseDefaultCredentials).

.PARAMETER Force
    Skip all confirmation prompts.  Deployment still honours -WhatIf.

.EXAMPLE
    .\Deploy-SsrsFolderItems.ps1 -PortalUrl https://qa-mb-db.corp.teranet.ca/reports -FolderPath /MBPPRReports -SourcePath C:\Dev\MBPPRReports -WhatIf

    Lists the site, target folder, source path, and every Report/Dataset that WOULD
    be deployed, without uploading anything.

.EXAMPLE
    .\Deploy-SsrsFolderItems.ps1 -PortalUrl https://qa-mb-db.corp.teranet.ca/reports -FolderPath /MBPPRReports -SourcePath C:\Dev\MBPPRReports -Overwrite

    Deploys and replaces all Reports and Datasets in /MBPPRReports from the local
    project folder, after the typed confirmation.

.EXAMPLE
    .\Deploy-SsrsFolderItems.ps1 -PortalUrl https://qa-mb-db.corp.teranet.ca/reports -FolderPath /MBPPRReports -SourcePath C:\Dev\MBPPRReports -Type Report -Name AccountSummary -Overwrite -Force

    Replaces only AccountSummary.rdl without prompting for confirmation.

.NOTES
    Author : Hannah Vernon
    Shared Data Sources (.rds) are not deployed by this script.
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param (
    [Parameter(Mandatory)]
    [string] $PortalUrl,

    [Parameter(Mandatory)]
    [string] $FolderPath,

    [Parameter(Mandatory)]
    [string] $SourcePath,

    [ValidateSet('Report', 'DataSet')]
    [string[]] $Type = @('Report', 'DataSet'),

    [ValidateNotNullOrEmpty()]
    [string[]] $Name,

    [switch] $Overwrite,

    [System.Management.Automation.PSCredential] $Credential,

    [switch] $Force
)

$ErrorActionPreference = 'Stop'
if ($Force) { $ConfirmPreference = 'None' }

# --- Type -> extension / odata mapping ----------------------------------------
$typeMap = @{
    'DataSet' = @{ Extension = '.rsd'; ODataType = '#Model.DataSet'; Order = 1 }
    'Report'  = @{ Extension = '.rdl'; ODataType = '#Model.Report';  Order = 2 }
}

# --- Normalize inputs ---------------------------------------------------------
$portal = $PortalUrl.Trim().TrimEnd('/')
if ($portal -notmatch '^(?i)https?://') { $portal = "https://$portal" }
if ($portal -match '(?i)/api/v2\.0$') { $portal = $portal -replace '(?i)/api/v2\.0$', '' }
$apiBase = "$portal/api/v2.0"
$folder  = '/' + $FolderPath.Trim().Trim('/')

if (-not (Test-Path -LiteralPath $SourcePath -PathType Container)) {
    throw "SourcePath '$SourcePath' does not exist or is not a directory."
}
$sourceDir = (Resolve-Path -LiteralPath $SourcePath).Path

# --- Auth splat ---------------------------------------------------------------
$auth = @{}
if ($Credential) { $auth['Credential'] = $Credential } else { $auth['UseDefaultCredentials'] = $true }

function Invoke-Ssrs {
    param (
        [Parameter(Mandatory)] [string] $RelativeOrAbsolute,
        [string] $Method = 'Get',
        $Body
    )
    $uri = if ($RelativeOrAbsolute -match '^https?://') { $RelativeOrAbsolute } else { "$apiBase$RelativeOrAbsolute" }
    $irmArgs = @{ Method = $Method; Uri = $uri } + $auth
    if ($null -ne $Body) {
        $irmArgs['ContentType'] = 'application/json'
        $irmArgs['Body'] = ($Body | ConvertTo-Json -Depth 6)
    }
    Invoke-RestMethod @irmArgs
}

function Get-SsrsItem {
    param ([Parameter(Mandatory)] [string] $Path)
    try { return Invoke-Ssrs "/CatalogItems(Path='$Path')" }
    catch {
        if ($_.Exception.Response -and [int]$_.Exception.Response.StatusCode -eq 404) { return $null }
        throw
    }
}

function Confirm-Folder {
    param ([Parameter(Mandatory)] [string] $Path)
    $segments = $Path.Trim('/').Split('/')
    $current = ''
    foreach ($segment in $segments) {
        $current = "$current/$segment"
        if (-not (Get-SsrsItem -Path $current)) {
            Invoke-Ssrs '/CatalogItems' -Method 'Post' -Body @{
                '@odata.type' = '#Model.Folder'
                'Name'        = $segment
                'Path'        = $current
            } | Out-Null
            Write-Host ("  created folder: {0}" -f $current) -ForegroundColor DarkGray
        }
    }
}

# --- Confirm connectivity -----------------------------------------------------
try { $serverHost = ([Uri]$portal).Host } catch { throw "PortalUrl '$PortalUrl' is not a valid URL." }

Write-Host ''
Write-Host 'SSRS site   : ' -NoNewline; Write-Host $portal -ForegroundColor Cyan
Write-Host 'Server host : ' -NoNewline; Write-Host $serverHost -ForegroundColor Cyan
Write-Host 'Target folder: ' -NoNewline; Write-Host $folder -ForegroundColor Cyan
Write-Host 'Source path : ' -NoNewline; Write-Host $sourceDir -ForegroundColor Cyan
Write-Host ("Item types  : {0}" -f ($Type -join ', '))
if ($Name) { Write-Host ("Item names  : {0}" -f ($Name -join ', ')) }
Write-Host ("Overwrite   : {0}" -f [bool]$Overwrite)

# --- Gather local files -------------------------------------------------------
$nameFilter = @($Name | ForEach-Object { $_.Trim() })
$plan = foreach ($t in $Type) {
    $map = $typeMap[$t]
    Get-ChildItem -LiteralPath $sourceDir -Filter "*$($map.Extension)" -File |
        Where-Object { $nameFilter.Count -eq 0 -or $nameFilter -contains $_.BaseName } |
        ForEach-Object {
        [pscustomobject]@{
            Type      = $t
            Order     = $map.Order
            ODataType = $map.ODataType
            Name      = $_.BaseName
            File      = $_.FullName
            TargetPath = "$folder/$($_.BaseName)"
        }
    }
}
$plan = @($plan | Sort-Object Order, Name)

Write-Host ''
if ($plan.Count -eq 0) {
    if ($nameFilter.Count -gt 0) {
        Write-Host "No matching files (types: $($Type -join ', '); names: $($nameFilter -join ', ')) found in '$sourceDir'. Nothing to do." -ForegroundColor Yellow
    } else {
        Write-Host "No matching files ($($Type -join ', ')) found in '$sourceDir'. Nothing to do." -ForegroundColor Yellow
    }
    return
}

Write-Host ("The following {0} item(s) will be DEPLOYED to '{1}' on {2}:" -f $plan.Count, $folder, $serverHost) -ForegroundColor Yellow
$plan | ForEach-Object { '  {0,-9} {1}' -f $_.Type, $_.Name } | Write-Host

# --- Confirmation -------------------------------------------------------------
if (-not $Force -and -not $WhatIfPreference) {
    Write-Host ''
    $answer = Read-Host "Type the target folder name '$(($folder.Trim('/').Split('/'))[-1])' to confirm deploying $($plan.Count) item(s) (anything else cancels)"
    if ($answer -ne ($folder.Trim('/').Split('/'))[-1]) {
        Write-Host 'Cancelled - nothing was deployed.' -ForegroundColor Green
        return
    }
}

# --- Ensure target folder exists ----------------------------------------------
if ($PSCmdlet.ShouldProcess($folder, 'Ensure folder exists')) {
    Confirm-Folder -Path $folder
}

# --- Deploy -------------------------------------------------------------------
$created = 0
$updated = 0
$skipped = 0
$failed  = @()
foreach ($item in $plan) {
    $content = [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($item.File))
    $body = @{
        '@odata.type' = $item.ODataType
        'Path'        = $item.TargetPath
        'Name'        = $item.Name
        'ContentType' = $null
        'Content'     = $content
    }
    $existing = Get-SsrsItem -Path $item.TargetPath
    try {
        if ($existing) {
            if (-not $Overwrite) {
                $skipped++
                Write-Host ("  skipped (exists): {0,-9} {1}" -f $item.Type, $item.Name) -ForegroundColor DarkYellow
                continue
            }
            if ($PSCmdlet.ShouldProcess("$($item.Type) '$($item.TargetPath)' on $serverHost", 'Overwrite')) {
                Invoke-Ssrs "/CatalogItems($($existing.Id))" -Method 'Put' -Body $body | Out-Null
                $updated++
                Write-Host ("  updated: {0,-9} {1}" -f $item.Type, $item.Name) -ForegroundColor DarkGray
            }
        } else {
            if ($PSCmdlet.ShouldProcess("$($item.Type) '$($item.TargetPath)' on $serverHost", 'Deploy')) {
                Invoke-Ssrs '/CatalogItems' -Method 'Post' -Body $body | Out-Null
                $created++
                Write-Host ("  deployed: {0,-9} {1}" -f $item.Type, $item.Name) -ForegroundColor DarkGray
            }
        }
    } catch {
        $failed += [pscustomobject]@{ Name = $item.Name; Type = $item.Type; Error = $_.Exception.Message }
        Write-Warning ("  FAILED : {0,-9} {1} - {2}" -f $item.Type, $item.Name, $_.Exception.Message)
    }
}

Write-Host ''
Write-Host ("Done. Deployed {0}, updated {1}, skipped {2} of {3} item(s) to '{4}' on {5}." -f `
        $created, $updated, $skipped, $plan.Count, $folder, $serverHost) -ForegroundColor Green
if ($failed.Count -gt 0) {
    Write-Host ("{0} item(s) failed to deploy:" -f $failed.Count) -ForegroundColor Red
    $failed | Format-Table -AutoSize | Out-String | Write-Host
}
