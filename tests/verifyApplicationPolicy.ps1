# Copyright (C) 2026-2027 Nobuto Kaitoh
# SPDX-License-Identifier: GPL-3.0-or-later
# This file is part of yamada. See LICENSE for the license text.

<#
.SYNOPSIS
Verifies application policy validation and complete catalog promotion.
.DESCRIPTION
Uses an independent temporary ledger copy. Source ledgers and packaged catalog
files are never modified by this verification.
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$projectRoot = Split-Path -Parent $PSScriptRoot
$toolRoot = Join-Path $projectRoot 'dev/component-data'
$surface = [string]([IO.File]::ReadAllText((Join-Path $toolRoot 'releases.json')) | ConvertFrom-Json).surfaceRelease
. (Join-Path $toolRoot 'ApplicationPolicy.ps1')

function Assert-Condition {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw $Message }
}

function Assert-PolicyFailure {
    param([scriptblock]$Action)
    $failed = $false
    try { & $Action | Out-Null }
    catch { $failed = $true }
    Assert-Condition $failed 'An invalid application policy was accepted.'
}

# The ledger schema keeps its own enums; they must accept exactly the shared vocabulary, in any order.
function Get-SchemaEnums {
    param([object]$Node, [string]$Name)
    if ($Node -is [pscustomobject]) {
        foreach ($property in $Node.PSObject.Properties) {
            if ($property.Name -ceq $Name -and $property.Value -is [pscustomobject] -and $null -ne $property.Value.PSObject.Properties['enum']) {
                , @($property.Value.enum)
            }
            Get-SchemaEnums $property.Value $Name
        }
    }
    elseif ($Node -is [array]) {
        foreach ($item in $Node) { Get-SchemaEnums $item $Name }
    }
}
$ledgerSchema = [IO.File]::ReadAllText((Join-Path $toolRoot "$surface/schema.json")) | ConvertFrom-Json
foreach ($pair in @(@('effect', $script:EffectKinds), @('orderRequiredBy', $script:OrderRequirements))) {
    $enums = @(Get-SchemaEnums $ledgerSchema $pair[0])
    Assert-Condition ($enums.Count -gt 0) "The ledger schema has no $($pair[0]) enum."
    foreach ($enum in $enums) {
        Assert-Condition ((@($enum | Sort-Object -CaseSensitive) -join ',') -ceq (@($pair[1] | Sort-Object -CaseSensitive) -join ',')) "The ledger schema $($pair[0]) enum differs from application-effects.json."
    }
}

# Cover normalization and invalid symbols independently of the generator.
# An omitted status is rejected; an explicit unknown keeps the conservative whole-surface range.
Assert-PolicyFailure { ConvertTo-ApplicationPolicy ([pscustomobject]@{}) }
$unknownPolicy = ConvertTo-ApplicationPolicy ([pscustomobject]@{ effectStatus = 'unknown' })
Assert-Condition ($null -eq $unknownPolicy.PSObject.Properties['nameValue'] -and $unknownPolicy.valuePolicy -ceq 'none' -and
    $unknownPolicy.affectedPaths -ceq 'all' -and $unknownPolicy.effectStatus -ceq 'unknown') 'An unknown policy did not retain conservative defaults.'
