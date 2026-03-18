#Requires -RunAsAdministrator
<#
.SYNOPSIS
    EPM Elevation Rule Builder - WPF UI for capturing file details to create Intune EPM elevation rules.

.DESCRIPTION
    This tool provides a WPF interface to:
    - Detect the EPM Agent EpmTools module and use Get-FileAttributes to gather file metadata
    - Browse for EXE, MSI, or PS1 files and display their properties
    - Connect to Microsoft Graph API
    - Add elevation rules to new or existing EPM policies in Intune

.NOTES
    Requires the Microsoft EPM Agent to be installed (EpmCmdlets.dll).
    Requires Microsoft.Graph.Authentication module for Graph API connectivity.
#>

# Set error action preference
$ErrorActionPreference = "Continue"

# Global variables
$global:graphConnected = $false
$global:epmModuleLoaded = $false
$global:currentFileAttributes = $null

# EPM module path
$script:EpmModulePath = "C:\Program Files\Microsoft EPM Agent\EpmTools\EpmCmdlets.dll"

# ==================== Helper Functions ====================

function Test-EpmModule {
    <#
    .SYNOPSIS
    Checks if the EPM module DLL exists and attempts to load it.
    #>
    if (Test-Path -Path $script:EpmModulePath) {
        try {
            Import-Module $script:EpmModulePath -ErrorAction Stop
            $global:epmModuleLoaded = $true
            return $true
        }
        catch {
            Write-Warning "EPM module found but failed to load: $_"
            $global:epmModuleLoaded = $false
            return $false
        }
    }
    else {
        $global:epmModuleLoaded = $false
        return $false
    }
}

function Get-EpmFileAttributes {
    <#
    .SYNOPSIS
    Uses the EPM module's Get-FileAttributes cmdlet to retrieve file metadata.
    #>
    param(
        [Parameter(Mandatory)]
        [string]$FilePath
    )

    if (-not $global:epmModuleLoaded) {
        Write-Warning "EPM module is not loaded."
        return $null
    }

    try {
        $attributes = Get-FileAttributes -FilePath $FilePath -CertOutputPath $PSScriptRoot -ErrorAction Stop
        return $attributes
    }
    catch {
        Write-Error "Failed to get file attributes: $_"
        return $null
    }
}

function Initialize-GraphModules {
    <#
    .SYNOPSIS
    Installs and imports the required Graph API modules for EPM policy management.
    #>
    $requiredModules = @(
        "Microsoft.Graph.Authentication"
    )

    foreach ($module in $requiredModules) {
        try {
            if (-not (Get-Module -ListAvailable -Name $module)) {
                Write-Verbose "Installing $module..."
                Install-Module -Name $module -Force -AllowClobber -Scope CurrentUser -ErrorAction Stop
            }
            Import-Module -Name $module -ErrorAction Stop
        }
        catch {
            Write-Error "Failed to install/import ${module}: $_"
            return $false
        }
    }

    return $true
}

function Connect-ToGraphAPI {
    <#
    .SYNOPSIS
    Connects to Microsoft Graph API with scopes needed for EPM policy management.
    #>
    try {
        $scopes = @(
            "DeviceManagementConfiguration.ReadWrite.All"
        )

        $connection = Connect-MgGraph -Scopes $scopes -NoWelcome -ErrorAction Stop 2>&1 | Where-Object { $_.GetType().Name -ne 'WarningRecord' }
        $global:graphConnected = $true
        return $true
    }
    catch {
        Write-Error "Failed to connect to Graph API: $_"
        $global:graphConnected = $false
        return $false
    }
}

function Disconnect-FromGraphAPI {
    <#
    .SYNOPSIS
    Disconnects from Microsoft Graph API.
    #>
    try {
        Disconnect-MgGraph -ErrorAction SilentlyContinue | Out-Null
        $global:graphConnected = $false
        return $true
    }
    catch {
        return $false
    }
}

function Get-EpmPolicies {
    <#
    .SYNOPSIS
    Retrieves existing EPM elevation rules policies from Intune via Graph API.
    Handles pagination and filters by the EPM templateFamily.
    #>
    try {
        $uri = "https://graph.microsoft.com/beta/deviceManagement/configurationPolicies?`$select=id,name,templateReference"
        $policies = @()

        do {
            $response = Invoke-MgGraphRequest -Method GET -Uri $uri -ErrorAction Stop
            if ($response.value) {
                foreach ($policy in $response.value) {
                    if ($policy.templateReference.templateFamily -eq "endpointSecurityEndpointPrivilegeManagement" -and
                        $policy.templateReference.templateId -like "cff02aad-51b1-498d-83ad-81161a393f56*") {
                        $policies += @{
                            Name = $policy.name
                            ID   = $policy.id
                        }
                    }
                }
            }
            $uri = $response.'@odata.nextLink'
        } while ($uri)

        return $policies
    }
    catch {
        Write-Error "Failed to retrieve EPM policies: $_"
        return @()
    }
}

function Get-EpmReusableSettings {
    <#
    .SYNOPSIS
    Retrieves existing EPM certificate reusable policy settings from Intune.
    #>
    try {
        $uri = "https://graph.microsoft.com/beta/deviceManagement/reusablePolicySettings?`$filter=settingDefinitionId eq 'device_vendor_msft_policy_privilegemanagement_reusablesettings_certificatefile'&`$select=id,displayName,description"
        $settings = @()
        do {
            $response = Invoke-MgGraphRequest -Method GET -Uri $uri -ErrorAction Stop
            if ($response.value) {
                foreach ($s in $response.value) {
                    $settings += @{ Name = $s.displayName; ID = $s.id; Description = $s.description }
                }
            }
            $uri = $response.'@odata.nextLink'
        } while ($uri)
        return $settings
    }
    catch {
        Write-Error "Failed to retrieve reusable settings: $_"
        return @()
    }
}

function New-EpmReusableSetting {
    <#
    .SYNOPSIS
    Creates a new EPM certificate reusable policy setting by uploading a certificate.
    #>
    param(
        [Parameter(Mandatory)][string]$DisplayName,
        [Parameter(Mandatory)][string]$CertificateContent,
        [string]$Description = ""
    )
    $body = @{
        displayName        = $DisplayName
        description        = $Description
        settingDefinitionId = "device_vendor_msft_policy_privilegemanagement_reusablesettings_certificatefile"
        settingInstance    = @{
            "@odata.type"                 = "#microsoft.graph.deviceManagementConfigurationSimpleSettingInstance"
            settingDefinitionId            = "device_vendor_msft_policy_privilegemanagement_reusablesettings_certificatefile"
            settingInstanceTemplateReference = $null
            simpleSettingValue             = @{
                "@odata.type"              = "#microsoft.graph.deviceManagementConfigurationStringSettingValue"
                settingValueTemplateReference = $null
                value                      = $CertificateContent
            }
        }
    }
    $uri = "https://graph.microsoft.com/beta/deviceManagement/reusablePolicySettings"
    $result = Invoke-MgGraphRequest -Method POST -Uri $uri -Body ($body | ConvertTo-Json -Depth 10) -ContentType "application/json" -ErrorAction Stop
    return $result
}

