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

# The script's settings, as its param block and top lines would set them for -Org example-org.
$gh = (Get-Command gh -ErrorAction SilentlyContinue)?.Source ?? "C:\Program Files\GitHub CLI\gh.exe"
$Org = "example-org"; $Team = "factory-owners"; $FactoryRepo = "factory"; $TemplateRepo = "factory-template"
$SourceFactory = "viktoria-loe/Agentic-SDLC"; $SourceOwner = "viktoria-loe"
$PropertyName = "factory"; $RulesetName = "factory default branch"; $GitHubActionsAppId = 15368
$Secrets = "FACTORY_APP_PRIVATE_KEY", "REVIEWER_APP_PRIVATE_KEY", "COPILOT_ASSIGN_TOKEN", "COPILOT_REVIEW_TOKEN"
$Variables = "FACTORY_APP_CLIENT_ID", "REVIEWER_APP_CLIENT_ID", "REVIEWER_APP_SLUG"
# Taken from the script itself, so the test checks the values the script really uses.
foreach ($name in "StableRuleset", "Secrets") {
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
# The live ruleset is this repository's own, so it is built with this repository's people: (solo or team).
$ownPeople = if ((Get-Content -Raw (Join-Path $root ".github/merge-policy.yml")) -match '(?m)^people:[ \t]*(solo|team)\b') { $Matches[1] } else { "team" }
$body = Get-RulesetBody -Organisation -People $ownPeople | ConvertTo-Json -Depth 20 | ConvertFrom-Json -Depth 20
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

$NoSecurityAddOns = $false
$teamBody = Get-RulesetBody | ConvertTo-Json -Depth 20 | ConvertFrom-Json -AsHashtable
$soloBody = Get-RulesetBody -People solo | ConvertTo-Json -Depth 20 | ConvertFrom-Json -AsHashtable
$teamPr = ($teamBody.rules | Where-Object { $_.type -eq "pull_request" }).parameters
$soloPr = ($soloBody.rules | Where-Object { $_.type -eq "pull_request" }).parameters
if (-not $teamPr.require_code_owner_review -or -not $teamPr.require_last_push_approval) { throw "FAIL team does not ask for a second person's approval" }
if ($soloPr.require_code_owner_review -or $soloPr.require_last_push_approval) { throw "FAIL solo still asks for a second person's approval" }
foreach ($p in $teamPr, $soloPr) { $p.Remove("require_code_owner_review"); $p.Remove("require_last_push_approval") }
if ((ConvertTo-SortedJson $teamBody) -ne (ConvertTo-SortedJson $soloBody)) { throw "FAIL solo changes more than the two approval rules" }
try { Get-RulesetBody -People duo | Out-Null; throw "FAIL an unknown people value was accepted" } catch { if ($_.Exception.Message -like "FAIL*") { throw } }
Write-Host "PASS solo drops only the code owner review and last-push approval; team keeps them; anything else is refused"

# --- 1b. The factory repository's stable ruleset ------------------------------

$PromoteAppId = 0
$stable = Get-StableRulesetBody
if ($stable.conditions.ref_name.include -notcontains "refs/heads/stable") { throw "FAIL the ruleset is not on stable" }
if ((@($stable.rules.type) -join ",") -ne "deletion" -or @($stable.bypass_actors).Count) { throw "FAIL without a promote App, stable should only be kept from deletion: $(@($stable.rules.type) -join ',')" }
Write-Host "PASS without a promote App, stable is only kept from deletion"

$PromoteAppId = 4242
$stable = Get-StableRulesetBody
if ((@($stable.rules.type | Sort-Object) -join ",") -ne "deletion,non_fast_forward,update") { throw "FAIL locked stable rules: $(@($stable.rules.type) -join ',')" }
$bypass = @($stable.bypass_actors)
if ($bypass.Count -ne 1 -or $bypass[0].actor_type -ne "Integration" -or $bypass[0].actor_id -ne 4242 -or $bypass[0].bypass_mode -ne "always") { throw "FAIL locked stable bypass: $(ConvertTo-Json $bypass -Compress)" }
Write-Host "PASS with a promote App, stable is locked and only that App may move it"
$PromoteAppId = 0

# --- 2. The workflows: each factory workflow has a caller ---------------------

$workflows = Join-Path $root ".github/workflows"
$reusable = @(Get-ChildItem $workflows -Filter "factory-*.yml" | ForEach-Object Name)
$called = @(Get-ChildItem $workflows -Filter *.yml | ForEach-Object {
        [regex]::Matches((Get-Content -Raw $_.FullName), 'uses: \./\.github/workflows/(factory-[\w-]+\.yml)') | ForEach-Object { $_.Groups[1].Value } } | Sort-Object -Unique)
$uncalled = @($reusable | Where-Object { $_ -notin $called })
$missing = @($called | Where-Object { $_ -notin $reusable })
if ($uncalled -or $missing) { throw "FAIL reusable workflows without a caller: $($uncalled -join ', '); callers of missing files: $($missing -join ', ')" }
foreach ($name in $reusable) {
    $text = Get-Content -Raw (Join-Path $workflows $name)
    if ($text -notmatch '(?m)^on:\s*\n\s+workflow_call:') { throw "FAIL $name is not only a reusable workflow (on: workflow_call)" }
    if ($text -match '(?m)^concurrency:') { throw "FAIL $name has a concurrency group; it belongs in its caller, or the two block each other" }
    if ($text -match '\$\{\{\s*vars\.') { throw "FAIL $name reads vars; a called workflow gets them as inputs from its caller" }
}
Write-Host "PASS each of the $($reusable.Count) factory workflows is reusable only, has one caller, no concurrency group and no vars"

# --- 2b. The board to copy ----------------------------------------------------

$p = Get-ProjectSource "example-org/7"
if ($p.Owner -ne "example-org" -or $p.Number -ne 7) { throw "FAIL board source: $($p | ConvertTo-Json -Compress)" }
if (Get-ProjectSource "") { throw "FAIL an empty board source gave one" }
if (Get-ProjectSource "example-org/projects/7") { throw "FAIL a URL is not owner/number" }
Write-Host "PASS the board to copy is read as owner/number"

# --- 3. The template's files, from a copy of this repository ------------------

$copy = Join-Path ([IO.Path]::GetTempPath()) "setup-org-tests-$(Get-Random)"
$template = Join-Path ([IO.Path]::GetTempPath()) "setup-org-template-$(Get-Random)"
New-Item -ItemType Directory -Path $copy, $template | Out-Null
try {
    Get-ChildItem -Force $root | Where-Object Name -NE ".git" | Copy-Item -Recurse -Destination $copy

    $warnings = New-TemplateFiles $copy $template "example-org/factory" 3>&1 | Where-Object { $_ -is [System.Management.Automation.WarningRecord] }
    if ($warnings) { throw "FAIL the template still names the reference's owner: $warnings" }
    $files = @(Get-ChildItem -Recurse -File -Force $template | ForEach-Object { [IO.Path]::GetRelativePath($template, $_.FullName) -replace '\\', '/' })

    foreach ($want in "AGENTS.md", ".github/CODEOWNERS", ".github/merge-policy.yml", ".github/workflows/pr-shape.yml", ".github/workflows/dependency-review.yml",
        ".github/workflows/review.yml", ".github/workflows/merge-gate.yml", ".github/workflows/skills-sync.yml", ".github/ISSUE_TEMPLATE/agent-task.yml", "docs/factory/README.md") {
        if ($want -notin $files) { throw "FAIL the template lacks $want" }
    }
    $leaked = @($files | Where-Object { $_ -match '^\.github/workflows/factory-|^\.github/workflows/(tests|promote)\.yml$|^\.github/skills/|^\.github/\.claude-plugin/|^\.claude-plugin/|^scripts/|^docs/factory/(SETUP|github-quirks)\.md$' })
    if ($leaked) { throw "FAIL the template carries the factory's own files: $($leaked -join ', ')" }
    Write-Host "PASS template: its own settings and documents, the two required checks and the callers; no logic, skills, scripts or guide ($($files.Count) files)"

    $callers = @($files | Where-Object { $_ -like ".github/workflows/*" -and $_ -notmatch 'pr-shape|dependency-review' })
    foreach ($file in $callers) {
        $text = Get-Content -Raw (Join-Path $template $file)
        if ($text -match 'uses: \./') { throw "FAIL $file still calls a local workflow" }
        if ($text -notmatch 'uses: example-org/factory/\.github/workflows/factory-[\w-]+\.yml@stable') { throw "FAIL $file does not call the factory repository at stable" }
    }
    Write-Host "PASS each of the $($callers.Count) callers calls example-org/factory's workflow at stable"

    $owners = Get-Content -Raw (Join-Path $template ".github/CODEOWNERS")
    $policy = Get-Content -Raw (Join-Path $template ".github/merge-policy.yml")
    if (-not $owners.Contains("@example-org/factory-owners") -or $owners.Contains("viktoria-loe")) { throw "FAIL CODEOWNERS: $owners" }
    if (-not $policy.Contains("  - example-org/factory-owners") -or $policy.Contains("viktoria-loe")) { throw "FAIL hold_notify: $policy" }
    $readme = Get-Content -Raw (Join-Path $template "docs/factory/README.md")
    foreach ($name in "SETUP.md", "github-quirks.md") {
        if (-not $readme.Contains("(https://github.com/example-org/factory/blob/master/docs/factory/$name)") -or $readme.Contains("]($name)")) { throw "FAIL README link to $name" }
    }
    Write-Host "PASS the team is in CODEOWNERS and hold_notify, and the factory README links example-org/factory's guide and register"

    $People = "solo"
    $dir = Join-Path ([IO.Path]::GetTempPath()) "setup-org-people-$(Get-Random)"
    New-Item -ItemType Directory -Path (Join-Path $dir ".github") -Force | Out-Null
    Copy-Item (Join-Path $root ".github/CODEOWNERS"), (Join-Path $root ".github/merge-policy.yml") (Join-Path $dir ".github")
    Edit-OwnerNames $dir
    $soloPolicy = Get-Content -Raw (Join-Path $dir ".github/merge-policy.yml")
    Remove-Item -Recurse -Force $dir
    $People = $null
    if ($policy -notmatch '(?m)^people: team\b') { throw "FAIL the template's merge policy is not people: team by default" }
    if ($soloPolicy -notmatch '(?m)^people: solo\b') { throw "FAIL -People solo was not written into the template's merge policy" }
    Write-Host "PASS the template's merge policy says people: team by default, and people: solo when chosen"
}
finally { Remove-Item -Recurse -Force $copy, $template }

# --- 3b. A personal project's files (new-project-files.ps1) -------------------

$project = Join-Path ([IO.Path]::GetTempPath()) "setup-org-personal-$(Get-Random)"
New-Item -ItemType Directory -Path $project | Out-Null
try {
    Set-Content -Path (Join-Path $project "README.md") -Value "# my-project`n" -NoNewline
    & (Join-Path $root "scripts/new-project-files.ps1") -Dest $project 6>$null | Out-Null
    if ((Get-Content -Raw (Join-Path $project "README.md")) -ne "# my-project`n") { throw "FAIL the project's own README was overwritten" }
    $review = Get-Content -Raw (Join-Path $project ".github/workflows/review.yml")
    if ($review -notmatch 'uses: viktoria-loe/Agentic-SDLC/\.github/workflows/factory-review\.yml@stable') { throw "FAIL review.yml does not call the factory at stable" }
    $files = @(Get-ChildItem -Recurse -File -Force $project | ForEach-Object { [IO.Path]::GetRelativePath($project, $_.FullName) -replace '\\', '/' })
    if (@($files | Where-Object { $_ -match '^\.github/workflows/factory-|^scripts/|^\.github/skills/' })) { throw "FAIL the project got the factory's own files" }
    if (-not (Get-Content -Raw (Join-Path $project "docs/factory/README.md")).Contains("(https://github.com/viktoria-loe/Agentic-SDLC/blob/master/docs/factory/SETUP.md)")) { throw "FAIL the factory README does not link the factory's guide" }
    if (-not (Get-Content -Raw (Join-Path $project ".github/CODEOWNERS")).Contains("@viktoria-loe")) { throw "FAIL CODEOWNERS should keep the owner on a personal account" }
    Write-Host "PASS personal project: the template's files and callers at stable, its own README kept, no logic or scripts ($($files.Count) files)"
}
finally { Remove-Item -Recurse -Force $project }

# --- 4. Workflow registration: live read -------------------------------------

if ($Offline) { Write-Host "SKIP live workflow read (-Offline)" }
else {
    # ai-bids-agentic-sdlc had its workflows registered by hand on 30 November.
    $left = Get-UnregisteredWorkflows "viktoria-loe/ai-bids-agentic-sdlc"
    if ($left.Count) { throw "FAIL ai-bids-agentic-sdlc shows unregistered workflows: $left" }
    Write-Host "PASS live: ai-bids-agentic-sdlc has no unregistered workflows"
}

# --- 5. The person-steps check (API mocked) ----------------------------------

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
    if ($m -notmatch "team example-org/factory-owners" -or $m -notmatch "FACTORY_APP_PRIVATE_KEY" -or $m -match "secret COPILOT_ASSIGN_TOKEN" -or $m -notmatch "REVIEWER_APP_SLUG") { throw "FAIL wrong message: $m" }
    Write-Host "PASS person-steps check stops and lists what is missing"
}
function Invoke-GhApi { param([string]$Path, [string]$Method = "GET", $Body, [switch]$AllowNotFound)
    switch -Regex ($Path) { '^user$' { return [pscustomobject]@{ login = "dev" } } 'memberships' { return [pscustomobject]@{ role = "member" } } } }