$reviewedNone = ConvertTo-ApplicationPolicy ([pscustomobject]@{ effectStatus = 'unsupported'; affectedPaths = @() })
Assert-Condition ($reviewedNone.affectedPaths.Count -eq 0) 'An explicit empty range was widened.'
$unresolved = ConvertTo-ApplicationPolicy ([pscustomobject]@{
    effectStatus = 'unsupported'; affectedPaths = @('Value'); effectReason = 'Owned fixture boundary.'
})
Assert-Condition ($unresolved.effectStatus -ceq 'unsupported' -and $unresolved.affectedPaths[0] -ceq 'Value') 'Effect coverage was lost.'
Assert-PolicyFailure { ConvertTo-ApplicationPolicy ([pscustomobject]@{ effectStatus = 'approved' }) }
Assert-PolicyFailure { ConvertTo-ApplicationPolicy ([pscustomobject]@{ effectStatus = 'modeled'; affectedPaths = @('Value','Value') }) }
Assert-PolicyFailure { Test-ApplicationPolicies @([pscustomobject]@{
    path = 'A'; application = [pscustomobject]@{ effectStatus = 'modeled'; affectedPaths = @('Missing') }
}) 'fixture' }
$seedPolicy = ConvertTo-ApplicationPolicy ([pscustomobject]@{ effectStatus = 'modeled'; defaultLiteral = '[-Inf Inf]' })
Assert-Condition ($seedPolicy.defaultLiteral -ceq '[-Inf Inf]') 'A default literal was lost in normalization.'
# Value/Mode pairs are relations now, so the former mode policies are no longer identifiers.
Assert-PolicyFailure { ConvertTo-ApplicationPolicy ([pscustomobject]@{ effectStatus = 'modeled'; valuePolicy = 'valueMode' }) }
foreach ($identifier in @('axisWidth','positionAlias','squarePositionAlias')) {
    $reviewed = ConvertTo-ApplicationPolicy ([pscustomobject]@{ effectStatus = 'modeled'; valuePolicy = $identifier })
    Assert-Condition ($reviewed.valuePolicy -ceq $identifier) 'A reviewed rendering policy was lost.'
}
Assert-PolicyFailure { ConvertTo-ApplicationPolicy ([pscustomobject]@{ effectStatus = 'modeled'; defaultLiteral = 0 }) }
$policy = ConvertTo-ApplicationPolicy ([pscustomobject]@{
    effectStatus = 'modeled'; affectedPaths = @([pscustomobject]@{ path = 'ItemsData'; effect = 'invalidate' }, 'Items'); valuePolicy = 'itemSelection'
})
Assert-Condition (($policy.affectedPaths -join ',') -ceq 'Items,ItemsData') 'Policy normalization is unstable.'
$ordered = ConvertTo-ApplicationPolicy ([pscustomobject]@{ effectStatus = 'modeled'; affectedPaths = @('Value', [pscustomobject]@{ path = 'Items'; effect = 'constrain' }) })
Assert-Condition ($ordered.affectedPaths[0].path -ceq 'Items' -and (Test-OrderedRelation $ordered.affectedPaths[0]) -and
    $ordered.affectedPaths[1] -ceq 'Value') 'An ordered relation lost its flag during normalization.'
Assert-PolicyFailure { ConvertTo-ApplicationPolicy ([pscustomobject]@{ effectStatus = 'modeled'; nameValue = 'supported' }) }
Assert-PolicyFailure { ConvertTo-ApplicationPolicy ([pscustomobject]@{ effectStatus = 'modeled'; valuePolicy = 'execute' }) }
Assert-PolicyFailure { ConvertTo-ApplicationPolicy ([pscustomobject]@{ effectStatus = 'modeled'; applyAfter = @('Items') }) }
Assert-PolicyFailure { ConvertTo-ApplicationPolicy ([pscustomobject]@{ effectStatus = 'modeled'; affectedPaths = 'some' }) }
Assert-PolicyFailure { ConvertTo-ApplicationPolicy ([pscustomobject]@{ effectStatus = 'modeled'; affectedPaths = @([pscustomobject]@{ path = 'Items'; effect = 'arbitrary' }) }) }
$labeled = ConvertTo-ApplicationPolicy ([pscustomobject]@{ effectStatus = 'modeled'; affectedPaths = @(
    [pscustomobject]@{ path = 'Value'; effect = 'constrain' }, [pscustomobject]@{ path = 'Text'; effect = 'invalidate' }) })
Assert-Condition ($labeled.affectedPaths[0] -ceq 'Text' -and $labeled.affectedPaths[1].effect -ceq 'constrain' -and
    $null -eq $labeled.affectedPaths[1].PSObject.Properties['applyAfter']) 'Effect kinds were not normalized.'
