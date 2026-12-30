<#
.SYNOPSIS
  Sets up a Windows machine for building hako boxes.

.DESCRIPTION
  Every step looks at the machine first and only changes what is missing, so
  the script can be run again at any time. If Windows has to restart, or
  another account is to be set up, a scheduled task continues when that
  account signs in, and removes itself when everything is done.

  See README.md in this directory for the configuration file.

.PARAMETER Section
  What to work on: all (the default), virtualization, accounts, packages,
  posix_env, sshd, git or repo.

.PARAMETER Action
  setup (the default) or list. virtualization and sshd also have enable and
  disable, and git has ssh_key.

.PARAMETER Item
  virtualization enable|disable: hyperv, wsl2 or virtualbox.
  git ssh_key: add or remove.

.PARAMETER Config
  The YAML configuration. Default: windows-build-setup.yaml next to the
  script, or the built-in defaults if there is none.

.PARAMETER DryRun
  Show what would change, and change nothing. Doesn't need elevation.

.PARAMETER NoRestart
  Don't restart Windows; say that it is needed. Only "all setup" restarts.

.PARAMETER Resume
  Used by the scheduled task.

.EXAMPLE
  .\windows-build-setup.ps1 -DryRun

.EXAMPLE
  .\windows-build-setup.ps1 virtualization enable wsl2

.EXAMPLE
  .\windows-build-setup.ps1 git ssh_key add
#>
[CmdletBinding(PositionalBinding = $false)]
param(
  [Parameter(Position = 0)]
  [ValidateSet('all', 'virtualization', 'accounts', 'packages',
    'package_system', 'posix_env', 'sshd', 'git', 'repo')]
  [string]$Section = 'all',
  [Parameter(Position = 1)]
  [ValidateSet('setup', 'list', 'enable', 'disable', 'ssh_key')]
  [string]$Action = 'setup',
  [Parameter(Position = 2)]
  [string]$Item,
  [string]$Config,
  [switch]$DryRun,
  [switch]$NoRestart,
  [switch]$Resume
)

# Keep this file ASCII and compatible with Windows PowerShell 5.1, which is
# all that a new machine has.
$ErrorActionPreference = 'Stop'

$StateDir = Join-Path $env:ProgramData 'hako\windows-build-setup'
$Marker = 'Managed by hako windows-build-setup.ps1'
$AdminsSid = 'S-1-5-32-544'
$SshDir = Join-Path $env:SystemRoot 'System32\OpenSSH'
$script:Results = @()
$script:RebootNeeded = $false
$script:NativeExit = 0
$script:ListOnly = $false
$script:GitHubKeyMissing = $false

# --- Configuration ----------------------------------------------------------

function Get-DefaultConfig {
  $commands = 'vagrant', 'packer', 'gh', 'VBoxManage'
  [ordered]@{
    packages = [ordered]@{
      choco = @('gh', 'mise', 'packer', 'vagrant', 'gsudo')
    }
    virtualization = [ordered]@{
      hyperv = $true; wsl2 = $true; virtualbox = $true
    }
    accounts = @()
    posix_env = [ordered]@{
      msys2 = [ordered]@{
        enabled = $true
        root = 'C:\tools\msys64'
        packages = @('make', 'openssh', 'perl', 'jq', 'git')
        windows_path = 'minimal'
        windows_commands = $commands
        extra_path = @()
        unset_env = @()
        share = [ordered]@{ method = 'junction'; paths = @('.ssh', 'repos') }
      }
      cygwin = [ordered]@{
        enabled = $true
        root = 'C:\tools\cygwin'
        mirror = 'https://mirrors.kernel.org/sourceware/cygwin/'
        tools = @('apt-cyg')
        packages = @('make', 'openssh', 'perl', 'jq', 'git')
        windows_path = 'minimal'
        windows_commands = $commands
        extra_path = @()
        unset_env = @()
        share = [ordered]@{ method = 'fstab'; paths = @('.ssh', 'repos') }
      }
      git_bash = [ordered]@{ enabled = $false }
    }
    sshd = [ordered]@{
      enabled = $false
      firewall_profiles = @('Domain', 'Private')
      authorized_keys = @()
      config = [ordered]@{}
    }
    ssh_key = [ordered]@{
      enabled = $true; type = 'ed25519'; comment = $null; path = $null
    }
    git = [ordered]@{ config = [ordered]@{} }
    github = [ordered]@{
      add_ssh_key = $false
      title = '{{ computer_name }}-{{ user_name }}'
    }
    repo = [ordered]@{
      url = 'https://github.com/darkn3rd/hako.git'
      path = '{{ home }}\repos\hako'
    }
    restart = [ordered]@{ delay = 60 }
  }
}

# A new machine has no YAML parser, and a dry run shouldn't install one. This
# reads the part of YAML that the configuration needs: nested maps, lists of
# plain values, quotes and comments. Anything else is an error, never a guess.
function ConvertFrom-SimpleYaml([string[]]$Lines) {
  $script:YamlTokens = @()
  $script:YamlPos = 0
  $number = 0
  foreach ($line in $Lines) {
    $number++
    $body = Remove-YamlComment $line
    if (-not $body.Trim() -or $body.Trim() -eq '---') { continue }
    $indent = $body.Length - $body.TrimStart(' ').Length
    if ($body[$indent] -eq "`t") {
      throw "line ${number}: indent with spaces, not tabs"
    }
    $script:YamlTokens += [pscustomobject]@{
      Indent = $indent; Text = $body.Trim(); Line = $number
    }
  }
  if (-not $script:YamlTokens.Count) { return [ordered]@{} }
  $result = Read-YamlBlock $script:YamlTokens[0].Indent
  if ($script:YamlPos -lt $script:YamlTokens.Count) {
    $bad = $script:YamlTokens[$script:YamlPos]
    throw "line $($bad.Line): the indentation doesn't match"
  }
  if ($result -isnot [Collections.IDictionary]) {
    throw 'the file has to start with a key, not a list'
  }
  $result
}

