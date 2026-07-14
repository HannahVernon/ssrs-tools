# ssrs-tools

PowerShell utilities for administering SQL Server Reporting Services (SSRS) 2016+
and Power BI Report Server through the REST API v2.0.

## Scripts

Script | Purpose
------ | -------
`Remove-SsrsFolderItems.ps1` | Removes all Reports and Datasets from a single SSRS folder, after showing the connected site, the folder, and the full list of items to be removed, and requiring a typed confirmation.

## Prerequisites

- Windows PowerShell 5.1 or PowerShell 7+.
- Network access to the target SSRS web portal (for example `https://reports.example.com/reports`).
- An account with permission to read and delete catalog items in the target folder.  The scripts authenticate with the current Windows identity by default, or with an explicit `-Credential`.

## Remove-SsrsFolderItems.ps1

Removes the Reports and Datasets (not Data Sources) directly inside one folder.  The operation is not recursive.

```powershell
# Dry run - show the site, folder, and every item that WOULD be removed:
.\Remove-SsrsFolderItems.ps1 `
    -PortalUrl https://reports.example.com/reports `
    -FolderPath /MyReportsFolder `
    -WhatIf

# Real run - preview, then a typed folder-name confirmation, then delete:
.\Remove-SsrsFolderItems.ps1 `
    -PortalUrl https://reports.example.com/reports `
    -FolderPath /MyReportsFolder
```

Key parameters:

Parameter | Description
--------- | -----------
`-PortalUrl` | SSRS web portal base URL (do not include `/api/v2.0`; it is appended automatically).
`-FolderPath` | Catalog folder whose items are removed, for example `/MyReportsFolder`.
`-Type` | Catalog item types to remove.  Defaults to `Report` and `DataSet`.  Add `DataSource` only if you really mean to remove data sources.
`-Credential` | Optional `PSCredential`.  When omitted, the current Windows identity is used.
`-Force` | Skip the typed confirmation (for automation).  Deletion still honours `-WhatIf`.

The script prints the connected site and host, the target folder, and the full item list before doing anything, and cancels unless you type the folder name exactly (or pass `-Force`).  It also supports `-WhatIf` and `-Confirm`.

Deletions cannot be undone from the script.  Re-deploy from source (Visual Studio or your release pipeline) to restore removed items.

## Licence

Released under the [MIT Licence](LICENSE).
