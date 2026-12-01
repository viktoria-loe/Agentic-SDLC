#Requires -Version 7
<#
.SYNOPSIS
Writes a project repository's factory files on a personal account: the same
files the organisation template gets (setup-org.ps1, Get-TemplateFiles), with
each workflow a caller of this factory repository's at stable.

.DESCRIPTION
Run it from a clone of the factory repository, into a clone of the project
repository. It writes the factory files and leaves the project's own README.md,
docs/plans/ and docs/architecture/ alone when they are already there. On a
personal account the owner is the same as the factory's, so CODEOWNERS and
hold_notify stay as they are; change them by hand if not.

A project that was set up as a full copy of the factory (as ai-bids-agentic-sdlc
was) also deletes its scripts/ folder: the scripts run from the factory.

Its tests are in scripts/tests/setup-org.tests.ps1.

.EXAMPLE
./scripts/new-project-files.ps1 -Dest ../my-project
#>
[CmdletBinding()]
param(
    # A clone of the project repository.
    [Parameter(Mandatory)] [string]$Dest,
    # The factory repository the callers call, owner/name.
    [string]$Factory = "viktoria-loe/Agentic-SDLC"
)
$ErrorActionPreference = "Stop"

# The template's file list and the caller rewrite, from setup-org.ps1, so both setups give the same files.
$ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot "setup-org.ps1"), [ref]$null, [ref]$null)
foreach ($f in $ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $args[0].Name -in "Get-TemplateFiles", "ConvertTo-Caller" }, $true)) {
    . ([scriptblock]::Create($f.Extent.Text))
}

$source = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$own = "README.md", "docs/plans/README.md", "docs/architecture/README.md"
foreach ($file in Get-TemplateFiles $source) {
    $to = Join-Path $Dest $file
    if ($file -in $own -and (Test-Path $to)) { Write-Host "kept     $file (the project's own)"; continue }
    New-Item -ItemType Directory -Force (Split-Path $to) | Out-Null
    $text = Get-Content -Raw (Join-Path $source $file)
    if ($file -like ".github/workflows/*") { $text = ConvertTo-Caller $text $Factory }
    # The project has no guide or quirks register of its own; the factory README links the factory's.
    if ($file -eq "docs/factory/README.md") {
        foreach ($name in "SETUP.md", "github-quirks.md") { $text = $text.Replace("]($name)", "](https://github.com/$Factory/blob/master/docs/factory/$name)") }
    }
    Set-Content -Path $to -Value $text -NoNewline -Encoding utf8NoBOM
    Write-Host "wrote    $file"
}
