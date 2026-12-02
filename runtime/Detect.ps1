# Detect: classifies each catalogue row (decisions D2/D3).
# Requires Catalogue.ps1 to be dot-sourced first. Windows PowerShell 5.1
# compatible; defines functions only.
#
# Every state carries Entry, the catalogue entry it came from (Apply reads it).
# Classes: already-right, will-fix, cleanup, manual, not-applicable, unreadable.
# A kind: cleanup row is never will-fix: its class is cleanup and Current is the
# bytes its detect measured (-1: not known beforehand); 0 bytes is already-right.
# A command that throws, or returns something that is not one scalar, makes the
# row unreadable. It never counts as already-right.

function ConvertTo-FpsCanonical {
    <#
    .SYNOPSIS
      Writes a scalar in the one comparison form: invariant-culture text, trimmed.
    #>
    param($Value)

    $v = if ($Value -is [System.Management.Automation.PSObject]) { $Value.PSObject.BaseObject } else { $Value }
    $invariant = [Globalization.CultureInfo]::InvariantCulture

    if ($null -eq $v) { throw 'A null value cannot be compared.' }
    if ($v -is [bool]) { if ($v) { return 'true' } else { return 'false' } }
    if ($v -is [string]) { return $v.Trim() }
    if ($v -is [char]) { return ([string]$v).Trim() }
    if ($v -is [double] -or $v -is [single]) { return $v.ToString('R', $invariant) }
    if ($v -is [decimal]) { return ($v / 1.000000000000000000d).ToString($invariant) }
    if ($v -is [byte] -or $v -is [sbyte] -or $v -is [int16] -or $v -is [uint16] -or
        $v -is [int32] -or $v -is [uint32] -or $v -is [int64] -or $v -is [uint64]) {
        return $v.ToString($invariant)
    }
    if ($v -is [enum]) { return $v.ToString().Trim() }
    throw "A value of type $($v.GetType().FullName) is not a comparable scalar."
}

function Test-FpsEqual {
    <#
    .SYNOPSIS
      True when both values have the same canonical form (ordinal, case-sensitive).
    #>
    param($Left, $Right)
    [string]::Equals((ConvertTo-FpsCanonical $Left), (ConvertTo-FpsCanonical $Right), [StringComparison]::Ordinal)
}

function Get-FpsSingle {
    # Runs a command that must return exactly one value; returns it as it came.
    param([string]$Command, $Instance, $Target)
    $values = @(Invoke-FpsCommand -Command $Command -Instance $Instance -Target $Target)
    if ($values.Count -ne 1) { throw "The command returned $($values.Count) values; exactly one is required." }
    $values[0]
}

function Get-FpsScalar {
    # Runs a command that must return exactly one scalar; returns its canonical form.
    param([string]$Command, $Instance, $Target)
    ConvertTo-FpsCanonical (Get-FpsSingle -Command $Command -Instance $Instance -Target $Target)
}

function Get-FpsDataText {
    # The {en,tr} field $Name of a row in $Language; falls back to en, then to $null.
    param($Data, [string]$Name, [string]$Language)
    $field = $Data.PSObject.Properties[$Name]
    if (-not $field -or $null -eq $field.Value) { return $null }
    foreach ($lang in @($Language, 'en')) {
        $p = $field.Value.PSObject.Properties[$lang]
        if ($p -and $p.Value) { return [string]$p.Value }
    }
    $null
}

function New-FpsState {
    # $Raw is @{ Value = <raw target> } once the target was read; the canonical
    # text of the same value is $Target.
    param($Row, $Instance, $Label, [string]$Class, $Current, $Target, [hashtable]$Raw, $ErrorText, [string]$Language, [string]$Reason)
    $data = $Row.Data
    $rowId = if ($null -ne $Instance) { "$($Row.Id)@$Instance" } else { $Row.Id }
    $restart = 'none'
    if ($data.PSObject.Properties['restart'] -and $data.restart) { $restart = [string]$data.restart }
    [pscustomobject]@{
        RowId       = $rowId
        Id          = $Row.Id
        Instance    = $Instance
        Label       = $Label
        Class       = $Class
        Current     = $Current
        Target      = $Target
        TargetValue = if ($Raw) { $Raw.Value } else { $null }
        Risk        = if ($data.PSObject.Properties['risk']) { [string]$data.risk } else { $null }
        RiskNote    = Get-FpsDataText -Data $data -Name 'riskNote' -Language $Language
        Restart     = $restart
        Error       = $ErrorText
        Reason      = if ($Reason) { $Reason } else { $null }
        Entry       = $Row
    }
}