function New-EpmRuleChild {
    <#
    .SYNOPSIS
    Creates a single EPM elevation rule child settings object from the provided parameters.
    #>
    param(
        [Parameter(Mandatory)][string]$RuleName,
        [string]$RuleDescription,
        [Parameter(Mandatory)][string]$FileName,
        [string]$FilePath,
        [string]$FileHash,
        [string]$ProductName,
        [string]$InternalName,
        [string]$FileVersion,
        [string]$FileDescription,
        [Parameter(Mandatory)][string]$ElevationType,
        [string[]]$Validation,
        [string[]]$AdditionalValidation,
        [Parameter(Mandatory)][string]$ChildProcessBehavior,
        [string]$SignatureSource = "notConfigured",
        [string]$CertificatePayload,
        [string]$CertificateType = "publisher",
        [string]$RestrictArguments = "notConfigured",
        [string[]]$ArgumentList,
        [bool]$IsFirstRule = $true
    )

    $prefix = "device_vendor_msft_policy_privilegemanagement_elevationrules_{elevationrulename}"

    # Map elevation type to Graph API value
    $ruleTypeMap = @{
        "User Confirmed"          = "${prefix}_self"
        "Automatic"               = "${prefix}_automatic"
        "Deny"                    = "${prefix}_deny"
        "Support Approved"        = "${prefix}_supportarbitrated"
        "Elevate As Current User" = "${prefix}_userconfirmeduser"
    }

    # Map child process behavior
    $childProcessMap = @{
        "Require rule to elevate"              = "${prefix}_allowrunelevatedrulerequired"
        "Deny all"                             = "${prefix}_deny"
        "Allow child processes to run elevated" = "${prefix}_allowrunelevated"
    }

    # Map validation options per elevation type
    # _ruletype_validation is for "User Confirmed": _validation_0 = Business Justification, _validation_1 = Windows Authentication
    # _ruletype_userconfirmeduservalidation is for "Elevate As Current User": _userconfirmeduservalidation_0 = Windows Authentication
    $validationMapUserConfirmed = @{
        "Business Justification" = "${prefix}_ruletype_validation_0"
        "Windows Authentication" = "${prefix}_ruletype_validation_1"
    }
    $validationMapElevateAsCurrent = @{
        "Windows Authentication" = "${prefix}_ruletype_userconfirmeduservalidation_0"
    }
    $additionalValidationMap = @{
        "Business Justification" = "${prefix}_ruletype_userconfirmeduservalidation_2_0"
    }

    # Template references for the first rule (from the official EPM elevation rules template)
    $firstRuleTemplates = @{
        filehash             = @{ instanceId = "e4436e2c-1584-4fba-8e38-78737cbbbfdf"; valueId = "1adcc6f7-9fa4-4ce3-8941-2ce22cf5e404" }
        ruletype             = @{ instanceId = "bc5a31ac-95b5-4ec6-be1f-50a384bb165f"; valueId = "cb2ea689-ebc3-42ea-a7a4-c704bb13e3ad" }
        filename             = @{ instanceId = "0c1ceb2b-bbd4-46d4-9ba5-9ee7abe1f094"; valueId = "a165327c-f0e5-4c7d-9af1-d856b02191f7" }
        name                 = @{ instanceId = "fdabfcf9-afa4-4dbf-a4ef-d5c1549065e1"; valueId = "03f003e5-43ef-4e7e-bf30-57f00781fdcc" }
        description          = @{ instanceId = "b3714f3a-ead8-4682-a16f-ffa264c9d58f"; valueId = "5e82a1e9-ef4f-43ea-8031-93aace2ad14d" }
        appliesto            = @{ instanceId = "0cde1c42-c701-44b1-94b7-438dd4536128"; valueId = "2ec26569-c08f-434c-af3d-a50ac4a1ce26" }
        filepath             = @{ instanceId = "c3b7fda4-db6a-421d-bf04-d485e9d0cfb1"; valueId = "f011bcfc-03cd-4b28-a1f4-305278d7a030" }
        signaturesource      = @{ instanceId = "beb74dcd-b6c8-41b1-a95d-0874e96951e0"; valueId = "437fac65-8d18-433c-bd51-8edd33038082" }
        certificatetype      = @{ instanceId = "ea3b1b52-411c-4d89-80e9-c2289e59a97f"; valueId = "e36c490a-62b5-4b8c-8b2a-f099fad4441b" }
        fileversion          = @{ instanceId = "4a36432a-ad41-4ea6-b69f-05655afc43d2"; valueId = "9d5c2849-fa98-437c-92f6-abee4e9b8a0c" }
        filedescription      = @{ instanceId = "5e10c5a9-d3ca-4684-b425-e52238cf3c8b"; valueId = "df3081ea-4ea7-4f34-ac87-49b2e84d4c4b" }
        productname          = @{ instanceId = "234631a1-aeb1-436f-9e05-dcd9489caf08"; valueId = "e466f96d-0633-40b3-86a4-9e093b696077" }
        internalname         = @{ instanceId = "08511f12-25b5-4218-812c-39a2db444ef1"; valueId = "ec295dd4-6bbc-4fa8-a503-960784c53f41" }
    }

    # The settingValueTemplateId for the groupSettingCollectionValue entry
    $groupValueTemplateId = "0b1d415a-a4f1-4be4-a1bf-ae3137ec9450"

    # Helper to create template reference or null
    function New-TemplateRef($instanceId, $valueId) {
        if ($IsFirstRule -and $instanceId) {
            return @{ settingInstanceTemplateId = $instanceId }
        }
        return $null
    }

    function New-ValueTemplateRef($valueId) {
        if ($IsFirstRule -and $valueId) {
            return @{ useTemplateDefault = $false; settingValueTemplateId = $valueId }
        }
        return $null
    }

    # Build children array
    $children = @()

    # File Hash
    if ($FileHash) {
        $children += @{
            "@odata.type"                      = "#microsoft.graph.deviceManagementConfigurationSimpleSettingInstance"
            settingDefinitionId                = "${prefix}_filehash"
            settingInstanceTemplateReference    = New-TemplateRef $firstRuleTemplates.filehash.instanceId $null
            simpleSettingValue                 = @{
                "@odata.type"                  = "#microsoft.graph.deviceManagementConfigurationStringSettingValue"
                settingValueTemplateReference   = New-ValueTemplateRef $firstRuleTemplates.filehash.valueId
                value                          = $FileHash
            }
        }
    }

    # Rule Type (elevation type)
    $ruleTypeChildren = @()

    # Add validation children based on elevation type
    if ($ElevationType -eq "User Confirmed" -and $Validation -and $Validation.Count -gt 0) {
        # ChoiceSettingCollectionInstance for _ruletype_validation
        $collectionValues = @()
        foreach ($v in $Validation) {
            if ($validationMapUserConfirmed.ContainsKey($v)) {
                $collectionValues += @{
                    "@odata.type"                = "#microsoft.graph.deviceManagementConfigurationChoiceSettingValue"
                    children                     = @()
                    settingValueTemplateReference = $null
                    value                        = $validationMapUserConfirmed[$v]
                }
            }
        }
        if ($collectionValues.Count -gt 0) {
            $ruleTypeChildren += @{
                "@odata.type"                   = "#microsoft.graph.deviceManagementConfigurationChoiceSettingCollectionInstance"
                settingDefinitionId              = "${prefix}_ruletype_validation"
                settingInstanceTemplateReference  = $null
                choiceSettingCollectionValue      = $collectionValues
            }
        }
    }
    elseif ($ElevationType -eq "Elevate As Current User") {
        # Validation for Elevate As Current User: _ruletype_userconfirmeduservalidation
        if ($Validation -and $Validation.Count -gt 0) {
            $collectionValues = @()
            foreach ($v in $Validation) {
                if ($validationMapElevateAsCurrent.ContainsKey($v)) {
                    $collectionValues += @{
                        "@odata.type"                = "#microsoft.graph.deviceManagementConfigurationChoiceSettingValue"
                        children                     = @()
                        settingValueTemplateReference = $null
                        value                        = $validationMapElevateAsCurrent[$v]
                    }
                }
            }
            if ($collectionValues.Count -gt 0) {
                $ruleTypeChildren += @{
                    "@odata.type"                   = "#microsoft.graph.deviceManagementConfigurationChoiceSettingCollectionInstance"
                    settingDefinitionId              = "${prefix}_ruletype_userconfirmeduservalidation"
                    settingInstanceTemplateReference  = $null
                    choiceSettingCollectionValue      = $collectionValues
                }
            }
        }
        # Additional validation (business justification) uses _ruletype_userconfirmeduservalidation_2
        if ($AdditionalValidation -and $AdditionalValidation.Count -gt 0) {
            $addlValues = @()
            foreach ($v in $AdditionalValidation) {
                if ($additionalValidationMap.ContainsKey($v)) {
                    $addlValues += @{
                        "@odata.type"                = "#microsoft.graph.deviceManagementConfigurationChoiceSettingValue"
                        children                     = @()
                        settingValueTemplateReference = $null
                        value                        = $additionalValidationMap[$v]
                    }
                }
            }
            if ($addlValues.Count -gt 0) {
                $ruleTypeChildren += @{
                    "@odata.type"                   = "#microsoft.graph.deviceManagementConfigurationChoiceSettingCollectionInstance"
                    settingDefinitionId              = "${prefix}_ruletype_userconfirmeduservalidation_2"
                    settingInstanceTemplateReference  = $null
                    choiceSettingCollectionValue      = $addlValues
                }
            }
        }
    }

    $children += @{
        "@odata.type"                      = "#microsoft.graph.deviceManagementConfigurationChoiceSettingInstance"
        settingDefinitionId                = "${prefix}_ruletype"
        settingInstanceTemplateReference    = New-TemplateRef $firstRuleTemplates.ruletype.instanceId $null
        choiceSettingValue                 = @{
            children                       = $ruleTypeChildren
            settingValueTemplateReference   = New-ValueTemplateRef $firstRuleTemplates.ruletype.valueId
            value                          = $ruleTypeMap[$ElevationType]
        }
    }

    # File Name
    $children += @{
        "@odata.type"                      = "#microsoft.graph.deviceManagementConfigurationSimpleSettingInstance"
        settingDefinitionId                = "${prefix}_filename"
        settingInstanceTemplateReference    = New-TemplateRef $firstRuleTemplates.filename.instanceId $null
        simpleSettingValue                 = @{
            "@odata.type"                  = "#microsoft.graph.deviceManagementConfigurationStringSettingValue"
            settingValueTemplateReference   = New-ValueTemplateRef $firstRuleTemplates.filename.valueId
            value                          = $FileName
        }
    }

    # Signature Source
    if ($SignatureSource -ne "notConfigured" -and $CertificatePayload) {
        $sigSourceMap = @{
            "reusable" = "${prefix}_signaturesource_0"
            "upload"   = "${prefix}_signaturesource_1"
        }
        $certTypeMap = @{
            "publisher" = "${prefix}_publisher"
            "root"      = "${prefix}_issuingauthority"
        }
        $sigChildren = @()
        if ($SignatureSource -eq "reusable") {
            $sigChildren += @{
                "@odata.type"                   = "#microsoft.graph.deviceManagementConfigurationSimpleSettingInstance"
                settingDefinitionId              = "${prefix}_certificatepayloadwithreusablesetting"
                settingInstanceTemplateReference  = $null
                simpleSettingValue               = @{
                    "@odata.type"                = "#microsoft.graph.deviceManagementConfigurationReferenceSettingValue"
                    settingValueTemplateReference = $null
                    note                         = $null
                    value                        = $CertificatePayload
                }
            }
        }
        else {
            $sigChildren += @{
                "@odata.type"                   = "#microsoft.graph.deviceManagementConfigurationSimpleSettingInstance"
                settingDefinitionId              = "${prefix}_certificatefileupload"
                settingInstanceTemplateReference  = $null
                simpleSettingValue               = @{
                    "@odata.type"                = "#microsoft.graph.deviceManagementConfigurationStringSettingValue"
                    settingValueTemplateReference = $null
                    value                        = $CertificatePayload
                }
            }
        }
        $sigChildren += @{
            "@odata.type"                   = "#microsoft.graph.deviceManagementConfigurationChoiceSettingInstance"
            settingDefinitionId              = "${prefix}_certificatetype"
            settingInstanceTemplateReference  = New-TemplateRef $firstRuleTemplates.certificatetype.instanceId $null
            choiceSettingValue               = @{
                children                     = @()
                settingValueTemplateReference = New-ValueTemplateRef $firstRuleTemplates.certificatetype.valueId
                value                        = $certTypeMap[$CertificateType]
            }
        }
        $children += @{
            "@odata.type"                      = "#microsoft.graph.deviceManagementConfigurationChoiceSettingInstance"
            settingDefinitionId                = "${prefix}_signaturesource"
            settingInstanceTemplateReference    = New-TemplateRef $firstRuleTemplates.signaturesource.instanceId $null
            choiceSettingValue                 = @{
                children                       = $sigChildren
                settingValueTemplateReference   = New-ValueTemplateRef $firstRuleTemplates.signaturesource.valueId
                value                          = $sigSourceMap[$SignatureSource]
            }
        }
    }

    # Child Process Behavior (not in official template, always null refs)
    $children += @{
        "@odata.type"                      = "#microsoft.graph.deviceManagementConfigurationChoiceSettingInstance"
        settingDefinitionId                = "${prefix}_childprocessbehavior"
        settingInstanceTemplateReference    = $null
        choiceSettingValue                 = @{
            children                       = @()
            settingValueTemplateReference   = $null
            value                          = $childProcessMap[$ChildProcessBehavior]
        }
    }

    # Arguments (not in official template, always null refs)
    if ($RestrictArguments -eq "Allow list" -and $ArgumentList -and $ArgumentList.Count -gt 0) {
        $argValues = @()
        foreach ($arg in $ArgumentList) {
            $argValues += @{
                "@odata.type"                = "#microsoft.graph.deviceManagementConfigurationStringSettingValue"
                settingValueTemplateReference = $null
                value                        = $arg
            }
        }
        $children += @{
            "@odata.type"                      = "#microsoft.graph.deviceManagementConfigurationChoiceSettingInstance"
            settingDefinitionId                = "${prefix}_arguments"
            settingInstanceTemplateReference    = $null
            choiceSettingValue                 = @{
                children                       = @(
                    @{
                        "@odata.type"                   = "#microsoft.graph.deviceManagementConfigurationSimpleSettingCollectionInstance"
                        settingDefinitionId              = "${prefix}_arguments_restrictargumentlist"
                        settingInstanceTemplateReference  = $null
                        simpleSettingCollectionValue      = $argValues
                    }
                )
                settingValueTemplateReference   = $null
                value                          = "${prefix}_arguments_allow"
            }
        }
    }

    # Rule Name
    $children += @{
        "@odata.type"                      = "#microsoft.graph.deviceManagementConfigurationSimpleSettingInstance"
        settingDefinitionId                = "${prefix}_name"
        settingInstanceTemplateReference    = New-TemplateRef $firstRuleTemplates.name.instanceId $null
        simpleSettingValue                 = @{
            "@odata.type"                  = "#microsoft.graph.deviceManagementConfigurationStringSettingValue"
            settingValueTemplateReference   = New-ValueTemplateRef $firstRuleTemplates.name.valueId
            value                          = $RuleName
        }
    }

    # Rule Description (if provided)
    if ($RuleDescription) {
        $children += @{
            "@odata.type"                  = "#microsoft.graph.deviceManagementConfigurationSimpleSettingInstance"
            settingDefinitionId            = "${prefix}_description"
            settingInstanceTemplateReference = New-TemplateRef $firstRuleTemplates.description.instanceId $null
            simpleSettingValue             = @{
                "@odata.type"              = "#microsoft.graph.deviceManagementConfigurationStringSettingValue"
                settingValueTemplateReference = New-ValueTemplateRef $firstRuleTemplates.description.valueId
                value                      = $RuleDescription
            }
        }
    }

    # File Path (if provided)
    if ($FilePath) {
        $children += @{
            "@odata.type"                  = "#microsoft.graph.deviceManagementConfigurationSimpleSettingInstance"
            settingDefinitionId            = "${prefix}_filepath"
            settingInstanceTemplateReference = New-TemplateRef $firstRuleTemplates.filepath.instanceId $null
            simpleSettingValue             = @{
                "@odata.type"              = "#microsoft.graph.deviceManagementConfigurationStringSettingValue"
                settingValueTemplateReference = New-ValueTemplateRef $firstRuleTemplates.filepath.valueId
                value                      = $FilePath
            }
        }
    }

    # Product Name (if provided)
    if ($ProductName) {
        $children += @{
            "@odata.type"                  = "#microsoft.graph.deviceManagementConfigurationSimpleSettingInstance"
            settingDefinitionId            = "${prefix}_productname"
            settingInstanceTemplateReference = New-TemplateRef $firstRuleTemplates.productname.instanceId $null
            simpleSettingValue             = @{
                "@odata.type"              = "#microsoft.graph.deviceManagementConfigurationStringSettingValue"
                settingValueTemplateReference = New-ValueTemplateRef $firstRuleTemplates.productname.valueId
                value                      = $ProductName
            }
        }
    }

    # Internal Name (if provided)
    if ($InternalName) {
        $children += @{
            "@odata.type"                  = "#microsoft.graph.deviceManagementConfigurationSimpleSettingInstance"
            settingDefinitionId            = "${prefix}_internalname"
            settingInstanceTemplateReference = New-TemplateRef $firstRuleTemplates.internalname.instanceId $null
            simpleSettingValue             = @{
                "@odata.type"              = "#microsoft.graph.deviceManagementConfigurationStringSettingValue"
                settingValueTemplateReference = New-ValueTemplateRef $firstRuleTemplates.internalname.valueId
                value                      = $InternalName
            }
        }
    }

    # File Version (if provided)
    if ($FileVersion) {
        $children += @{
            "@odata.type"                  = "#microsoft.graph.deviceManagementConfigurationSimpleSettingInstance"
            settingDefinitionId            = "${prefix}_fileversion"
            settingInstanceTemplateReference = New-TemplateRef $firstRuleTemplates.fileversion.instanceId $null
            simpleSettingValue             = @{
                "@odata.type"              = "#microsoft.graph.deviceManagementConfigurationStringSettingValue"
                settingValueTemplateReference = New-ValueTemplateRef $firstRuleTemplates.fileversion.valueId
                value                      = $FileVersion
            }
        }
    }

    # File Description (if provided)
    if ($FileDescription) {
        $children += @{
            "@odata.type"                  = "#microsoft.graph.deviceManagementConfigurationSimpleSettingInstance"
            settingDefinitionId            = "${prefix}_filedescription"
            settingInstanceTemplateReference = New-TemplateRef $firstRuleTemplates.filedescription.instanceId $null
            simpleSettingValue             = @{
                "@odata.type"              = "#microsoft.graph.deviceManagementConfigurationStringSettingValue"
                settingValueTemplateReference = New-ValueTemplateRef $firstRuleTemplates.filedescription.valueId
                value                      = $FileDescription
            }
        }
    }

    # Applies To (default: all users)
    $children += @{
        "@odata.type"                      = "#microsoft.graph.deviceManagementConfigurationChoiceSettingInstance"
        settingDefinitionId                = "${prefix}_appliesto"
        settingInstanceTemplateReference    = New-TemplateRef $firstRuleTemplates.appliesto.instanceId $null
        choiceSettingValue                 = @{
            children                       = @()
            settingValueTemplateReference   = New-ValueTemplateRef $firstRuleTemplates.appliesto.valueId
            value                          = "${prefix}_allusers"
        }
    }

    # Build the group setting value
    $settingValueTemplateRef = $null
    if ($IsFirstRule) {
        $settingValueTemplateRef = @{ settingValueTemplateId = $groupValueTemplateId }
    }
    $ruleValue = @{
        settingValueTemplateReference = $settingValueTemplateRef
        children = $children
    }

    return $ruleValue
}

