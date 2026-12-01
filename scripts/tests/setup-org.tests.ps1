#Requires -Version 7
<#
.SYNOPSIS
Tests scripts/setup-org.ps1 without an organisation.

.DESCRIPTION
Loads the script's functions from its syntax tree (so nothing in it runs), mocks
gh and git where a function would change something, and checks what it would do.
Each check prints PASS or throws with FAIL.

Two checks read live, read-only, from the reference repositories through gh: the
ruleset of viktoria-loe/Agentic-SDLC, and the workflows of
viktoria-loe/ai-bids-agentic-sdlc. They need gh signed in; -Offline skips them.

.EXAMPLE
pwsh ./scripts/tests/setup-org.tests.ps1
#>
param([switch]$Offline)
$ErrorActionPreference = "Stop"

$root = Resolve-Path (Join-Path $PSScriptRoot "../..")
$scriptPath = Join-Path $root "scripts/setup-org.ps1"
# The script's own functions and the ones it dot-sources from setup-common.ps1.
$functions = @()
foreach ($path in (Join-Path $root "scripts/setup-common.ps1"), $scriptPath) {
    $tokens = $null; $errors = $null
    $parsed = [System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$errors)
    if ($errors) { throw "FAIL parse errors in ${path}: $($errors -join '; ')" }
    $functions += $parsed.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)
    if ($path -eq $scriptPath) { $ast = $parsed }
}
foreach ($f in $functions) { . ([scriptblock]::Create($f.Extent.Text)) }
Write-Host "PASS parses, $($functions.Count) functions"

# The script's settings, as its param block and top lines would set them for -Org phoenix -ProjectNumber 3.
$gh = (Get-Command gh -ErrorAction SilentlyContinue)?.Source ?? "C:\Program Files\GitHub CLI\gh.exe"
$Org = "phoenix"; $Team = "factory-owners"; $SkillsRepo = "agentic-skills"; $TemplateRepo = "factory-template"
$SourceFactory = "viktoria-loe/Agentic-SDLC"; $SourceSkills = "viktoria-loe/agentic-skills"; $SourceOwner = "viktoria-loe"
$PropertyName = "factory"; $RulesetName = "factory default branch"; $GitHubActionsAppId = 15368
$Secrets = "FACTORY_APP_PRIVATE_KEY", "REVIEWER_APP_PRIVATE_KEY", "COPILOT_ASSIGN_TOKEN", "COPILOT_REVIEW_TOKEN"
$Variables = "FACTORY_APP_CLIENT_ID", "REVIEWER_APP_CLIENT_ID", "REVIEWER_APP_SLUG"
$ProjectNumber = 3
# Taken from the script itself, so the test checks the values the script really uses.
foreach ($name in "ReferenceOnlyFiles", "SkillsMainRuleset", "SkillsStableRuleset") {
    $assignment = $ast.EndBlock.Statements | Where-Object { $_ -is [System.Management.Automation.Language.AssignmentStatementAst] -and $_.Left.VariablePath.UserPath -eq $name }
    if (-not $assignment) { throw "FAIL setup-org.ps1 no longer sets `$$name" }
    . ([scriptblock]::Create($assignment.Extent.Text))
}

function Sort-Deep($o) {
    # Sorts dictionary keys all the way down, so two JSON bodies compare by content, not key order.
    if ($o -is [System.Collections.IDictionary]) { $h = [ordered]@{}; foreach ($k in ($o.Keys | Sort-Object)) { $h[$k] = Sort-Deep $o[$k] }; return $h }
    if ($o -is [System.Collections.IList]) { return @($o | ForEach-Object { Sort-Deep $_ }) }
    return $o
}
function ConvertTo-SortedJson($o) { Sort-Deep (ConvertTo-Json -InputObject $o -Depth 20 | ConvertFrom-Json -AsHashtable) | ConvertTo-Json -Depth 20 -Compress }

# --- 1. The organisation ruleset ---------------------------------------------

