# AGENT-README.md

Guidance for AI coding agents working in this repository.  Follows the
AGENT-README.md v0.1 specification (https://agent-readme.md/spec/).

## Purpose

`ssrs-tools` is a collection of standalone PowerShell scripts for administering
SQL Server Reporting Services (SSRS) 2016+ and Power BI Report Server through the
REST API v2.0.  Each script is self-contained and solves one operational task
(for example, removing all Reports and Datasets from a folder).  "Done" for a
change means: the affected `.ps1` file parses with zero errors, its comment-based
help is intact, and any destructive action is gated behind a preview plus an
explicit confirmation.

## Setup & commands

- No build step and no external dependencies.  The scripts use only built-in
  PowerShell cmdlets (`Invoke-RestMethod`) against the SSRS REST API.
- Run a script directly, for example:

  ```powershell
  .\Remove-SsrsFolderItems.ps1 -PortalUrl https://reports.example.com/reports -FolderPath /MyFolder -WhatIf
  ```

- Validate a script before committing (parse check):

  ```powershell
  $errors = $null; $tokens = $null
  [System.Management.Automation.Language.Parser]::ParseFile('.\Remove-SsrsFolderItems.ps1', [ref]$tokens, [ref]$errors)
  if ($errors.Count -gt 0) { $errors | ForEach-Object { Write-Error $_.Message } }
  ```

## Guardrails

- Every script that deletes or overwrites server content MUST show the connected
  site, the target scope, and the full list of affected items, then require an
  explicit confirmation (typed value or `ShouldProcess`).  Support `-WhatIf`.
- Never hard-code credentials, tokens, server names, or connection strings.
  Authenticate with the current Windows identity by default, or an explicit
  `-Credential`.
- Do not widen a destructive default.  `Remove-SsrsFolderItems.ps1` removes only
  `Report` and `DataSet` by default; leaving Data Sources intact is intentional.
- Operations are not recursive unless a script explicitly documents and gates it.

## Conventions

- One task per script; file name is the verb-noun cmdlet name
  (for example `Remove-SsrsFolderItems.ps1`).
- Every script begins with a comment-based help block (`.SYNOPSIS`, `.DESCRIPTION`,
  `.PARAMETER`, `.EXAMPLE`) before `[CmdletBinding()]`.
- Use `[CmdletBinding(SupportsShouldProcess, ConfirmImpact='High')]` for anything
  destructive.
- Avoid reserved automatic variables as names (`$host`, `$pid`, `$input`, etc.).
- `.ps1` files are stored and checked out as CRLF (enforced by `.gitattributes`);
  Markdown and other cross-platform text normalize to LF.
- Prose uses two spaces after a period and no em-dashes.

## Architecture

```
ssrs-tools/
    Remove-SsrsFolderItems.ps1   Remove selected Reports and Datasets from one SSRS folder
    Deploy-SsrsFolderItems.ps1   Deploy selected Reports and Datasets from a local folder into one SSRS folder
    Download-SsrsFolderItems.ps1 Download selected Reports and Datasets from one SSRS folder to a local folder
    README.md                    Human-facing overview and usage
    AGENT-README.md              This file
    LICENSE                      MIT licence
    CODE_OF_CONDUCT.md           Contributor Covenant v2.1
    SECURITY.md                  Vulnerability reporting
    CONTRIBUTING.md              Contribution workflow and standards
    .gitattributes               Line-ending normalization
```

All scripts talk to the SSRS REST API at `{PortalUrl}/api/v2.0`.  Listing a
folder's children uses `GET /Folders(Path='/x')/CatalogItems`; deleting an item
uses `DELETE /CatalogItems({id})`; uploading an item uses `POST /CatalogItems`
(with base64 `Content`) to create or `PUT /CatalogItems({id})` to overwrite.

## Contacts

- Maintainer: Hannah Vernon.
- Security reports: vuln@mvct.com (see `SECURITY.md`).
- Code of conduct: coc@mvct.com (see `CODE_OF_CONDUCT.md`).

## Changes

- Branch model: `main` (release) and `dev` (integration); feature and fix work on
  `feature/xxx` or `fix/xxx` branches off `dev`, targeting `dev`.
- Keep each commit to a single logical change.  Validate `.ps1` files with the
  parser before committing.  Update `README.md` and this file when adding or
  changing a script.
