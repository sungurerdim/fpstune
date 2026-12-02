# Network: ping, jitter and loss (unit D4 of #131). Windows PowerShell 5.1; ASCII only.
# Needs runtime/doctor/Sampler.ps1.
#
# Two targets, one echo each per tick while the game runs: the default gateway
# (the local link: cable, Wi-Fi, router) and the resolver the system uses (one
# hop into the provider's network). The reply is read from the .NET ping status
# number (0 is success) and its round-trip time; the text of a ping tool, which
# is in the system language, is never read.
#
# Every echo is kept. From them: sent, received, lost, the round-trip
# statistics and the jitter (the mean difference between one reply and the
# next, RFC 3550's idea without its smoothing). The clock is whole
# milliseconds: a jitter under one millisecond cannot be seen and is not claimed.
#
# A target that never answers is "unmeasured, no-reply", not "all lost": many
# routers and resolvers drop echo requests on purpose, and that cannot be told
# from a dead line here.
#
# The targets come from the system's own tables (root/StandardCimv2), by
# number: the default route with the lowest total metric, and the first DNS
# server of that interface.

$script:FpsDoctorNetNamespace = 'root/StandardCimv2'
$script:FpsDoctorPingTimeoutMs = 1000
# Fewer echoes than this is not a measurement of a line.
$script:FpsDoctorPingMinSamples = 10
# One lost echo in a minute is noise; from two on it is reported.
$script:FpsDoctorPingMinLost = 2
# On the local link a healthy reply varies by about a millisecond.
$script:FpsDoctorGatewayJitterMs = 5

function Get-FpsDoctorNetworkTargets {
    <#
    .SYNOPSIS
      The gateway and the resolver from rows of the route, interface and DNS
      server tables. Pure.
    .DESCRIPTION
      Answer: Ok, Reason ('no-default-route'), Gateway, Resolver ('' when the
      interface has none), InterfaceIndex. IPv4 first; IPv6 when there is no
      IPv4 default route. Address families are the numbers 2 and 23.
    #>
    param([AllowNull()][object[]]$Routes, [AllowNull()][object[]]$Interfaces, [AllowNull()][object[]]$DnsServers)
    foreach ($family in @(
            @{ Number = 2; Prefix = '0.0.0.0/0'; None = '0.0.0.0' },
            @{ Number = 23; Prefix = '::/0'; None = '::' })) {
        $best = $null
        $bestMetric = $null
        foreach ($route in @($Routes)) {
            if ($null -eq $route -or [string]$route.DestinationPrefix -cne $family.Prefix) { continue }
            $hop = [string]$route.NextHop
            if ($hop.Length -eq 0 -or $hop -ceq $family.None) { continue }
            $metric = [double]0
            $own = ConvertTo-FpsDoctorNumber $route.RouteMetric
            if ($null -ne $own) { $metric += $own }
            foreach ($interface in @($Interfaces)) {
                if ($null -eq $interface -or [int]$interface.InterfaceIndex -ne [int]$route.InterfaceIndex -or [int]$interface.AddressFamily -ne $family.Number) { continue }
                $extra = ConvertTo-FpsDoctorNumber $interface.InterfaceMetric
                if ($null -ne $extra) { $metric += $extra }
            }
            if ($null -eq $best -or $metric -lt $bestMetric) { $best = $route; $bestMetric = $metric }
        }
        if ($null -eq $best) { continue }
        $resolver = ''
        foreach ($wanted in @($family.Number, 2, 23)) {
            if ($resolver.Length -gt 0) { break }
            foreach ($entry in @($DnsServers)) {
                if ($null -eq $entry -or [int]$entry.InterfaceIndex -ne [int]$best.InterfaceIndex -or [int]$entry.AddressFamily -ne $wanted) { continue }
                $servers = @($entry.ServerAddresses | Where-Object { $_ })
                if ($servers.Count -gt 0) { $resolver = [string]$servers[0]; break }
            }
        }
        return [pscustomobject]@{ Ok = $true; Reason = ''; Gateway = [string]$best.NextHop; Resolver = $resolver; InterfaceIndex = [int]$best.InterfaceIndex }
    }
    [pscustomobject]@{ Ok = $false; Reason = 'no-default-route'; Gateway = ''; Resolver = ''; InterfaceIndex = -1 }
}

function Read-FpsDoctorNetworkTargets {
    # The gateway and the resolver of this machine. Never throws.
    $routes = Get-FpsDoctorCim -ClassName 'MSFT_NetRoute' -Namespace $script:FpsDoctorNetNamespace
    if (-not $routes.Ok) {
        $reason = $routes.Reason
        if ($reason -ceq 'no-instance') { $reason = 'no-default-route' }
        return [pscustomobject]@{ Ok = $false; Reason = $reason; Gateway = ''; Resolver = ''; InterfaceIndex = -1 }
    }
    $interfaces = Get-FpsDoctorCim -ClassName 'MSFT_NetIPInterface' -Namespace $script:FpsDoctorNetNamespace
    $servers = Get-FpsDoctorCim -ClassName 'MSFT_DNSClientServerAddress' -Namespace $script:FpsDoctorNetNamespace
    Get-FpsDoctorNetworkTargets -Routes $routes.Rows -Interfaces $interfaces.Rows -DnsServers $servers.Rows
}

