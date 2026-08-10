Set-StrictMode -Version Latest

function Get-SkillCatalogDataPath {
    param(
        [Parameter(Mandatory)][string]$RepositoryRoot,
        [Parameter(Mandatory)][string]$RelativePath
    )

    $normalized = $RelativePath.Replace('/', '\')
    return Join-Path (Join-Path $RepositoryRoot 'scripts') $normalized
}

function Import-SkillCatalogDataFile {
    param(
        [Parameter(Mandatory)][string]$RepositoryRoot,
        [Parameter(Mandatory)][string]$RelativePath
    )

    $path = Get-SkillCatalogDataPath -RepositoryRoot $RepositoryRoot -RelativePath $RelativePath
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "Skill catalog definition was not found: $path"
    }

    try {
        return Import-PowerShellDataFile -LiteralPath $path
    }
    catch {
        throw "Skill catalog definition could not be loaded: $path. $($_.Exception.Message)"
    }
}

function Get-SkillPackageRequires {
    param([Parameter(Mandatory)]$Package)
    if ($Package -is [System.Collections.IDictionary]) {
        if (-not $Package.Contains('RequiresPackages')) { return @() }
        return @($Package['RequiresPackages'] | ForEach-Object { [string]$_ })
    }

    $property = $Package.PSObject.Properties['RequiresPackages']
    if ($null -eq $property) { return @() }
    return @($property.Value | ForEach-Object { [string]$_ })
}

function Get-SkillPackageParentId {
    param([Parameter(Mandatory)]$Package)
    if ($Package -is [System.Collections.IDictionary]) {
        if (-not $Package.Contains('ParentPackageId')) { return $null }
        return [string]$Package['ParentPackageId']
    }

    $property = $Package.PSObject.Properties['ParentPackageId']
    if ($null -eq $property) { return $null }
    return [string]$property.Value
}

function Test-SkillPackageOptional {
    param([Parameter(Mandatory)]$Package)
    if ($Package -is [System.Collections.IDictionary]) {
        return $Package.Contains('Optional') -and [bool]$Package['Optional']
    }

    $property = $Package.PSObject.Properties['Optional']
    return $null -ne $property -and [bool]$property.Value
}

function Get-SkillCatalogIndex {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$RepositoryRoot
    )

    $catalogPath = Join-Path $RepositoryRoot 'scripts\SkillCatalog.psd1'
    if (-not (Test-Path -LiteralPath $catalogPath -PathType Leaf)) {
        throw "Skill catalog index was not found: $catalogPath"
    }

    $raw = Import-PowerShellDataFile -LiteralPath $catalogPath
    $packageEntries = @($raw.PackageFiles)
    $sharedFiles = @($raw.SharedComponentFiles)
    if ($packageEntries.Count -eq 0) { throw 'Skill catalog index contains no packages.' }

    $packageById = @{}
    foreach ($entry in $packageEntries) {
        if ($null -eq $entry -or [string]::IsNullOrWhiteSpace([string]$entry.Id)) {
            throw 'Skill catalog index contains a package without an ID.'
        }
        if ([string]::IsNullOrWhiteSpace([string]$entry.File)) {
            throw "Package '$($entry.Id)' has no definition file."
        }
        if ($packageById.ContainsKey([string]$entry.Id)) {
            throw "Duplicate package id in catalog index: $($entry.Id)"
        }
        if (@($entry.Components).Count -eq 0) {
            throw "Package '$($entry.Id)' has no component references."
        }
        $packageById[[string]$entry.Id] = $entry
    }

    foreach ($entry in $packageEntries) {
        foreach ($requiredId in @(Get-SkillPackageRequires -Package $entry)) {
            if (-not $packageById.ContainsKey($requiredId)) {
                throw "Package '$($entry.Id)' requires unknown package '$requiredId'."
            }
        }

        $parentId = Get-SkillPackageParentId -Package $entry
        if (-not [string]::IsNullOrWhiteSpace($parentId)) {
            if (-not $packageById.ContainsKey($parentId)) {
                throw "Package '$($entry.Id)' has unknown parent package '$parentId'."
            }
            if (@(Get-SkillPackageRequires -Package $entry) -notcontains $parentId) {
                throw "Package '$($entry.Id)' parent package '$parentId' is not listed in RequiresPackages."
            }
        }
    }

    foreach ($sharedEntry in $sharedFiles) {
        $relativePath = if ($sharedEntry -is [System.Collections.IDictionary]) { [string]$sharedEntry.File } else { [string]$sharedEntry }
        if ([string]::IsNullOrWhiteSpace($relativePath)) {
            throw 'Skill catalog index contains an empty shared component file path.'
        }
        $path = Get-SkillCatalogDataPath -RepositoryRoot $RepositoryRoot -RelativePath ([string]$relativePath)
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
            throw "Shared component definition was not found: $path"
        }
    }

    return [pscustomobject]@{
        Version = $raw.Version
        Packages = $packageEntries
        PackageById = $packageById
        SharedComponentFiles = $sharedFiles
    }
}