$NoSecurityAddOns = $false
$body = Get-RulesetBody -Organisation | ConvertTo-Json -Depth 20 | ConvertFrom-Json -Depth 20
if ($body.conditions.repository_property.include[0].name -ne "factory") { throw "FAIL no factory property condition" }
if ($Offline) { Write-Host "SKIP ruleset compared with the live repository ruleset (-Offline)" }
else {
    $live = Invoke-GhApi "repos/viktoria-loe/Agentic-SDLC/rulesets/27721238"
    $normalise = { param($rules) @($rules | Sort-Object type | ForEach-Object {
                $rule = $_ | ConvertTo-Json -Depth 20 | ConvertFrom-Json -AsHashtable
                if ($rule.type -eq "pull_request") { $rule.parameters.Remove("required_reviewers") }
                if ($rule.type -eq "required_status_checks") { $rule.parameters.required_status_checks = @($rule.parameters.required_status_checks | Sort-Object { $_.context }) }
                ConvertTo-SortedJson $rule }) -join "`n" }
    $a = & $normalise $live.rules; $b = & $normalise $body.rules
    if ($a -ne $b) { throw "FAIL ruleset rules differ from the live ruleset`nLIVE:`n$a`nOURS:`n$b" }
    if ((ConvertTo-SortedJson @($live.bypass_actors)) -ne (ConvertTo-SortedJson @($body.bypass_actors))) { throw "FAIL bypass actors differ" }
    Write-Host "PASS ruleset rules and bypass match the live repository ruleset ($(@($body.rules).Count) rules)"
}

$NoSecurityAddOns = $true
$lean = Get-RulesetBody -Organisation
$checks = @(($lean.rules | Where-Object type -EQ required_status_checks).parameters.required_status_checks.context)
if ("code_scanning" -in @($lean.rules.type) -or "dependency-review" -in $checks -or $checks -notcontains "pr-shape") { throw "FAIL -NoSecurityAddOns kept a paid check" }
Write-Host "PASS -NoSecurityAddOns drops CodeQL and dependency review, keeps pr-shape"

# --- 1b. The skills repository's rulesets --------------------------------------

$PromoteAppId = 0
$skills = Get-SkillsRulesetBodies
$main = $skills | Where-Object { $_.conditions.ref_name.include -contains "refs/heads/main" }
$stable = $skills | Where-Object { $_.conditions.ref_name.include -contains "refs/heads/stable" }
if (-not $main -or -not $stable) { throw "FAIL expected one ruleset for main and one for stable" }
if ($Offline) { Write-Host "SKIP skills main ruleset compared with the live one (-Offline)" }
else {
    $live = Invoke-GhApi "repos/viktoria-loe/agentic-skills/rulesets/28406824"
    $a = & $normalise $live.rules; $b = & $normalise ($main | ConvertTo-Json -Depth 20 | ConvertFrom-Json -Depth 20).rules
    if ($a -ne $b) { throw "FAIL skills main rules differ from the live ruleset`nLIVE:`n$a`nOURS:`n$b" }
    if ((ConvertTo-SortedJson @($live.bypass_actors)) -ne (ConvertTo-SortedJson @($main.bypass_actors))) { throw "FAIL skills main bypass differs" }
    Write-Host "PASS skills main ruleset matches the live one on viktoria-loe/agentic-skills"
}
if ((@($stable.rules.type) -join ",") -ne "deletion" -or @($stable.bypass_actors).Count) { throw "FAIL without a promote App, stable should only be kept from deletion: $(@($stable.rules.type) -join ',')" }
Write-Host "PASS without a promote App, stable is only kept from deletion"

$PromoteAppId = 4242
$stable = Get-SkillsRulesetBodies | Where-Object { $_.conditions.ref_name.include -contains "refs/heads/stable" }
if ((@($stable.rules.type | Sort-Object) -join ",") -ne "deletion,non_fast_forward,update") { throw "FAIL locked stable rules: $(@($stable.rules.type) -join ',')" }
$bypass = @($stable.bypass_actors)
if ($bypass.Count -ne 1 -or $bypass[0].actor_type -ne "Integration" -or $bypass[0].actor_id -ne 4242 -or $bypass[0].bypass_mode -ne "always") { throw "FAIL locked stable bypass: $(ConvertTo-Json $bypass -Compress)" }
Write-Host "PASS with a promote App, stable is locked and only that App may move it"
$PromoteAppId = 0

# --- 2. The template's files, on a copy of this repository -------------------