function New-EpmElevationPolicy {
    <#
    .SYNOPSIS
    Creates a new EPM Elevation Rules policy in Intune with the given rule.
    #>
    param(
        [Parameter(Mandatory)][string]$PolicyName,
        [Parameter(Mandatory)][hashtable]$RulePayload
    )

    $policyBody = @{
        name              = $PolicyName
        description       = ""
        platforms         = "windows10"
        technologies      = "endpointPrivilegeManagement"
        roleScopeTagIds   = @("0")
        templateReference = @{
            templateFamily = "endpointSecurityEndpointPrivilegeManagement"
            templateId     = "cff02aad-51b1-498d-83ad-81161a393f56_1"
        }
        settings          = @(
            @{
                "@odata.type"   = "#microsoft.graph.deviceManagementConfigurationSetting"
                settingInstance = @{
                    "@odata.type"                   = "#microsoft.graph.deviceManagementConfigurationGroupSettingCollectionInstance"
                    settingDefinitionId              = "device_vendor_msft_policy_privilegemanagement_elevationrules_{elevationrulename}"
                    settingInstanceTemplateReference  = @{
                        settingInstanceTemplateId = "ee3d2e5f-6b3d-4cb1-af9b-37b02d3dbae2"
                    }
                    groupSettingCollectionValue      = @($RulePayload)
                }
            }
        )
    }

    $uri = "https://graph.microsoft.com/beta/deviceManagement/configurationPolicies"
    $body = $policyBody | ConvertTo-Json -Depth 30
    $result = Invoke-MgGraphRequest -Method POST -Uri $uri -Body $body -ContentType "application/json" -ErrorAction Stop
    return $result
}

function Add-EpmRuleToExistingPolicy {
    <#
    .SYNOPSIS
    Adds a new elevation rule to an existing EPM policy by retrieving current settings and appending.
    #>
    param(
        [Parameter(Mandatory)][string]$PolicyId,
        [Parameter(Mandatory)][hashtable]$RulePayload
    )

    # Get current policy metadata
    $policyUri = "https://graph.microsoft.com/beta/deviceManagement/configurationPolicies('$PolicyId')"
    $policyInfo = Invoke-MgGraphRequest -Method GET -Uri $policyUri -ErrorAction Stop

    # Get current settings (rules)
    $settingsUri = "$policyUri/settings"
    $currentSettings = Invoke-MgGraphRequest -Method GET -Uri $settingsUri -ErrorAction Stop

    # The settings contain one item with groupSettingCollectionValue (array of rules)
    $existingRules = @($currentSettings.value[0].settingInstance.groupSettingCollectionValue)

    # Append the new rule
    $allRules = $existingRules + @($RulePayload)

    # Build the PUT body — PUT on the policy itself with settings included
    $putBody = @{
        name             = $policyInfo.name
        description      = $policyInfo.description
        platforms        = $policyInfo.platforms
        technologies     = $policyInfo.technologies
        roleScopeTagIds  = $policyInfo.roleScopeTagIds
        templateReference = $policyInfo.templateReference
        settings = @(
            @{
                "@odata.type"   = "#microsoft.graph.deviceManagementConfigurationSetting"
                settingInstance = @{
                    "@odata.type"                   = "#microsoft.graph.deviceManagementConfigurationGroupSettingCollectionInstance"
                    settingDefinitionId              = "device_vendor_msft_policy_privilegemanagement_elevationrules_{elevationrulename}"
                    settingInstanceTemplateReference  = @{
                        settingInstanceTemplateId = "ee3d2e5f-6b3d-4cb1-af9b-37b02d3dbae2"
                    }
                    groupSettingCollectionValue      = $allRules
                }
            }
        )
    }

    $body = $putBody | ConvertTo-Json -Depth 30
    Invoke-MgGraphRequest -Method PUT -Uri $policyUri -Body $body -ContentType "application/json" -ErrorAction Stop
}

# ==================== WPF Form Creation ====================