function Test-FpsRowNeeds {
    <#
    .SYNOPSIS
      $true when every lazy module the row needs is loaded.
    .DESCRIPTION
      needs: native asks for the Native module, and for the Wlan module too
      when a command of the row calls the Wi-Fi reader (Get-FpsWlan...,
      Get-FpsWifi...). Import-FpsLazyModule (Main.ps1) tries a module once per
      run and remembers the answer; where it is absent nothing can be loaded.
    #>
    param($Data)
    if (-not $Data.PSObject.Properties['needs'] -or @($Data.needs) -cnotcontains 'native') { return $true }
    if (-not $ExecutionContext.InvokeCommand.GetCommand('Import-FpsLazyModule', [Management.Automation.CommandTypes]::Function)) { return $false }
    if (-not (Import-FpsLazyModule -Name 'Native')) { return $false }
    $text = @('applicable', 'instances', 'detect', 'volume', 'apply', 'revert' | ForEach-Object { if ($Data.PSObject.Properties[$_]) { [string]$Data.$_ } }) -join "`n"
    if ($Data.PSObject.Properties['target'] -and $Data.target.PSObject.Properties['command']) { $text += "`n" + [string]$Data.target.command }
    if ($text -cmatch '-Fps(Wlan|Wifi)') { return [bool](Import-FpsLazyModule -Name 'Wlan') }
    $true
}