Assert-PolicyFailure { ConvertTo-ApplicationPolicy ([pscustomobject]@{ effectStatus = 'modeled'; affectedPaths = @('Items', [pscustomobject]@{ path = 'Items' }) }) }
# A required order keeps its source beside the effect and orders even an invalidate relation.
$documented = ConvertTo-ApplicationPolicy ([pscustomobject]@{ effectStatus = 'modeled'; affectedPaths = @(
    [pscustomobject]@{ path = 'Position'; effect = 'invalidate'; orderRequiredBy = 'documentation' }) })
Assert-Condition ($documented.affectedPaths[0].orderRequiredBy -ceq 'documentation' -and
    $null -eq $documented.affectedPaths[0].PSObject.Properties['effect'] -and
    (Test-OrderedRelation $documented.affectedPaths[0])) 'A documented order was lost during normalization.'
Assert-PolicyFailure { ConvertTo-ApplicationPolicy ([pscustomobject]@{ effectStatus = 'modeled'; affectedPaths = @(
    [pscustomobject]@{ path = 'Position'; orderRequiredBy = 'convention' }) }) }
Assert-PolicyFailure { ConvertTo-ApplicationPolicy ([pscustomobject]@{ effectStatus = 'modeled'; affectedPaths = @([pscustomobject]@{ path = 'Items'; order = 1 }) }) }
Assert-PolicyFailure { ConvertTo-ApplicationPolicy ([pscustomobject]@{ effectStatus = 'modeled'; affectedPaths = @([pscustomobject]@{ path = 'Items'; applyAfter = 'yes' }) }) }
$after = { param($target) [pscustomobject]@{ effectStatus = 'modeled'; affectedPaths = @([pscustomobject]@{ path = $target; effect = 'constrain' }) } }
Assert-PolicyFailure { Test-ApplicationPolicies @([pscustomobject]@{ path = 'A'; application = (& $after 'Missing') }) 'fixture' }
# A relation to the writer itself describes its own state and adds no order.
Test-ApplicationPolicies @([pscustomobject]@{ path = 'A'; application = (& $after 'A') }) 'fixture'
Assert-PolicyFailure { Test-ApplicationPolicies @(
    [pscustomobject]@{ path = 'A'; application = (& $after 'B') },
    [pscustomobject]@{ path = 'B'; application = (& $after 'A') }
) 'fixture' }
# Effects may form a cycle; only relations whose effect orders them must be acyclic.
Test-ApplicationPolicies @(
    [pscustomobject]@{ path = 'A'; application = (& $after 'B') },
    [pscustomobject]@{ path = 'B'; application = [pscustomobject]@{ effectStatus = 'modeled'; affectedPaths = @('A') } }
) 'fixture'

