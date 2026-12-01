#Requires -Version 7
<#
.SYNOPSIS
Tests scripts/setup-personal.ps1 without creating anything.

.DESCRIPTION
Loads the script's functions and the shared ones from setup-common.ps1 from
their syntax trees (so nothing runs), and checks the parts that decide what the
script asks, writes and stops on. Each check prints PASS or throws with FAIL.
One check reads the live ruleset of viktoria-loe/ai-bids-agentic-sdlc; -Offline
skips it.

.EXAMPLE
pwsh ./scripts/tests/setup-personal.tests.ps1
#>
param([switch]$Offline)
$ErrorActionPreference = "Stop"

$root = Resolve-Path (Join-Path $PSScriptRoot "../..")
$functions = @()
foreach ($path in "scripts/setup-common.ps1", "scripts/setup-personal.ps1") {
    $errors = $null
    $parsed = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $root $path), [ref]$null, [ref]$errors)
    if ($errors) { throw "FAIL parse errors in ${path}: $($errors -join '; ')" }
    $functions += $parsed.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)
    if ($path -like "*setup-personal.ps1") { $personal = $parsed }
}
foreach ($f in $functions) { . ([scriptblock]::Create($f.Extent.Text)) }
# The secrets the script checks for, taken from the script itself.
$assignment = $personal.EndBlock.Statements | Where-Object { $_ -is [System.Management.Automation.Language.AssignmentStatementAst] -and $_.Left.VariablePath.UserPath -eq "Secrets" }
if (-not $assignment) { throw "FAIL setup-personal.ps1 no longer sets `$Secrets" }
. ([scriptblock]::Create($assignment.Extent.Text))
Write-Host "PASS parses, $($functions.Count) functions"

$gh = (Get-Command gh -ErrorAction SilentlyContinue)?.Source ?? "C:\Program Files\GitHub CLI\gh.exe"
$SourceFactory = "viktoria-loe/Agentic-SDLC"; $SourceOwner = "viktoria-loe"; $SourceSkills = "viktoria-loe/agentic-skills"
$RulesetName = "master"; $GitHubActionsAppId = 15368; $NoSecurityAddOns = $false

# --- Asking or being told -------------------------------------------------------

function Read-Host { param($Prompt) $script:asked += $Prompt; return $script:answer }
$script:asked = @(); $script:answer = ""
if ((Read-SetupValue -Name Repo -Value "given" -Default "d" -Question "Name?" -Interactive $true) -ne "given" -or $asked.Count) { throw "FAIL a passed value was not used as it is" }
if ((Read-SetupValue -Name Repo -Value "" -Default "d" -Question "Name?" -Interactive $true) -ne "d" -or $asked[0] -ne "Name? [d]") { throw "FAIL a person pressing Enter did not get the default, or was not shown it" }
$script:answer = "typed"
if ((Read-SetupValue -Name Repo -Value "" -Default "d" -Question "Name?" -Interactive $true) -ne "typed") { throw "FAIL a person's answer was not used" }
$script:asked = @()
if ((Read-SetupValue -Name Repo -Value "" -Default "d" -Question "Name?" -Interactive $false) -ne "d" -or $asked.Count) { throw "FAIL an agent was asked, or did not get the default" }
try { Read-SetupValue -Name Repo -Value "" -Default "" -Question "Name of the new repository?" -Interactive $false; throw "FAIL no error" }
catch { if ($_.Exception.Message -notmatch "Pass -Repo") { throw "FAIL an agent without a value should be told which parameter to pass: $($_.Exception.Message)" } }
Remove-Item function:Read-Host
Write-Host "PASS a passed value wins; a person is asked with the default shown; an agent is never asked and is told what to pass"

# --- Defaults read from the reference -------------------------------------------

$project = Get-ProjectFromReadme "The [Project board](https://github.com/users/viktoria-loe/projects/1) only displays the issues."
if ($project.Owner -ne "viktoria-loe" -or $project.Number -ne 1) { throw "FAIL Project from README: $($project | ConvertTo-Json -Compress)" }
if (Get-ProjectFromReadme "no link") { throw "FAIL a README without a Project link gave one" }
Write-Host "PASS the Project to copy is read from the reference's README"

# --- Owner names written into the copy ---------------------------------------------