function Get-FpsRowState {
    <#
    .SYNOPSIS
      Classifies one catalogue row; returns one state per instance (or one state).
    .DESCRIPTION
      Order: applicable, then the manual class, instances, then per instance
      detect, target, class. A manual row whose applicable is false is
      not-applicable, so an advisory that is already satisfied is not listed.
    .PARAMETER Language
      en or tr: the language of RiskNote on the state.
    .PARAMETER OtherUser
      Another account approved the elevation than the user who started the
      run (Test-FpsOtherUser). A row marked perUser is then not-applicable
      with the Reason other-user and none of its commands run: HKCU and the
      profile here belong to the approving account (C9).
      A row whose needs cannot be met (Test-FpsRowNeeds: the native module
      did not load on this PC) is not-applicable with the Reason
      native-unavailable, and none of its commands run.
    .OUTPUTS
      RowId, Id, Instance, Label, Class, Current, Target (canonical text),
      TargetValue (the raw target, type kept), Risk, RiskNote, Restart, Error,
      Reason (a code: other-user or native-unavailable, else $null), Entry.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Row,
        [ValidateSet('en', 'tr')][string]$Language = 'en',
        [switch]$OtherUser
    )

    $data = $Row.Data
    if ($OtherUser -and $data.PSObject.Properties['perUser'] -and $data.perUser -eq $true) {
        return New-FpsState -Row $Row -Class 'not-applicable' -Reason 'other-user' -Language $Language
    }
    if (-not (Test-FpsRowNeeds -Data $data)) {
        return New-FpsState -Row $Row -Class 'not-applicable' -Reason 'native-unavailable' -Language $Language
    }
    $instances = @($null)
    $labels = @{}
    try {
        if ($data.PSObject.Properties['applicable']) {
            $applicable = @(Invoke-FpsCommand -Command $data.applicable)
            if ($applicable.Count -ne 1 -or $applicable[0] -isnot [bool]) {
                throw 'applicable must return exactly one boolean.'
            }
            if (-not $applicable[0]) {
                return New-FpsState -Row $Row -Class 'not-applicable' -Language $Language
            }
        }
        if ($data.kind -ceq 'manual') {
            return New-FpsState -Row $Row -Class 'manual' -Language $Language
        }
        if ($data.PSObject.Properties['instances']) {
            $found = @(Invoke-FpsCommand -Command $data.instances)
            if ($found.Count -eq 0) {
                return New-FpsState -Row $Row -Class 'not-applicable' -Language $Language
            }
            $instances = @()
            foreach ($item in $found) {
                $instanceId = if ($null -ne $item) { [string]$item.id } else { '' }
                $instanceId = $instanceId.Trim()
                if ($instanceId.Length -eq 0) { throw 'Every instance needs a non-empty id.' }
                if ($labels.ContainsKey($instanceId)) { throw "Duplicate instance id '$instanceId'." }
                $labels[$instanceId] = if ($item.PSObject.Properties['label'] -and $item.label) { [string]$item.label } else { $instanceId }
                $instances += $instanceId
            }
        }
    }
    catch {
        return New-FpsState -Row $Row -Class 'unreadable' -ErrorText $_.Exception.Message -Language $Language
    }

    foreach ($instance in $instances) {
        $label = if ($null -ne $instance) { $labels[$instance] } else { $null }
        $current = $null
        $target = $null
        $raw = $null
        try {
            if (-not $data.PSObject.Properties['detect']) { throw 'The row has no detect command.' }
            $current = Get-FpsScalar -Command $data.detect -Instance $instance -Target $null
            if ($data.kind -ceq 'cleanup') {
                $bytes = [long]0
                if (-not [long]::TryParse($current, [Globalization.NumberStyles]::AllowLeadingSign, [Globalization.CultureInfo]::InvariantCulture, [ref]$bytes)) {
                    throw 'A cleanup detect must return the reclaimable bytes as one whole number.'
                }
                $class = if ($bytes -eq 0) { 'already-right' } else { 'cleanup' }
                New-FpsState -Row $Row -Instance $instance -Label $label -Class $class -Current $current -Language $Language
                continue
            }
            if (-not $data.PSObject.Properties['target']) { throw 'The row has no target.' }
            $value = if ($data.target.PSObject.Properties['command']) {
                Get-FpsSingle -Command $data.target.command -Instance $instance -Target $null
            }
            else {
                $data.target.value
            }
            $target = ConvertTo-FpsCanonical $value
            $raw = @{ Value = $value }
            $class = if ([string]::Equals($current, $target, [StringComparison]::Ordinal)) { 'already-right' } else { 'will-fix' }
            New-FpsState -Row $Row -Instance $instance -Label $label -Class $class -Current $current -Target $target -Raw $raw -Language $Language
        }
        catch {
            New-FpsState -Row $Row -Instance $instance -Label $label -Class 'unreadable' -Current $current -Target $target -Raw $raw -ErrorText $_.Exception.Message -Language $Language
        }
    }
}

function Get-FpsState {
    <#
    .SYNOPSIS
      Classifies every row of the catalogue: under -Root, or, without it, the
      rows embedded in the bundle.
    .DESCRIPTION
      A cleanup row outside the default set (default: false) is not read at
      all unless -IncludeOptionalCleanup is given: the main flow never runs
      one, so it does not spend time measuring it either. -Kind reads the
      rows of one kind only (the cleanup screen: -Kind cleanup).
    #>
    [CmdletBinding()]
    param(
        [string]$Root,
        [ValidateSet('en', 'tr')][string]$Language = 'en',
        [switch]$IncludeOptionalCleanup,
        [switch]$OtherUser,
        [ValidateSet('', 'tweak', 'manual', 'cleanup')][string]$Kind = ''
    )
    foreach ($row in @(Get-FpsCatalogue -Root $Root)) {
        if ($Kind -and [string]$row.Data.kind -cne $Kind) { continue }
        if (-not $IncludeOptionalCleanup -and $row.Data.kind -ceq 'cleanup' -and -not ($row.Data.PSObject.Properties['default'] -and $row.Data.default -eq $true)) { continue }
        Get-FpsRowState -Row $row -Language $Language -OtherUser:$OtherUser
    }
}