$copy = Join-Path ([IO.Path]::GetTempPath()) "setup-org-tests-$(Get-Random)"
New-Item -ItemType Directory -Path $copy | Out-Null
try {
    Get-ChildItem -Force $root | Where-Object Name -NE ".git" | Copy-Item -Recurse -Destination $copy

    $warnings = Edit-OwnerNames $copy 3>&1 | Where-Object { $_ -is [System.Management.Automation.WarningRecord] }
    if ($warnings) { throw "FAIL the template still names the old owner outside the expected files: $warnings" }
    $expect = @{
        ".github/CODEOWNERS"                = "@phoenix/factory-owners"
        ".github/merge-policy.yml"          = "phoenix/agentic-skills"
        ".github/workflows/skills-sync.yml" = "phoenix/agentic-skills/.github/workflows/sync.yml@stable"
        "scripts/setup-labels.ps1"          = "phoenix/factory-template"
        "README.md"                         = "https://github.com/orgs/phoenix/projects/3"
    }
    foreach ($file in $expect.Keys) {
        $text = Get-Content -Raw (Join-Path $copy $file)
        if (-not $text.Contains($expect[$file])) { throw "FAIL $file lacks $($expect[$file])" }
        if ($file -ne "README.md" -and $text.Contains("viktoria-loe")) { throw "FAIL $file still names viktoria-loe" }
    }
    if (-not (Get-Content -Raw (Join-Path $copy ".github/merge-policy.yml")).Contains("  - phoenix/factory-owners")) { throw "FAIL hold_notify" }
    Write-Host "PASS owner names rewritten in 5 files"

    Remove-ReferenceOnlyFiles $copy
    foreach ($file in "docs/factory/SETUP.md", "docs/factory/github-quirks.md", "scripts/setup-org.ps1", "scripts/tests/setup-org.tests.ps1") { if (Test-Path (Join-Path $copy $file)) { throw "FAIL $file still in the template" } }
    if (-not (Test-Path (Join-Path $copy "scripts/tests/review-publish.test.mjs"))) { throw "FAIL the reviewer's test was left out of the template" }
    $readme = Get-Content -Raw (Join-Path $copy "docs/factory/README.md")
    if (-not $readme.Contains("(https://github.com/viktoria-loe/Agentic-SDLC/blob/master/docs/factory/SETUP.md)") -or $readme.Contains("](SETUP.md)")) { throw "FAIL README link" }
    if (-not $readme.Contains("(https://github.com/viktoria-loe/Agentic-SDLC/blob/master/docs/factory/github-quirks.md)") -or $readme.Contains("](github-quirks.md)")) { throw "FAIL README quirks link" }
    Write-Host "PASS template drops SETUP.md, the quirks register, setup-org.ps1 and its tests, keeps the reviewer's test, README links the reference's guide and register"
}
finally { Remove-Item -Recurse -Force $copy }

# --- 3. Workflow registration: live read -------------------------------------

if ($Offline) { Write-Host "SKIP live workflow read (-Offline)" }
else {
    # ai-bids-agentic-sdlc had its workflows registered by hand on 30 November.
    $left = Get-UnregisteredWorkflows "viktoria-loe/ai-bids-agentic-sdlc"
    if ($left.Count) { throw "FAIL ai-bids-agentic-sdlc shows unregistered workflows: $left" }
    Write-Host "PASS live: ai-bids-agentic-sdlc has no unregistered workflows"
}

# --- 4. The person-steps check (API mocked) ----------------------------------

function Invoke-GhApi { param([string]$Path, [string]$Method = "GET", $Body, [switch]$AllowNotFound)
    switch -Regex ($Path) {
        '^user$' { return [pscustomobject]@{ login = "owner" } }
        'memberships' { return [pscustomobject]@{ role = "admin" } }
        'teams/' { return $null }
        'actions/secrets' { return [pscustomobject]@{ secrets = @([pscustomobject]@{ name = "COPILOT_ASSIGN_TOKEN" }) } }
        'actions/variables' { return [pscustomobject]@{ variables = @() } }
    } }
try { Test-PersonSteps; throw "FAIL no error" } catch {
    $m = $_.Exception.Message
    if ($m -notmatch "team phoenix/factory-owners" -or $m -notmatch "FACTORY_APP_PRIVATE_KEY" -or $m -match "secret COPILOT_ASSIGN_TOKEN" -or $m -notmatch "REVIEWER_APP_SLUG") { throw "FAIL wrong message: $m" }
    Write-Host "PASS person-steps check stops and lists what is missing"
}
function Invoke-GhApi { param([string]$Path, [string]$Method = "GET", $Body, [switch]$AllowNotFound)
    switch -Regex ($Path) { '^user$' { return [pscustomobject]@{ login = "dev" } } 'memberships' { return [pscustomobject]@{ role = "member" } } } }
try { Test-PersonSteps; throw "FAIL no error" } catch {
    if ($_.Exception.Message -notmatch "not an owner") { throw "FAIL $($_.Exception.Message)" }
    Write-Host "PASS a non-owner is stopped"
}