function Remove-YamlComment([string]$Text) {
  $quote = $null
  for ($i = 0; $i -lt $Text.Length; $i++) {
    $c = $Text[$i]
    if ($quote) {
      if ($c -eq '\' -and $quote -eq '"') { $i++ }
      elseif ($c -eq "'" -and $quote -eq $c -and $i + 1 -lt $Text.Length -and
        $Text[$i + 1] -eq $c) { $i++ }
      elseif ($c -eq $quote) { $quote = $null }
    } elseif ($c -eq "'" -or $c -eq '"') {
      # An apostrophe inside a word doesn't start a quoted value
      if ($i -eq 0 -or $Text[$i - 1] -match '[\s\[,:]') { $quote = $c }
    } elseif ($c -eq '#' -and ($i -eq 0 -or $Text[$i - 1] -match '\s')) {
      return $Text.Substring(0, $i).TrimEnd()
    }
  }
  $Text.TrimEnd()
}

function Read-YamlBlock([int]$Indent) {
  $tokens = $script:YamlTokens
  if ($tokens[$script:YamlPos].Text -match '^-(\s|$)') {
    $list = New-Object Collections.ArrayList
    while ($script:YamlPos -lt $tokens.Count) {
      $t = $tokens[$script:YamlPos]
      if ($t.Indent -ne $Indent -or $t.Text -notmatch '^-(\s+(.*))?$') { break }
      $item = "$($Matches[2])"
      if (-not $item -or $item -match '^[\w.-]+:(\s|$)' -or
          $item -match '^-\s') {
        throw "line $($t.Line): a list can only hold plain values"
      }
      [void]$list.Add((ConvertFrom-YamlScalar $item $t.Line))
      $script:YamlPos++
    }
    return , $list.ToArray()
  }
  $map = [ordered]@{}
  while ($script:YamlPos -lt $tokens.Count) {
    $t = $tokens[$script:YamlPos]
    if ($t.Indent -ne $Indent) { break }
    if ($t.Text -notmatch '^([\w.-]+)\s*:(?:\s+(.*))?$') {
      throw "line $($t.Line): expected 'key: value', got '$($t.Text)'"
    }
    $key = $Matches[1]
    $value = "$($Matches[2])"
    if ($map.Contains($key)) { throw "line $($t.Line): '$key' is there twice" }
    $script:YamlPos++
    if ($value) {
      $map[$key] = ConvertFrom-YamlScalar $value $t.Line
      continue
    }
    $map[$key] = $null
    if ($script:YamlPos -lt $tokens.Count) {
      $next = $tokens[$script:YamlPos]
      if ($next.Indent -gt $Indent -or
          ($next.Indent -eq $Indent -and $next.Text -match '^-(\s|$)')) {
        $map[$key] = Read-YamlBlock $next.Indent
      }
    }
  }
  $map
}

function ConvertFrom-YamlScalar([string]$Text, [int]$Line) {
  if ($Text -match "^'((?:[^']|'')*)'$") { return $Matches[1] -replace "''", "'" }
  if ($Text -match '^"((?:[^"\\]|\\.)*)"$') {
    $inner = $Matches[1]
    if (($inner -replace '\\[\\"]').Contains('\')) {
      throw "line ${Line}: use single quotes around values with backslashes"
    }
    return $inner -replace '\\(.)', '$1'
  }
  if ($Text -match '^\[(.*)\]$') {
    $inner = $Matches[1].Trim()
    if (-not $inner) { return , @() }
    if ($inner -match '[\[\]{}''"]') {
      throw "line ${Line}: write this list with one '- value' per line"
    }
    return , @($inner -split '\s*,\s*' | Where-Object { $_ } |
        ForEach-Object { ConvertFrom-YamlScalar $_ $Line })
  }
  if ($Text -match '^\{\{') {
    throw "line ${Line}: YAML needs quotes here: '$Text'"
  }
  if ($Text -match '^[\[\]{}&*!|>%@`"'']') {
    throw "line ${Line}: this kind of YAML value isn't supported: $Text"
  }
  switch ($Text) {
    'true' { return $true }
    'false' { return $false }
    'null' { return $null }
    '~' { return $null }
  }
  $Text
}

# yes/no stay text in the parser, because sshd_config wants those words
function Test-On($Value) {
  if ($Value -is [bool]) { return $Value }
  if ("$Value" -in 'true', 'yes', 'on') { return $true }
  if ("$Value" -in 'false', 'no', 'off', '') { return $false }
  throw "expected true or false, got '$Value'"
}

# ConvertFrom-Json gives objects; the rest of the script works on maps
function ConvertTo-Map($Value) {
  if ($Value -is [Management.Automation.PSCustomObject]) {
    $map = [ordered]@{}
    foreach ($p in $Value.PSObject.Properties) {
      $map[$p.Name] = ConvertTo-Map $p.Value
    }
    return $map
  }
  if ($Value -is [array]) { return , @($Value) }
  $Value
}

# Settings below these keys are passed on, so their names aren't checked
$FreeForm = 'sshd.config', 'git.config'

function Merge-Config($Default, $User, [string]$Path) {
  $merged = [ordered]@{}
  foreach ($key in $Default.Keys) { $merged[$key] = $Default[$key] }
  foreach ($key in $User.Keys) {
    $name = if ($Path) { "$Path.$key" } else { $key }
    $value = $User[$key]
    if ($Path -in $FreeForm) { $merged[$key] = $value; continue }
    if (-not $Default.Contains($key)) { throw "unknown setting '$name'" }
    $old = $Default[$key]
    if ($old -is [Collections.IDictionary]) {
      if ($null -eq $value) { continue }
      if ($value -isnot [Collections.IDictionary]) {
        throw "'$name' needs settings below it, not a single value"
      }
      $merged[$key] = Merge-Config $old $value $name
    } elseif ($old -is [array]) {
      if ($value -is [Collections.IDictionary]) { throw "'$name' is a list" }
      $merged[$key] = @($value | Where-Object { $null -ne $_ })
    } else {
      if ($value -is [array] -or $value -is [Collections.IDictionary]) {
        throw "'$name' takes a single value"
      }
      $merged[$key] = $value
    }
  }
  $merged
}

# Variables in these sections stand for the account being set up, and are
# filled in for each one. Everywhere else they stand for the account that
# starts the setup, and are filled in once: the machine's settings have to
# stay the same when another account continues.
$AccountSections = 'ssh_key', 'git', 'github', 'repo'

function Assert-Templates($Value, [string]$Path) {
  if ($Value -is [Collections.IDictionary]) {
    foreach ($key in $Value.Keys) {
      $name = if ($Path) { "$Path.$key" } else { $key }
      Assert-Templates $Value[$key] $name
    }
  } elseif ($Value -is [array]) {
    foreach ($entry in $Value) { Assert-Templates $entry $Path }
  } elseif ("$Value".Contains('{{')) {
    try { [void](Expand-Template "$Value") }
    catch { throw "'$Path': $($_.Exception.Message)" }
  }
}

function Expand-Value($Value) {
  if ($Value -is [Collections.IDictionary]) {
    $map = [ordered]@{}
    foreach ($key in $Value.Keys) { $map[$key] = Expand-Value $Value[$key] }
    return $map
  }
  if ($Value -is [array]) {
    return , @(foreach ($entry in $Value) { Expand-Value $entry })
  }
  if ($Value -is [string]) { return Expand-Template $Value }
  $Value
}

function Expand-MachineConfig($C) {
  $map = [ordered]@{}
  foreach ($key in $C.Keys) {
    $map[$key] = if ($key -in $AccountSections) { $C[$key] }
    else { Expand-Value $C[$key] }
  }
  $map
}

function Assert-Config($C) {
  foreach ($section in 'virtualization', 'ssh_key', 'github', 'sshd') {
    foreach ($key in 'hyperv', 'wsl2', 'virtualbox', 'enabled', 'add_ssh_key') {
      if ($C[$section].Contains($key)) { [void](Test-On $C[$section][$key]) }
    }
  }
  foreach ($name in $C.accounts) {
    if ("$name" -notmatch '^[\w.-]{1,20}$') { throw "bad account name '$name'" }
  }
  [void](Test-On $C.posix_env.git_bash.enabled)
  foreach ($name in 'msys2', 'cygwin') {
    $e = $C.posix_env[$name]
    [void](Test-On $e.enabled)
    if ($e.windows_path -notin 'minimal', 'inherit') {
      throw "posix_env.$name.windows_path: use minimal or inherit"
    }
    if ($e.share.method -notin 'junction', 'fstab', 'none') {
      throw "posix_env.$name.share.method: use junction, fstab or none"
    }
    foreach ($p in $e.share.paths) {
      if ("$p" -match '^[\\/]|:|\.\.' -or -not "$p") {
        throw "posix_env.$name.share.paths: '$p' isn't a path below home"
      }
    }
    foreach ($w in $e.windows_commands) {
      if ("$w" -notmatch '^[\w.-]+$') { throw "bad command name '$w'" }
    }
    foreach ($v in $e.unset_env) {
      if ("$v" -notmatch '^[A-Za-z_]\w*$') { throw "bad variable name '$v'" }
    }
  }
  if ((Test-On $C.sshd.enabled) -and -not $C.sshd.firewall_profiles.Count) {
    throw 'sshd.firewall_profiles: name at least one (or turn sshd off)'
  }
  foreach ($p in $C.sshd.firewall_profiles) {
    if ($p -notin 'Domain', 'Private', 'Public') {
      throw "sshd.firewall_profiles: use Domain, Private or Public"
    }
  }
  $port = $C.sshd.config['Port']
  if ($null -ne $port -and ("$port" -notmatch '^\d{1,5}$' -or
      [int]"$port" -notin 1..65535)) {
    throw 'sshd.config.Port: use one port number'
  }
  if ("$($C.restart.delay)" -notmatch '^\d+$') {
    throw 'restart.delay: use a number of seconds'
  }
}

function Read-Config([string]$Path) {
  $user = [ordered]@{}
  if ($Path) {
    $Path = (Resolve-Path -LiteralPath $Path).ProviderPath
    try {
      if ($Path -like '*.json') {
        $text = [IO.File]::ReadAllText($Path)
        $user = ConvertTo-Map (ConvertFrom-Json $text)
      } else {
        $user = ConvertFrom-SimpleYaml ([IO.File]::ReadAllLines($Path))
      }
      $merged = Merge-Config (Get-DefaultConfig) $user ''
      Assert-Templates $merged ''
      $raw = $merged
      $merged = Expand-MachineConfig $merged
      Assert-Config $merged
    } catch {
      throw "${Path}: $($_.Exception.Message)"
    }
  } else {
    $raw = Get-DefaultConfig
    $merged = Expand-MachineConfig $raw
  }
  $base = if ($Path) { Split-Path $Path } else { (Get-Location).ProviderPath }
  # Without the SSH server, a missing file of keys doesn't matter
  $needKeys = (Test-On $merged.sshd.enabled) -or
    ($Section -eq 'sshd' -and $Action -eq 'enable')
  $merged.sshd.authorized_keys = @(
    Read-PublicKeys $merged.sshd.authorized_keys $base $needKeys)
  $script:HandOver = Get-HandOver $raw $merged
  $merged
}

# The configuration for another account that will start the setup itself. The
# variables stay, so that they stand for that account, except in what this one
# has settled already: the accounts, and the keys it could read.
function Get-HandOver($Raw, $Merged) {
  $map = [ordered]@{}
  foreach ($key in $Raw.Keys) { $map[$key] = $Raw[$key] }
  $map.accounts = $Merged.accounts
  $map.sshd = [ordered]@{}
  foreach ($key in $Raw.sshd.Keys) { $map.sshd[$key] = $Raw.sshd[$key] }
  $map.sshd.authorized_keys = $Merged.sshd.authorized_keys
  $map
}

# Entries are keys, or files with one key per line
function Read-PublicKeys($Entries, [string]$Base, [bool]$Required = $true) {
  $isKey = '^(ssh-|ecdsa-|sk-)\S+\s+\S+'
  foreach ($entry in $Entries) {
    if ($entry -match $isKey) { $entry.Trim(); continue }
    $file = $entry
    if (-not [IO.Path]::IsPathRooted($file)) { $file = Join-Path $Base $file }
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
      if (-not $Required) { continue }
      throw ("sshd.authorized_keys: no such file: $file. Put your public " +
        'keys in it, or set sshd.enabled to false.')
    }
    foreach ($line in [IO.File]::ReadAllLines($file)) {
      $line = $line.Trim()
      if (-not $line -or $line.StartsWith('#')) { continue }
      if ($line -notmatch $isKey) {
        throw "${file}: this line isn't a public key: $line"
      }
      $line
    }
  }
}

function Expand-Template([string]$Text) {
  $values = @{
    home = $env:USERPROFILE
    user_name = $env:USERNAME
    computer_name = $env:COMPUTERNAME
  }
  foreach ($m in [regex]::Matches($Text, '\{\{\s*(\w+)\s*\}\}')) {
    $name = $m.Groups[1].Value
    if (-not $values.ContainsKey($name)) {
      throw "unknown variable '$name': use home, user_name or computer_name"
    }
    $Text = $Text.Replace($m.Value, $values[$name])
  }
  if ($Text.Contains('{{')) { throw "can't read the variable in '$Text'" }
  $Text
}

# --- Running steps ----------------------------------------------------------

# The marks of scripts/doctor-lib.sh. The font of the old Windows console may
# not have them, so only terminals known to have them get them.
function Get-Marks {
  $modern = ($env:WT_SESSION -or $env:TERM_PROGRAM) -and
    -not [Console]::IsOutputRedirected
  $yes = if ($modern) { [string][char]0x2713 } else { [string][char]0x221A }
  $no = if ($modern) { [string][char]0x2717 } else { 'x' }
  @{
    ok = $yes, 'Green', ''
    changed = $yes, 'Green', ' (done)'
    enabled = $yes, 'Green', ' (on)'
    failed = $no, 'Red', ' (failed)'
    skipped = '!', 'Yellow', ' (skipped)'
    warning = '!', 'Yellow', ' (warning)'
    missing = '!', 'Yellow', ' (missing)'
    would = '+', 'Cyan', ' (would change)'
    disabled = '-', 'Gray', ' (off)'
    running = '>', 'Cyan', ' ...'
  }
}

function Write-Color([string]$Text, [string]$Color, [switch]$NoNewline) {
  if ($env:NO_COLOR) { Write-Host $Text -NoNewline:$NoNewline }
  else { Write-Host $Text -ForegroundColor $Color -NoNewline:$NoNewline }
}

function Write-Mark([string]$Status, [string]$Name) {
  $mark, $color, $after = (Get-Marks)[$Status]
  Write-Color "  $mark " $color -NoNewline
  Write-Host "$Name$after"
}

function Write-Section([string]$Title) { Write-Color "`n=== $Title ===" 'Cyan' }

function Write-Result([string]$Status, [string]$Name, [string]$Note) {
  Write-Mark $Status $Name
  if ($Note) { Write-Host "    $Note" }
  $script:Results += [pscustomobject]@{
    Status = $Status; Name = $Name; Note = $Note
  }
}

# Ends a step that can't be done yet, for a reason that isn't an error
function Skip-Step([string]$Why) { throw "skip: $Why" }

# Runs $StepSet only if $StepTest says that the step isn't done, then tests
# again. The long parameter names keep them from hiding the callers' variables
# inside the script blocks.
function Invoke-Step([string]$StepName, [scriptblock]$StepTest,
  [scriptblock]$StepSet) {
  $rebootBefore = $script:RebootNeeded
  $script:RebootNeeded = $false
  try {
    if (& $StepTest) { Write-Result ok $StepName; return }
    if ($DryRun) {
      $status = if ($script:ListOnly) { 'missing' } else { 'would' }
      Write-Result $status $StepName
      return
    }
    Write-Mark running $StepName
    & $StepSet | Out-Host
    # What waits for a restart may not be visible yet
    if (-not $script:RebootNeeded -and -not (& $StepTest)) {
      throw 'it ran, but the result is not there'
    }
    Write-Result changed $StepName
  } catch {
    $message = $_.Exception.Message
    if ($message.StartsWith('skip: ')) {
      Write-Result skipped $StepName $message.Substring(6)
    } else { Write-Result failed $StepName $message }
  } finally {
    $script:RebootNeeded = $rebootBefore -or $script:RebootNeeded
  }
}

# Windows PowerShell turns stderr of native programs into errors, so these
# run them without 'Stop' and look at the exit code instead.
function Get-NativeOutput([scriptblock]$Command) {
  $ErrorActionPreference = 'Continue'
  $global:LASTEXITCODE = 0
  $output = @(& $Command 2>&1 | ForEach-Object { "$_" })
  $script:NativeExit = $global:LASTEXITCODE
  $output
}

function Invoke-Checked([scriptblock]$Command, [int[]]$Ok = @(0)) {
  $ErrorActionPreference = 'Continue'
  $global:LASTEXITCODE = 0
  & $Command | Out-Host
  if ($global:LASTEXITCODE -notin $Ok) {
    throw "exit code $($global:LASTEXITCODE):$Command"
  }
}

# For programs that ask questions: they need the console itself
function Invoke-Interactive([string]$File, [string]$Arguments) {
  $p = Start-Process -FilePath $File -ArgumentList $Arguments `
    -NoNewWindow -Wait -PassThru
  if ($p.ExitCode -ne 0) { throw "exit code $($p.ExitCode): $File $Arguments" }
}

function Get-Bash([string]$Root) {
  foreach ($dir in 'usr\bin', 'bin') {
    if (Test-Path "$Root\$dir\bash.exe") { return "$Root\$dir\bash.exe" }
  }
}

# Runs a script in a login shell. It goes through a file because Windows
# PowerShell drops the double quotes in arguments of native programs.
function Invoke-Posix([string]$Root, [string]$Text) {
  $bash = Get-Bash $Root
  if (-not $bash) { throw "no bash in $Root" }
  $file = [IO.Path]::GetTempFileName()
  try {
    Write-UnixFile $file $Text
    Invoke-Interactive $bash ('-l "{0}"' -f $file.Replace('\', '/'))
  } finally {
    Remove-Item -LiteralPath $file
  }
}

function Write-UnixFile([string]$Path, [string]$Text) {
  $Text = $Text.Replace("`r`n", "`n")
  [IO.File]::WriteAllText($Path, $Text, (New-Object Text.UTF8Encoding $false))
}

# One argument for Invoke-Interactive
function Format-Argument([string]$Text) {
  '"' + ($Text -replace '(\\*)"', '$1$1\"' -replace '(\\+)$', '$1$1') + '"'
}

function Format-ShellWord([string]$Text) {
  "'" + $Text.Replace("'", "'\''") + "'"
}

# Full control for administrators and Windows itself, and nothing for others
function Set-AdminsOnly([string]$Path) {
  $inherit = if (Test-Path -LiteralPath $Path -PathType Container) { 'OICI' }
  $acl = Get-Acl -LiteralPath $Path
  $acl.SetSecurityDescriptorSddlForm(
    "D:PAI(A;$inherit;FA;;;BA)(A;$inherit;FA;;;SY)", 'Access')
  Set-Acl -LiteralPath $Path -AclObject $acl
}

function Get-OwnerSid([string]$Path) {
  (Get-Acl -LiteralPath $Path).GetOwner(
    [Security.Principal.SecurityIdentifier]).Value
}

function Test-AdminsOnly([string]$Path) {
  # Who may not even read the permissions can't tell
  try {
    $acl = Get-Acl -LiteralPath $Path
    $others = @($acl.GetAccessRules($true, $true,
        [Security.Principal.SecurityIdentifier]) | Where-Object {
        "$($_.AccessControlType)" -eq 'Allow' -and
        $_.IdentityReference.Value -notin $AdminsSid, 'S-1-5-18' })
    $acl.AreAccessRulesProtected -and -not $others.Count -and
      (Get-OwnerSid $Path) -in $AdminsSid, 'S-1-5-18'
  } catch { $false }
}

# Installers change PATH in the registry, not in this process
function Update-ProcessPath {
  $env:Path = @(
    [Environment]::GetEnvironmentVariable('Path', 'Machine')
    [Environment]::GetEnvironmentVariable('Path', 'User')
  ) -join ';'
}

# --- Machine: virtualization ------------------------------------------------

function Get-FeatureState([string]$Name) {
  (Get-CimInstance Win32_OptionalFeature -Filter "Name='$Name'").InstallState
}

function Install-Feature([string]$Name, [string]$Label) {
  if ($null -eq (Get-FeatureState $Name)) {
    Write-Result skipped $Label "This Windows edition doesn't have $Name."
    return
  }
  Invoke-Step $Label { (Get-FeatureState $Name) -eq 1 } {
    $type = (Get-CimInstance Win32_OperatingSystem).ProductType
    if ($Name -eq 'Microsoft-Hyper-V' -and $type -ne 1) {
      $r = Install-WindowsFeature Hyper-V -IncludeManagementTools
      if ("$($r.RestartNeeded)" -ne 'No') { $script:RebootNeeded = $true }
    } else {
      $r = Enable-WindowsOptionalFeature -Online -All -NoRestart `
        -FeatureName $Name
      if ($r.RestartNeeded) { $script:RebootNeeded = $true }
    }
  }
}

# Once a hypervisor runs, the CPU values read False, so ask for that first
function Test-CpuVirtualization {
  if ((Get-CimInstance Win32_ComputerSystem).HypervisorPresent) { return $true }
  $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
  [bool]$cpu.VirtualizationFirmwareEnabled
}

function Install-Virtualization($V) {
  $hyperv = Test-On $V.hyperv
  $wsl2 = Test-On $V.wsl2
  $vbox = Test-On $V.virtualbox
  if (-not ($hyperv -or $wsl2 -or $vbox)) { return }
  if (-not (Test-CpuVirtualization)) {
    Write-Result failed 'CPU virtualization' `
      'Turn on VT-x or AMD-V in the BIOS (in a VM: nested virtualization).'
    return
  }
  if ($hyperv) { Install-Feature 'Microsoft-Hyper-V' 'Hyper-V' }
  # WSL2 needs only this one. Microsoft-Windows-Subsystem-Linux is for WSL1.
  if ($wsl2) {
    Install-Feature 'VirtualMachinePlatform' 'WSL2: VM platform'
    if ($script:RebootNeeded -or (Test-RestartPending)) {
      Write-Host '    WSL2 itself is installed after the restart.'
    } else { Install-Wsl }
  }
  if ($vbox) {
    # Without it VirtualBox stops with VERR_NEM_NOT_AVAILABLE beside Hyper-V
    if ($hyperv -or $wsl2 -or (Get-FeatureState 'Microsoft-Hyper-V') -eq 1 -or
      (Get-FeatureState 'VirtualMachinePlatform') -eq 1) {
      Install-Feature 'HypervisorPlatform' 'VirtualBox beside Hyper-V'
    }
    # Often installed without Chocolatey, so look for the program itself
    if (Find-WindowsCommand 'VBoxManage') { Write-Result ok 'VirtualBox' }
    else {
      if (-not (Get-Choco)) { Install-Choco }
      Install-ChocoPackage 'virtualbox'
    }
  }
}

function Test-Wsl {
  $env:WSL_UTF8 = '1'
  try { [void](Get-NativeOutput { wsl.exe --version }) } catch { return $false }
  $script:NativeExit -eq 0
}

function Install-Wsl {
  Invoke-Step 'WSL2' { Test-Wsl } {
    Invoke-Interactive "$env:SystemRoot\System32\wsl.exe" `
      '--install --no-distribution'
  }
}

function Test-Virtualization([string]$Name) {
  switch ($Name) {
    'hyperv' { (Get-FeatureState 'Microsoft-Hyper-V') -eq 1 }
    'wsl2' { (Get-FeatureState 'VirtualMachinePlatform') -eq 1 -and (Test-Wsl) }
    'virtualbox' { [bool](Find-WindowsCommand 'VBoxManage') }
  }
}

function Show-Virtualization($V) {
  if (-not (Test-CpuVirtualization)) {
    Write-Result disabled 'CPU virtualization' `
      'Turn on VT-x or AMD-V in the BIOS.'
  }
  foreach ($name in 'hyperv', 'wsl2', 'virtualbox') {
    $have = Test-Virtualization $name
    $want = Test-On $V[$name]
    $note = if ($have -and -not $want) { 'The configuration has it off.' }
    elseif ($want -and -not $have) { 'The configuration has it on.' }
    Write-Result $(if ($have) { 'enabled' } else { 'disabled' }) $name $note
  }
}

# Virtual machines and WSL distributions stay on the disk
function Disable-Virtualization([string]$Name) {
  if ($Name -eq 'virtualbox') {
    Invoke-Step 'remove VirtualBox' { -not (Test-Virtualization 'virtualbox') } {
      if ((Get-ChocoInstalled) -notcontains 'virtualbox') {
        Skip-Step ('It was installed without Chocolatey. Remove it in ' +
          'Settings > Apps.')
      }
      $choco = Get-Choco
      Invoke-Checked { & $choco uninstall -y virtualbox } 0, 3010, 1641
      if ($global:LASTEXITCODE -ne 0) { $script:RebootNeeded = $true }
      $script:ChocoInstalled = $null
    }
    return
  }
  $feature = @{
    hyperv = 'Microsoft-Hyper-V'; wsl2 = 'VirtualMachinePlatform'
  }[$Name]
  Invoke-Step "turn off $Name" { (Get-FeatureState $feature) -ne 1 } {
    $type = (Get-CimInstance Win32_OperatingSystem).ProductType
    if ($Name -eq 'hyperv' -and $type -ne 1) {
      $r = Uninstall-WindowsFeature Hyper-V
      if ("$($r.RestartNeeded)" -ne 'No') { $script:RebootNeeded = $true }
    } else {
      $r = Disable-WindowsOptionalFeature -Online -NoRestart `
        -FeatureName $feature
      if ($r.RestartNeeded) { $script:RebootNeeded = $true }
    }
  }
}

# --- Machine: packages ------------------------------------------------------

function Get-Choco {
  $exe = Join-Path $env:ProgramData 'chocolatey\bin\choco.exe'
  if (Test-Path $exe) { $exe }
}

function Install-Choco {
  Invoke-Step 'Chocolatey' { [bool](Get-Choco) } {
    Set-ExecutionPolicy Bypass -Scope Process -Force
    [Net.ServicePointManager]::SecurityProtocol =
      [Net.ServicePointManager]::SecurityProtocol -bor 3072
    $url = 'https://community.chocolatey.org/install.ps1'
    Invoke-Expression (New-Object Net.WebClient).DownloadString($url)
    Update-ProcessPath
  }
}

# Before version 2, "choco list" searched the packages that can be installed
function Get-ChocoListOptions([string]$Version) {
  if ($Version -match '^[01]\.') { '--local-only' }
}

function Get-ChocoInstalled {
  if (-not $script:ChocoInstalled) {
    $choco = Get-Choco
    $script:ChocoInstalled = @(
      if ($choco) {
        $options = @(Get-ChocoListOptions "$(
            Get-NativeOutput { & $choco --version })")
        Get-NativeOutput { & $choco list --limit-output @options } |
          ForEach-Object { ($_ -split '\|')[0] }
      })
  }
  $script:ChocoInstalled
}

function Install-ChocoPackage([string]$Name) {
  Invoke-Step "choco: $Name" { (Get-ChocoInstalled) -contains $Name } {
    $choco = Get-Choco
    if (-not $choco) { throw 'Chocolatey is not installed' }
    # 3010 and 1641: installed, but Windows has to restart
    Invoke-Checked { & $choco install -y --no-progress $Name } 0, 3010, 1641
    if ($global:LASTEXITCODE -ne 0) { $script:RebootNeeded = $true }
    $script:ChocoInstalled = $null
    Update-ProcessPath
  }
}

# --- Machine: accounts ------------------------------------------------------

# Not Get-LocalGroupMember: it fails if the group still has an account that was
# deleted
function Get-AdminSids {
  $sid = New-Object Security.Principal.SecurityIdentifier $AdminsSid
  $group = $sid.Translate([Security.Principal.NTAccount]).Value.Split('\')[-1]
  $adsi = [ADSI]"WinNT://$env:COMPUTERNAME/$group,group"
  foreach ($m in $adsi.psbase.Invoke('Members')) {
    $bytes = $m.GetType().InvokeMember('objectSid', 'GetProperty', $null, $m,
      $null)
    (New-Object Security.Principal.SecurityIdentifier $bytes, 0).Value
  }
}

function Install-Account([string]$Name) {
  Invoke-Step "account: $Name" {
    $user = Get-LocalUser -Name $Name -ErrorAction SilentlyContinue
    [bool]($user -and @(Get-AdminSids) -contains $user.SID.Value)
  } {
    $user = Get-LocalUser -Name $Name -ErrorAction SilentlyContinue
    if (-not $user) {
      $user = New-LocalUser -Name $Name -NoPassword -AccountNeverExpires
      Set-LocalUser -Name $Name -PasswordNeverExpires $true
    }
    if (@(Get-AdminSids) -notcontains $user.SID.Value) {
      Add-LocalGroupMember -SID $AdminsSid -Member $Name
    }
  }
}

# --- Machine: OpenSSH -------------------------------------------------------

function Install-OpenSsh([string]$Part, [string]$Exe) {
  Invoke-Step "OpenSSH $Part" { Test-Path "$SshDir\$Exe" } {
    $r = Get-WindowsCapability -Online -Name "OpenSSH.$Part*" |
      Add-WindowsCapability -Online
    if ($r.RestartNeeded) { $script:RebootNeeded = $true }
  }
}

# sshd uses the first value it finds, and everything after a Match line
# belongs to that Match, so settings go above it.
function Set-SshdOptions([string[]]$Lines, $Settings) {
  $list = New-Object Collections.ArrayList
  foreach ($line in $Lines) { [void]$list.Add($line) }
  foreach ($key in $Settings.Keys) {
    $value = $Settings[$key]
    if ($value -is [bool]) { $value = if ($value) { 'yes' } else { 'no' } }
    $name = [regex]::Escape($key)
    $end = $list.Count
    $active = -1
    $comment = -1
    for ($i = 0; $i -lt $list.Count; $i++) {
      if ($list[$i] -match '^\s*Match\s') { $end = $i; break }
      if ($active -lt 0 -and $list[$i] -match "^\s*$name\s") { $active = $i }
      if ($comment -lt 0 -and $list[$i] -match "^\s*#\s*$name\s+\S+\s*$") {
        $comment = $i
      }
    }
    if ($active -ge 0) {
      if ($list[$active] -notmatch
        "^\s*$name\s+$([regex]::Escape("$value"))\s*$") {
        $list[$active] = "$key $value"
      }
    } elseif ($comment -ge 0) { $list[$comment] = "$key $value" }
    else { $list.Insert($end, "$key $value") }
  }
  , [string[]]$list.ToArray()
}

# The port of the configuration, or else the one that sshd_config has already
function Get-SshdPort([string[]]$Lines, $Settings) {
  if ($Settings['Port']) { return "$($Settings['Port'])" }
  foreach ($line in $Lines) {
    if ($line -match '^\s*Match\s') { break }
    if ($line -match '^\s*Port\s+(\d+)\s*$') { return $Matches[1] }
  }
  '22'
}

# Exactly these profiles: a rule for more of them would open the port there too
function Test-SameProfiles([string]$Have, [string[]]$Want) {
  $all = 'Domain', 'Private', 'Public'
  $names = if ($Have -eq 'Any') { $all } else { $Have -split ',\s*' }
  -not @($all | Where-Object {
      ($names -contains $_) -ne ($Want -contains $_) }).Count
}

function Install-Sshd($C) {
  $s = $C.sshd
  $conf = Join-Path $env:ProgramData 'ssh\sshd_config'
  $auth = Join-Path $env:ProgramData 'ssh\administrators_authorized_keys'
  Install-OpenSsh 'Server' 'sshd.exe'

  Invoke-Step 'sshd: service' {
    $svc = Get-Service sshd -ErrorAction SilentlyContinue
    [bool]($svc -and $svc.Status -eq 'Running' -and
      $svc.StartType -eq 'Automatic')
  } {
    Set-Service -Name sshd -StartupType Automatic
    Start-Service sshd
  }

  $rule = 'OpenSSH-Server-In-TCP'
  $lines = @(Get-Content $conf -ErrorAction SilentlyContinue)
  $port = Get-SshdPort $lines $s.config
  $where = $s.firewall_profiles -join ', '
  Invoke-Step "sshd: firewall (port $port; $where)" {
    $r = Get-NetFirewallRule -Name $rule -ErrorAction SilentlyContinue
    if (-not $r -or "$($r.Enabled)" -ne 'True') { return $false }
    $filter = $r | Get-NetFirewallPortFilter
    "$($filter.LocalPort)" -eq $port -and
      (Test-SameProfiles "$($r.Profile)" $s.firewall_profiles)
  } {
    if (Get-NetFirewallRule -Name $rule -ErrorAction SilentlyContinue) {
      Set-NetFirewallRule -Name $rule -Enabled True `
        -Protocol TCP -LocalPort $port -Profile $s.firewall_profiles
    } else {
      New-NetFirewallRule -Name $rule -DisplayName 'OpenSSH SSH Server' `
        -Direction Inbound -Protocol TCP -LocalPort $port -Action Allow `
        -Profile $s.firewall_profiles
    }
  }

  # Windows reads this file, not ~\.ssh\authorized_keys, for administrators.
  # sshd ignores it if others have access to it.
  if ($s.authorized_keys.Count) {
    Invoke-Step "sshd: $($s.authorized_keys.Count) public keys" {
      $have = @(Get-Content $auth -ErrorAction SilentlyContinue)
      -not @($s.authorized_keys | Where-Object {
          $have -notcontains $_ }).Count -and (Test-AdminsOnly $auth)
    } {
      $have = @(Get-Content $auth -ErrorAction SilentlyContinue)
      $all = @($have + $s.authorized_keys | Where-Object { "$_".Trim() } |
          Select-Object -Unique)
      [IO.File]::WriteAllLines($auth, [string[]]$all)
      Invoke-Checked { icacls.exe $auth /setowner "*$AdminsSid" /Q }
      Set-AdminsOnly $auth
    }
  }

  if ($s.config.Count) {
    Invoke-Step 'sshd: sshd_config' {
      if (-not (Test-Path $conf)) { return $false }
      $old = [IO.File]::ReadAllLines($conf)
      ($old -join "`n") -ceq ((Set-SshdOptions $old $s.config) -join "`n")
    } {
      if ("$($s.config['PasswordAuthentication'])" -in 'no', 'False' -and
        -not ((Get-Content $auth -ErrorAction SilentlyContinue) -and
          (Test-AdminsOnly $auth))) {
        throw ('not turning off passwords: there are no public keys yet, or ' +
          "others than administrators have access to $auth")
      }
      $new = Set-SshdOptions ([IO.File]::ReadAllLines($conf)) $s.config
      $try = "$conf.hako-new"
      [IO.File]::WriteAllLines($try, $new)
      try { Invoke-Checked { & "$SshDir\sshd.exe" -t -f $try } }
      finally { Remove-Item -LiteralPath $try }
      Copy-Item $conf "$conf.hako-bak" -Force
      [IO.File]::WriteAllLines($conf, $new)
      Restart-Service sshd
    }
  }
}

function Disable-Sshd {
  Invoke-Step 'turn off sshd' {
    $svc = Get-Service sshd -ErrorAction SilentlyContinue
    $rule = Get-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' `
      -ErrorAction SilentlyContinue
    (-not $svc -or ($svc.Status -eq 'Stopped' -and
        $svc.StartType -eq 'Disabled')) -and
      (-not $rule -or "$($rule.Enabled)" -ne 'True')
  } {
    if ($env:SSH_CONNECTION) {
      throw 'you are signed in over SSH, and this would lock you out'
    }
    if (Get-Service sshd -ErrorAction SilentlyContinue) {
      Set-Service -Name sshd -StartupType Disabled
      Stop-Service sshd
    }
    Get-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' `
      -ErrorAction SilentlyContinue | Set-NetFirewallRule -Enabled False
  }
}

# --- Machine: MSYS2 and Cygwin ----------------------------------------------

# Often installed without Chocolatey, so look for the environment itself
function Install-PosixBase([string]$Name, $E) {
  Invoke-Step "$Name in $($E.root)" { [bool](Get-Bash $E.root) } {
    $choco = Get-Choco
    if (-not $choco) { throw 'Chocolatey is not installed' }
    if ((Get-ChocoInstalled) -contains $Name) {
      throw ("Chocolatey has installed $Name, but not in $($E.root). Set " +
        "posix_env.$Name.root to where it is.")
    }
    if ($E.root -match '\s') { throw "$($E.root): use a path without spaces" }
    $options = '--params', "/InstallDir:$($E.root.Replace('/', '\'))"
    Invoke-Checked {
      & $choco install -y --no-progress $Name @options } 0, 3010, 1641
    if ($global:LASTEXITCODE -ne 0) { $script:RebootNeeded = $true }
    $script:ChocoInstalled = $null
    Update-ProcessPath
  }
}

function Install-Msys2($E) {
  Install-PosixBase 'msys2' $E
  $names = $E.packages -join ' '
  if (-not $names) { return }
  Invoke-Step "msys2: $names" {
    if (-not (Test-Path "$($E.root)\usr\bin\pacman.exe")) { return $false }
    [void](Get-NativeOutput {
        & "$($E.root)\usr\bin\pacman.exe" -Q @($E.packages) })
    $script:NativeExit -eq 0
  } {
    # An update of the core packages ends the shell, so it takes two rounds
    foreach ($round in 1, 2) {
      try { Invoke-Posix $E.root 'pacman -Syu --noconfirm' }
      catch { if ($round -eq 2) { throw } }
    }
    Invoke-Posix $E.root "pacman -S --needed --noconfirm $names"
  }
}

function Install-Cygwin($E) {
  Install-PosixBase 'cygwin' $E
  if ($E.packages.Count) {
    Invoke-Step "cygwin: $($E.packages -join ' ')" {
      $db = "$($E.root)\etc\setup\installed.db"
      if (-not (Test-Path $db)) { return $false }
      $have = Get-Content $db | ForEach-Object { ($_ -split ' ')[0] }
      -not @($E.packages | Where-Object { $have -notcontains $_ }).Count
    } {
      # Chocolatey's name for it, and the one it is downloaded with
      $setup = 'cygwinsetup.exe', 'setup-x86_64.exe' |
        ForEach-Object { Join-Path $E.root $_ } |
        Where-Object { Test-Path $_ } | Select-Object -First 1
      if (-not $setup) {
        throw "put Cygwin's setup-x86_64.exe in $($E.root), to add packages"
      }
      $options = '--quiet-mode --no-shortcuts --root "{0}" ' +
        '--local-package-dir "{0}\packages" --site "{1}" --packages {2}'
      $p = Start-Process $setup -Wait -PassThru `
        -ArgumentList ($options -f $E.root, $E.mirror, ($E.packages -join ','))
      if ($p.ExitCode -ne 0) { throw "cygwinsetup: exit code $($p.ExitCode)" }
    }
  }
  # Chocolatey's packages for these bring its own Cygwin along
  $foreign = (Get-Bash $E.root) -and (Get-ChocoInstalled) -notcontains 'cygwin'
  foreach ($tool in $E.tools) {
    if ($foreign -and (Get-ChocoInstalled) -notcontains $tool) {
      Write-Result skipped "choco: $tool" (
        "It would install a second Cygwin, because the one in $($E.root) " +
        "isn't Chocolatey's.")
    } else { Install-ChocoPackage $tool }
  }
}

# Runs from /etc/profile, after it has set PATH
function Get-ProfileText($E) {
  $text = "# $Marker. Changes are overwritten.`n"
  if ($E.windows_path -eq 'minimal') {
    $text += @'

# Drop the Windows directories from PATH, then add the system ones at the end,
# so that programs of this environment are always found first.
_hako_drive=$(cygpath -u 'C:\')
_hako_drive=${_hako_drive%/}
_hako_drive=${_hako_drive%/?}
_hako_root=$(cygpath -u "$SYSTEMROOT")
_hako_path=
_hako_ifs=$IFS
IFS=:
set -f
for _hako_dir in $PATH; do
  case $_hako_dir in
    "$_hako_drive"/[A-Za-z] | "$_hako_drive"/[A-Za-z]/*) ;;
    *) _hako_path=${_hako_path:+$_hako_path:}$_hako_dir ;;
  esac
done
set +f
IFS=$_hako_ifs
PATH=$_hako_path:$_hako_root/System32:$_hako_root:$_hako_root/System32/Wbem
PATH=$PATH:$_hako_root/System32/WindowsPowerShell/v1.0
unset _hako_drive _hako_root _hako_path _hako_ifs _hako_dir

'@.Replace("`r`n", "`n")
  }
  foreach ($dir in $E.extra_path) {
    $quoted = $dir.Replace("'", "'\''")
    $text += "PATH=`$PATH:`$(cygpath -u '$quoted')`n"
  }
  $text += "export PATH`n"
  if ($E.unset_env.Count) { $text += "unset $($E.unset_env -join ' ')`n" }
  $text
}

function Find-WindowsCommand([string]$Name) {
  $found = Get-Command "$Name.exe" -CommandType Application `
    -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($found) { return $found.Source }
  # Its installer doesn't add it to PATH
  $vbox = "$env:ProgramFiles\Oracle\VirtualBox\$Name.exe"
  if (Test-Path $vbox) { return $vbox }
}

function Test-Managed([string]$Path) {
  [bool](Select-String -LiteralPath $Path -Pattern $Marker -SimpleMatch -Quiet)
}

# The files as they should be: path below the root -> text
function Get-PosixFiles($E) {
  $files = [ordered]@{ 'etc\profile.d\zz-hako.sh' = Get-ProfileText $E }
  foreach ($name in $E.windows_commands) {
    $exe = Find-WindowsCommand $name
    if (-not $exe) { continue }
    $exe = $exe.Replace('\', '/').Replace("'", "'\''")
    $files["usr\local\bin\$name"] =
      "#!/bin/sh`n# $Marker`nexec '$exe' `"`$@`"`n"
  }
  $files
}

function Set-PosixPath([string]$Name, $E) {
  foreach ($command in $E.windows_commands) {
    if (-not (Find-WindowsCommand $command)) {
      Write-Result skipped "${Name}: command $command" 'Not found in Windows.'
    }
  }
  # Cygwin inherits the Windows PATH by itself; MSYS2 has to be told
  if ($Name -eq 'msys2' -and $E.windows_path -eq 'inherit') {
    Invoke-Step 'msys2: MSYS2_PATH_TYPE=inherit' {
      [Environment]::GetEnvironmentVariable('MSYS2_PATH_TYPE', 'Machine') -eq
        'inherit'
    } {
      [Environment]::SetEnvironmentVariable('MSYS2_PATH_TYPE', 'inherit',
        'Machine')
    }
  }
  $files = Get-PosixFiles $E
  $bin = "$($E.root)\usr\local\bin"
  $stale = {
    Get-ChildItem $bin -File -ErrorAction SilentlyContinue | Where-Object {
      -not $files.Contains("usr\local\bin\$($_.Name)") -and
      (Test-Managed $_.FullName)
    }
  }
  Invoke-Step "${Name}: PATH ($($E.windows_path)) and Windows commands" {
    foreach ($f in $files.Keys) {
      $path = Join-Path $E.root $f
      if (-not (Test-Path $path) -or
        [IO.File]::ReadAllText($path) -cne $files[$f]) { return $false }
    }
    -not @(& $stale).Count
  } {
    if (-not (Get-Bash $E.root)) { throw "$Name isn't installed" }
    $chmod = ''
    foreach ($f in $files.Keys) {
      $path = Join-Path $E.root $f
      if ((Test-Path $path) -and -not (Test-Managed $path)) {
        throw "$path is yours, not the script's: rename or remove it"
      }
      [void](New-Item -ItemType Directory -Force (Split-Path $path))
      # After chmod in Cygwin, Windows may delete the file but not write to it
      [IO.File]::Delete($path)
      Write-UnixFile $path $files[$f]
      $chmod += "chmod 755 '/$($f.Replace('\', '/'))'`n"
    }
    foreach ($old in @(& $stale)) { [IO.File]::Delete($old.FullName) }
    Invoke-Posix $E.root "set -e`n$chmod"
  }
}

# --- Account: shared directories --------------------------------------------

function Get-EnabledEnvs($C) {
  foreach ($name in 'msys2', 'cygwin') {
    if (Test-On $C.posix_env[$name].enabled) { $name }
  }
}

function Get-Link([string]$Path) {
  $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
  if ($item -and $item.LinkType) { @($item.Target)[0] }
}

# Makes room for a link or a mount. Never deletes a file, and only removes
# links that lead to the shared directory.
function Clear-SharePath([string]$Path, [string]$Real) {
  if (-not (Test-Path -LiteralPath $Path)) { return }
  $target = Get-Link $Path
  if ($target) {
    if ($target.TrimEnd('\') -ne $Real) {
      throw "$Path is a link to $target, not to $Real"
    }
  } elseif (@(Get-ChildItem -LiteralPath $Path -Force).Count) {
    throw "$Path has files in it. Move them to $Real, then run this again."
  }
  # Fails on a directory with files, and removes a junction, not its target
  [IO.Directory]::Delete($Path, $false)
}

function Get-FstabLine([string]$Rel) {
  $from = "$env:USERPROFILE\$Rel".Replace('\', '/').Replace(' ', '\040')
  $to = "/home/$env:USERNAME/$Rel".Replace('\', '/').Replace(' ', '\040')
  # noacl keeps the permissions that Windows gives new files. With the ones
  # that Cygwin writes, the ssh of Windows refuses to use a key.
  "$from $to ntfs binary,posix=0,noacl,user 0 0"
}

# The account's own fstab, with our lines between two comments
function Set-FstabBlock([string]$Text, [string[]]$Lines) {
  $begin = "# BEGIN $Marker"
  $end = "# END $Marker"
  $pattern = '(?ms)^' + [regex]::Escape($begin) + '.*?^' +
    [regex]::Escape($end) + '\n?'
  $rest = [regex]::Replace($Text.Replace("`r`n", "`n"), $pattern, '')
  if (-not $Lines.Count) { return $rest }
  if ($rest -and -not $rest.EndsWith("`n")) { $rest += "`n" }
  $rest + (@($begin) + $Lines + $end -join "`n") + "`n"
}

function Set-Share([string]$Name, $E) {
  $method = $E.share.method
  $envHome = "$($E.root)\home\$env:USERNAME"

  # A login shell often creates it, but MSYS2 only for the first account
  Invoke-Step "${Name}: home directory" { Test-Path $envHome } {
    Invoke-Posix $E.root @'
set -e
if [ ! -d ~ ]; then
  mkdir -p ~
  if [ -d /etc/skel ]; then cp -r /etc/skel/. ~/; fi
fi
'@
  }
  if ($method -eq 'none') { return }

  foreach ($rel in $E.share.paths) {
    $rel = $rel.Replace('/', '\')
    $real = Join-Path $env:USERPROFILE $rel
    $path = Join-Path $envHome $rel
    Invoke-Step "${Name}: ~/$($rel.Replace('\', '/')) ($method)" {
      if (-not (Test-Path $real) -or (Get-Link $real)) { return $false }
      if ($method -eq 'junction') { return (Get-Link $path) -eq $real }
      (Test-Path $path) -and -not (Get-Link $path) -and
        -not @(Get-ChildItem -LiteralPath $path -Force).Count
    } {
      $target = Get-Link $real
      if ($target) {
        throw "$real is itself a link, to $target. Move the files to $real."
      }
      [void](New-Item -ItemType Directory -Force $real)
      Clear-SharePath $path $real
      if ($method -eq 'junction') {
        [void](New-Item -ItemType Directory -Force (Split-Path $path))
        [void](New-Item -ItemType Junction -Path $path -Target $real)
      } else {
        [void](New-Item -ItemType Directory -Force $path)
      }
    }
  }

  # Both read /etc/fstab.d/<account>, so nobody edits the shared /etc/fstab
  $fstab = "$($E.root)\etc\fstab.d\$env:USERNAME"
  $lines = @(if ($method -eq 'fstab') {
      $E.share.paths | ForEach-Object { Get-FstabLine $_.Replace('/', '\') }
    })
  $old = if (Test-Path $fstab) { [IO.File]::ReadAllText($fstab) } else { '' }
  if (-not $lines.Count -and -not $old.Contains($Marker)) { return }
  Invoke-Step "${Name}: fstab.d/$env:USERNAME" {
    $now = if (Test-Path $fstab) { [IO.File]::ReadAllText($fstab) } else { '' }
    $now -ceq (Set-FstabBlock $now $lines)
  } {
    [void](New-Item -ItemType Directory -Force (Split-Path $fstab))
    Write-UnixFile $fstab (Set-FstabBlock $old $lines)
    Write-Host "Close all $Name programs, so that the change is read."
  }
}

# --- Account: key, git, GitHub, repository ----------------------------------

function Get-FlatSettings($Map, [string]$Prefix) {
  foreach ($key in $Map.Keys) {
    $name = if ($Prefix) { "$Prefix.$key" } else { $key }
    $value = $Map[$key]
    if ($value -is [Collections.IDictionary]) { Get-FlatSettings $value $name }
    elseif ($null -ne $value) {
      if ($value -is [bool]) { $value = "$value".ToLower() }
      [pscustomobject]@{ Name = $name; Value = "$value" }
    }
  }
}

function Get-KeyPath($C) {
  if ($C.ssh_key.path) { return $C.ssh_key.path }
  "$env:USERPROFILE\.ssh\id_$($C.ssh_key.type)"
}

function New-SshKey($C) {
  $path = Get-KeyPath $C
  Invoke-Step "ssh key: $path" { Test-Path -LiteralPath $path } {
    $comment = $C.ssh_key.comment
    if (-not $comment) { $comment = "$env:USERNAME@$env:COMPUTERNAME" }
    [void](New-Item -ItemType Directory -Force (Split-Path $path))
    # Asks for a passphrase. The one of Windows sets permissions that all
    # three environments accept.
    Invoke-Interactive "$SshDir\ssh-keygen.exe" (
      '-t {0} -C "{1}" -f "{2}"' -f $C.ssh_key.type, $comment, $path)
  }
}

function Find-Git($C) {
  foreach ($name in Get-EnabledEnvs $C) {
    foreach ($dir in 'usr\bin', 'bin') {
      $exe = "$($C.posix_env[$name].root)\$dir\git.exe"
      if (Test-Path $exe) { return $exe }
    }
  }
  $found = Get-Command git.exe -ErrorAction SilentlyContinue
  if ($found) { $found.Source }
}

# The git of MSYS2 and Cygwin expands * in arguments that come from Windows,
# and changes backslashes, so it gets the settings from a shell script.
function Write-GitSettings([string]$Git, [string]$File, $Settings) {
  $bin = Split-Path $Git
  if (Test-Path "$bin\cygpath.exe") {
    $text = "set -e`nfile=`$(cygpath -u $(Format-ShellWord $File))`n"
    foreach ($s in $Settings) {
      $text += 'git config --file "$file" ' +
        "$(Format-ShellWord $s.Name) $(Format-ShellWord $s.Value)`n"
    }
    Invoke-Posix ($bin -replace '(\\usr)?\\bin$') $text
    return
  }
  foreach ($s in $Settings) {
    $words = $File, $s.Name, $s.Value | ForEach-Object { Format-Argument $_ }
    Invoke-Interactive $Git "config --file $($words -join ' ')"
  }
}

function Read-GitSetting([string]$Git, [string]$File, [string]$Key) {
  $before = [Console]::OutputEncoding
  try {
    [Console]::OutputEncoding = New-Object Text.UTF8Encoding $false
    Get-NativeOutput { & $Git config --file $File --get $Key }
  } finally { [Console]::OutputEncoding = $before }
}

function Set-GitConfig($C) {
  $settings = @(Get-FlatSettings $C.git.config '')
  if (-not $settings.Count) {
    Write-Result skipped 'git config' 'No git.config in the configuration.'
    return
  }
  # Each environment reads the .gitconfig in its own home directory
  $homes = [ordered]@{ windows = $env:USERPROFILE }
  foreach ($name in Get-EnabledEnvs $C) {
    $homes[$name] = "$($C.posix_env[$name].root)\home\$env:USERNAME"
  }
  $git = Find-Git $C
  foreach ($name in $homes.Keys) {
    $file = "$($homes[$name])\.gitconfig"
    Invoke-Step "${name}: git config" {
      if (-not $git) { return $false }
      foreach ($s in $settings) {
        $have = Read-GitSetting $git $file $s.Name
        if ($script:NativeExit -ne 0 -or "$have" -cne $s.Value) {
          return $false
        }
      }
      $true
    } {
      if (-not $git) { throw 'no git found' }
      Write-GitSettings $git $file $settings
    }
  }
}

# The id of this account's key at GitHub, or nothing if it isn't there. Skips
# the step if gh can't tell, because signing in is up to the person.
function Get-GitHubKeyId($C) {
  $pub = "$(Get-KeyPath $C).pub"
  $gh = Find-WindowsCommand 'gh'
  if (-not $gh) { Skip-Step 'gh is not installed: add it to packages.choco.' }
  $login = Get-NativeOutput { & $gh api user --jq .login }
  if ($script:NativeExit -ne 0) {
    Skip-Step ("gh isn't signed in for $env:USERNAME (or can't reach " +
      'GitHub). Sign in, then run this step again:' +
      "`n      gh auth login --hostname github.com --git-protocol ssh " +
      '--scopes admin:public_key --skip-ssh-key' +
      "`n      .\windows-build-setup.ps1 git ssh_key add")
  }
  if (-not (Test-Path $pub)) { return }
  # No double quotes in here: Windows PowerShell would drop them
  $keys = Get-NativeOutput {
    & $gh api --paginate "users/$login/keys" --jq '.[] | [.id, .key] | @tsv'
  }
  if ($script:NativeExit -ne 0) { throw "gh can't list the keys: $keys" }
  $mine = ((Get-Content $pub -TotalCount 1) -split '\s+')[0..1] -join ' '
  foreach ($line in $keys) {
    $id, $key = $line -split "`t", 2
    if ($key -ceq $mine) { return $id }
  }
}

function Invoke-GitHubKey([scriptblock]$Command) {
  $output = Get-NativeOutput $Command
  if ($script:NativeExit -eq 0) { $output; return }
  if ("$output" -match 'admin:public_key|HTTP 40[34]') {
    Skip-Step ("gh may not change your keys yet. Allow it, then run this " +
      'step again:' +
      "`n      gh auth refresh --hostname github.com " +
      '--scopes admin:public_key')
  }
  throw "gh: $output"
}

function Add-GitHubKey($C) {
  $title = $C.github.title
  Invoke-Step "GitHub: add ssh key '$title'" { [bool](Get-GitHubKeyId $C) } {
    $pub = "$(Get-KeyPath $C).pub"
    if (-not (Test-Path $pub)) {
      throw "no public key: $pub (git setup makes one)"
    }
    $gh = Find-WindowsCommand 'gh'
    Invoke-GitHubKey { & $gh ssh-key add $pub --title $title }
  }
  $script:GitHubKeyMissing = $script:Results[-1].Status -in 'skipped', 'failed'
}

# Only at GitHub; the key itself stays on this machine
function Remove-GitHubKey($C) {
  Invoke-Step 'GitHub: remove ssh key' {
    $id = Get-GitHubKeyId $C
    $pub = "$(Get-KeyPath $C).pub"
    if (-not (Test-Path $pub)) {
      throw ("no public key: $pub, so it can't tell which key to remove. " +
        'Remove it at https://github.com/settings/keys')
    }
    -not $id
  } {
    $gh = Find-WindowsCommand 'gh'
    $id = Get-GitHubKeyId $C
    Invoke-GitHubKey { & $gh ssh-key delete $id --yes }
  }
}

# ssh only tries keys with its usual names, so git has to name any other. The
# path with C:/ works in Windows, MSYS2 and Cygwin.
function Get-SshCommand($C) {
  if (-not (Test-On $C.ssh_key.enabled) -or -not $C.ssh_key.path) { return }
  $path = $C.ssh_key.path.Replace('/', '\')
  $usual = 'rsa', 'ecdsa', 'ecdsa_sk', 'ed25519', 'ed25519_sk' |
    ForEach-Object { "$env:USERPROFILE\.ssh\id_$_" }
  if ($path -in $usual) { return }
  "ssh -i $(Format-ShellWord $path.Replace('\', '/'))"
}

function Copy-Repo($C) {
  if (-not $C.repo.url) { return }
  $url = $C.repo.url
  $path = $C.repo.path
  if ($script:GitHubKeyMissing -and $url -match '^(git@|ssh://)' -and
    -not (Test-Path "$path\.git")) {
    Write-Result skipped "repo: $path" (
      'It is cloned over SSH, which needs the key at GitHub first. Then run: ' +
      '.\windows-build-setup.ps1 repo setup')
    return
  }
  $ssh = if ($url -match '^(ssh://|[^/\\:]+@[^/\\:]+:)') { Get-SshCommand $C }
  Invoke-Step "repo: $path" {
    # .git is a file in a worktree
    (Test-Path "$path\.git" -PathType Leaf) -or (Test-Path "$path\.git\HEAD")
  } {
    if ((Test-Path $path) -and @(Get-ChildItem $path -Force).Count) {
      throw "$path has files in it, but isn't a git repository"
    }
    [void](New-Item -ItemType Directory -Force (Split-Path $path))
    # Cloned beside it and then renamed, so that half a clone never looks done
    $partial = "$path.hako-partial"
    if (Test-Path $partial) {
      Remove-Item -LiteralPath $partial -Recurse -Force
    }
    # fileMode: the environments disagree about the executable bit, and git
    # would report that as changes
    $root = $null
    foreach ($name in Get-EnabledEnvs $C) {
      $try = $C.posix_env[$name].root
      if ((Test-Path "$try\usr\bin\git.exe") -or
        (Test-Path "$try\bin\git.exe")) { $root = $try; break }
    }
    if ($root) {
      $env:HAKO_REPO_URL = $url
      $env:HAKO_REPO_PATH = $partial
      $env:HAKO_REPO_SSH = $ssh
      Invoke-Posix $root @'
set -e
git clone -c core.fileMode=false \
  ${HAKO_REPO_SSH:+-c "core.sshCommand=$HAKO_REPO_SSH"} \
  "$HAKO_REPO_URL" "$(cygpath -u "$HAKO_REPO_PATH")"
'@
    } else {
      $git = Find-Git $C
      if (-not $git) { throw 'no git found' }
      $words = @('clone', '-c', 'core.fileMode=false')
      if ($ssh) { $words += '-c', (Format-Argument "core.sshCommand=$ssh") }
      $words += (Format-Argument $url), (Format-Argument $partial)
      Invoke-Interactive $git ($words -join ' ')
    }
    if (Test-Path $path) { [IO.Directory]::Delete($path, $false) }
    Move-Item -LiteralPath $partial $path
  }
}



# --- Continuing after a restart ---------------------------------------------

function Get-TaskName([string]$Account) { "hako-windows-build-setup-$Account" }

# The task runs elevated, so only administrators may write what it runs. Any
# user can make directories in ProgramData, so one that is there already may be
# somebody else's. The parent counts too: its owner could swap the directory.
function Initialize-StateDir {
  $me = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
  foreach ($dir in (Split-Path $StateDir), $StateDir) {
    [void](New-Item -ItemType Directory -Force $dir)
    $item = Get-Item -LiteralPath $dir -Force
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint -or
      (Get-OwnerSid $dir) -notin $AdminsSid, 'S-1-5-18', $me) {
      throw ("$dir wasn't made by an administrator. Look at what is in it, " +
        'remove it, then run this again.')
    }
    Invoke-Checked { icacls.exe $dir /setowner "*$AdminsSid" /Q }
    Set-AdminsOnly $dir
  }
}

function Save-State($C) {
  Initialize-StateDir
  $copy = Join-Path $StateDir 'windows-build-setup.ps1'
  if ($PSCommandPath -ne $copy) {
    Copy-Item -LiteralPath $PSCommandPath $copy -Force
  }
  Write-UnixFile (Join-Path $StateDir 'config.json') (Get-ConfigJson $C)
  Invoke-Checked { icacls.exe "$StateDir\*" /setowner "*$AdminsSid" /T /Q }
  Invoke-Checked { icacls.exe "$StateDir\*" /reset /T /Q }
}

# What to run as the new account. gh has to be there and signed in before the
# script can add the key to GitHub, or it skips that.
function Get-NextCommands($C) {
  "cd $StateDir"
  'Set-ExecutionPolicy Bypass -Scope Process'
  if (Test-On $C.github.add_ssh_key) {
    '.\windows-build-setup.ps1 packages setup'
    'gh auth login --hostname github.com --git-protocol ssh ' +
      '--scopes admin:public_key --skip-ssh-key'
  }
  '.\windows-build-setup.ps1'
}

# For "accounts setup": leaves the script where only administrators can change
# it, for the new account to run
function Save-HandOver($C) {
  $others = @($C.accounts | Where-Object { $_ -ne $env:USERNAME })
  if (-not $others.Count -or (Get-FailedCount)) { return }
  $copy = Join-Path $StateDir 'windows-build-setup.ps1'
  $json = Join-Path $StateDir 'config.json'
  Invoke-Step "script and configuration in $StateDir" {
    if (-not (Test-Path $copy) -or -not (Test-Path $json)) { return $false }
    (Test-AdminsOnly $StateDir) -and
      (Test-AdminsOnly (Split-Path $StateDir)) -and
      [IO.File]::ReadAllText($copy) -ceq
      [IO.File]::ReadAllText($PSCommandPath) -and
      [IO.File]::ReadAllText($json) -ceq
      (Get-ConfigJson $script:HandOver).Replace("`r`n", "`n")
  } { Save-State $script:HandOver }
  if ($DryRun -or (Get-FailedCount)) { return }
  Write-Section 'Next'
  Write-Host "  Sign out, and sign in as $($others -join ', '). Then open"
  Write-Host '  PowerShell as Administrator and run:'
  Write-Host ''
  foreach ($line in Get-NextCommands $C) { Write-Color "    $line" 'Cyan' }
  Write-Host ''
  Write-Host '  An account without a password can only sign in at the machine'
  Write-Host '  itself. For Remote Desktop, give it one before you sign out:'
  Write-Host ''
  foreach ($name in $others) {
    Write-Color ("    Set-LocalUser $name -Password " +
      '(Read-Host -AsSecureString)') 'Cyan'
  }
}

function Get-ConfigJson($C) { ConvertTo-Json $C -Depth 10 }

# Not JSON: Windows PowerShell and PowerShell 7 write it differently
function Get-Canonical($Value) {
  if ($Value -is [Collections.IDictionary]) {
    $parts = foreach ($k in $Value.Keys) { "${k}=$(Get-Canonical $Value[$k])" }
    return "{$($parts -join "`n")}"
  }
  if ($Value -is [array]) {
    $parts = foreach ($v in $Value) { Get-Canonical $v }
    return "[$($parts -join "`n")]"
  }
  "$Value"
}

function Get-ConfigHash($C) {
  $sha = [Security.Cryptography.SHA256]::Create()
  $text = Get-Canonical $C
  $bytes = $sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($text))
  [BitConverter]::ToString($bytes).Replace('-', '')
}

function Test-AccountDone($C, [string]$Account) {
  $file = Join-Path $StateDir "done-$Account"
  (Test-Path $file) -and
    [IO.File]::ReadAllText($file) -eq (Get-ConfigHash $C)
}

function Register-Resume($C, [string]$Account) {
  $name = Get-TaskName $Account
  Invoke-Step "continue when $Account signs in" {
    [bool](Get-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue)
  } {
    $arguments = '-NoProfile -ExecutionPolicy Bypass -File "{0}" ' +
      '-Config "{1}" -Resume'
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument (
      $arguments -f (Join-Path $StateDir 'windows-build-setup.ps1'),
      (Join-Path $StateDir 'config.json'))
    $user = "$env:COMPUTERNAME\$Account"
    $principal = New-ScheduledTaskPrincipal -UserId $user `
      -LogonType Interactive -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries `
      -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero)
    Register-ScheduledTask -TaskName $name -Action $action `
      -Trigger (New-ScheduledTaskTrigger -AtLogOn -User $user) `
      -Principal $principal -Settings $settings
  }
}

# A feature that waits for a restart can look finished, so remember it
function Get-BootTime {
  (Get-CimInstance Win32_OperatingSystem).LastBootUpTime.ToString('s')
}

function Test-RestartPending {
  $file = Join-Path $StateDir 'restart-needed'
  (Test-Path $file) -and [IO.File]::ReadAllText($file) -eq (Get-BootTime)
}

# --- Main -------------------------------------------------------------------

$Commands = [ordered]@{
  all = 'setup', 'list'
  virtualization = 'setup', 'list', 'enable', 'disable'
  accounts = 'setup', 'list'
  packages = 'setup', 'list'
  posix_env = 'setup', 'list'
  sshd = 'setup', 'list', 'enable', 'disable'
  git = 'setup', 'list', 'ssh_key'
  repo = 'setup', 'list'
}

function Assert-Command([string]$What, [string]$Do, [string]$Which) {
  if ($Do -notin $Commands[$What]) {
    throw "$What has no '$Do'. It has: $($Commands[$What] -join ', ')"
  }
  $choices = if ($What -eq 'virtualization' -and $Do -in 'enable', 'disable') {
    'hyperv', 'wsl2', 'virtualbox'
  } elseif ($Do -eq 'ssh_key') { 'add', 'remove' }
  if ($choices -and $Which -notin $choices) {
    throw "$What $Do needs one of: $($choices -join ', ')"
  }
  if (-not $choices -and $Which) { throw "$What $Do takes nothing after it" }
}

function Install-Packages($C) {
  Write-Section 'Packages'
  Install-Choco
  foreach ($name in $C.packages.choco) { Install-ChocoPackage $name }
}

# The directories of MSYS2 that Cygwin gets its programs from. They may be
# written as C:\..., C:/... or /cygdrive/c/...
function Get-Msys2Dirs($C) {
  $root = $C.posix_env.msys2.root.Replace('/', '\').TrimEnd('\')
  foreach ($dir in $C.posix_env.cygwin.extra_path) {
    $path = ($dir -replace '^/cygdrive/([A-Za-z])(?=/|$)', '$1:').Replace(
      '/', '\').TrimEnd('\')
    if ("$path\".StartsWith("$root\", 'OrdinalIgnoreCase')) { $dir }
  }
}

function Test-Msys2Needed($C) {
  $e = $C.posix_env
  if (-not (Test-On $e.cygwin.enabled) -or (Test-On $e.msys2.enabled)) {
    return
  }
  $dirs = @(Get-Msys2Dirs $C)
  if (-not $dirs.Count) { return }
  Write-Result warning 'cygwin: uses programs of MSYS2, which is turned off' (
    "In posix_env.cygwin.extra_path: $($dirs -join ', ')`n" +
    '    This script then neither installs nor updates them. Turn on ' +
    "posix_env.msys2,`n    or take out those directories.")
}

function Install-PosixEnvs($C) {
  Write-Section 'MSYS2 and Cygwin'
  $e = $C.posix_env
  if (Test-On $e.git_bash.enabled) { Install-ChocoPackage 'git' }
  if (Test-On $e.msys2.enabled) { Install-Msys2 $e.msys2 }
  if (Test-On $e.cygwin.enabled) { Install-Cygwin $e.cygwin }
  Test-Msys2Needed $C
  foreach ($name in Get-EnabledEnvs $C) { Set-PosixPath $name $e[$name] }
}

function Set-Shares($C) {
  Write-Section "Shared directories of $env:USERNAME"
  foreach ($name in Get-EnabledEnvs $C) { Set-Share $name $C.posix_env[$name] }
}

function Set-Git($C) {
  Write-Section "SSH key and git of $env:USERNAME"
  if (Test-On $C.ssh_key.enabled) { New-SshKey $C }
  Set-GitConfig $C
  if (Test-On $C.github.add_ssh_key) { Add-GitHubKey $C }
}

function Install-Machine($C) {
  Install-Packages $C
  Write-Section 'Virtualization'
  Install-Virtualization $C.virtualization
  if ($C.accounts.Count) { Write-Section 'Accounts' }
  foreach ($name in $C.accounts) { Install-Account $name }
  Write-Section 'OpenSSH'
  Install-OpenSsh 'Client' 'ssh-keygen.exe'
  if (Test-On $C.sshd.enabled) { Install-Sshd $C }
  Install-PosixEnvs $C
}

# $C with the variables filled in for this account
function Install-ForAccount($C) {
  Set-Shares $C
  Set-Git $C
  Write-Section 'Repository'
  Copy-Repo $C
}

function Get-Accounts($C) {
  if ($C.accounts.Count) { $C.accounts } else { $env:USERNAME }
}

# One section, for the machine and the account that runs the script
function Invoke-Section($C, [string]$What, [string]$Do, [string]$Which) {
  $mine = Expand-Value $C
  switch ($What) {
    'virtualization' {
      if ($Do -eq 'list') { Show-Virtualization $C.virtualization }
      elseif ($Do -eq 'setup') { Install-Virtualization $C.virtualization }
      else {
        $on = $Do -eq 'enable'
        if ($on) {
          $only = @{ hyperv = $false; wsl2 = $false; virtualbox = $false }
          $only[$Which] = $true
          Install-Virtualization $only
        } else { Disable-Virtualization $Which }
        if ((Test-On $C.virtualization[$Which]) -ne $on) {
          Write-Host ("Note: virtualization.$Which is $(-not $on) in the " +
            'configuration. Change it there too, or "all setup" and ' +
            '"virtualization setup" go by that.') -ForegroundColor Yellow
        }
      }
    }
    'accounts' {
      if (-not $C.accounts.Count) {
        Write-Host 'The configuration has no accounts to create.'
      }
      foreach ($name in $C.accounts) { Install-Account $name }
      if ($Do -eq 'setup') { Save-HandOver $C }
    }
    'packages' { Install-Packages $C }
    'posix_env' {
      if (-not (Get-Choco)) { Install-Choco }
      Install-PosixEnvs $C
      if (@(Get-Accounts $C) -contains $env:USERNAME) { Set-Shares $C }
      else {
        Write-Result skipped 'shared directories' (
          "$env:USERNAME isn't in accounts. Run this as: " +
          ($C.accounts -join ', '))
      }
    }
    'sshd' {
      if ($Do -eq 'disable') { Disable-Sshd }
      elseif ($Do -ne 'enable' -and -not (Test-On $C.sshd.enabled)) {
        $svc = Get-Service sshd -ErrorAction SilentlyContinue
        $state = if ($svc -and $svc.Status -eq 'Running') { 'enabled' }
        else { 'disabled' }
        Write-Result $state 'sshd' (
          'sshd.enabled is off in the configuration. To turn it on anyway: ' +
          '.\windows-build-setup.ps1 sshd enable')
      } else { Install-Sshd $C }
    }
    'git' {
      if ($Do -ne 'ssh_key') { Set-Git $mine }
      elseif ($Which -eq 'add') { Add-GitHubKey $mine }
      else { Remove-GitHubKey $mine }
    }
    'repo' { Copy-Repo $mine }
  }
}

function Get-FailedCount {
  @($script:Results | Where-Object { $_.Status -eq 'failed' }).Count
}

function Write-Summary {
  Write-Section 'Summary'
  # Each status once, in this order, leaving out those that didn't happen
  foreach ($status in 'ok', 'enabled', 'disabled', 'changed', 'would',
    'missing', 'skipped', 'warning', 'failed') {
    $count = @($script:Results | Where-Object { $_.Status -eq $status }).Count
    if ($count) {
      $mark, $color, $after = (Get-Marks)[$status]
      $label = if ($after) { $after.Trim(' ()') } else { 'already set up' }
      Write-Color "  $mark " $color -NoNewline
      Write-Host "$count $label"
    }
  }
  $todo = @($script:Results |
      Where-Object { $_.Status -in 'skipped', 'warning', 'failed' })
  if ($todo.Count) {
    Write-Section 'To do'
    foreach ($r in $todo) { Write-Again $r }
  }
  if ($DryRun -and -not $script:ListOnly) {
    Write-Host "`nDry run: nothing was changed."
  }
}

# Repeats a result without counting it again
function Write-Again($Result) {
  Write-Mark $Result.Status $Result.Name
  if ($Result.Note) { Write-Host "    $($Result.Note)" }
}

function Save-RestartNeeded {
  Initialize-StateDir
  Write-UnixFile (Join-Path $StateDir 'restart-needed') (Get-BootTime)
}

function Invoke-Main {
  $what = if ($Section -eq 'package_system') { 'packages' } else { $Section }
  Assert-Command $what $Action $Item
  if ($Action -eq 'list') { $script:DryRun = $true; $script:ListOnly = $true }

  # config.json is beside the copy that the scheduled task runs
  foreach ($file in 'windows-build-setup.yaml', 'config.json') {
    $beside = Join-Path $PSScriptRoot $file
    if (-not $Config -and (Test-Path $beside)) { $Config = $beside }
  }
  $c = Read-Config $Config
  $from = if ($Config) { $Config } else { 'built-in defaults' }
  Write-Host "Configuration: $from"

  $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
  $admin = ([Security.Principal.WindowsPrincipal]$identity).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
  if (-not $admin -and -not $DryRun -and $what -notin 'git', 'repo') {
    throw 'Run this in PowerShell as Administrator (or use -DryRun).'
  }
  # Set when started from a POSIX shell; it would move their home directories
  Remove-Item Env:HOME -ErrorAction SilentlyContinue

  if ($what -ne 'all') {
    if ($what -notin 'packages', 'posix_env' -and
      -not ($what -eq 'git' -and $Action -ne 'ssh_key')) {
      Write-Section $what
    }
    Invoke-Section $c $what $Action $Item
    Write-Summary
    if ($script:RebootNeeded) {
      Save-RestartNeeded
      Write-Host 'Restart Windows for this to take effect.' `
        -ForegroundColor Yellow
    }
    return
  }

  Install-Machine $c

  $me = $env:USERNAME
  $accounts = @(Get-Accounts $c)
  $restart = $script:RebootNeeded -or (Test-RestartPending)

  if ($accounts -contains $me -and -not $restart) {
    Install-ForAccount (Expand-Value $c)
    if (-not $DryRun -and -not (Get-FailedCount)) {
      Save-State $c
      Write-UnixFile (Join-Path $StateDir "done-$me") (Get-ConfigHash $c)
      $task = Get-TaskName $me
      if (Get-ScheduledTask -TaskName $task -ErrorAction SilentlyContinue) {
        Unregister-ScheduledTask -TaskName $task -Confirm:$false
      }
    }
  }

  $later = @($accounts | Where-Object {
      ($_ -ne $me -or $restart) -and -not (Test-AccountDone $c $_) })
  if ($later.Count) {
    Write-Section 'Later'
    if (-not $DryRun) { Save-State $c }
    foreach ($name in $later) { Register-Resume $c $name }
  }

  Write-Summary
  if ($DryRun) { return }
  $next = if ($later.Count) {
    "Then sign in as $($later -join ', ') to continue."
  }
  if ($restart) {
    Save-RestartNeeded
    # A continued run never restarts by itself, so it can't go round in circles
    if ($NoRestart -or $Resume -or (Get-FailedCount)) {
      Write-Host "Restart Windows to finish. $next" -ForegroundColor Yellow
    } else {
      shutdown.exe /r /t $c.restart.delay /c `
        "Restarting to finish the hako build setup. $next"
      Write-Host "Windows restarts in $($c.restart.delay) seconds. $next"
      Write-Host 'To stop that: shutdown.exe /a'
    }
  } elseif ($later.Count) {
    Write-Host "Sign in as $($later -join ', ') to continue."
  }
}

# Dot-sourcing the script only defines the functions, for the tests
if ($MyInvocation.InvocationName -ne '.') {
  $code = 0
  try {
    Invoke-Main
    if (Get-FailedCount) { $code = 1 }
  } catch {
    Write-Host "Error: $($_.Exception.Message)" -ForegroundColor Red
    $code = 1
  }
  if ($Resume) { [void](Read-Host "`nPress Enter to close this window") }
  exit $code
}