function Get-SkillPackageDefinition {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$CatalogIndex,
        [Parameter(Mandatory)][string]$RepositoryRoot,
        [Parameter(Mandatory)][string]$PackageId
    )

    if (-not $CatalogIndex.PackageById.ContainsKey($PackageId)) {
        throw "Unknown Skill ID: $PackageId"
    }

    $indexEntry = $CatalogIndex.PackageById[$PackageId]
    $raw = Import-SkillCatalogDataFile -RepositoryRoot $RepositoryRoot -RelativePath ([string]$indexEntry.File)
    if (-not $raw.ContainsKey('Package') -or $null -eq $raw.Package) {
        throw "Package definition '$PackageId' has no Package section."
    }

    $package = $raw.Package
    if ([string]$package.Id -ne $PackageId) {
        throw "Package definition ID mismatch: index '$PackageId', definition '$($package.Id)'."
    }

    $expectedRefs = @($indexEntry.Components | ForEach-Object { [string]$_ } | Sort-Object)
    $actualRefs = @($package.Components | ForEach-Object { [string]$_ } | Sort-Object)
    if (($expectedRefs -join "`n") -ne ($actualRefs -join "`n")) {
        throw "Package '$PackageId' component references do not match the catalog index."
    }

    $components = @($raw.Components)
    $componentById = @{}
    foreach ($component in $components) {
        if ($null -eq $component -or [string]::IsNullOrWhiteSpace([string]$component.Id)) {
            throw "Package '$PackageId' contains a component without an ID."
        }
        if ($componentById.ContainsKey([string]$component.Id)) {
            throw "Duplicate component id in package '$PackageId': $($component.Id)"
        }
        if (@($package.Components) -notcontains [string]$component.Id) {
            throw "Package '$PackageId' defines an unreferenced component: $($component.Id)"
        }
        $componentById[[string]$component.Id] = $component
    }

    return [pscustomobject]@{
        Package = $package
        Components = $components
        ComponentById = $componentById
    }
}

