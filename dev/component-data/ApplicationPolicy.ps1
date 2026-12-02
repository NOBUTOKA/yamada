# Copyright (C) 2026 Nobuto Kaitoh
# SPDX-License-Identifier: GPL-3.0-or-later
# This file is part of yamada. See LICENSE for the license text.

<#
.SYNOPSIS
Validates and normalizes declarative property application policies.
.DESCRIPTION
Shared by grouping and promotion so initialization rules participate in
capability identity without conflating them with validation or display order.
#>

# What a write does to an affected path; MATLAB's PropertyApplicationPolicy.EffectKinds must match.
$script:EffectKinds = @('invalidate', 'setManualMode', 'setAutomaticValue', 'constrain', 'convertUnits',
    'reorient', 'deriveIfAutomatic', 'copyIfAutomatic', 'applyMode', 'applyModeInConstructor', 'syncGeometry',
    'reference')
# Effect kinds whose target is applied after the writer; MATLAB's PropertyApplicationPolicy.OrderingEffects must match.
$script:OrderingEffects = @('setManualMode', 'setAutomaticValue', 'constrain', 'convertUnits', 'reorient',
    'copyIfAutomatic', 'syncGeometry', 'reference')
# Sources that may require an order regardless of the effect kind; MATLAB's OrderRequirements must match.
$script:OrderRequirements = @('documentation')

function ConvertTo-ApplicationPolicy {
    param([object]$Policy, [string]$Context = 'application')

    if ($null -eq $Policy -or $Policy -isnot [pscustomobject]) {
        throw "$Context must be an application policy object."
    }
    foreach ($field in @($Policy.PSObject.Properties | ForEach-Object Name)) {
        if ($field -notin @('valuePolicy', 'defaultLiteral', 'effectStatus', 'affectedPaths', 'effectReason')) {
            throw "$Context contains unknown field '$field'."
        }
    }
    $effect = 'none'
    if ($null -ne $Policy.PSObject.Properties['valuePolicy']) {
        $effect = $Policy.valuePolicy
    }
    if ($effect -isnot [string] -or $effect -cnotin @('none', 'itemSelection', 'boundedValue',
            'numericValue', 'axisWidth', 'positionAlias', 'squarePositionAlias',
            'textValue', 'componentReference', 'layout', 'gridTracks', 'buttonSelection', 'positionInput', 'sliderPosition', 'squarePosition', 'switchPosition', 'semicircularPosition', 'linearPosition', 'autoParameter')) {
        throw "$Context.valuePolicy has an unknown effect policy."
    }
    $result = [ordered]@{
        valuePolicy = $effect
    }
    if ($null -ne $Policy.PSObject.Properties['defaultLiteral']) {
        if ($Policy.defaultLiteral -isnot [string] -or [string]::IsNullOrWhiteSpace($Policy.defaultLiteral)) {
            throw "$Context.defaultLiteral must be a nonempty inert MATLAB literal string."
        }
        $result.defaultLiteral = $Policy.defaultLiteral
    }
    # A policy states its review status; an unreviewed write says unknown instead of omitting it.
    if ($null -eq $Policy.PSObject.Properties['effectStatus']) {
        throw "$Context.effectStatus is required; declare unknown, independent, modeled, or unsupported."
    }
    $status = $Policy.effectStatus
    if ($status -isnot [string] -or $status -cnotin @('unknown', 'independent', 'modeled', 'unsupported')) {
        throw "$Context.effectStatus is invalid."
    }
    $result.effectStatus = $status
    # Relations name writer-side targets; the effect kind decides whether a target follows the writer.
    # An unreviewed write that may change every state is the explicit "all" boundary.
    $relations = @()
    $paths = @()
    if ($null -ne $Policy.PSObject.Properties['affectedPaths']) {
        if ($Policy.affectedPaths -is [string]) {
            if ($Policy.affectedPaths -cne 'all') { throw "$Context.affectedPaths must be 'all' or an array." }
            $result.affectedPaths = 'all'
        } elseif ($Policy.affectedPaths -isnot [array]) {
            throw "$Context.affectedPaths must be 'all' or an array."
        } else {
            foreach ($item in $Policy.affectedPaths) {
                $path = $item
                $effect = 'invalidate'
                $requiredBy = $null
                if ($item -is [Collections.IDictionary]) { $item = [pscustomobject]$item }
                if ($item -isnot [string] -and $item -is [pscustomobject]) {
                    foreach ($field in @($item.PSObject.Properties | ForEach-Object Name)) {
                        if ($field -cnotin @('path', 'effect', 'orderRequiredBy')) { throw "$Context.affectedPaths has unknown field '$field'." }
                    }
                    $path = $item.path
                    if ($null -ne $item.PSObject.Properties['effect']) {
                        $effect = $item.effect
                        if ($effect -isnot [string] -or $effect -cnotin $script:EffectKinds) {
                            throw "$Context.affectedPaths.effect has an unknown effect kind."
                        }
                    }
                    if ($null -ne $item.PSObject.Properties['orderRequiredBy']) {
                        $requiredBy = $item.orderRequiredBy
                        if ($requiredBy -isnot [string] -or $requiredBy -cnotin $script:OrderRequirements) {
                            throw "$Context.affectedPaths.orderRequiredBy names an unknown source."
                        }
                    }
                }
                if ($path -isnot [string] -or $path -cnotmatch '^[A-Za-z]\w*(\.[A-Za-z]\w*)*$' -or $paths -ccontains $path) {
                    throw "$Context.affectedPaths must contain unique property paths."
                }
                $paths += $path
                # The plain path form means the default invalidate effect without a required order.
                if ($effect -cne 'invalidate' -or $null -ne $requiredBy) {
                    $relation = [ordered]@{ path = $path }
                    if ($effect -cne 'invalidate') { $relation.effect = $effect }
                    if ($null -ne $requiredBy) { $relation.orderRequiredBy = $requiredBy }
                    $relations += [pscustomobject]$relation
                } else {
                    $relations += $path
                }
            }
        }
    }
    if ($null -eq $Policy.PSObject.Properties['affectedPaths'] -and $status -cin @('unknown', 'unsupported')) {
        # An unreviewed write without a declared range conservatively affects every state.
        $result.affectedPaths = 'all'
    } elseif ($null -eq $result['affectedPaths']) {
        $result.affectedPaths = @($relations | Sort-Object -CaseSensitive { if ($_ -is [string]) { $_ } else { $_.path } })
    }
    if ($null -ne $Policy.PSObject.Properties['effectReason']) {
        if ($Policy.effectReason -isnot [string] -or [string]::IsNullOrWhiteSpace($Policy.effectReason)) {
            throw "$Context.effectReason must be a nonempty explanation."
        }
        $result.effectReason = $Policy.effectReason
    }
    return $result
}

