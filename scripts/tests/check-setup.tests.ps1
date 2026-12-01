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

# --- Copied files: what counts as behind the reference ------------------------

$expected = ".github/CODEOWNERS", "scripts/setup-labels.ps1"
$names = "acme/factory", "acme/product", "acme"
$wf = "name: Mark ready`non: push`n"
if (-not (Test-SameApartFromExpected ".github/workflows/mark-ready.yml" "$wf`n" $wf $names $expected)) { throw "FAIL a registration blank line counted as a difference" }
if (-not (Test-SameApartFromExpected ".github/workflows/mark-ready.yml" ($wf -replace "`n", "`r`n") $wf $names $expected)) { throw "FAIL line endings counted as a difference" }
if (Test-SameApartFromExpected ".github/workflows/mark-ready.yml" "name: Mark ready`non: pull_request`n" $wf $names $expected) { throw "FAIL a real change was missed" }
$ours = "param(`n    [string]`$Repo = `"acme/product`"`n)`n`$labels = 1`n"
$theirs = "param(`n    [string]`$Repo = `"acme/factory`"`n)`n`$labels = 1`n"
if (-not (Test-SameApartFromExpected "scripts/setup-labels.ps1" $ours $theirs $names $expected)) { throw "FAIL an owner-name line in an expected file counted as a difference" }
if (Test-SameApartFromExpected "scripts/setup-labels.ps1" ($ours -replace "labels = 1", "labels = 2") $theirs $names $expected) { throw "FAIL a real change in an expected file was missed" }
if (Test-SameApartFromExpected ".github/workflows/review.yml" "uses: acme/x@1`n" "uses: acme/x@2`n" $names $expected) { throw "FAIL an owner-name line outside the expected files was ignored" }
$readmeOurs = "See [AGENTS.md](../../AGENTS.md). To build the factory, see [SETUP.md](https://github.com/acme/factory/blob/master/docs/factory/SETUP.md).`n"
$readmeTheirs = "See [AGENTS.md](../../AGENTS.md). To build the factory, see [SETUP.md](SETUP.md).`n"
if (-not (Test-SameApartFromExpected "docs/factory/README.md" $readmeOurs $readmeTheirs $names (".github/CODEOWNERS", "docs/factory/README.md"))) { throw "FAIL the SETUP.md link in docs/factory/README.md counted as a difference" }
$quirksOurs = "Evidence: [github-quirks.md](https://github.com/acme/factory/blob/master/docs/factory/github-quirks.md).`n"
$quirksTheirs = "Evidence: [github-quirks.md](github-quirks.md).`n"
if (-not (Test-SameApartFromExpected "docs/factory/README.md" $quirksOurs $quirksTheirs $names (".github/CODEOWNERS", "docs/factory/README.md"))) { throw "FAIL the quirks register link in docs/factory/README.md counted as a difference" }
Write-Host "PASS copied files: blank lines, line endings and owner names in the expected files are allowed; real changes are not"

# --- Where the reference is ----------------------------------------------------

Assert-Equal (Get-ReferenceFromReadme "To build the factory, see [SETUP.md](SETUP.md).") "self" "the reference's own README"
Assert-Equal (Get-ReferenceFromReadme "see [SETUP.md](https://github.com/acme/factory/blob/master/docs/factory/SETUP.md).") "acme/factory" "a copy's README"
Assert-Equal (Get-ReferenceFromReadme "no link here") $null "a README without the link"
Write-Host "PASS the reference is read from docs/factory/README.md"

# --- Lists read from other files ----------------------------------------------

$labelsScript = "`$labels = @(`n    @{ Name = `"route:agent`"; Color = `"1D76DB`" }`n    @{ Name = `"hold`";        Color = `"B60205`" }`n)"
Assert-Equal (Get-LabelNames $labelsScript) @("route:agent", "hold") "label names"
$setupOrg = "`$PropertyName = `"factory`"`n`$ReferenceOnlyFiles = `"docs/factory/SETUP.md`", `"scripts/setup-org.ps1`"`n"
Assert-Equal (Get-ReferenceOnlyFiles $setupOrg) @("docs/factory/SETUP.md", "scripts/setup-org.ps1") "reference-only files"
$policy = "mode: auto`nskills_repository: acme/agentic-skills  # a comment`n"
Assert-Equal (Get-PolicyValue $policy "skills_repository") "acme/agentic-skills" "the skills repository"
Write-Host "PASS labels, reference-only files and the skills repository are read from their own files"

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

# --- The skills repository ---------------------------------------------------------

$mainRules = @([pscustomobject]@{ type = "pull_request" }, [pscustomobject]@{ type = "required_status_checks"; parameters = [pscustomobject]@{ required_status_checks = @([pscustomobject]@{ context = "check" }) } })
$stableRules = @([pscustomobject]@{ type = "deletion" })
$workflows = ".github/workflows/check.yml", ".github/workflows/promote.yml", ".github/workflows/sync.yml"
$manifest = '{ "name": "agentic-skills", "owner": { "name": "x" }, "plugins": [ { "name": "agentic-skills", "source": "./" } ] }'
Assert-Equal (Test-SkillsRepository $mainRules $stableRules $workflows $manifest) @() "a protected skills repository"
$problems = Test-SkillsRepository @([pscustomobject]@{ type = "deletion" }) @() @(".github/workflows/check.yml") "not json"
foreach ($want in "pull request", "check", "stable", "promote.yml", "sync.yml", "marketplace") {
    if (-not ($problems -match $want)) { throw "FAIL an unprotected skills repository did not report '$want': $($problems -join ' | ')" }
}
if (-not ((Test-SkillsRepository $mainRules $stableRules $workflows '{ "name": "x", "plugins": [] }') -match "plugin")) { throw "FAIL a marketplace with no plugins was not reported" }
Write-Host "PASS the skills repository: its rulesets, its three workflows and its marketplace"

# --- The linked Project ------------------------------------------------------------

Assert-Equal (Get-ProjectStatus @("Factory") $true) "PASS" "a linked Project"
Assert-Equal (Get-ProjectStatus @() $false) "FAIL" "no Project, seen by a person"
Assert-Equal (Get-ProjectStatus @() $true) "SKIP" "no Project seen by a workflow token, which cannot see Projects"
Write-Host "PASS a workflow token that sees no Project skips the check instead of failing it"
