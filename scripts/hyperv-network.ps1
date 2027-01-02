# Choose the virtual switch and a free address for the VM that builds a
# Hyper-V box on Windows, and print them as JSON variables for Packer.
#
#   powershell -File hyperv-network.ps1
#   powershell -File hyperv-network.ps1 -SwitchOnly   # just the switch's name
#
# Settings, from the environment:
#   HYPERV_SWITCH   the switch. By default the only one there is, or else
#                   "Default Switch" (WSL's own switch is not considered)
#   HYPERV_ADDRESS  the address, e.g. 192.168.1.50. By default a free one on
#                   the switch's network. An external switch is on your own
#                   network, where this script can't know which are free, so it
#                   needs this setting
#
# On an internal switch, Default Switch included, Windows is the gateway. Its
# network is read on every build, because Default Switch's can change.
param([switch]$SwitchOnly)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false

function Stop-WithMessage($message) {
  [Console]::Error.WriteLine("Hyper-V network: $message")
  exit 1
}
function ConvertTo-Number([string]$ip) {
  $bytes = [Net.IPAddress]::Parse($ip).GetAddressBytes()
  [Array]::Reverse($bytes)
  [BitConverter]::ToUInt32($bytes, 0)
}
function ConvertTo-Address([uint32]$number) {
  $bytes = [BitConverter]::GetBytes($number)
  [Array]::Reverse($bytes)
  ([Net.IPAddress]$bytes).ToString()
}

try { $switches = @(Get-VMSwitch) }
catch { Stop-WithMessage "can't list the virtual switches. Is Hyper-V on, and is this shell elevated (or are you in Hyper-V Administrators)? $_" }

if ($env:HYPERV_SWITCH) {
  $switch = @($switches | Where-Object Name -eq $env:HYPERV_SWITCH)
  if (-not $switch) { Stop-WithMessage "there is no virtual switch named '$env:HYPERV_SWITCH'" }
} else {
  $switch = @($switches | Where-Object Name -notlike 'WSL*')
  if ($switch.Count -gt 1) {
    $default = @($switch | Where-Object Name -eq 'Default Switch')
    if (-not $default) { Stop-WithMessage "name a virtual switch in HYPERV_SWITCH: $($switch.Name -join ', ')" }
    $switch = $default
  }
  if (-not $switch) { Stop-WithMessage 'there is no virtual switch; create one (see "Hyper-V" in README.md)' }
}
$switch = $switch[0]
if ($SwitchOnly) { $switch.Name; exit 0 }

# The host's own adapter on that switch gives the network.
$port = Get-VMNetworkAdapter -ManagementOS -SwitchName $switch.Name -ErrorAction SilentlyContinue | Select-Object -First 1
$adapter = if ($port) { Get-NetAdapter -IncludeHidden | Where-Object DeviceID -eq $port.DeviceId | Select-Object -First 1 }
$hostIp = if ($adapter) {
  Get-NetIPAddress -AddressFamily IPv4 -InterfaceIndex $adapter.ifIndex -ErrorAction SilentlyContinue |
    Where-Object IPAddress -notlike '169.254.*' | Select-Object -First 1
}
if (-not $hostIp) { Stop-WithMessage "Windows has no IPv4 address on the switch '$($switch.Name)', so the build could not reach its VM" }

$defaultRoutes = @(Get-NetRoute -DestinationPrefix 0.0.0.0/0 -ErrorAction SilentlyContinue |
  Sort-Object { $_.RouteMetric + $_.InterfaceMetric })
if ($switch.SwitchType -eq 'External') {
  $route = $defaultRoutes | Where-Object ifIndex -eq $adapter.ifIndex | Select-Object -First 1
  if (-not $route) { Stop-WithMessage "Windows has no default route on the switch '$($switch.Name)'" }
  $gateway = $route.NextHop
} else {
  $gateway = $hostIp.IPAddress
}

$size = [uint32][Math]::Pow(2, 32 - $hostIp.PrefixLength)
$own = ConvertTo-Number $hostIp.IPAddress
$network = $own - ($own % $size)

if ($env:HYPERV_ADDRESS) {
  $address = $null
  if (-not [Net.IPAddress]::TryParse($env:HYPERV_ADDRESS, [ref]$address) -or $address.AddressFamily -ne 'InterNetwork') {
    Stop-WithMessage "HYPERV_ADDRESS='$env:HYPERV_ADDRESS' is not an IPv4 address"
  }
  $address = $address.ToString()
  $number = ConvertTo-Number $address
  if ($number -le $network -or $number -ge $network + $size - 1 -or $address -in $hostIp.IPAddress, $gateway) {
    Stop-WithMessage "HYPERV_ADDRESS=$address can't be used on '$($switch.Name)' ($($hostIp.IPAddress)/$($hostIp.PrefixLength))"
  }
} elseif ($switch.SwitchType -eq 'External') {
  Stop-WithMessage "'$($switch.Name)' is an external switch: give the build VM a free address on its network in HYPERV_ADDRESS"
} else {
  # From the top of the network, away from where DHCP servers usually start,
  # and at random so that two builds don't pick the same one. An address is
  # taken if it answers a ping, or (a firewall may drop those) just ARP.
  $last = $network + $size - 2
  $count = [Math]::Min(50, $size - 2)
  $address = $null
  foreach ($offset in (0..($count - 1) | Get-Random -Count $count)) {
    $candidate = ConvertTo-Address ($last - $offset)
    if ($candidate -eq $hostIp.IPAddress) { continue }
    if ((New-Object Net.NetworkInformation.Ping).Send($candidate, 500).Status -eq 'Success') { continue }
    $neighbor = Get-NetNeighbor -InterfaceIndex $adapter.ifIndex -IPAddress $candidate -ErrorAction SilentlyContinue
    if ($neighbor -and $neighbor.LinkLayerAddress -notin '', '00-00-00-00-00-00') { continue }
    $address = $candidate
    break
  }
  if (-not $address) { Stop-WithMessage "found no free address on '$($switch.Name)'; set HYPERV_ADDRESS" }
}

# The servers Windows itself uses, on an external switch those of its own network
# (not a VPN's). One on this machine can't be reached from the VM.
$dns = @()
$dnsRoute = if ($switch.SwitchType -eq 'External') { $route } else { $defaultRoutes | Select-Object -First 1 }
if ($dnsRoute) {
  $dns = @((Get-DnsClientServerAddress -AddressFamily IPv4 -InterfaceIndex $dnsRoute.ifIndex).ServerAddresses |
    Where-Object { $_ -notlike '127.*' })
}
if (-not $dns) { $dns = @('1.1.1.1', '8.8.8.8') }

[ordered]@{
  switch_name = $switch.Name
  address     = "$address/$($hostIp.PrefixLength)"
  gateway     = $gateway
  dns_servers = $dns
} | ConvertTo-Json