function Test-OrderedRelation {
    param([object]$Relation)

    # Plain paths invalidate without a required order, which gives no ordering basis.
    if ($Relation -is [string]) { return $false }
    if ($null -ne $Relation.PSObject.Properties['orderRequiredBy']) { return $true }
    return $null -ne $Relation.PSObject.Properties['effect'] -and $Relation.effect -cin $script:OrderingEffects
}

function Get-ApplicationRelationPaths {
    param([object]$Policy, [switch]$Ordered)

    if ($Policy.affectedPaths -is [string]) { return @() }
    $paths = foreach ($item in $Policy.affectedPaths) {
        if ($item -is [string]) {
            if (-not $Ordered) { $item }
        } elseif (-not $Ordered -or (Test-OrderedRelation $item)) {
            $item.path
        }
    }
    return @($paths)
}

function Test-ApplicationPolicies {
    param([object[]]$Properties, [string]$Context)

    # Check the concrete surface after normalization, never reusable fragments.
    $remaining = [Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal)
    foreach ($property in $Properties) {
        $remaining.Add([string]$property.path, @())
    }
    foreach ($property in $Properties) {
        if ($null -eq $property.PSObject.Properties['application']) { continue }
        $policy = ConvertTo-ApplicationPolicy $property.application "$Context.$($property.path).application"
        foreach ($target in Get-ApplicationRelationPaths $policy) {
            if (-not $remaining.ContainsKey($target)) { throw "$Context names missing affected path '$target'." }
        }
        # A relation to the writer itself only describes its own state, never an order.
        foreach ($target in Get-ApplicationRelationPaths $policy -Ordered) {
            if ($target -ceq [string]$property.path) { continue }
            $remaining[$target] = @($remaining[$target]) + [string]$property.path
        }
    }
    # Only relations whose effect kind orders them constrain order, so only they must be acyclic.
    while ($remaining.Count -gt 0) {
        $ready = @($remaining.Keys | Where-Object { $remaining[$_].Count -eq 0 })
        if ($ready.Count -eq 0) { throw "$Context contains cyclic application dependencies." }
        foreach ($path in $ready) { $null = $remaining.Remove($path) }
        foreach ($path in @($remaining.Keys)) {
            $remaining[$path] = @($remaining[$path] | Where-Object { $ready -cnotcontains $_ })
        }
    }
}