$copy = Join-Path ([IO.Path]::GetTempPath()) "setup-personal-tests-$(Get-Random)"
New-Item -ItemType Directory -Path $copy | Out-Null
try {
    Get-ChildItem -Force $root | Where-Object Name -NE ".git" | Copy-Item -Recurse -Destination $copy
    Edit-PersonalOwnerNames -Dir $copy -Owner "octo" -Repo "widgets" -SkillsRepo "octo/agentic-skills" -ProjectNumber 7
    $expect = @{
        ".github/CODEOWNERS"                = "@octo"
        ".github/merge-policy.yml"          = "octo/agentic-skills"
        ".github/workflows/skills-sync.yml" = "octo/agentic-skills/.github/workflows/sync.yml@stable"
        "scripts/setup-labels.ps1"          = "octo/widgets"
        "README.md"                         = "https://github.com/users/octo/projects/7"
    }
    foreach ($file in $expect.Keys) {
        $text = Get-Content -Raw (Join-Path $copy $file)
        if (-not $text.Contains($expect[$file])) { throw "FAIL $file lacks $($expect[$file])" }
        if ($text.Contains("viktoria-loe")) { throw "FAIL $file still names viktoria-loe" }
    }
    if (-not (Get-Content -Raw (Join-Path $copy ".github/merge-policy.yml")).Contains("  - octo")) { throw "FAIL hold_notify" }
    Write-Host "PASS a new owner's names are written into the 5 places"
}
finally { Remove-Item -Recurse -Force $copy }

$copy = Join-Path ([IO.Path]::GetTempPath()) "setup-personal-tests-$(Get-Random)"
New-Item -ItemType Directory -Path $copy | Out-Null
try {
    Get-ChildItem -Force $root | Where-Object Name -NE ".git" | Copy-Item -Recurse -Destination $copy
    Edit-PersonalOwnerNames -Dir $copy -Owner "viktoria-loe" -Repo "next-product" -SkillsRepo "viktoria-loe/agentic-skills" -ProjectNumber 9
    if (-not (Get-Content -Raw (Join-Path $copy "scripts/setup-labels.ps1")).Contains("viktoria-loe/next-product")) { throw "FAIL same owner: label script default" }
    if (-not (Get-Content -Raw (Join-Path $copy "README.md")).Contains("users/viktoria-loe/projects/9")) { throw "FAIL same owner: Project link" }
    Write-Host "PASS the same owner (as for ai-bids): only the repository and Project change"
}
finally { Remove-Item -Recurse -Force $copy }

# --- The ruleset ---------------------------------------------------------------------

$body = Get-RulesetBody
if ($body.conditions.ContainsKey("repository_property")) { throw "FAIL a personal ruleset has an organisation property condition" }
if ($body.conditions.ref_name.include -notcontains "~DEFAULT_BRANCH") { throw "FAIL the ruleset does not target the default branch" }
if ($Offline) { Write-Host "SKIP the personal ruleset compared with ai-bids-agentic-sdlc's (-Offline)" }
else {
    $live = & $gh api repos/viktoria-loe/ai-bids-agentic-sdlc/rulesets/28388387 | ConvertFrom-Json -AsHashtable
    function Sort-Deep($o) {
        if ($o -is [System.Collections.IDictionary]) { $h = [ordered]@{}; foreach ($k in ($o.Keys | Sort-Object)) { $h[$k] = Sort-Deep $o[$k] }; return $h }
        if ($o -is [System.Collections.IList]) { return @($o | ForEach-Object { Sort-Deep $_ }) }
        return $o
    }
    $norm = { param($rules) @($rules | Sort-Object { $_.type } | ForEach-Object {
                $r = $_ | ConvertTo-Json -Depth 20 | ConvertFrom-Json -AsHashtable
                if ($r.type -eq "pull_request") { $r.parameters.Remove("required_reviewers") }
                if ($r.type -eq "required_status_checks") { $r.parameters.required_status_checks = @($r.parameters.required_status_checks | Sort-Object { $_.context }) }
                Sort-Deep $r | ConvertTo-Json -Depth 20 -Compress }) -join "`n" }
    $a = & $norm $live.rules; $b = & $norm ($body | ConvertTo-Json -Depth 20 | ConvertFrom-Json -AsHashtable).rules
    if ($a -ne $b) { throw "FAIL the personal ruleset differs from ai-bids-agentic-sdlc's`nLIVE:`n$a`nOURS:`n$b" }
    if ($live.name -ne $body.name) { throw "FAIL ruleset name: live $($live.name), ours $($body.name)" }
    Write-Host "PASS the personal ruleset matches ai-bids-agentic-sdlc's, rule for rule"
}

# --- The person steps -------------------------------------------------------------

$steps = Get-PersonSteps -Have @("COPILOT_ASSIGN_TOKEN", "COPILOT_REVIEW_TOKEN") -FullName "octo/widgets"
$text = $steps -join "`n"
if ($text -notmatch "gh secret set FACTORY_APP_PRIVATE_KEY --repo octo/widgets" -or $text -notmatch "REVIEWER_APP_PRIVATE_KEY" -or $text -match "COPILOT_ASSIGN_TOKEN") { throw "FAIL person steps:`n$text" }
if (Get-PersonSteps -Have @("FACTORY_APP_PRIVATE_KEY", "REVIEWER_APP_PRIVATE_KEY", "COPILOT_ASSIGN_TOKEN", "COPILOT_REVIEW_TOKEN") -FullName "octo/widgets") { throw "FAIL person steps listed with every secret set" }
Write-Host "PASS the person steps name only the missing secrets, each with its gh secret set command"