try { Test-PersonSteps; throw "FAIL no error" } catch {
    if ($_.Exception.Message -notmatch "not an owner") { throw "FAIL $($_.Exception.Message)" }
    Write-Host "PASS a non-owner is stopped"
}

# --- 6. Workflow registration (gh and git mocked) ----------------------------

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
Register-Workflows "example-org/first-product" | Out-Null
$touched = @($gitCalls.Where({ $_ -contains "add" })[0] | Where-Object { $_ -like ".github/workflows/*" })
if (($touched -join ",") -ne ".github/workflows/dispatcher.yml,.github/workflows/skills-sync.yml") { throw "FAIL added $touched" }
foreach ($f in $script:files) {
    $text = Get-Content -Raw (Join-Path $work ".github/workflows/$f")
    $want = if ($f -in "dispatcher.yml", "skills-sync.yml") { "name: $f`n`n" } else { "name: $f`n" }
    if ($text -ne $want) { throw "FAIL $f content: $([regex]::Escape($text))" }
}
if (-not $gitCalls.Where({ $_ -contains "commit" })) { throw "FAIL no commit" }
$push = $gitCalls.Where({ $_ -contains "push" })[0]
if ($push[-1] -ne "master:master" -or $push[-2] -ne "https://github.com/example-org/first-product.git") { throw "FAIL push $push" }
Remove-Item -Recurse -Force $work
Write-Host "PASS two unregistered: blank line added to those two only, one commit pushed to master"