# --- 5. Workflow registration (gh and git mocked) ----------------------------

$script:Cmdlet = [pscustomobject]@{}
$Cmdlet | Add-Member ScriptMethod ShouldProcess { param($target, $action) $script:asked += "$target : $action"; return $script:allow }
$script:files = "dispatcher.yml", "merge-gate.yml", "review.yml", "skills-sync.yml"
function Reset-Mocks([bool]$property, [string[]]$registered, [bool]$allow = $true) {
    $script:property = $property; $script:registered = $registered; $script:allow = $allow
    $script:gitCalls = @(); $script:asked = @(); $script:work = $null; $script:pushed = $false
}
function Invoke-GhApi { param([string]$Path, [string]$Method = "GET", $Body, [switch]$AllowNotFound)
    # $script: throughout: the functions under test have locals of the same names.
    switch -Regex ($Path) {
        'contents/\.github/workflows' {
            return @($script:files | ForEach-Object { [pscustomobject]@{ type = "file"; name = $_; path = ".github/workflows/$_" } }) +
            [pscustomobject]@{ type = "dir"; name = "x"; path = ".github/workflows/x" } }
        'actions/workflows' {
            $paths = if ($script:pushed) { $script:files } else { $script:registered }
            return [pscustomobject]@{ workflows = @($paths | ForEach-Object { [pscustomobject]@{ path = ".github/workflows/$_" } }) } }
        'properties/values' { return @([pscustomobject]@{ property_name = "factory"; value = ($script:property ? "true" : "false") }) }
        default { throw "FAIL unexpected API call $Path" }
    } }
function Invoke-Gh([string[]]$GhArgs) {
    if ($GhArgs[0] -ne "repo" -or $GhArgs[1] -ne "clone") { throw "FAIL unexpected gh $GhArgs" }
    $script:work = $GhArgs[3]
    New-Item -ItemType Directory -Force (Join-Path $script:work ".github/workflows") | Out-Null
    foreach ($f in $script:files) { Set-Content -NoNewline -Path (Join-Path $script:work ".github/workflows/$f") -Value "name: $f`n" }
}
function Invoke-Git([string[]]$GitArgs) { $script:gitCalls += , $GitArgs; if ($GitArgs -contains "push") { $script:pushed = $true } }
function Start-Sleep { }

Reset-Mocks $false @("review.yml", "merge-gate.yml")
Register-Workflows "phoenix/first-product" | Out-Null
$touched = @($gitCalls.Where({ $_ -contains "add" })[0] | Where-Object { $_ -like ".github/workflows/*" })
if (($touched -join ",") -ne ".github/workflows/dispatcher.yml,.github/workflows/skills-sync.yml") { throw "FAIL added $touched" }
foreach ($f in $script:files) {
    $text = Get-Content -Raw (Join-Path $work ".github/workflows/$f")
    $want = if ($f -in "dispatcher.yml", "skills-sync.yml") { "name: $f`n`n" } else { "name: $f`n" }
    if ($text -ne $want) { throw "FAIL $f content: $([regex]::Escape($text))" }
}
if (-not $gitCalls.Where({ $_ -contains "commit" })) { throw "FAIL no commit" }
$push = $gitCalls.Where({ $_ -contains "push" })[0]
if ($push[-1] -ne "master:master" -or $push[-2] -ne "https://github.com/phoenix/first-product.git") { throw "FAIL push $push" }
Remove-Item -Recurse -Force $work
Write-Host "PASS two unregistered: blank line added to those two only, one commit pushed to master"

Reset-Mocks $false $script:files
Register-Workflows "phoenix/first-product" | Out-Null
if ($work -or $gitCalls.Count) { throw "FAIL acted when all were registered" }
Write-Host "PASS all registered: nothing done"

Reset-Mocks $true @("review.yml")
$warnings = Register-Workflows "phoenix/first-product" 3>&1 | Where-Object { $_ -is [System.Management.Automation.WarningRecord] }
if ($gitCalls.Count -or -not ($warnings -match "pull request")) { throw "FAIL with the ruleset in force it pushed, or did not warn" }
Write-Host "PASS ruleset already applies: warns to use a pull request, pushes nothing"

Reset-Mocks $false @() $false
Register-Workflows "phoenix/first-product" | Out-Null
if ($work -or $gitCalls.Count -or -not ($asked -match "4 unregistered")) { throw "FAIL -WhatIf acted, or did not report: $asked" }
Write-Host "PASS -WhatIf: reports 4 unregistered, changes nothing"