function New-WPFWindow {
    <#
    .SYNOPSIS
    Creates the main WPF window for the EPM Elevation Rule Builder.
    #>

    $xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="EPM Elevation Rule Builder"
        Height="830"
        Width="780"
        ResizeMode="NoResize"
        WindowStartupLocation="CenterScreen"
        Background="#F5F5F5">
    <Window.Resources>
        <Style x:Key="CustomButton" TargetType="Button">
            <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border Background="{TemplateBinding Background}"
                                BorderBrush="{TemplateBinding BorderBrush}"
                                BorderThickness="{TemplateBinding BorderThickness}"
                                CornerRadius="3">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"
                                            Opacity="{TemplateBinding Opacity}"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter Property="Opacity" Value="0.85"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter Property="Opacity" Value="0.7"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter Property="Opacity" Value="0.6"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style x:Key="FieldLabel" TargetType="TextBlock">
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="FontSize" Value="12"/>
            <Setter Property="VerticalAlignment" Value="Center"/>
            <Setter Property="Margin" Value="0,0,8,0"/>
        </Style>
        <Style x:Key="FieldValue" TargetType="TextBox">
            <Setter Property="IsReadOnly" Value="True"/>
            <Setter Property="Background" Value="#F0F0F0"/>
            <Setter Property="BorderBrush" Value="#D0D0D0"/>
            <Setter Property="Padding" Value="4,2"/>
            <Setter Property="FontSize" Value="12"/>
            <Setter Property="VerticalAlignment" Value="Center"/>
        </Style>
    </Window.Resources>
    <Grid>
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <!-- Title Bar -->
        <Border Grid.Row="0" Background="#0078D4" Padding="12">
            <Grid>
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>
                <TextBlock Grid.Column="0" Text="EPM Elevation Rule Builder" FontSize="20" FontWeight="Bold" Foreground="White" VerticalAlignment="Center"/>
                <TextBlock Grid.Column="1" Text="Endpoint Privilege Management" FontSize="11" Foreground="#B0D4F1" VerticalAlignment="Center"/>
            </Grid>
        </Border>

        <!-- Status Section -->
        <Border Grid.Row="1" Background="White" Margin="8,8,8,0" Padding="10" BorderBrush="#E0E0E0" BorderThickness="1">
            <Grid>
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="*"/>
                </Grid.ColumnDefinitions>

                <!-- Left: EPM Module Status -->
                <StackPanel Grid.Column="0" Orientation="Vertical">
                    <TextBlock Text="Module Status" FontSize="12" FontWeight="Bold" Margin="0,0,0,5"/>
                    <Grid Margin="0,0,0,3">
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="16"/>
                            <ColumnDefinition Width="*"/>
                        </Grid.ColumnDefinitions>
                        <Ellipse Grid.Column="0" Width="12" Height="12" x:Name="EpmStatusIndicator" Fill="#FFC107"/>
                        <TextBlock Grid.Column="1" x:Name="EpmStatusText" Text="EPM Module: Checking..." Margin="8,0,0,0" VerticalAlignment="Center"/>
                    </Grid>
                </StackPanel>

                <!-- Right: Graph API Status -->
                <StackPanel Grid.Column="1" Orientation="Vertical">
                    <TextBlock Text="Connection Status" FontSize="12" FontWeight="Bold" Margin="0,0,0,5"/>
                    <Grid Margin="0,0,0,3">
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="16"/>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="Auto"/>
                        </Grid.ColumnDefinitions>
                        <Ellipse Grid.Column="0" Width="12" Height="12" x:Name="GraphStatusIndicator" Fill="#D32F2F"/>
                        <TextBlock Grid.Column="1" x:Name="GraphStatusText" Text="Graph API: Not Connected" Margin="8,0,0,0" VerticalAlignment="Center"/>
                        <Button Grid.Column="2" x:Name="ConnectGraphButton" Content="Connect" Width="80" Height="24" Background="#0078D4" Foreground="White" Cursor="Hand" Style="{DynamicResource CustomButton}" Margin="8,0,0,0"/>
                    </Grid>
                </StackPanel>
            </Grid>
        </Border>

        <!-- File Browse Section -->
        <Border Grid.Row="2" Background="White" Margin="8,8,8,0" Padding="10" BorderBrush="#E0E0E0" BorderThickness="1">
            <Grid>
                <Grid.RowDefinitions>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="Auto"/>
                </Grid.RowDefinitions>

                <TextBlock Grid.Row="0" Text="File Selection" FontSize="12" FontWeight="Bold" Margin="0,0,0,8"/>

                <Grid Grid.Row="1">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="Auto"/>
                    </Grid.ColumnDefinitions>
                    <TextBox Grid.Column="0" x:Name="FilePathTextBox" IsReadOnly="True" Background="#F0F0F0" BorderBrush="#D0D0D0" Padding="4,4" FontSize="12" VerticalAlignment="Center" Text="No file selected..."/>
                    <Button Grid.Column="1" x:Name="BrowseButton" Content="Browse..." Width="90" Height="28" Background="#0078D4" Foreground="White" Cursor="Hand" Style="{DynamicResource CustomButton}" Margin="8,0,0,0"/>
                </Grid>
            </Grid>
        </Border>

        <!-- Tabbed Content -->
        <TabControl Grid.Row="3" Margin="8,8,8,0">

            <!-- File Attributes Tab -->
            <TabItem Header="File Attributes">
                <ScrollViewer VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
                <Border Background="White" Padding="10">
                    <Grid>
                        <Grid.RowDefinitions>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="*"/>
                        </Grid.RowDefinitions>

                        <TextBlock Grid.Row="0" Text="File Attributes (from EPM Module)" FontSize="12" FontWeight="Bold" Margin="0,0,0,10"/>

                        <Grid Grid.Row="1">
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="Auto"/>
                            </Grid.RowDefinitions>
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="120"/>
                                <ColumnDefinition Width="*"/>
                            </Grid.ColumnDefinitions>

                            <!-- FileName -->
                            <TextBlock Grid.Row="0" Grid.Column="0" Text="File Name:" Style="{StaticResource FieldLabel}"/>
                            <TextBox Grid.Row="0" Grid.Column="1" x:Name="DetailFileName" Style="{StaticResource FieldValue}" Margin="0,0,0,6"/>

                            <!-- FilePath -->
                            <TextBlock Grid.Row="1" Grid.Column="0" Text="File Path:" Style="{StaticResource FieldLabel}"/>
                            <TextBox Grid.Row="1" Grid.Column="1" x:Name="DetailFilePath" Style="{StaticResource FieldValue}" Margin="0,0,0,6"/>

                            <!-- FileHash -->
                            <TextBlock Grid.Row="2" Grid.Column="0" Text="File Hash:" Style="{StaticResource FieldLabel}"/>
                            <TextBox Grid.Row="2" Grid.Column="1" x:Name="DetailFileHash" Style="{StaticResource FieldValue}" Margin="0,0,0,6"/>

                            <!-- ProductName -->
                            <TextBlock Grid.Row="3" Grid.Column="0" Text="Product Name:" Style="{StaticResource FieldLabel}"/>
                            <TextBox Grid.Row="3" Grid.Column="1" x:Name="DetailProductName" Style="{StaticResource FieldValue}" Margin="0,0,0,6"/>

                            <!-- InternalName -->
                            <TextBlock Grid.Row="4" Grid.Column="0" Text="Internal Name:" Style="{StaticResource FieldLabel}"/>
                            <TextBox Grid.Row="4" Grid.Column="1" x:Name="DetailInternalName" Style="{StaticResource FieldValue}" Margin="0,0,0,6"/>

                            <!-- Version -->
                            <TextBlock Grid.Row="5" Grid.Column="0" Text="Version:" Style="{StaticResource FieldLabel}"/>
                            <TextBox Grid.Row="5" Grid.Column="1" x:Name="DetailVersion" Style="{StaticResource FieldValue}" Margin="0,0,0,6"/>

                            <!-- Description -->
                            <TextBlock Grid.Row="6" Grid.Column="0" Text="Description:" Style="{StaticResource FieldLabel}"/>
                            <TextBox Grid.Row="6" Grid.Column="1" x:Name="DetailDescription" Style="{StaticResource FieldValue}" Margin="0,0,0,6"/>

                            <!-- CompanyName -->
                            <TextBlock Grid.Row="7" Grid.Column="0" Text="Company Name:" Style="{StaticResource FieldLabel}"/>
                            <TextBox Grid.Row="7" Grid.Column="1" x:Name="DetailCompanyName" Style="{StaticResource FieldValue}" Margin="0,0,0,6"/>
                        </Grid>
                    </Grid>
                </Border>
                </ScrollViewer>
            </TabItem>

            <!-- Intune Policy Tab -->
            <TabItem Header="Intune Policy" x:Name="IntunePolicyTab" IsEnabled="False">
                <ScrollViewer VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
                <Border Background="White" Padding="10">
                    <StackPanel>

                    <!-- EPM Elevation Policy Section -->
                    <Grid>
                        <Grid.RowDefinitions>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="Auto"/>
                        </Grid.RowDefinitions>

                        <TextBlock Grid.Row="0" Text="EPM Elevation Policy" FontSize="12" FontWeight="Bold" Margin="0,0,0,10"/>

                        <!-- Operation Type Radio Buttons -->
                        <StackPanel Grid.Row="1" Orientation="Horizontal" Margin="0,0,0,8">
                            <RadioButton x:Name="NewPolicyRadio" Content="Create new elevation policy" IsChecked="True" VerticalAlignment="Center" Margin="0,0,20,0"/>
                            <RadioButton x:Name="ExistingPolicyRadio" Content="Add to existing policy" VerticalAlignment="Center"/>
                        </StackPanel>

                        <!-- New Policy Name (visible when New Policy is selected) -->
                        <Grid Grid.Row="2" x:Name="NewPolicyGrid" Margin="0,0,0,6">
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="160"/>
                                <ColumnDefinition Width="*"/>
                            </Grid.ColumnDefinitions>
                            <TextBlock Grid.Column="0" Text="Policy Name:" Style="{StaticResource FieldLabel}"/>
                            <TextBox Grid.Column="1" x:Name="NewPolicyNameTextBox" Padding="4,2" FontSize="12" VerticalAlignment="Center"/>
                        </Grid>

                        <!-- Existing Policy Selection (visible when Existing Policy is selected) -->
                        <Grid Grid.Row="3" x:Name="ExistingPolicyGrid" Visibility="Collapsed" Margin="0,0,0,6">
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="160"/>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="Auto"/>
                            </Grid.ColumnDefinitions>
                            <TextBlock Grid.Column="0" Text="Select Policy:" Style="{StaticResource FieldLabel}"/>
                            <ComboBox Grid.Column="1" x:Name="ExistingPoliciesDropdown" Height="24" FontSize="12" VerticalAlignment="Center"/>
                            <Button Grid.Column="2" x:Name="RefreshPoliciesButton" Content="Refresh" Width="70" Height="24" Background="#107C10" Foreground="White" Cursor="Hand" Style="{DynamicResource CustomButton}" Margin="8,0,0,0"/>
                        </Grid>
                    </Grid>

                    <!-- Separator -->
                    <Separator Margin="0,10,0,10"/>

                    <!-- Rule Configuration -->
                    <Grid>
                        <Grid.RowDefinitions>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="Auto"/>
                        </Grid.RowDefinitions>

                        <TextBlock Grid.Row="0" Text="Rule Configuration" FontSize="12" FontWeight="Bold" Margin="0,0,0,10"/>

                        <Grid Grid.Row="1">
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="Auto"/>
                            </Grid.RowDefinitions>
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="160"/>
                                <ColumnDefinition Width="*"/>
                            </Grid.ColumnDefinitions>

                            <!-- Rule Name -->
                            <TextBlock Grid.Row="0" Grid.Column="0" Text="Rule Name:" Style="{StaticResource FieldLabel}"/>
                            <TextBox Grid.Row="0" Grid.Column="1" x:Name="RuleNameTextBox" Padding="4,2" FontSize="12" VerticalAlignment="Center" Margin="0,0,0,6"/>

                            <!-- Description -->
                            <TextBlock Grid.Row="1" Grid.Column="0" Text="Description:" Style="{StaticResource FieldLabel}"/>
                            <TextBox Grid.Row="1" Grid.Column="1" x:Name="RuleDescriptionTextBox" Padding="4,2" FontSize="12" VerticalAlignment="Center" Margin="0,0,0,6" Height="44" TextWrapping="Wrap" AcceptsReturn="True" VerticalScrollBarVisibility="Auto"/>

                            <!-- Elevation Type -->
                            <TextBlock Grid.Row="2" Grid.Column="0" Text="Elevation Type:" Style="{StaticResource FieldLabel}"/>
                            <ComboBox Grid.Row="2" Grid.Column="1" x:Name="ElevationTypeDropdown" Height="24" FontSize="12" VerticalAlignment="Center" Margin="0,0,0,6" SelectedIndex="0">
                                <ComboBoxItem Content="User Confirmed"/>
                                <ComboBoxItem Content="Automatic"/>
                                <ComboBoxItem Content="Deny"/>
                                <ComboBoxItem Content="Support Approved"/>
                                <ComboBoxItem Content="Elevate As Current User"/>
                            </ComboBox>

                            <!-- Validation (visible for User Confirmed / Elevate As Current User) -->
                            <TextBlock Grid.Row="3" Grid.Column="0" x:Name="ValidationLabel" Text="Validation:" Style="{StaticResource FieldLabel}" Visibility="Collapsed"/>
                            <Grid Grid.Row="3" Grid.Column="1" Margin="0,0,0,6" Visibility="Collapsed" x:Name="ValidationGrid">
                                <ComboBox x:Name="ValidationDropdown" Height="24" FontSize="12" VerticalAlignment="Center"/>
                                <TextBlock x:Name="ValidationText" Text="Select validation..." FontSize="12" VerticalAlignment="Center" Margin="4,0,20,0" IsHitTestVisible="False" Foreground="#555"/>
                            </Grid>

                            <!-- Additional Validation Requirements (visible for Elevate As Current User) -->
                            <TextBlock Grid.Row="4" Grid.Column="0" x:Name="AdditionalValidationLabel" Text="Additional Validation:" Style="{StaticResource FieldLabel}" Visibility="Collapsed"/>
                            <Grid Grid.Row="4" Grid.Column="1" Margin="0,0,0,6" Visibility="Collapsed" x:Name="AdditionalValidationGrid">
                                <ComboBox x:Name="AdditionalValidationDropdown" Height="24" FontSize="12" VerticalAlignment="Center"/>
                                <TextBlock x:Name="AdditionalValidationText" Text="Select validation..." FontSize="12" VerticalAlignment="Center" Margin="4,0,20,0" IsHitTestVisible="False" Foreground="#555"/>
                            </Grid>

                            <!-- Child Process Behavior -->
                            <TextBlock Grid.Row="5" Grid.Column="0" Text="Child Process Behavior:" Style="{StaticResource FieldLabel}"/>
                            <ComboBox Grid.Row="5" Grid.Column="1" x:Name="ChildProcessDropdown" Height="24" FontSize="12" VerticalAlignment="Center" Margin="0,0,0,6" SelectedIndex="0">
                                <ComboBoxItem Content="Require rule to elevate"/>
                                <ComboBoxItem Content="Deny all"/>
                                <ComboBoxItem Content="Allow child processes to run elevated"/>
                            </ComboBox>

                            <!-- Signature Source -->
                            <TextBlock Grid.Row="6" Grid.Column="0" Text="Signature Source:" Style="{StaticResource FieldLabel}"/>
                            <ComboBox Grid.Row="6" Grid.Column="1" x:Name="SignatureSourceDropdown" Height="24" FontSize="12" VerticalAlignment="Center" Margin="0,0,0,6" SelectedIndex="0">
                                <ComboBoxItem Content="Not configured"/>
                                <ComboBoxItem Content="Use a certificate file in reusable settings"/>
                                <ComboBoxItem Content="Upload a certificate file"/>
                                <ComboBoxItem Content="Upload a certificate and use as a reusable setting"/>
                            </ComboBox>

                            <!-- Reusable Settings (visible when 'Use a certificate file in reusable settings' is selected) -->
                            <TextBlock Grid.Row="7" Grid.Column="0" x:Name="ReusableSettingsLabel" Text="Reusable Settings:" Style="{StaticResource FieldLabel}" Visibility="Collapsed"/>
                            <Grid Grid.Row="7" Grid.Column="1" x:Name="ReusableSettingsGrid" Visibility="Collapsed" Margin="0,0,0,6">
                                <Grid.ColumnDefinitions>
                                    <ColumnDefinition Width="*"/>
                                    <ColumnDefinition Width="Auto"/>
                                </Grid.ColumnDefinitions>
                                <ComboBox Grid.Column="0" x:Name="ReusableSettingsDropdown" Height="24" FontSize="12" VerticalAlignment="Center"/>
                                <Button Grid.Column="1" x:Name="RefreshReusableButton" Content="Refresh" Width="70" Height="24" Background="#107C10" Foreground="White" Cursor="Hand" Style="{DynamicResource CustomButton}" Margin="8,0,0,0"/>
                            </Grid>

                            <!-- Upload Certificate (visible when 'Upload a certificate file' or 'Upload as reusable setting' is selected) -->
                            <TextBlock Grid.Row="8" Grid.Column="0" x:Name="UploadCertLabel" Text="Certificate File:" Style="{StaticResource FieldLabel}" Visibility="Collapsed"/>
                            <Grid Grid.Row="8" Grid.Column="1" x:Name="UploadCertGrid" Visibility="Collapsed" Margin="0,0,0,6">
                                <Grid.ColumnDefinitions>
                                    <ColumnDefinition Width="*"/>
                                    <ColumnDefinition Width="Auto"/>
                                </Grid.ColumnDefinitions>
                                <TextBox Grid.Column="0" x:Name="CertFilePathTextBox" IsReadOnly="True" Background="#F0F0F0" BorderBrush="#D0D0D0" Padding="4,2" FontSize="12" VerticalAlignment="Center" Text="No certificate selected..."/>
                                <Button Grid.Column="1" x:Name="BrowseCertButton" Content="Browse..." Width="70" Height="24" Background="#0078D4" Foreground="White" Cursor="Hand" Style="{DynamicResource CustomButton}" Margin="8,0,0,0"/>
                            </Grid>

                            <!-- Certificate Type (visible when uploading a certificate) -->
                            <TextBlock Grid.Row="9" Grid.Column="0" x:Name="CertTypeLabel" Text="Certificate Type:" Style="{StaticResource FieldLabel}" Visibility="Collapsed"/>
                            <StackPanel Grid.Row="9" Grid.Column="1" x:Name="CertTypePanel" Orientation="Horizontal" Margin="0,0,0,6" Visibility="Collapsed">
                                <RadioButton x:Name="PublisherCertRadio" Content="Publisher" IsChecked="True" VerticalAlignment="Center" Margin="0,0,20,0"/>
                                <RadioButton x:Name="RootCertRadio" Content="Certificate Authority" VerticalAlignment="Center"/>
                            </StackPanel>

                            <!-- Reusable Setting Name (visible when 'Upload as reusable setting' is selected) -->
                            <TextBlock Grid.Row="10" Grid.Column="0" x:Name="ReusableNameLabel" Text="Reusable Setting Name:" Style="{StaticResource FieldLabel}" Visibility="Collapsed"/>
                            <TextBox Grid.Row="10" Grid.Column="1" x:Name="ReusableNameTextBox" Padding="4,2" FontSize="12" VerticalAlignment="Center" Margin="0,0,0,6" Visibility="Collapsed" ToolTip="Name for the new reusable setting"/>

                            <!-- Restrict Arguments -->
                            <TextBlock Grid.Row="11" Grid.Column="0" Text="Restrict Arguments:" Style="{StaticResource FieldLabel}"/>
                            <ComboBox Grid.Row="11" Grid.Column="1" x:Name="RestrictArgsDropdown" Height="24" FontSize="12" VerticalAlignment="Center" Margin="0,0,0,6" SelectedIndex="0">
                                <ComboBoxItem Content="Not configured"/>
                                <ComboBoxItem Content="Allow list"/>
                            </ComboBox>

                            <!-- Arguments TextBox (visible when Allow is selected) -->
                            <TextBlock Grid.Row="12" Grid.Column="0" x:Name="ArgsLabel" Text="Allowed Arguments:" Style="{StaticResource FieldLabel}" Visibility="Collapsed"/>
                            <Grid Grid.Row="12" Grid.Column="1" Margin="0,0,0,6" Visibility="Collapsed" x:Name="ArgsGrid">
                                <TextBox x:Name="ArgsTextBox" Padding="4,2" FontSize="12" VerticalAlignment="Center" ToolTip="Enter allowed arguments, each starting with /"/>
                                <TextBlock x:Name="ArgsHintText" Text="e.g. /silent /norestart /config" FontSize="12" VerticalAlignment="Center" Margin="6,0,0,0" IsHitTestVisible="False" Foreground="#999"/>
                            </Grid>
                        </Grid>
                    </Grid>

                    </StackPanel>
                </Border>
                </ScrollViewer>
            </TabItem>

        </TabControl>

        <!-- Footer -->
        <Border Grid.Row="4" Background="White" BorderBrush="#E0E0E0" BorderThickness="0,1,0,0" Padding="8" Margin="0,8,0,0">
            <Grid>
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>

                <TextBlock Grid.Column="0" x:Name="StatusBarText" Text="Ready" FontSize="11" Foreground="#666666" VerticalAlignment="Center" Margin="4,0,0,0"/>
                <Button Grid.Column="2" x:Name="SubmitButton" Content="Submit Rule" Width="100" Height="28" Background="#107C10" Foreground="White" Margin="0,0,8,0" Cursor="Hand" Style="{DynamicResource CustomButton}"/>
                <Button Grid.Column="3" x:Name="ClearButton" Content="Clear" Width="100" Height="28" Background="#757575" Foreground="White" Margin="0,0,8,0" Cursor="Hand" Style="{DynamicResource CustomButton}"/>
                <Button Grid.Column="4" x:Name="ExitButton" Content="Exit" Width="100" Height="28" Background="#D32F2F" Foreground="White" Cursor="Hand" Style="{DynamicResource CustomButton}"/>
            </Grid>
        </Border>
    </Grid>
</Window>
"@

    return $xaml
}