Reset-Mocks $false $script:files
Register-Workflows "example-org/first-product" | Out-Null
if ($work -or $gitCalls.Count) { throw "FAIL acted when all were registered" }
Write-Host "PASS all registered: nothing done"

Reset-Mocks $true @("review.yml")
$warnings = Register-Workflows "example-org/first-product" 3>&1 | Where-Object { $_ -is [System.Management.Automation.WarningRecord] }
if ($gitCalls.Count -or -not ($warnings -match "pull request")) { throw "FAIL with the ruleset in force it pushed, or did not warn" }
Write-Host "PASS ruleset already applies: warns to use a pull request, pushes nothing"

Reset-Mocks $false @() $false
Register-Workflows "example-org/first-product" | Out-Null
if ($work -or $gitCalls.Count -or -not ($asked -match "4 unregistered")) { throw "FAIL -WhatIf acted, or did not report: $asked" }
Write-Host "PASS -WhatIf: reports 4 unregistered, changes nothing"

Reset-Mocks $false @("review.yml")
Register-Workflows "example-org/factory" "main" | Out-Null
$push = $gitCalls.Where({ $_ -contains "push" })[0]
if ($push[-1] -ne "main:main") { throw "FAIL a registration on main pushed $($push[-1])" }
Remove-Item -Recurse -Force $work
Write-Host "PASS a repository whose default branch is not master registers its workflows there"

