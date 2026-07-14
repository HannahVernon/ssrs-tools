# Contributing to ssrs-tools

Thanks for your interest in improving these SSRS administration scripts.

## Prerequisites

- Windows PowerShell 5.1 or PowerShell 7+.
- Access to an SSRS 2016+ or Power BI Report Server instance for testing (a
  non-production server).

## Branch model

- `main` - release branch.
- `dev` - integration branch.
- Feature and fix work goes on `feature/xxx` or `fix/xxx` branches off `dev` and
  targets `dev` in a pull request.

Never force-push or rewrite history on `main` or `dev`.

## Coding standards

- One task per script; name the file after its verb-noun cmdlet name
  (for example `Remove-SsrsFolderItems.ps1`).
- Start every script with a comment-based help block (`.SYNOPSIS`,
  `.DESCRIPTION`, `.PARAMETER`, `.EXAMPLE`) before `[CmdletBinding()]`.
- Any script that deletes or overwrites server content must:
  - show the connected site, the target scope, and the full list of affected
    items before acting,
  - require an explicit confirmation, and
  - support `-WhatIf` and `-Confirm` via
    `[CmdletBinding(SupportsShouldProcess, ConfirmImpact='High')]`.
- Never hard-code credentials, tokens, server names, or connection strings.
- Do not use reserved automatic variables as names (`$host`, `$pid`, `$input`,
  and similar).
- `.ps1` files use CRLF line endings; Markdown and other cross-platform text use
  LF.  These are enforced by `.gitattributes`.
- Prose uses two spaces after a period and no em-dashes.

## Before you open a pull request

1. Validate every changed `.ps1` file with the PowerShell parser:

   ```powershell
   $errors = $null; $tokens = $null
   [System.Management.Automation.Language.Parser]::ParseFile('.\YourScript.ps1', [ref]$tokens, [ref]$errors)
   if ($errors.Count -gt 0) { $errors | ForEach-Object { Write-Error $_.Message } }
   ```

2. Test the script against a non-production SSRS server, including a `-WhatIf`
   dry run for any destructive action.
3. Update `README.md` and `AGENT-README.md` when you add or change a script.
4. Keep each pull request focused on one logical change.

## Reporting issues

- Bugs and feature requests: open an issue.
- Security vulnerabilities: follow `SECURITY.md` (do not open a public issue).