function Get-SkillCatalogModel {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$RepositoryRoot,
        [string[]]$PackageIds = @(),
        [switch]$LoadAllComponents
    )

    $index = Get-SkillCatalogIndex -RepositoryRoot $RepositoryRoot
    $requested = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($packageId in @($PackageIds)) {
        if (-not $index.PackageById.ContainsKey($packageId)) {
            throw "Unknown Skill ID: $packageId"
        }
        [void]$requested.Add($packageId)
    }

    # No package filter preserves the historical full-catalog behavior. Callers
    # that know the selected IDs pass them to keep package/component loading lazy.
    $loadAll = $LoadAllComponents -or $requested.Count -eq 0
    $componentById = @{}
    $sharedComponentIds = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $neededSharedComponentIds = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($indexEntry in @($index.Packages)) {
        if ($loadAll -or $requested.Contains([string]$indexEntry.Id)) {
            foreach ($componentId in @($indexEntry.Components)) { [void]$neededSharedComponentIds.Add([string]$componentId) }
        }
    }
    foreach ($sharedEntry in @($index.SharedComponentFiles)) {
        $relativePath = if ($sharedEntry -is [System.Collections.IDictionary]) { [string]$sharedEntry.File } else { [string]$sharedEntry }
        $declaredIds = if ($sharedEntry -is [System.Collections.IDictionary]) { @($sharedEntry.Components | ForEach-Object { [string]$_ }) } else { @() }
        $sharedIsNeeded = @($declaredIds | Where-Object { $neededSharedComponentIds.Contains($_) })
        if ($declaredIds.Count -gt 0 -and $sharedIsNeeded.Count -eq 0) { continue }
        $raw = Import-SkillCatalogDataFile -RepositoryRoot $RepositoryRoot -RelativePath $relativePath
        foreach ($component in @($raw.Components)) {
            if ($null -eq $component -or [string]::IsNullOrWhiteSpace([string]$component.Id)) {
                throw "Shared component definition '$relativePath' contains a component without an ID."
            }
            if ($componentById.ContainsKey([string]$component.Id)) {
                throw "Duplicate component id in shared catalog: $($component.Id)"
            }
            $componentById[[string]$component.Id] = $component
            [void]$sharedComponentIds.Add([string]$component.Id)
        }
    }

    $packages = @()
    $packageById = @{}
    $loadedPackageIds = @()
    foreach ($indexEntry in @($index.Packages)) {
        $packageId = [string]$indexEntry.Id
        $shouldLoad = $loadAll -or $requested.Contains($packageId)
        if ($shouldLoad) {
            $definition = Get-SkillPackageDefinition -CatalogIndex $index -RepositoryRoot $RepositoryRoot -PackageId $packageId
            $package = $definition.Package
            if ($indexEntry.Contains('Description')) { $package.Description = [string]$indexEntry.Description }
            foreach ($component in $definition.Components) {
                $componentId = [string]$component.Id
                if ($componentById.ContainsKey($componentId)) {
                    throw "Duplicate component id across catalog definitions: $componentId"
                }
                $componentById[$componentId] = $component
            }
            $loadedPackageIds += $packageId
        }
        else {
            $package = @{
                Id = $indexEntry.Id
                DisplayName = $indexEntry.DisplayName
                Description = if ($indexEntry.Contains('Description')) { [string]$indexEntry.Description } else { '' }
                Tool = $indexEntry.Tool
                Components = @($indexEntry.Components)
            }
            if (Test-SkillPackageOptional -Package $indexEntry) { $package.Optional = $true }
            $parentId = Get-SkillPackageParentId -Package $indexEntry
            if (-not [string]::IsNullOrWhiteSpace($parentId)) { $package.ParentPackageId = $parentId }
            $requires = @(Get-SkillPackageRequires -Package $indexEntry)
            if ($requires.Count -gt 0) { $package.RequiresPackages = $requires }
        }

        $packages += $package
        $packageById[$packageId] = $package
    }

    foreach ($package in $packages) {
        $isLoaded = $loadedPackageIds -contains [string]$package.Id
        if (-not $isLoaded) { continue }
        foreach ($componentId in @($package.Components)) {
            if (-not $componentById.ContainsKey([string]$componentId)) {
                throw "Package '$($package.Id)' references unknown component '$componentId'."
            }
        }
    }

    return [pscustomobject]@{
        Version = $index.Version
        Packages = $packages
        Components = @($componentById.Values)
        PackageById = $packageById
        ComponentById = $componentById
        SharedComponentIds = $sharedComponentIds
        Index = $index
        LoadedPackageIds = @($loadedPackageIds)
    }
}