# --- 7. Protecting the factory repository (API mocked) ------------------------

function Reset-Protection([object[]]$existing, [string[]]$variables, [string[]]$secrets, [int]$appId, [bool]$allow = $true, [string]$property = "true") {
    $script:existing = $existing; $script:repoVariables = $variables; $script:repoSecrets = $secrets; $script:property = $property
    $script:PromoteAppId = $appId; $script:allow = $allow; $script:calls = @(); $script:asked = @()
}
function Invoke-GhApi { param([string]$Path, [string]$Method = "GET", $Body, [switch]$AllowNotFound)
    $script:calls += [pscustomobject]@{ Path = $Path; Method = $Method; Body = $Body }
    switch -Regex ($Path) {
        '^repos/[^/]+/[^/]+$' { return [pscustomobject]@{ full_name = $Path.Substring(6) } }
        '^repos/.*/properties/values' { return @([pscustomobject]@{ property_name = "factory"; value = $script:property }) }
        '^orgs/.*/properties/values' { return $null }
        'rulesets\?' { return @($script:existing) }
        'actions/variables' { return [pscustomobject]@{ variables = @($script:repoVariables | ForEach-Object { [pscustomobject]@{ name = $_ } }) } }
        'actions/secrets' { return [pscustomobject]@{ secrets = @($script:repoSecrets | ForEach-Object { [pscustomobject]@{ name = $_ } }) } }
        'rulesets' { return [pscustomobject]@{ id = 1 } }
        default { throw "FAIL unexpected API call $Method $Path" }
    } }