# Rebuild the real pipeline with an intentionally changed capability in an owned copy.
$temporaryRoot = Join-Path ([IO.Path]::GetTempPath()) ('yamada-application-' + [guid]::NewGuid())
New-Item -ItemType Directory -Path $temporaryRoot | Out-Null
try {
    $releaseRoot = Join-Path $temporaryRoot $surface
    Copy-Item -LiteralPath (Join-Path $toolRoot $surface) -Destination $releaseRoot -Recurse
    $ledgerPath = Join-Path $releaseRoot 'components/uidropdown.json'
    $ledger = Get-Content -Raw -LiteralPath $ledgerPath | ConvertFrom-Json
    $value = $ledger.properties | Where-Object { $_.path -ceq 'Value' }
    $value | Add-Member -MemberType NoteProperty -Name application -Value ([pscustomobject]$policy) -Force
    $value | Add-Member -MemberType NoteProperty -Name applicationEvidence -Value @(
        [pscustomobject]@{ kind = 'inference'; source = 'owned promotion fixture'; detail = 'Test capability propagation.' }
    ) -Force
    [IO.File]::WriteAllText($ledgerPath, ($ledger | ConvertTo-Json -Depth 100), [Text.UTF8Encoding]::new($false))
    $schema = Get-Content -Raw -LiteralPath (Join-Path $releaseRoot 'schema.json') | ConvertFrom-Json
    $policySchema = [ordered]@{ '$schema' = $schema.'$schema'; '$ref' = '#/$defs/application'; '$defs' = $schema.'$defs' } | ConvertTo-Json -Depth 100
    Assert-Condition (Test-Json -Json ($value.application | ConvertTo-Json -Depth 10) -Schema $policySchema) 'Application policy violates its schema.'

    & (Join-Path $toolRoot 'GenerateGroupingArtifacts.ps1') -ReleaseDirectory $releaseRoot | Out-Null
    & (Join-Path $toolRoot 'GenerateGroupingDesign.ps1') -ReleaseDirectory $releaseRoot | Out-Null
    $catalogRoot = Join-Path $temporaryRoot 'catalog'
    & (Join-Path $toolRoot 'PromoteGroupingToRuntimeCatalog.ps1') -ReleaseDirectory $releaseRoot -CatalogRoot $catalogRoot | Out-Null
    $runtime = Get-Content -Raw -LiteralPath (Join-Path $catalogRoot 'components/uidropdown.json') | ConvertFrom-Json
    $entries = @($runtime.categories | ForEach-Object { $_.entries })
    $promoted = $entries | Where-Object { $_.path -ceq 'Value' }
    Assert-Condition ($null -eq $promoted.metadata.application.PSObject.Properties['nameValue']) 'Removed constructor support flag was promoted.'
    Assert-Condition (($promoted.metadata.application.affectedPaths -join ',') -ceq 'Items,ItemsData') 'Application relations were lost during promotion.'
    Assert-Condition ($promoted.metadata.application.valuePolicy -ceq 'itemSelection') 'Effect policy was lost during promotion.'
    Assert-Condition ($null -eq $promoted.metadata.PSObject.Properties['applicationEvidence']) 'Evidence leaked into runtime metadata.'
    $gauge = Get-Content -Raw -LiteralPath (Join-Path $catalogRoot 'components/uigauge-circular.json') | ConvertFrom-Json
    Assert-Condition ($gauge.capabilities.overlayShapesByStyle.ninetydegree -ceq 'quarterCircle' -and
        $gauge.capabilities.overlayShapesByStyle.semicircular -ceq 'semicircle') 'Promotion lost reviewed gauge style silhouettes.'
    $slider = Get-Content -Raw -LiteralPath (Join-Path $catalogRoot 'components/uislider-slider.json') | ConvertFrom-Json
    $sliderValue = @($slider.categories | ForEach-Object { $_.entries }) | Where-Object path -CEQ 'Value'
    Assert-Condition ($sliderValue.metadata.application.defaultLiteral -ceq '0') 'An audited default seed was lost during promotion.'
    $first = [IO.File]::ReadAllBytes((Join-Path $catalogRoot 'components/uidropdown.json'))
    & (Join-Path $toolRoot 'PromoteGroupingToRuntimeCatalog.ps1') -ReleaseDirectory $releaseRoot -CatalogRoot $catalogRoot | Out-Null
    $second = [IO.File]::ReadAllBytes((Join-Path $catalogRoot 'components/uidropdown.json'))
    Assert-Condition ([Convert]::ToBase64String($first) -ceq [Convert]::ToBase64String($second)) 'Repeated promotion changed identical output.'
    Write-Output 'APPLICATION_POLICY_VERIFICATION Passed: shared vocabulary, normalization, rejection, schema, grouping, promotion, evidence isolation, reproducibility.'
}
finally {
    # Delete only the exact temporary directory created and resolved by this test.
    $resolvedRoot = [IO.Path]::GetFullPath($temporaryRoot)
    $resolvedTemporaryBase = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
    if (-not $resolvedRoot.StartsWith($resolvedTemporaryBase, [StringComparison]::OrdinalIgnoreCase) -or
            (Split-Path -Leaf $resolvedRoot) -notlike 'yamada-application-*') {
        throw 'Temporary verification directory failed cleanup boundary validation.'
    }
    Remove-Item -LiteralPath $resolvedRoot -Recurse -Force
}
