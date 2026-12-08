#Requires -Version 7
<#
.SYNOPSIS
Tests the decisions in scripts/check-setup.ps1 without calling GitHub.

.DESCRIPTION
Loads the script's functions from its syntax tree (so nothing in it runs) and
checks the parts that decide PASS or FAIL. Each check prints PASS or throws
with FAIL.

.EXAMPLE
pwsh ./scripts/tests/check-setup.tests.ps1
#>
$ErrorActionPreference = "Stop"

$root = Resolve-Path (Join-Path $PSScriptRoot "../..")
$errors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $root "scripts/check-setup.ps1"), [ref]$null, [ref]$errors)
if ($errors) { throw "FAIL parse errors: $($errors -join '; ')" }
$functions = $ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)
foreach ($f in $functions) { . ([scriptblock]::Create($f.Extent.Text)) }
Write-Host "PASS parses, $($functions.Count) functions"

function Assert-Equal($actual, $wanted, [string]$what) {
    # A function returning an empty array returns $null in PowerShell; compare it as empty.
    if ($null -eq $actual -and $null -ne $wanted) { $actual = @() }
    if ((ConvertTo-Json @($actual) -Compress) -ne (ConvertTo-Json @($wanted) -Compress)) {
        throw "FAIL ${what}: got $(ConvertTo-Json @($actual) -Compress), wanted $(ConvertTo-Json @($wanted) -Compress)"
    }
}

# --- Skill frontmatter: the handoff bug, and the rules Check skills applies ---

$broken = "---`nname: handoff`ndescription: Write the handoff so a reviewer can judge it without asking: what changed.`n---`n`n# Handoff`n"
$fixed = "---`nname: handoff`ndescription: Write the handoff so a reviewer can judge it without asking - what changed.`n---`n`n# Handoff`n"
if (-not (Test-SkillFrontmatter "handoff" $broken)) { throw "FAIL the unquoted colon in handoff was not caught" }
Assert-Equal (Test-SkillFrontmatter "handoff" $fixed) @() "a valid skill"
if (-not ((Test-SkillFrontmatter "other" $fixed) -match "name")) { throw "FAIL a name that does not match its folder was not caught" }
if (-not (Test-SkillFrontmatter "handoff" "# no frontmatter")) { throw "FAIL a missing frontmatter was not caught" }
Write-Host "PASS skill frontmatter: catches the handoff colon, a wrong name and no frontmatter"

# --- The factory's workflows: callers ------------------------------------------

$selfCaller = "jobs:`n  gate:`n    uses: ./.github/workflows/factory-merge-gate.yml`n"
$productCaller = "jobs:`n  gate:`n    uses: acme/factory/.github/workflows/factory-merge-gate.yml@stable`n"
Assert-Equal (Get-FactoryFromCaller $selfCaller) "self" "the factory repository's own caller"
$from = Get-FactoryFromCaller $productCaller
Assert-Equal @($from.Repository, $from.Ref) @("acme/factory", "stable") "a factory repository's caller"
Assert-Equal (Get-FactoryFromCaller "jobs: {}") $null "a file that calls no factory workflow"
Assert-Equal (Get-CalledWorkflows $productCaller) @("factory-merge-gate.yml") "the workflow a caller uses"