function Ensure-SkillCatalogPackageLoaded {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Catalog,
        [Parameter(Mandatory)][string]$RepositoryRoot,
        [Parameter(Mandatory)][string]$PackageId
    )

    if ($Catalog.LoadedPackageIds -contains $PackageId) {
        return $Catalog.PackageById[$PackageId]
    }

    $definition = Get-SkillPackageDefinition -CatalogIndex $Catalog.Index -RepositoryRoot $RepositoryRoot -PackageId $PackageId
    $packageComponentIds = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($componentId in @($definition.Package.Components)) { [void]$packageComponentIds.Add([string]$componentId) }
    foreach ($sharedEntry in @($Catalog.Index.SharedComponentFiles)) {
        $relativePath = if ($sharedEntry -is [System.Collections.IDictionary]) { [string]$sharedEntry.File } else { [string]$sharedEntry }
        $declaredIds = if ($sharedEntry -is [System.Collections.IDictionary]) { @($sharedEntry.Components | ForEach-Object { [string]$_ }) } else { @() }
        $sharedIsNeeded = @($declaredIds | Where-Object { $packageComponentIds.Contains($_) })
        if ($declaredIds.Count -gt 0 -and $sharedIsNeeded.Count -eq 0) { continue }
        $raw = Import-SkillCatalogDataFile -RepositoryRoot $RepositoryRoot -RelativePath $relativePath
        foreach ($component in @($raw.Components)) {
            $componentId = [string]$component.Id
            if ($Catalog.ComponentById.ContainsKey($componentId)) { continue }
            $Catalog.ComponentById[$componentId] = $component
            [void]$Catalog.SharedComponentIds.Add($componentId)
        }
    }
    foreach ($component in $definition.Components) {
        $componentId = [string]$component.Id
        if ($Catalog.ComponentById.ContainsKey($componentId)) {
            if (-not $Catalog.SharedComponentIds.Contains($componentId)) {
                throw "Duplicate component id across catalog definitions: $componentId"
            }
            continue
        }
        $Catalog.ComponentById[$componentId] = $component
    }

    $Catalog.PackageById[$PackageId] = $definition.Package
    for ($index = 0; $index -lt $Catalog.Packages.Count; $index++) {
        if ([string]$Catalog.Packages[$index].Id -eq $PackageId) {
            $Catalog.Packages[$index] = $definition.Package
            break
        }
    }
    $Catalog.LoadedPackageIds = @($Catalog.LoadedPackageIds) + $PackageId
    return $definition.Package
}

function Get-SkillPackageInstallPlan {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string[]]$PackageIds,
        [Parameter(Mandatory)]$Catalog,
        [Parameter(Mandatory)][string]$RepositoryRoot
    )

    $ordered = [Collections.Generic.List[string]]::new()
    $visiting = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $visited = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)

    function Add-SkillInstallPackage {
        param([Parameter(Mandatory)][string]$PackageId)
        if ($visited.Contains($PackageId)) { return }
        if ($visiting.Contains($PackageId)) { throw "Package dependency cycle detected at '$PackageId'." }
        if (-not $Catalog.PackageById.ContainsKey($PackageId)) { throw "Unknown Skill ID: $PackageId" }

        [void]$visiting.Add($PackageId)
        [void](Ensure-SkillCatalogPackageLoaded -Catalog $Catalog -RepositoryRoot $RepositoryRoot -PackageId $PackageId)
        $package = $Catalog.PackageById[$PackageId]
        foreach ($requiredId in @(Get-SkillPackageRequires -Package $package)) {
            Add-SkillInstallPackage -PackageId $requiredId
        }
        [void]$visiting.Remove($PackageId)
        [void]$visited.Add($PackageId)
        $ordered.Add($PackageId)
    }

    foreach ($packageId in @($PackageIds)) {
        Add-SkillInstallPackage -PackageId $packageId
    }
    return $ordered.ToArray()
}

function Get-SkillPackageHelpText {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$RepositoryRoot,
        [Parameter(Mandatory)][string]$PackageId
    )

    $safeId = [string]$PackageId
    if ($safeId -notmatch '^[A-Za-z0-9._-]+$') {
        return "Overview`r`n`r`nHelp is unavailable for package '$PackageId'."
    }

    $relativePath = 'Catalog/Help/' + $safeId + '.md'
    $path = Get-SkillCatalogDataPath -RepositoryRoot $RepositoryRoot -RelativePath $relativePath
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        return "Overview`r`n`r`nHelp file was not found for package $safeId.`r`nExpected path: Catalog/Help/$safeId.md"
    }

    return [IO.File]::ReadAllText($path, [Text.UTF8Encoding]::new($false))
}