$writes = { @($script:calls | Where-Object Method -In "POST", "PUT", "PATCH") }

Reset-Protection @() @() @() 0 $true "false"
Set-CentralProtection | Out-Null
$w = & $writes
if (($w.Method -join ",") -ne "PATCH,POST" -or $w[0].Body.properties[0].value -ne "true" -or $w[1].Body.name -ne $StableRuleset) { throw "FAIL expected factory set to true and a new stable ruleset, got $($w.Method -join ',') on $($w.Path -join ',')" }
Write-Host "PASS new factory repository: factory set to true (the organisation ruleset covers master), the stable ruleset created"

Reset-Protection @([pscustomobject]@{ id = 8; name = $StableRuleset }) @("PROMOTE_APP_CLIENT_ID") @("PROMOTE_APP_PRIVATE_KEY") 4242
Set-CentralProtection | Out-Null
$w = & $writes
if (($w.Method -join ",") -ne "PUT" -or $w[0].Path -notmatch "rulesets/8" -or @($w[0].Body.bypass_actors)[0].actor_id -ne 4242) { throw "FAIL expected the stable ruleset updated in place and locked to the App: $($w.Method -join ',') $($w.Path -join ',')" }
Write-Host "PASS promote App set up: the stable ruleset updated in place, locked to the App"

Reset-Protection @() @() @("PROMOTE_APP_PRIVATE_KEY") 4242
$warnings = Set-CentralProtection 3>&1 | Where-Object { $_ -is [System.Management.Automation.WarningRecord] }
$stableBody = (& $writes | Where-Object { $_.Body.name -eq $StableRuleset }).Body
if (-not ($warnings -match "PROMOTE_APP_CLIENT_ID") -or @($stableBody.bypass_actors).Count -or (@($stableBody.rules.type) -join ",") -ne "deletion") { throw "FAIL with the App's variable missing it should warn and only keep stable from deletion" }
Write-Host "PASS promote App not set up in the repository: warns, and stable is only kept from deletion (promote keeps working)"

Reset-Protection @() @() @() 0 $false "false"
Set-CentralProtection | Out-Null
if ((& $writes).Count -or -not ($asked -match "ruleset")) { throw "FAIL -WhatIf wrote or did not ask" }
Write-Host "PASS -WhatIf: reports the property and the ruleset, writes nothing"