$wanted = @{ "merge-gate.yml" = $selfCaller; "review.yml" = "    uses: ./.github/workflows/factory-review.yml`n" }
$good = @{ "merge-gate.yml" = $productCaller; "review.yml" = "    uses: acme/factory/.github/workflows/factory-review.yml@stable`n" }
Assert-Equal (Test-Callers $wanted $good "acme/factory") @() "callers that match"
$bad = @{ "merge-gate.yml" = $productCaller.Replace("@stable", "@master"); "review.yml" = $null }
$problems = Test-Callers $wanted $bad "acme/factory"
foreach ($want in "merge-gate.yml does not call acme/factory at stable", "review.yml is missing") {
    if ($want -notin $problems) { throw "FAIL expected '$want': $($problems -join ' | ')" }
}
$problems = Test-Callers $wanted @{ "merge-gate.yml" = $productCaller.Replace("factory-merge-gate", "factory-review"); "review.yml" = $good["review.yml"] } "acme/factory"
if (-not ($problems -match "merge-gate.yml does not call factory-merge-gate.yml")) { throw "FAIL a caller of the wrong workflow was not reported: $($problems -join ' | ')" }
$problems = Test-Callers $wanted @{ "merge-gate.yml" = $productCaller.Replace("acme/factory", "other/factory"); "review.yml" = $good["review.yml"] } "acme/factory"
if (-not ($problems -match "does not call acme/factory at stable")) { throw "FAIL a caller of another factory was not reported" }
Write-Host "PASS callers: the factory is named by merge-gate.yml; a missing caller, the wrong ref, the wrong workflow and another factory are reported"

# --- Labels --------------------------------------------------------------------

$labelsScript = "`$labels = @(`n    @{ Name = `"route:agent`"; Color = `"1D76DB`" }`n    @{ Name = `"hold`";        Color = `"B60205`" }`n)"
Assert-Equal (Get-LabelNames $labelsScript) @("route:agent", "hold") "label names"
Write-Host "PASS labels are read from setup-labels.ps1"

# --- Rules and the stack -------------------------------------------------------

$rules = @(
    [pscustomobject]@{ type = "pull_request" }
    [pscustomobject]@{ type = "required_status_checks"; parameters = [pscustomobject]@{ required_status_checks = @([pscustomobject]@{ context = "pr-shape" }, [pscustomobject]@{ context = "dependency-review" }) } }
)
Assert-Equal (Get-RequiredCheckNames $rules) @("pr-shape", "dependency-review") "required checks"
Assert-Equal (Get-RequiredCheckNames @([pscustomobject]@{ type = "deletion" })) @() "no required checks"
if (Test-HasStack "## How to verify work`n`n- Install: _TODO_`n") { throw "FAIL AGENTS.md with _TODO_ read as having a stack" }
if (-not (Test-HasStack "## How to verify work`n`n- Install: npm ci`n")) { throw "FAIL AGENTS.md with commands read as having no stack" }
Write-Host "PASS required checks and the stack are read correctly"

# --- A token that cannot see something --------------------------------------------

Assert-Equal (Get-StatusForError "gh api repos/acme/product/actions/secrets failed: HTTP 403: Resource not accessible by integration") "SKIP" "a workflow token refused"
Assert-Equal (Get-StatusForError "gh api repos/acme/product/actions/permissions/workflow failed: Must have admin rights to Repository. (HTTP 403)") "SKIP" "admin rights needed"
Assert-Equal (Get-StatusForError "gh api repos/acme/product/branches/master failed: HTTP 404: Not Found") "FAIL" "a missing branch"
Assert-Equal (Get-StatusForError "the security settings need admin access") "SKIP" "settings the token cannot see"
Write-Host "PASS what the token cannot see is skipped; what is missing still fails"

# --- The factory repository --------------------------------------------------------

$masterRules = @([pscustomobject]@{ type = "pull_request" })
$stableRules = @([pscustomobject]@{ type = "deletion" })
$workflows = ".github/workflows/promote.yml", ".github/workflows/merge-gate.yml"
$manifest = '{ "name": "agentic-sdlc", "owner": { "name": "x" }, "plugins": [ { "name": "agentic-sdlc", "source": "./.github" } ] }'
Assert-Equal (Test-FactoryRepository $masterRules $stableRules $workflows $manifest) @() "a protected factory repository"
$problems = Test-FactoryRepository @([pscustomobject]@{ type = "deletion" }) @() @(".github/workflows/merge-gate.yml") "not json"
foreach ($want in "pull request", "stable", "promote.yml", "marketplace") {
    if (-not ($problems -match $want)) { throw "FAIL an unprotected factory repository did not report '$want': $($problems -join ' | ')" }
}
if (-not ((Test-FactoryRepository $masterRules $stableRules $workflows '{ "name": "x", "plugins": [] }') -match "plugin")) { throw "FAIL a marketplace with no plugins was not reported" }
Write-Host "PASS the factory repository: master and stable protected, Promote to stable registered, its marketplace"