Reset-Mocks $false @("review.yml")
Register-Workflows "phoenix/agentic-skills" "main" | Out-Null
$push = $gitCalls.Where({ $_ -contains "push" })[0]
if ($push[-1] -ne "main:main") { throw "FAIL the skills repository registration pushed $($push[-1])" }
Remove-Item -Recurse -Force $work
Write-Host "PASS the skills repository registers its workflows on main"

# --- 6. Protecting the skills repository (API mocked) -------------------------

function Reset-Protection([object[]]$existing, [string[]]$variables, [string[]]$secrets, [int]$appId, [bool]$allow = $true) {
    $script:existing = $existing; $script:repoVariables = $variables; $script:repoSecrets = $secrets
    $script:PromoteAppId = $appId; $script:allow = $allow; $script:calls = @(); $script:asked = @()
}
function Invoke-GhApi { param([string]$Path, [string]$Method = "GET", $Body, [switch]$AllowNotFound)
    $script:calls += [pscustomobject]@{ Path = $Path; Method = $Method; Body = $Body }
    switch -Regex ($Path) {
        '^repos/[^/]+/[^/]+$' { return [pscustomobject]@{ full_name = $Path.Substring(6) } }
        'rulesets\?' { return @($script:existing) }
        'actions/variables' { return [pscustomobject]@{ variables = @($script:repoVariables | ForEach-Object { [pscustomobject]@{ name = $_ } }) } }
        'actions/secrets' { return [pscustomobject]@{ secrets = @($script:repoSecrets | ForEach-Object { [pscustomobject]@{ name = $_ } }) } }
        'rulesets' { return [pscustomobject]@{ id = 1 } }
        default { throw "FAIL unexpected API call $Method $Path" }
    } }
$writes = { @($script:calls | Where-Object Method -In "POST", "PUT") }

Reset-Protection @() @() @() 0
Set-SkillsProtection | Out-Null
$w = & $writes
if ($w.Count -ne 2 -or ($w.Method | Sort-Object -Unique) -ne "POST") { throw "FAIL expected two new rulesets, got $($w.Method -join ',') on $($w.Path -join ',')" }
if ((@($w.Body.name) -join "|") -notmatch "main" -or (@($w.Body.name) -join "|") -notmatch "stable") { throw "FAIL ruleset names: $($w.Body.name)" }
Write-Host "PASS new skills repository: creates the main and stable rulesets"

Reset-Protection @([pscustomobject]@{ id = 7; name = $SkillsMainRuleset }, [pscustomobject]@{ id = 8; name = $SkillsStableRuleset }) @("PROMOTE_APP_CLIENT_ID") @("PROMOTE_APP_PRIVATE_KEY") 4242
Set-SkillsProtection | Out-Null
$w = & $writes
if (($w.Method -join ",") -ne "PUT,PUT" -or ($w.Path -join ",") -notmatch "rulesets/7" -or ($w.Path -join ",") -notmatch "rulesets/8") { throw "FAIL expected both rulesets updated in place: $($w.Method -join ',') $($w.Path -join ',')" }
$stableBody = ($w | Where-Object Path -Match "rulesets/8").Body
if (@($stableBody.bypass_actors)[0].actor_id -ne 4242) { throw "FAIL stable not locked to the promote App" }
Write-Host "PASS promote App set up: both rulesets updated in place, stable locked to the App"

Reset-Protection @() @() @("PROMOTE_APP_PRIVATE_KEY") 4242
$warnings = Set-SkillsProtection 3>&1 | Where-Object { $_ -is [System.Management.Automation.WarningRecord] }
$stableBody = (& $writes | Where-Object { $_.Body.name -eq $SkillsStableRuleset }).Body
if (-not ($warnings -match "PROMOTE_APP_CLIENT_ID") -or @($stableBody.bypass_actors).Count -or (@($stableBody.rules.type) -join ",") -ne "deletion") { throw "FAIL with the App's variable missing it should warn and only keep stable from deletion" }
Write-Host "PASS promote App not set up in the repository: warns, and stable is only kept from deletion (promote keeps working)"

Reset-Protection @() @() @() 0 $false
Set-SkillsProtection | Out-Null
if ((& $writes).Count -or -not ($asked -match "ruleset")) { throw "FAIL -WhatIf wrote or did not ask" }
Write-Host "PASS -WhatIf: reports the rulesets, writes nothing"
