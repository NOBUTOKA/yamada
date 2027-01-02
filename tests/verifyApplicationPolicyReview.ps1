# Copyright (C) 2026-2027 Nobuto Kaitoh
# SPDX-License-Identifier: GPL-3.0-or-later
# This file is part of yamada. See LICENSE for the license text.

<#
.SYNOPSIS
Verifies reviewed ledger rules, deterministic application, and validation isolation.
.DESCRIPTION
Uses a fresh owned temporary directory. Never writes to the project ledger.
#>
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$projectRoot = Split-Path -Parent $PSScriptRoot
$toolRoot = Join-Path $projectRoot 'dev/component-data'
$surface = [string]([IO.File]::ReadAllText((Join-Path $toolRoot 'releases.json')) | ConvertFrom-Json).surfaceRelease
. (Join-Path $toolRoot 'ApplicationPolicy.ps1')
$temporaryRoot = Join-Path ([IO.Path]::GetTempPath()) ('yamada-policy-review-' + [guid]::NewGuid())
New-Item -ItemType Directory -Path $temporaryRoot | Out-Null

function Assert-Condition {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw $Message }
}

function Get-LedgerHashes {
    param([string]$Root)
    $files = @(Get-ChildItem -LiteralPath (Join-Path $Root 'components') -Filter '*.json' | Sort-Object Name)
    return @($files | ForEach-Object { (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash }) -join ','
}

try {
    $releaseRoot = Join-Path $temporaryRoot $surface
    Copy-Item -LiteralPath (Join-Path $toolRoot $surface) -Destination $releaseRoot -Recurse
    $apply = Join-Path $toolRoot 'ApplyApplicationPolicyReview.ps1'
    & $apply -ReleaseDirectory $releaseRoot | Out-Null
    $first = Get-LedgerHashes $releaseRoot
    & $apply -ReleaseDirectory $releaseRoot | Out-Null
    Assert-Condition ($first -ceq (Get-LedgerHashes $releaseRoot)) 'Reviewed rules are not reproducible.'
    $auditPath = Join-Path $releaseRoot 'APPLICATION_POLICY_AUDIT.json'
    $auditHash = (Get-FileHash -LiteralPath $auditPath -Algorithm SHA256).Hash

    # Assert actual reviewed contracts rather than duplicating the graph algorithm.
    $dropdown = Get-Content -LiteralPath (Join-Path $releaseRoot 'components/uidropdown.json') -Raw | ConvertFrom-Json
    $value = $dropdown.properties | Where-Object path -CEQ 'Value'
    $writers = @($dropdown.properties | Where-Object {
        $_.application.affectedPaths -isnot [string] -and
        @($_.application.affectedPaths | Where-Object { $_ -isnot [string] -and (Test-OrderedRelation $_) -and $_.path -ceq 'Value' }).Count -gt 0
    } | ForEach-Object path | Sort-Object)
    Assert-Condition (($writers -join ',') -ceq 'Editable,Items,ItemsData') 'Dropdown domain prerequisites were lost.'
    Assert-Condition ($null -eq $value.application.PSObject.Properties['nameValue']) 'Removed constructor support flag was restored.'
    Assert-Condition ($value.applicationEvidence[0].kind -ceq 'inference') 'An inferred ordering was misrepresented as an explicit documentation command.'
    Assert-Condition (@($value.applicationEvidence | Where-Object kind -CEQ 'runtime').Count -eq 1) 'Constructor evidence is missing or duplicated.'
    $date = Get-Content -LiteralPath (Join-Path $releaseRoot 'components/uidatepicker.json') -Raw | ConvertFrom-Json
    $dateValue = $date.properties | Where-Object path -CEQ 'Value'
    Assert-Condition ($null -eq $dateValue.application.PSObject.Properties['nameValue']) 'Date constructor support retained a redundant audit flag.'
    $axes = Get-Content -LiteralPath (Join-Path $releaseRoot 'components/uiaxes.json') -Raw | ConvertFrom-Json
    $ticks = $axes.properties | Where-Object path -CEQ 'XTick'
    $mode = $axes.properties | Where-Object path -CEQ 'XTickMode'
    $modeEffect = {
        param($Mode, $Value)
        $relation = @($Mode.application.affectedPaths | Where-Object { $_ -isnot [string] -and $_.path -ceq $Value })
        if ($relation.Count -eq 1 -and $null -ne $relation[0].PSObject.Properties['effect']) { $relation[0].effect } else { 'none' }
    }
    Assert-Condition ((& $modeEffect $mode 'XTick') -ceq 'applyMode') 'Audited axes mode effects were lost.'
    Assert-Condition (@($ticks.application.affectedPaths | Where-Object { $_ -isnot [string] -and (Test-OrderedRelation $_) -and $_.path -ceq 'XTickMode' }).Count -eq 1) 'A final axes mode must follow its value.'
    Assert-Condition ($mode.application.defaultLiteral -ceq "'auto'") 'The documented automatic mode seed was lost.'
    $width = $axes.properties | Where-Object path -CEQ 'MinorGridLineWidth'
    $widthMode = $axes.properties | Where-Object path -CEQ 'MinorGridLineWidthMode'
    $color = $axes.properties | Where-Object path -CEQ 'GridAlpha'
    Assert-Condition ($width.application.valuePolicy -ceq 'axisWidth') 'Width follower semantics were lost.'
    $widthWriters = @($axes.properties | Where-Object {
        $_.application.affectedPaths -isnot [string] -and
        @($_.application.affectedPaths | Where-Object { $_ -isnot [string] -and (Test-OrderedRelation $_) -and $_.path -ceq 'MinorGridLineWidthMode' }).Count -gt 0
    } | ForEach-Object path | Sort-Object)
    # Grid width modes do not reorder each other; only the minor width setter precedes its mode.
    Assert-Condition (($widthWriters -join ',') -ceq 'MinorGridLineWidth') 'Final width mode ordering was lost.'
    Assert-Condition ($width.application.defaultLiteral -ceq '0.5') 'The audited width seed was lost.'
    $colorMode = $axes.properties | Where-Object path -CEQ 'GridAlphaMode'
    Assert-Condition ((& $modeEffect $colorMode 'GridAlpha') -cin @('none', 'applyModeInConstructor')) 'Stored color semantics were confused with computed auto values.'
    $geographic = Get-Content -LiteralPath (Join-Path $releaseRoot 'components/geoaxes.json') -Raw | ConvertFrom-Json
    $direction = $geographic.properties | Where-Object path -CEQ 'TickDir'
    $directionMode = $geographic.properties | Where-Object path -CEQ 'TickDirMode'
    Assert-Condition ($null -eq $directionMode -or $null -eq $directionMode.PSObject.Properties['application'] -or
        $directionMode.application.affectedPaths -is [string] -or
        (& $modeEffect $directionMode 'TickDir') -cne 'applyMode') 'Unresolved geographic direction behavior was generalized.'
    foreach ($style in @('circular', 'linear', 'ninetydegree', 'semicircular')) {
        $gauge = Get-Content -LiteralPath (Join-Path $releaseRoot "components/uigauge-$style.json") -Raw | ConvertFrom-Json
        $gaugeValue = $gauge.properties | Where-Object path -CEQ 'Value'
        Assert-Condition (@($gaugeValue.valueContract.constraints | Where-Object kind -CEQ 'withinLimitsOf').Count -eq 0) 'Gauge inherited a slider constraint.'
    }

    # Native setter access must survive promotion without changing the product disposition.
    $tree = Get-Content -LiteralPath (Join-Path $releaseRoot 'components/uitree-checkbox.json') -Raw | ConvertFrom-Json
    $position = $tree.properties | Where-Object path -CEQ 'Position'
    $inner = $tree.properties | Where-Object path -CEQ 'InnerPosition'
    $outer = $tree.properties | Where-Object path -CEQ 'OuterPosition'
    Assert-Condition ($position.runtimeSetAccess -ceq 'public' -and $position.disposition.kind -ceq 'editable') 'Checkbox Tree Position access was not corrected.'
    Assert-Condition ($inner.runtimeSetAccess -ceq 'public' -and $inner.disposition.kind -ceq 'omitted') 'A source alias was confused with inspector editability.'
    Assert-Condition ($outer.runtimeSetAccess -ceq 'restricted' -and $outer.disposition.kind -ceq 'omitted') 'A read-only alias gained a public setter.'
    Assert-Condition ($inner.runtimeObservations.Count -eq 1) 'Runtime setter evidence is missing or duplicated.'
    Assert-Condition ($inner.application.valuePolicy -ceq 'positionAlias') 'The documented position alias policy was lost.'
    Assert-Condition ($null -eq $outer.application.PSObject.Properties['nameValue']) 'A read-only alias retained a constructor-support flag.'
    $lamp = Get-Content -LiteralPath (Join-Path $releaseRoot 'components/uilamp.json') -Raw | ConvertFrom-Json
    $lampPosition = $lamp.properties | Where-Object path -CEQ 'Position'
    Assert-Condition ($lampPosition.application.valuePolicy -ceq 'squarePositionAlias') 'Lamp square coercion was generalized to ordinary aliases.'
    $audit = Get-Content -LiteralPath $auditPath -Raw | ConvertFrom-Json
    $treeAudit = $audit.variants | Where-Object id -CEQ 'uitree-checkbox'
    Assert-Condition ($treeAudit.policyReviewStatus -ceq 'partial' -and $treeAudit.runtimeVerificationStatus -ceq 'partial' -and
        $treeAudit.reviewedPolicyCount -eq 3) 'The three reviewed aliases completed the whole policy review.'

    # Validate the newly written fields against their actual ledger schema fragments.
    $schema = Get-Content -LiteralPath (Join-Path $releaseRoot 'schema.json') -Raw | ConvertFrom-Json
    $accessSchema = [ordered]@{
        type = 'object'; additionalProperties = $false
        required = @('runtimeSetAccess', 'runtimeObservations')
        properties = [ordered]@{
            runtimeSetAccess = $schema.'$defs'.property.properties.runtimeSetAccess
            runtimeObservations = $schema.'$defs'.property.properties.runtimeObservations
        }
    } | ConvertTo-Json -Depth 20
    $runtimePath = Join-Path $releaseRoot 'APPLICATION_POLICY_RUNTIME_REVIEW.json'
    $originalRuntime = Get-Content -LiteralPath $runtimePath -Raw
    $runtime = $originalRuntime | ConvertFrom-Json
    foreach ($observation in $runtime.setterAccess) {
        foreach ($id in $observation.variants) {
            $ledger = Get-Content -LiteralPath (Join-Path $releaseRoot "components/$id.json") -Raw | ConvertFrom-Json
            $property = $ledger.properties | Where-Object path -CEQ $observation.path
            $fields = [ordered]@{
                runtimeSetAccess = $property.runtimeSetAccess; runtimeObservations = $property.runtimeObservations
            } | ConvertTo-Json -Depth 10
            Assert-Condition (Test-Json -Json $fields -Schema $accessSchema) "Access evidence violates the schema for $id.$($observation.path)."
        }
    }

    # Reject late invalid observations atomically, including documentation conflicts.
    foreach ($case in @('unpassed', 'unknownAccess', 'documentedReadOnly', 'duplicateTarget',
            'unreviewedConstructor', 'arrayMethod', 'missingProperty')) {
        $runtime = $originalRuntime | ConvertFrom-Json
        switch ($case) {
            'unpassed' { $runtime.setterAccess[-1].result = 'pending' }
            'unknownAccess' { $runtime.setterAccess[-1].runtimeSetAccess = 'unresolved' }
            'documentedReadOnly' {
                $restricted = @($runtime.setterAccess | Where-Object path -CEQ 'OuterPosition')
                Assert-Condition ($restricted.Count -eq 1) 'Expected one documented read-only alias observation.'
                $restricted[0].runtimeSetAccess = 'public'
            }
            'duplicateTarget' { $runtime.setterAccess += $runtime.setterAccess[0] }
            'arrayMethod' { $runtime.setterAccess[-1].testMethod = @('positionAliasesExposeNativeSetterAccess') }
            'missingProperty' { $runtime.setterAccess[-1].path = 'MissingNativeProperty' }
            'unreviewedConstructor' {
                $runtime.coverage += [pscustomobject]@{
                    testMethod = 'positionAliasesExposeNativeSetterAccess'; variants = @('uitreenode')
                    nameValuePaths = @('Text'); result = 'passed'; detail = 'A setter check is not a policy review.'
                }
            }
        }
        [IO.File]::WriteAllText($runtimePath, ($runtime | ConvertTo-Json -Depth 100), [Text.UTF8Encoding]::new($false))
        $failed = $false
        try { & $apply -ReleaseDirectory $releaseRoot | Out-Null } catch { $failed = $true }
        Assert-Condition $failed "Invalid setter observation $case was accepted."
        Assert-Condition ($first -ceq (Get-LedgerHashes $releaseRoot)) "Setter observation $case changed a ledger."
        Assert-Condition ($auditHash -ceq (Get-FileHash -LiteralPath $auditPath -Algorithm SHA256).Hash) "Setter observation $case changed the audit."
    }
    [IO.File]::WriteAllText($runtimePath, $originalRuntime, [Text.UTF8Encoding]::new($false))

    # A late invalid rule must not partially rewrite earlier validated components.
    $reviewPath = Join-Path $releaseRoot 'APPLICATION_POLICY_REVIEW.json'
    $review = Get-Content -LiteralPath $reviewPath -Raw | ConvertFrom-Json
    $review.rules[-1] | Add-Member -NotePropertyName valuePolicy -NotePropertyValue 'execute' -Force
    [IO.File]::WriteAllText($reviewPath, ($review | ConvertTo-Json -Depth 100), [Text.UTF8Encoding]::new($false))
    $failed = $false
    try { & $apply -ReleaseDirectory $releaseRoot | Out-Null } catch { $failed = $true }
    Assert-Condition $failed 'An unknown effect policy was accepted.'
    Assert-Condition ($first -ceq (Get-LedgerHashes $releaseRoot)) 'Validation failure changed a ledger.'
    Assert-Condition ($auditHash -ceq (Get-FileHash -LiteralPath $auditPath -Algorithm SHA256).Hash) 'Validation failure changed the audit.'
    Write-Output 'APPLICATION_POLICY_REVIEW Passed: reviewed rules, native setter access, constructor regression evidence, gauge exception, reproducibility, atomic validation failures.'
}
finally {
    $resolvedRoot = [IO.Path]::GetFullPath($temporaryRoot)
    $temporaryBase = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
    if (-not $resolvedRoot.StartsWith($temporaryBase, [StringComparison]::OrdinalIgnoreCase) -or
        (Split-Path -Leaf $resolvedRoot) -notlike 'yamada-policy-review-*') {
        throw 'Temporary verification directory failed cleanup boundary validation.'
    }
    Remove-Item -LiteralPath $resolvedRoot -Recurse -Force
}