function Send-FpsDoctorPing {
    # One echo request through .NET: the status number and the round-trip time.
    param([Parameter(Mandatory)][string]$Address, [int]$TimeoutMs = $script:FpsDoctorPingTimeoutMs)
    $ping = New-Object Net.NetworkInformation.Ping
    try {
        $reply = $ping.Send($Address, $TimeoutMs)
        [pscustomobject]@{ Status = [int]$reply.Status; Ms = [long]$reply.RoundtripTime }
    }
    finally { $ping.Dispose() }
}

function Read-FpsDoctorPingSample {
    # One echo to -Address as a sample: Ok, Reason, Status (0 = answered), Ms.
    # An echo that could not be sent at all is not Ok ('ping-failed'). Never throws.
    param([AllowNull()][string]$Address, [int]$TimeoutMs = $script:FpsDoctorPingTimeoutMs)
    if ([string]::IsNullOrEmpty($Address)) { return New-FpsDoctorUnmeasured 'no-address' }
    try { $reply = Send-FpsDoctorPing -Address $Address -TimeoutMs $TimeoutMs }
    catch { return New-FpsDoctorUnmeasured 'ping-failed' }
    if ($null -eq $reply -or $null -eq $reply.Status) { return New-FpsDoctorUnmeasured 'ping-failed' }
    [pscustomobject]@{ Ok = $true; Reason = ''; Status = [int]$reply.Status; Ms = [double]$reply.Ms }
}

function Get-FpsDoctorNetworkVerdict {
    <#
    .SYNOPSIS
      The verdict for one target over its echoes. Pure.
    .DESCRIPTION
      -Target is 'gateway' or 'resolver'. Verdict: loss, jitter (gateway only),
      ok, or unmeasured with the reason no-samples, too-few-samples, no-reply,
      or the reader's own. Measured: Address, Sent, Received, Lost,
      LossPercent, Latency (statistics in milliseconds), JitterMs.
    #>
    param(
        [Parameter(Mandatory)][ValidateSet('gateway', 'resolver')][string]$Target,
        [string]$Address = '',
        [AllowNull()][AllowEmptyCollection()][object[]]$Samples
    )
    $signal = "network_$Target"
    $all = [object[]]@($Samples | Where-Object { $null -ne $_ })
    $sent = @($all | Where-Object { $_.Ok -eq $true })
    if ($sent.Count -eq 0) {
        $reason = 'no-samples'
        foreach ($sample in $all) { if ($sample.Reason) { $reason = [string]$sample.Reason; break } }
        return New-FpsDoctorResult -Signal $signal -Verdict 'unmeasured' -Reason $reason -Measured @{ Address = $Address } -Samples $all
    }
    $received = @($sent | Where-Object { [int]$_.Status -eq 0 })
    $lost = $sent.Count - $received.Count
    $times = @($received | ForEach-Object { [double]$_.Ms })
    $jitter = $null
    if ($times.Count -ge 2) {
        $sum = [double]0
        for ($i = 1; $i -lt $times.Count; $i++) { $sum += [Math]::Abs($times[$i] - $times[$i - 1]) }
        $jitter = $sum / ($times.Count - 1)
    }
    $measured = @{
        Address     = $Address
        Sent        = $sent.Count
        Received    = $received.Count
        Lost        = $lost
        LossPercent = (100.0 * $lost / $sent.Count)
        Latency     = (Get-FpsDoctorStats -Values $times)
        JitterMs    = $jitter
    }
    if ($sent.Count -lt $script:FpsDoctorPingMinSamples) {
        return New-FpsDoctorResult -Signal $signal -Verdict 'unmeasured' -Reason 'too-few-samples' -Measured $measured -Samples $all
    }
    if ($received.Count -eq 0) {
        return New-FpsDoctorResult -Signal $signal -Verdict 'unmeasured' -Reason 'no-reply' -Measured $measured -Samples $all
    }
    $verdict = 'ok'
    $findings = @()
    if ($lost -ge $script:FpsDoctorPingMinLost) {
        $verdict = 'loss'
        $findings += New-FpsDoctorFinding -Code 'net_loss' -Severity 'warning' -Subject $Target -Measured $measured
    }
    if ($Target -ceq 'gateway' -and $null -ne $jitter -and $jitter -ge $script:FpsDoctorGatewayJitterMs) {
        if ($verdict -ceq 'ok') { $verdict = 'jitter' }
        $findings += New-FpsDoctorFinding -Code 'net_jitter' -Severity 'warning' -Subject $Target -Measured $measured
    }
    New-FpsDoctorResult -Signal $signal -Verdict $verdict -Measured $measured -Samples $all -Findings $findings
}

Register-FpsDoctorCimClass -ClassName 'MSFT_NetRoute' -Namespace $script:FpsDoctorNetNamespace -Properties 'DestinationPrefix', 'NextHop', 'RouteMetric', 'InterfaceIndex'
Register-FpsDoctorCimClass -ClassName 'MSFT_NetIPInterface' -Namespace $script:FpsDoctorNetNamespace -Properties 'InterfaceIndex', 'AddressFamily', 'InterfaceMetric'
Register-FpsDoctorCimClass -ClassName 'MSFT_DNSClientServerAddress' -Namespace $script:FpsDoctorNetNamespace -Properties 'InterfaceIndex', 'AddressFamily', 'ServerAddresses'