# ==================== Main Script Execution ====================

try {
    # Add required assemblies
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName PresentationFramework
    Add-Type -AssemblyName PresentationCore
    Add-Type -AssemblyName WindowsBase

    # ---- Splash Screen ----
    $splashXaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Initializing..."
        Height="200"
        Width="400"
        WindowStartupLocation="CenterScreen"
        Background="#F5F5F5"
        WindowStyle="None"
        AllowsTransparency="True">
    <Grid Background="White">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>
        <TextBlock Grid.Row="0" Text="EPM Elevation Rule Builder" FontSize="16" FontWeight="Bold" Foreground="#0078D4" Margin="20,20,20,0" TextAlignment="Center"/>
        <TextBlock Grid.Row="1" x:Name="StatusText" Text="Initializing..." FontSize="12" Foreground="#333333" Margin="20,15,20,0" TextAlignment="Center"/>
        <ProgressBar Grid.Row="2" x:Name="InitProgress" Height="8" Margin="20,20,20,20" Background="#E0E0E0" Foreground="#0078D4" IsIndeterminate="True"/>
    </Grid>
</Window>
"@

    $splashReader = [System.Xml.XmlNodeReader]::new([xml]$splashXaml)
    $splashWindow = [System.Windows.Markup.XamlReader]::Load($splashReader)
    $statusText = $splashWindow.FindName("StatusText")
    $splashWindow.Show()
    Start-Sleep -Milliseconds 100
    $dispatcher = $splashWindow.Dispatcher

    # Check EPM module
    $statusText.Text = "Checking EPM module..."
    $dispatcher.Invoke([System.Action]{}, [System.Windows.Threading.DispatcherPriority]::Render)
    $epmAvailable = Test-EpmModule

    # Initialize Graph modules
    $statusText.Text = "Loading Microsoft Graph modules..."
    $dispatcher.Invoke([System.Action]{}, [System.Windows.Threading.DispatcherPriority]::Render)
    $graphModulesReady = Initialize-GraphModules

    $splashWindow.Close()

    if (-not $graphModulesReady) {
        [System.Windows.Forms.MessageBox]::Show(
            "Failed to initialize Microsoft Graph modules. The script will continue but Graph API features will be unavailable.",
            "Warning",
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Warning
        )
    }

    # ---- Main Window ----
    $xaml = New-WPFWindow
    $xmlReader = [System.Xml.XmlNodeReader]::new([xml]$xaml)
    $window = [System.Windows.Markup.XamlReader]::Load($xmlReader)

    if ($null -eq $window) {
        throw "Failed to create main window"
    }

    # Get control references
    $EpmStatusIndicator    = $window.FindName("EpmStatusIndicator")
    $EpmStatusText         = $window.FindName("EpmStatusText")
    $GraphStatusIndicator  = $window.FindName("GraphStatusIndicator")
    $GraphStatusText       = $window.FindName("GraphStatusText")
    $ConnectGraphButton    = $window.FindName("ConnectGraphButton")
    $FilePathTextBox       = $window.FindName("FilePathTextBox")
    $BrowseButton          = $window.FindName("BrowseButton")
    $DetailFileName        = $window.FindName("DetailFileName")
    $DetailFilePath        = $window.FindName("DetailFilePath")
    $DetailFileHash        = $window.FindName("DetailFileHash")
    $DetailProductName     = $window.FindName("DetailProductName")
    $DetailInternalName    = $window.FindName("DetailInternalName")
    $DetailVersion         = $window.FindName("DetailVersion")
    $DetailDescription     = $window.FindName("DetailDescription")
    $DetailCompanyName     = $window.FindName("DetailCompanyName")
    $ClearButton           = $window.FindName("ClearButton")
    $SubmitButton          = $window.FindName("SubmitButton")
    $ExitButton            = $window.FindName("ExitButton")
    $StatusBarText         = $window.FindName("StatusBarText")
    $RuleNameTextBox       = $window.FindName("RuleNameTextBox")
    $RuleDescriptionTextBox = $window.FindName("RuleDescriptionTextBox")
    $ElevationTypeDropdown = $window.FindName("ElevationTypeDropdown")
    $ValidationDropdown    = $window.FindName("ValidationDropdown")
    $ValidationText        = $window.FindName("ValidationText")
    $ValidationGrid        = $window.FindName("ValidationGrid")
    $AdditionalValidationDropdown = $window.FindName("AdditionalValidationDropdown")
    $AdditionalValidationText = $window.FindName("AdditionalValidationText")
    $AdditionalValidationGrid = $window.FindName("AdditionalValidationGrid")

    # ---- Helper: Update ValidationText overlay from checked items ----
    function Update-ValidationText {
        $checked = @()
        foreach ($cb in $ValidationDropdown.Items) {
            if ($cb.IsChecked) { $checked += $cb.Content }
        }
        if ($checked.Count -gt 0) {
            $ValidationText.Text = $checked -join ', '
            $ValidationText.Foreground = [System.Windows.Media.Brushes]::Black
        } else {
            $ValidationText.Text = 'Select validation...'
            $ValidationText.Foreground = [System.Windows.Media.Brushes]::Gray
        }
    }

    function Clear-ValidationChecks {
        foreach ($cb in $ValidationDropdown.Items) {
            $cb.IsChecked = $false
        }
        $ValidationText.Text = 'Select validation...'
        $ValidationText.Foreground = [System.Windows.Media.Brushes]::Gray
    }

    function Set-ValidationItems {
        param([string[]]$Labels)
        $ValidationDropdown.Items.Clear()
        foreach ($label in $Labels) {
            $cb = New-Object System.Windows.Controls.CheckBox
            $cb.Content = $label
            $cb.Margin = [System.Windows.Thickness]::new(2)
            $cb.Add_Click({ Update-ValidationText })
            [void]$ValidationDropdown.Items.Add($cb)
        }
        $ValidationText.Text = 'Select validation...'
        $ValidationText.Foreground = [System.Windows.Media.Brushes]::Gray
    }

    # ---- Helper: Update AdditionalValidationText overlay from checked items ----
    function Update-AdditionalValidationText {
        $checked = @()
        foreach ($cb in $AdditionalValidationDropdown.Items) {
            if ($cb.IsChecked) { $checked += $cb.Content }
        }
        if ($checked.Count -gt 0) {
            $AdditionalValidationText.Text = $checked -join ', '
            $AdditionalValidationText.Foreground = [System.Windows.Media.Brushes]::Black
        } else {
            $AdditionalValidationText.Text = 'Select validation...'
            $AdditionalValidationText.Foreground = [System.Windows.Media.Brushes]::Gray
        }
    }

    function Clear-AdditionalValidationChecks {
        foreach ($cb in $AdditionalValidationDropdown.Items) {
            $cb.IsChecked = $false
        }
        $AdditionalValidationText.Text = 'Select validation...'
        $AdditionalValidationText.Foreground = [System.Windows.Media.Brushes]::Gray
    }

    function Set-AdditionalValidationItems {
        param([string[]]$Labels)
        $AdditionalValidationDropdown.Items.Clear()
        foreach ($label in $Labels) {
            $cb = New-Object System.Windows.Controls.CheckBox
            $cb.Content = $label
            $cb.Margin = [System.Windows.Thickness]::new(2)
            $cb.Add_Click({ Update-AdditionalValidationText })
            [void]$AdditionalValidationDropdown.Items.Add($cb)
        }
        $AdditionalValidationText.Text = 'Select validation...'
        $AdditionalValidationText.Foreground = [System.Windows.Media.Brushes]::Gray
    }

    # Keep dropdown open when clicking checkboxes
    $ValidationDropdown.Add_PreviewMouseDown({
        param($s, $e)
        $source = $e.OriginalSource
        while ($source -and $source -isnot [System.Windows.Controls.CheckBox]) {
            if ($source -is [System.Windows.DependencyObject]) {
                $source = [System.Windows.Media.VisualTreeHelper]::GetParent($source)
            } else { break }
        }
        if ($source -is [System.Windows.Controls.CheckBox]) {
            $source.IsChecked = -not $source.IsChecked
            Update-ValidationText
            $e.Handled = $true
        }
    })

    # Keep additional validation dropdown open when clicking checkboxes
    $AdditionalValidationDropdown.Add_PreviewMouseDown({
        param($s, $e)
        $source = $e.OriginalSource
        while ($source -and $source -isnot [System.Windows.Controls.CheckBox]) {
            if ($source -is [System.Windows.DependencyObject]) {
                $source = [System.Windows.Media.VisualTreeHelper]::GetParent($source)
            } else { break }
        }
        if ($source -is [System.Windows.Controls.CheckBox]) {
            $source.IsChecked = -not $source.IsChecked
            Update-AdditionalValidationText
            $e.Handled = $true
        }
    })

    # Prevent typing in the validation dropdown text area
    $ValidationDropdown.Add_PreviewTextInput({ param($s, $e); $e.Handled = $true })
    $ValidationDropdown.Add_PreviewKeyDown({
        param($s, $e)
        if ($e.Key -ne 'Tab' -and $e.Key -ne 'Escape') { $e.Handled = $true }
    })

    # Prevent typing in the additional validation dropdown text area
    $AdditionalValidationDropdown.Add_PreviewTextInput({ param($s, $e); $e.Handled = $true })
    $AdditionalValidationDropdown.Add_PreviewKeyDown({
        param($s, $e)
        if ($e.Key -ne 'Tab' -and $e.Key -ne 'Escape') { $e.Handled = $true }
    })

    # Populate initial validation items for default "User Confirmed" elevation type
    Set-ValidationItems -Labels @('Business Justification', 'Windows Authentication')

    $ChildProcessDropdown  = $window.FindName("ChildProcessDropdown")
    $SignatureSourceDropdown = $window.FindName("SignatureSourceDropdown")
    $ReusableSettingsLabel = $window.FindName("ReusableSettingsLabel")
    $ReusableSettingsGrid  = $window.FindName("ReusableSettingsGrid")
    $ReusableSettingsDropdown = $window.FindName("ReusableSettingsDropdown")
    $RefreshReusableButton = $window.FindName("RefreshReusableButton")
    $UploadCertLabel       = $window.FindName("UploadCertLabel")
    $UploadCertGrid        = $window.FindName("UploadCertGrid")
    $CertFilePathTextBox   = $window.FindName("CertFilePathTextBox")
    $BrowseCertButton      = $window.FindName("BrowseCertButton")
    $ReusableNameLabel     = $window.FindName("ReusableNameLabel")
    $ReusableNameTextBox   = $window.FindName("ReusableNameTextBox")
    $CertTypeLabel         = $window.FindName("CertTypeLabel")
    $CertTypePanel         = $window.FindName("CertTypePanel")
    $PublisherCertRadio    = $window.FindName("PublisherCertRadio")
    $RootCertRadio         = $window.FindName("RootCertRadio")
    $RestrictArgsDropdown  = $window.FindName("RestrictArgsDropdown")
    $ArgsLabel             = $window.FindName("ArgsLabel")
    $ArgsTextBox           = $window.FindName("ArgsTextBox")
    $ArgsGrid              = $window.FindName("ArgsGrid")
    $ArgsHintText          = $window.FindName("ArgsHintText")
    $ValidationLabel       = $window.FindName("ValidationLabel")
    $AdditionalValidationLabel = $window.FindName("AdditionalValidationLabel")
    $NewPolicyRadio        = $window.FindName("NewPolicyRadio")
    $ExistingPolicyRadio   = $window.FindName("ExistingPolicyRadio")
    $NewPolicyGrid         = $window.FindName("NewPolicyGrid")
    $ExistingPolicyGrid    = $window.FindName("ExistingPolicyGrid")
    $NewPolicyNameTextBox  = $window.FindName("NewPolicyNameTextBox")
    $ExistingPoliciesDropdown = $window.FindName("ExistingPoliciesDropdown")
    $RefreshPoliciesButton = $window.FindName("RefreshPoliciesButton")
    $IntunePolicyTab       = $window.FindName("IntunePolicyTab")

    # ---- Set EPM module status ----
    if ($epmAvailable) {
        $EpmStatusIndicator.Fill = "#4CAF50"
        $EpmStatusText.Text = "EPM Module: Loaded"
    }
    else {
        $EpmStatusIndicator.Fill = "#D32F2F"
        $EpmStatusText.Text = "EPM Module: Not Found"
        $BrowseButton.IsEnabled = $false
        $StatusBarText.Text = "EPM module not found at $script:EpmModulePath"
    }

    # ---- Helper: Enable/disable Intune Policy tab based on conditions ----
    function Update-IntunePolicyTabState {
        if ($global:graphConnected -and $null -ne $global:currentFileAttributes) {
            $IntunePolicyTab.IsEnabled = $true
            Refresh-EpmPolicies
        } else {
            $IntunePolicyTab.IsEnabled = $false
        }
    }

    # ---- Helper: Load EPM policies into the Existing Policies dropdown ----
    function Refresh-EpmPolicies {
        if (-not $global:graphConnected) { return }
        $StatusBarText.Text = "Loading EPM policies..."
        $window.Dispatcher.Invoke([System.Action]{}, [System.Windows.Threading.DispatcherPriority]::Render)
        $policies = Get-EpmPolicies
        $ExistingPoliciesDropdown.Items.Clear()
        foreach ($policy in $policies) {
            $item = New-Object System.Windows.Controls.ComboBoxItem
            $item.Content = $policy.Name
            $item.Tag = $policy.ID
            [void]$ExistingPoliciesDropdown.Items.Add($item)
        }
        if ($policies.Count -gt 0) {
            $StatusBarText.Text = "$($policies.Count) EPM policies found"
        } else {
            $StatusBarText.Text = "No EPM elevation policies found"
        }
    }

    # ---- Set initial visibility for Validation (default Elevation Type is User Confirmed) ----
    $ValidationLabel.Visibility = "Visible"
    $ValidationGrid.Visibility = "Visible"

    # ---- Helper: Clear file details ----
    function Clear-FileDetails {
        $DetailFileName.Text    = ""
        $DetailFilePath.Text    = ""
        $DetailFileHash.Text    = ""
        $DetailProductName.Text = ""
        $DetailInternalName.Text = ""
        $DetailVersion.Text     = ""
        $DetailDescription.Text = ""
        $DetailCompanyName.Text = ""
        $FilePathTextBox.Text   = "No file selected..."
        $RuleNameTextBox.Text   = ""
        $RuleDescriptionTextBox.Text = ""
        $ElevationTypeDropdown.SelectedIndex = 0
        Clear-ValidationChecks
        Clear-AdditionalValidationChecks
        $ChildProcessDropdown.SelectedIndex = 0
        $SignatureSourceDropdown.SelectedIndex = 0
        $ReusableSettingsDropdown.Items.Clear()
        $CertFilePathTextBox.Text = "No certificate selected..."
        $ReusableNameTextBox.Text = ""
        $PublisherCertRadio.IsChecked = $true
        $RestrictArgsDropdown.SelectedIndex = 0
        $ArgsTextBox.Text = ""
        $NewPolicyRadio.IsChecked = $true
        $NewPolicyNameTextBox.Text = ""
        $ExistingPoliciesDropdown.Items.Clear()
        $global:currentFileAttributes = $null
        $StatusBarText.Text = "Cleared"
        Update-IntunePolicyTabState
    }

    # ---- Helper: Populate file details from EPM attributes ----
    function Set-FileDetails {
        param($Attributes)

        if ($null -eq $Attributes) { return }

        $DetailFileName.Text     = if ($Attributes.FileName)    { $Attributes.FileName }    else { "" }
        $DetailFilePath.Text     = if ($Attributes.FilePath)    { $Attributes.FilePath }    else { "" }
        $DetailFileHash.Text     = if ($Attributes.FileHash)    { $Attributes.FileHash }    else { "" }
        $DetailProductName.Text  = if ($Attributes.ProductName) { $Attributes.ProductName } else { "" }
        $DetailInternalName.Text = if ($Attributes.InternalName){ $Attributes.InternalName } else { "" }
        $DetailVersion.Text      = if ($Attributes.FileVersion) { $Attributes.FileVersion } else { "" }
        $DetailDescription.Text  = if ($Attributes.Description) { $Attributes.Description } else { "" }
        $DetailCompanyName.Text  = if ($Attributes.CompanyName) { $Attributes.CompanyName } else { "" }
    }

    # ==================== Event Handlers ====================

    # Elevation Type dropdown - show/hide Validation and Additional Validation
    $ElevationTypeDropdown.Add_SelectionChanged({
        $selected = $ElevationTypeDropdown.SelectedItem.Content
        switch ($selected) {
            "User Confirmed" {
                Set-ValidationItems -Labels @('Business Justification', 'Windows Authentication')
                $ValidationLabel.Visibility = "Visible"
                $ValidationGrid.Visibility = "Visible"
                $AdditionalValidationLabel.Visibility = "Collapsed"
                $AdditionalValidationGrid.Visibility = "Collapsed"
                Clear-AdditionalValidationChecks
            }
            "Elevate As Current User" {
                Set-ValidationItems -Labels @('Windows Authentication')
                $ValidationLabel.Visibility = "Visible"
                $ValidationGrid.Visibility = "Visible"
                $AdditionalValidationLabel.Visibility = "Visible"
                $AdditionalValidationGrid.Visibility = "Visible"
                Set-AdditionalValidationItems -Labels @('Business Justification')
            }
            default {
                $ValidationLabel.Visibility = "Collapsed"
                $ValidationGrid.Visibility = "Collapsed"
                Clear-ValidationChecks
                $AdditionalValidationLabel.Visibility = "Collapsed"
                $AdditionalValidationGrid.Visibility = "Collapsed"
                Clear-AdditionalValidationChecks
            }
        }
    })

    # Signature Source dropdown - show/hide reusable settings or certificate upload
    $SignatureSourceDropdown.Add_SelectionChanged({
        $selected = $SignatureSourceDropdown.SelectedItem.Content
        switch ($selected) {
            "Use a certificate file in reusable settings" {
                $ReusableSettingsLabel.Visibility = "Visible"
                $ReusableSettingsGrid.Visibility = "Visible"
                $UploadCertLabel.Visibility = "Collapsed"
                $UploadCertGrid.Visibility = "Collapsed"
                $CertFilePathTextBox.Text = "No certificate selected..."
                $CertTypeLabel.Visibility = "Collapsed"
                $CertTypePanel.Visibility = "Collapsed"
                $ReusableNameLabel.Visibility = "Collapsed"
                $ReusableNameTextBox.Visibility = "Collapsed"
                $ReusableNameTextBox.Text = ""
                # Auto-load reusable settings if dropdown is empty and connected
                if ($ReusableSettingsDropdown.Items.Count -eq 0 -and $global:graphConnected) {
                    Refresh-ReusableSettings
                }
            }
            "Upload a certificate file" {
                $ReusableSettingsLabel.Visibility = "Collapsed"
                $ReusableSettingsGrid.Visibility = "Collapsed"
                $ReusableSettingsDropdown.SelectedIndex = -1
                $UploadCertLabel.Visibility = "Visible"
                $UploadCertGrid.Visibility = "Visible"
                $CertTypeLabel.Visibility = "Visible"
                $CertTypePanel.Visibility = "Visible"
                $ReusableNameLabel.Visibility = "Collapsed"
                $ReusableNameTextBox.Visibility = "Collapsed"
                $ReusableNameTextBox.Text = ""
            }
            "Upload a certificate and use as a reusable setting" {
                $ReusableSettingsLabel.Visibility = "Collapsed"
                $ReusableSettingsGrid.Visibility = "Collapsed"
                $ReusableSettingsDropdown.SelectedIndex = -1
                $UploadCertLabel.Visibility = "Visible"
                $UploadCertGrid.Visibility = "Visible"
                $CertTypeLabel.Visibility = "Visible"
                $CertTypePanel.Visibility = "Visible"
                $ReusableNameLabel.Visibility = "Visible"
                $ReusableNameTextBox.Visibility = "Visible"
            }
            default {
                $ReusableSettingsLabel.Visibility = "Collapsed"
                $ReusableSettingsGrid.Visibility = "Collapsed"
                $ReusableSettingsDropdown.SelectedIndex = -1
                $UploadCertLabel.Visibility = "Collapsed"
                $UploadCertGrid.Visibility = "Collapsed"
                $CertFilePathTextBox.Text = "No certificate selected..."
                $CertTypeLabel.Visibility = "Collapsed"
                $CertTypePanel.Visibility = "Collapsed"
                $PublisherCertRadio.IsChecked = $true
                $ReusableNameLabel.Visibility = "Collapsed"
                $ReusableNameTextBox.Visibility = "Collapsed"
                $ReusableNameTextBox.Text = ""
            }
        }
    })

    # Helper function to load reusable settings into the dropdown
    function Refresh-ReusableSettings {
        $ReusableSettingsDropdown.Items.Clear()
        if (-not $global:graphConnected) { return }
        try {
            $StatusBarText.Text = "Loading reusable certificate settings..."
            $window.Dispatcher.Invoke([System.Action]{}, [System.Windows.Threading.DispatcherPriority]::Render)
            $settings = Get-EpmReusableSettings
            foreach ($s in $settings) {
                $item = New-Object System.Windows.Controls.ComboBoxItem
                $item.Content = $s.Name
                $item.Tag = $s.ID
                $item.ToolTip = "ID: $($s.ID)"
                $ReusableSettingsDropdown.Items.Add($item) | Out-Null
            }
            $StatusBarText.Text = "Loaded $($settings.Count) reusable certificate setting(s)"
        }
        catch {
            $StatusBarText.Text = "Failed to load reusable settings: $($_.Exception.Message)"
        }
    }

    # Refresh reusable settings button
    $RefreshReusableButton.Add_Click({
        if (-not $global:graphConnected) {
            [System.Windows.Forms.MessageBox]::Show(
                "Please connect to Graph API first.",
                "Not Connected",
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Warning
            )
            return
        }
        Refresh-ReusableSettings
    })

    # Browse certificate file button
    $BrowseCertButton.Add_Click({
        $openCertDialog = New-Object System.Windows.Forms.OpenFileDialog
        $openCertDialog.Title = "Select a certificate file"
        $openCertDialog.Filter = "Certificate Files (*.cer;*.crt;*.der)|*.cer;*.crt;*.der|All Files (*.*)|*.*"
        $openCertDialog.FilterIndex = 1
        # Default to the cert chain folder if a file was loaded
        if ($global:currentFileAttributes -and $global:currentFileAttributes.FileName) {
            $chainFolder = Join-Path $PSScriptRoot "$($global:currentFileAttributes.FileName) Certificate Chain"
            if (Test-Path -LiteralPath $chainFolder) {
                $openCertDialog.InitialDirectory = $chainFolder
            }
        }
        if ($openCertDialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
            $CertFilePathTextBox.Text = $openCertDialog.FileName
            $StatusBarText.Text = "Certificate file selected: $($openCertDialog.SafeFileName)"
        }
    })

    # Restrict Arguments dropdown - show/hide arguments textbox
    $RestrictArgsDropdown.Add_SelectionChanged({
        $selected = $RestrictArgsDropdown.SelectedItem.Content
        if ($selected -eq "Allow list") {
            $ArgsLabel.Visibility = "Visible"
            $ArgsGrid.Visibility = "Visible"
        }
        else {
            $ArgsLabel.Visibility = "Collapsed"
            $ArgsGrid.Visibility = "Collapsed"
            $ArgsTextBox.Text = ""
            $ArgsHintText.Visibility = "Visible"
        }
    })

    # Arguments hint text show/hide
    $ArgsTextBox.Add_TextChanged({
        $ArgsHintText.Visibility = if ($ArgsTextBox.Text) { "Collapsed" } else { "Visible" }
    })

    # New Policy radio button
    $NewPolicyRadio.Add_Checked({
        $NewPolicyGrid.Visibility = "Visible"
        $ExistingPolicyGrid.Visibility = "Collapsed"
    })

    # Existing Policy radio button
    $ExistingPolicyRadio.Add_Checked({
        $NewPolicyGrid.Visibility = "Collapsed"
        $ExistingPolicyGrid.Visibility = "Visible"
    })

    # Refresh policies button
    $RefreshPoliciesButton.Add_Click({
        Refresh-EpmPolicies
    })

    # Connect / Disconnect Graph API button
    $ConnectGraphButton.Add_Click({
        if ($global:graphConnected) {
            # Disconnect
            $ConnectGraphButton.IsEnabled = $false
            $ConnectGraphButton.Content = "Disconnecting..."
            $StatusBarText.Text = "Disconnecting from Graph API..."

            if (Disconnect-FromGraphAPI) {
                $GraphStatusIndicator.Fill = "#D32F2F"
                $GraphStatusText.Text = "Graph API: Not Connected"
                $ConnectGraphButton.Content = "Connect"
                $StatusBarText.Text = "Disconnected from Graph API"
            }
            else {
                $StatusBarText.Text = "Failed to disconnect"
                $ConnectGraphButton.Content = "Disconnect"
            }
            $ConnectGraphButton.IsEnabled = $true
            Update-IntunePolicyTabState
        }
        else {
            # Connect
            $ConnectGraphButton.IsEnabled = $false
            $ConnectGraphButton.Content = "Connecting..."
            $StatusBarText.Text = "Connecting to Graph API..."

            if (Connect-ToGraphAPI) {
                $GraphStatusIndicator.Fill = "#4CAF50"
                $GraphStatusText.Text = "Graph API: Connected"
                $ConnectGraphButton.Content = "Disconnect"
                $StatusBarText.Text = "Connected to Graph API"
            }
            else {
                $GraphStatusIndicator.Fill = "#D32F2F"
                $GraphStatusText.Text = "Graph API: Connection Failed"
                $ConnectGraphButton.Content = "Connect"
                $StatusBarText.Text = "Graph API connection failed"
                [System.Windows.Forms.MessageBox]::Show(
                    "Failed to connect to Graph API. Please try again.",
                    "Connection Error",
                    [System.Windows.Forms.MessageBoxButtons]::OK,
                    [System.Windows.Forms.MessageBoxIcon]::Error
                )
            }
            $ConnectGraphButton.IsEnabled = $true
            Update-IntunePolicyTabState
        }
    })

    # Browse button
    $BrowseButton.Add_Click({
        $openFileDialog = New-Object System.Windows.Forms.OpenFileDialog
        $openFileDialog.Title = "Select an EXE, MSI, or PS1 file"
        $openFileDialog.Filter = "Supported Files (*.exe;*.msi;*.ps1)|*.exe;*.msi;*.ps1|Executables (*.exe)|*.exe|MSI Installers (*.msi)|*.msi|PowerShell Scripts (*.ps1)|*.ps1|All Files (*.*)|*.*"
        $openFileDialog.FilterIndex = 1

        if ($openFileDialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
            $selectedFile = $openFileDialog.FileName
            $FilePathTextBox.Text = $selectedFile
            $StatusBarText.Text = "Loading file attributes..."

            $window.Dispatcher.Invoke([System.Action]{}, [System.Windows.Threading.DispatcherPriority]::Render)

            $attributes = Get-EpmFileAttributes -FilePath $selectedFile

            if ($null -ne $attributes) {
                $global:currentFileAttributes = $attributes
                Set-FileDetails -Attributes $attributes
                $StatusBarText.Text = "File attributes loaded successfully"
                Update-IntunePolicyTabState
            }
            else {
                Clear-FileDetails
                $FilePathTextBox.Text = $selectedFile
                $StatusBarText.Text = "Failed to retrieve file attributes from EPM module"
                [System.Windows.Forms.MessageBox]::Show(
                    "Could not retrieve file attributes using the EPM module. Ensure the file is accessible and the EPM module is functioning correctly.",
                    "File Attributes Error",
                    [System.Windows.Forms.MessageBoxButtons]::OK,
                    [System.Windows.Forms.MessageBoxIcon]::Warning
                )
            }
        }
    })

    # Submit Rule button
    $SubmitButton.Add_Click({
        # Validate prerequisites
        if (-not $global:graphConnected) {
            [System.Windows.Forms.MessageBox]::Show("Please connect to Graph API first.", "Not Connected", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning)
            return
        }
        if ($null -eq $global:currentFileAttributes) {
            [System.Windows.Forms.MessageBox]::Show("Please select a file first to load file attributes.", "No File Selected", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning)
            return
        }

        # Validate rule name
        $ruleName = $RuleNameTextBox.Text.Trim()
        if ([string]::IsNullOrWhiteSpace($ruleName)) {
            [System.Windows.Forms.MessageBox]::Show("Please enter a rule name.", "Validation Error", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning)
            return
        }

        # Validate policy target
        $isNewPolicy = $NewPolicyRadio.IsChecked
        if ($isNewPolicy) {
            $policyName = $NewPolicyNameTextBox.Text.Trim()
            if ([string]::IsNullOrWhiteSpace($policyName)) {
                [System.Windows.Forms.MessageBox]::Show("Please enter a policy name.", "Validation Error", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning)
                return
            }
        }
        else {
            if ($ExistingPoliciesDropdown.SelectedItem -eq $null) {
                [System.Windows.Forms.MessageBox]::Show("Please select an existing policy.", "Validation Error", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning)
                return
            }
        }

        # Gather validation selections
        $validationSelections = @()
        foreach ($cb in $ValidationDropdown.Items) {
            if ($cb.IsChecked) { $validationSelections += $cb.Content }
        }
        $additionalValidationSelections = @()
        foreach ($cb in $AdditionalValidationDropdown.Items) {
            if ($cb.IsChecked) { $additionalValidationSelections += $cb.Content }
        }

        # Determine signature source
        $sigSourceSelection = $SignatureSourceDropdown.SelectedItem.Content
        $signatureSource = "notConfigured"
        $certPayload = $null
        $certType = "publisher"
        switch ($sigSourceSelection) {
            "Use a certificate file in reusable settings" {
                $signatureSource = "reusable"
                if ($ReusableSettingsDropdown.SelectedItem) {
                    $certPayload = $ReusableSettingsDropdown.SelectedItem.Tag
                }
                else {
                    [System.Windows.Forms.MessageBox]::Show("Please select a reusable certificate setting.", "Validation Error", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning)
                    return
                }
            }
            "Upload a certificate file" {
                $signatureSource = "upload"
                $certPath = $CertFilePathTextBox.Text
                if (-not $certPath -or $certPath -eq "No certificate selected..." -or -not (Test-Path -LiteralPath $certPath)) {
                    [System.Windows.Forms.MessageBox]::Show("Please select a certificate file.", "Validation Error", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning)
                    return
                }
                $certPayload = [System.IO.File]::ReadAllText($certPath)
                if ($certPayload -notmatch '-----BEGIN CERTIFICATE-----') {
                    $certBytes = [System.IO.File]::ReadAllBytes($certPath)
                    $certBase64 = [Convert]::ToBase64String($certBytes, [System.Base64FormattingOptions]::InsertLineBreaks)
                    $certPayload = "-----BEGIN CERTIFICATE-----`r`n$certBase64`r`n-----END CERTIFICATE-----`r`n"
                }
                $certType = if ($PublisherCertRadio.IsChecked) { "publisher" } else { "root" }
            }
            "Upload a certificate and use as a reusable setting" {
                $certPath = $CertFilePathTextBox.Text
                if (-not $certPath -or $certPath -eq "No certificate selected..." -or -not (Test-Path -LiteralPath $certPath)) {
                    [System.Windows.Forms.MessageBox]::Show("Please select a certificate file.", "Validation Error", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning)
                    return
                }
                $reusableName = $ReusableNameTextBox.Text.Trim()
                if ([string]::IsNullOrWhiteSpace($reusableName)) {
                    [System.Windows.Forms.MessageBox]::Show("Please enter a name for the reusable setting.", "Validation Error", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning)
                    return
                }
                $certContent = [System.IO.File]::ReadAllText($certPath)
                if ($certContent -notmatch '-----BEGIN CERTIFICATE-----') {
                    $certBytes = [System.IO.File]::ReadAllBytes($certPath)
                    $certBase64 = [Convert]::ToBase64String($certBytes, [System.Base64FormattingOptions]::InsertLineBreaks)
                    $certContent = "-----BEGIN CERTIFICATE-----`r`n$certBase64`r`n-----END CERTIFICATE-----`r`n"
                }
                $certType = if ($PublisherCertRadio.IsChecked) { "publisher" } else { "root" }
                # Check if a reusable setting with this name already exists
                try {
                    $existingRS = Get-EpmReusableSettings
                    $duplicate = $existingRS | Where-Object { $_.Name -eq $reusableName }
                    if ($duplicate) {
                        [System.Windows.Forms.MessageBox]::Show(
                            "A reusable certificate setting named '$reusableName' already exists. Please use a different name.",
                            "Duplicate Name",
                            [System.Windows.Forms.MessageBoxButtons]::OK,
                            [System.Windows.Forms.MessageBoxIcon]::Warning
                        )
                        return
                    }
                } catch { }
                # Create the reusable setting
                try {
                    $StatusBarText.Text = "Uploading certificate as reusable setting '$reusableName'..."
                    $window.Dispatcher.Invoke([System.Action]{}, [System.Windows.Threading.DispatcherPriority]::Render)
                    $reusableResult = New-EpmReusableSetting -DisplayName $reusableName -CertificateContent $certContent
                    $StatusBarText.Text = "Reusable setting '$reusableName' created (ID: $($reusableResult.id)). Proceeding with rule..."
                    $window.Dispatcher.Invoke([System.Action]{}, [System.Windows.Threading.DispatcherPriority]::Render)
                }
                catch {
                    [System.Windows.Forms.MessageBox]::Show("Failed to create reusable setting:`n`n$($_.Exception.Message)", "Reusable Setting Error", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error)
                    return
                }
                # Use the newly created reusable setting ID as the certificate payload
                $signatureSource = "reusable"
                $certPayload = $reusableResult.id
            }
        }

        # Build the rule payload
        $ruleParams = @{
            RuleName             = $ruleName
            RuleDescription      = $RuleDescriptionTextBox.Text.Trim()
            FileName             = $global:currentFileAttributes.FileName
            FilePath             = $global:currentFileAttributes.FilePath
            FileHash             = $global:currentFileAttributes.FileHash
            ProductName          = $global:currentFileAttributes.ProductName
            InternalName         = $global:currentFileAttributes.InternalName
            FileVersion          = $global:currentFileAttributes.FileVersion
            FileDescription      = $global:currentFileAttributes.Description
            ElevationType        = $ElevationTypeDropdown.SelectedItem.Content
            Validation           = $validationSelections
            AdditionalValidation = $additionalValidationSelections
            ChildProcessBehavior = $ChildProcessDropdown.SelectedItem.Content
            SignatureSource      = $signatureSource
            CertificatePayload   = $certPayload
            CertificateType      = $certType
            RestrictArguments    = $RestrictArgsDropdown.SelectedItem.Content
            ArgumentList         = if ($RestrictArgsDropdown.SelectedItem.Content -eq "Allow list" -and $ArgsTextBox.Text.Trim()) {
                $rawArgs = $ArgsTextBox.Text.Trim()
                $tokens = @($rawArgs -split '\s+' | Where-Object { $_ })
                $invalid = @($tokens | Where-Object { -not $_.StartsWith('/') })
                if ($invalid.Count -gt 0) {
                    [System.Windows.Forms.MessageBox]::Show("All arguments must start with a forward slash (/). Invalid: $($invalid -join ', ')", "Validation Error", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning)
                    return
                }
                $tokens
            } else { @() }
            IsFirstRule          = $isNewPolicy
        }

        try {
            $SubmitButton.IsEnabled = $false
            $SubmitButton.Content = "Submitting..."
            $StatusBarText.Text = "Submitting elevation rule..."
            $window.Dispatcher.Invoke([System.Action]{}, [System.Windows.Threading.DispatcherPriority]::Render)

            # Check for duplicate rule name in target policy
            if (-not $isNewPolicy) {
                $selectedPolicy = $ExistingPoliciesDropdown.SelectedItem
                $policyId = $selectedPolicy.Tag
                try {
                    $existingSettings = Invoke-MgGraphRequest -Method GET -Uri "https://graph.microsoft.com/beta/deviceManagement/configurationPolicies('$policyId')/settings" -ErrorAction Stop
                    $existingRules = @($existingSettings.value[0].settingInstance.groupSettingCollectionValue)
                    foreach ($r in $existingRules) {
                        $existingName = ($r.children | Where-Object { $_.settingDefinitionId -like "*_name" }).simpleSettingValue.value
                        if ($existingName -eq $ruleName) {
                            [System.Windows.Forms.MessageBox]::Show(
                                "A rule named '$ruleName' already exists in this policy. Please use a different name.",
                                "Duplicate Rule Name",
                                [System.Windows.Forms.MessageBoxButtons]::OK,
                                [System.Windows.Forms.MessageBoxIcon]::Warning
                            )
                            return
                        }
                    }
                } catch { }
            }

            $rulePayload = New-EpmRuleChild @ruleParams

            if ($isNewPolicy) {
                $result = New-EpmElevationPolicy -PolicyName $policyName -RulePayload $rulePayload
                $StatusBarText.Text = "Policy '$policyName' created successfully with rule '$ruleName'"
                [System.Windows.Forms.MessageBox]::Show(
                    "Policy '$policyName' created successfully with elevation rule '$ruleName'.`n`nPolicy ID: $($result.id)",
                    "Success",
                    [System.Windows.Forms.MessageBoxButtons]::OK,
                    [System.Windows.Forms.MessageBoxIcon]::Information
                )
                # Refresh the policies list
                Refresh-EpmPolicies
            }
            else {
                $selectedPolicy = $ExistingPoliciesDropdown.SelectedItem
                $policyId = $selectedPolicy.Tag
                $policyDisplayName = $selectedPolicy.Content
                Add-EpmRuleToExistingPolicy -PolicyId $policyId -RulePayload $rulePayload
                $StatusBarText.Text = "Rule '$ruleName' added to policy '$policyDisplayName'"
                [System.Windows.Forms.MessageBox]::Show(
                    "Elevation rule '$ruleName' added successfully to policy '$policyDisplayName'.",
                    "Success",
                    [System.Windows.Forms.MessageBoxButtons]::OK,
                    [System.Windows.Forms.MessageBoxIcon]::Information
                )
            }
        }
        catch {
            $errorMsg = $_.Exception.Message
            try { $errorBody = $_.Exception.Response.Content.ReadAsStringAsync().Result } catch { $errorBody = "" }
            $StatusBarText.Text = "Failed to submit rule"
            $fullError = if ($errorBody) { "$errorMsg`n`nAPI Response:`n$errorBody" } else { $errorMsg }
            [System.Windows.Forms.MessageBox]::Show(
                "Failed to submit elevation rule:`n`n$fullError",
                "Submission Error",
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Error
            )
        }
        finally {
            $SubmitButton.IsEnabled = $true
            $SubmitButton.Content = "Submit Rule"
        }
    })

    # Clear button
    $ClearButton.Add_Click({
        Clear-FileDetails
    })

    # Exit button
    $ExitButton.Add_Click({
        if ($global:graphConnected) {
            Disconnect-FromGraphAPI | Out-Null
        }
        $window.Close()
    })

    # Show the window
    $window.ShowDialog() | Out-Null
}
catch {
    $errorMsg = $_.Exception.Message
    Write-Error "Fatal error: $errorMsg"
    [System.Windows.Forms.MessageBox]::Show(
        "A fatal error occurred:`n$errorMsg",
        "Fatal Error",
        [System.Windows.Forms.MessageBoxButtons]::OK,
        [System.Windows.Forms.MessageBoxIcon]::Error
    )
    exit 1
}