# --- Solo or team: who approves, from merge-policy.yml's people ----------------------

Assert-Equal (Get-PolicyPeople "mode: auto`npeople: solo        # solo | team`n") "solo" "people: solo"
Assert-Equal (Get-PolicyPeople "mode: auto`npeople: team`n") "team" "people: team"
Assert-Equal (Get-PolicyPeople "mode: auto`n") "team" "no people: line, read as team"
Assert-Equal (Get-PolicyPeople $null) "team" "no merge policy, read as team"
Assert-Equal (Get-PolicyPeople "people: duo`n") "duo" "an unknown value, kept so the check can name it"

$teamRule = [pscustomobject]@{ type = "pull_request"; parameters = [pscustomobject]@{ require_code_owner_review = $true; require_last_push_approval = $true } }
$soloRule = [pscustomobject]@{ type = "pull_request"; parameters = [pscustomobject]@{ require_code_owner_review = $false; require_last_push_approval = $false } }
Assert-Equal (Test-PeopleRule @($teamRule) "team") @() "a team repository with a second person's approval"
Assert-Equal (Test-PeopleRule @($soloRule) "solo") @() "a solo repository without it"
if (-not ((Test-PeopleRule @($teamRule) "solo") -match "solo")) { throw "FAIL a solo repository that still asks for a second person was not reported" }
if (-not ((Test-PeopleRule @($soloRule) "team") -match "team")) { throw "FAIL a team repository that asks for no second person was not reported" }
if (-not ((Test-PeopleRule @($teamRule) "duo") -match "solo or team")) { throw "FAIL an unknown people value was not reported" }
if (-not (Test-PeopleRule @() "team")) { throw "FAIL no pull request rule was not reported" }
Write-Host "PASS solo or team: the ruleset's approvals match people: in merge-policy.yml, and a missing value is team"

# --- The linked Project ------------------------------------------------------------

Assert-Equal (Get-ProjectStatus @("Factory") $true) "PASS" "a linked Project"
Assert-Equal (Get-ProjectStatus @() $false) "FAIL" "no Project, seen by a person"
Assert-Equal (Get-ProjectStatus @() $true) "SKIP" "no Project seen by a workflow token, which cannot see Projects"
Write-Host "PASS a workflow token that sees no Project skips the check instead of failing it"

# --- The board's Needs a person view (ai-bids' copy left out merge:person until 8 December) ---

$full = 'is:open label:"status:triage","status:needs-grilling","status:blocked","needs-person","merge:person"'
$aiBidsBefore = 'is:open label:"status:triage","status:needs-grilling","status:blocked","needs-person"'
Assert-Equal (Get-MissingViewLabels $full) @() "a view with every label"
Assert-Equal (Get-MissingViewLabels $aiBidsBefore) @("merge:person") "ai-bids' view before 8 December"
Assert-Equal (Get-MissingViewLabels 'is:open label:status:triage,needs-person') @("status:needs-grilling", "status:blocked", "merge:person") "unquoted labels count; the others are missing"
Assert-Equal (Get-MissingViewLabels 'is:open label:"needs-person-later"') @("status:triage", "status:needs-grilling", "status:blocked", "needs-person", "merge:person") "a longer label does not stand in for needs-person"
Assert-Equal (Get-MissingViewLabels "") @("status:triage", "status:needs-grilling", "status:blocked", "needs-person", "merge:person") "an empty filter misses every label"
Write-Host "PASS the Needs a person view: every label it must show, and which are missing"
