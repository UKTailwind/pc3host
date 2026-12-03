# pc3env.ps1 - put this account's environment in order, or back.
#
#   powershell -ExecutionPolicy Bypass -File pc3env.ps1 -Add <folder>
#   powershell -ExecutionPolicy Bypass -File pc3env.ps1 -Remove <folder>
#
# install.cmd and uninstall.cmd call it; it is a file of its own because
# a PowerShell pipeline written inside a cmd script loses its pipes to
# cmd's parser, silently - the PATH was left untouched while everything
# else worked.
#
# Nothing here needs administrator rights: this account's own
# environment, and HKEY_CURRENT_USER for what a .bc file is.
param(
    [switch]$Add,
    [switch]$Remove,
    [Parameter(Mandatory = $true, Position = 0)][string]$Root
)

$ErrorActionPreference = 'Stop'
$bin = (Join-Path $Root 'bin')
$same = { param($a, $b) $a.TrimEnd('\') -ieq $b.TrimEnd('\') }
$handler = 'HKCU:\Software\Classes\PC3.Bytecode\shell\open\command'

# ---- PATH ---------------------------------------------------------------
# The registry's own value, read raw and written back with its own kind:
# an entry such as %USERPROFILE%\AppData\Local\Microsoft\WindowsApps -
# a new account's PATH is that - stays as written, and an expandable
# value stays expandable.  [Environment]::SetEnvironmentVariable, used
# until 0.11.0, expanded every such entry and wrote the lot back as a
# plain string.  Not setx either, which truncates a PATH longer than
# 1024 characters.
# Everything but pc3host's own entries is kept EXACTLY as found, empty
# entries included: plenty of accounts have a trailing semicolon, and an
# uninstall that quietly tidied it would have changed something it was
# not asked to change.
#
# Adding also takes off ANOTHER pc3host's bin.  A new version unpacked
# beside the old and installed from there put its bin at the end, and the
# old one, still ahead of it, went on being found: the old cc, the old
# bcrun.  A pc3host bin is known by what is in it - pc3d.exe, bcrun.exe
# and mmbc.exe together - or, if its folder has been deleted since, by
# being the folder this account's .bc handler runs bcrun.exe from.
$envKey = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment', $true)
$p = ''
$kind = [Microsoft.Win32.RegistryValueKind]::ExpandString
if ($envKey.GetValueNames() -contains 'Path') {
    $p = [string]$envKey.GetValue('Path', '',
        [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
    $kind = $envKey.GetValueKind('Path')
}
$handled = $null
try {
    $cmd = (Get-ItemProperty -Path $handler -ErrorAction Stop).'(default)'
    if ($cmd -match '^"([^"]+)\\bcrun\.exe"') { $handled = $Matches[1] }
} catch { }
$isPc3 = {
    param($e)
    if ([string]::IsNullOrWhiteSpace($e)) { return $false }
    $x = [Environment]::ExpandEnvironmentVariables($e)
    if ($handled -and (& $same $x $handled)) { return $true }
    try {
        return (Test-Path -LiteralPath (Join-Path $x 'pc3d.exe')) -and
               (Test-Path -LiteralPath (Join-Path $x 'bcrun.exe')) -and
               (Test-Path -LiteralPath (Join-Path $x 'mmbc.exe'))
    } catch { return $false }       # (an entry that is no path at all)
}
$kept = @()
$gone = @()
$entries = if ($p -eq '') { @() } else { @($p -split ';') }
foreach ($e in $entries) {
    if ((& $same $e $bin) -or (& $same ([Environment]::ExpandEnvironmentVariables($e)) $bin)) {
        continue                    # ours: put back at the end, or taken off
    }
    if ($Add -and (& $isPc3 $e)) { $gone += $e; continue }
    $kept += $e
}
if ($Add) { $kept += $bin }
$envKey.SetValue('Path', ($kept -join ';'), $kind)
$envKey.Close()
foreach ($g in $gone) { Write-Host "  PATH       $g taken off (another pc3host)" }
if ($Add) { Write-Host "  PATH       $bin" } else { Write-Host "  PATH       $bin removed" }

# The registry alone does not tell Explorer, and a command prompt opened
# from it would have the old PATH until the next logon: the broadcast
# that SetEnvironmentVariable made is made here.
Add-Type -Namespace Pc3Env -Name Win -MemberDefinition @'
[DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
public static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint Msg, UIntPtr wParam,
    string lParam, uint fuFlags, uint uTimeout, out UIntPtr lpdwResult);
'@
$r = [UIntPtr]::Zero
[void][Pc3Env.Win]::SendMessageTimeout([IntPtr]0xffff, 0x1A, [UIntPtr]::Zero, 'Environment',
    2, 5000, [ref]$r)               # HWND_BROADCAST, WM_SETTINGCHANGE, SMTO_ABORTIFHUNG

# ---- what a .bc file is --------------------------------------------------
# On the board and on Linux the object carries a #! line and runs by
# name.  Windows decides by extension, so .bc is registered here: then
# .\prog.bc runs it in a command prompt, ./prog.bc in PowerShell, and a
# double click in Explorer opens it.
#
# NOT PATHEXT.  Adding .BC there looks like the answer and is not: cmd
# uses PATHEXT to FIND a candidate and then CreateProcess it, which
# fails for anything that is not an executable image, and PowerShell
# will not run a bare name from the current directory at all.  Tried,
# measured, removed - the environment is the user's, and a setting that
# buys nothing does not belong in it.
if ($Add) {
    New-Item -Path 'HKCU:\Software\Classes\.bc' -Force | Out-Null
    Set-ItemProperty -Path 'HKCU:\Software\Classes\.bc' -Name '(default)' -Value 'PC3.Bytecode'
    New-Item -Path 'HKCU:\Software\Classes\PC3.Bytecode\shell\open\command' -Force | Out-Null
    Set-ItemProperty -Path 'HKCU:\Software\Classes\PC3.Bytecode' -Name '(default)' `
        -Value 'Pico Computer 3 program'
    Set-ItemProperty -Path 'HKCU:\Software\Classes\PC3.Bytecode\shell\open\command' -Name '(default)' `
        -Value ('"' + (Join-Path $bin 'bcrun.exe') + '" "%1" %*')
    Write-Host '  .bc        runs through bcrun'
} else {
    Remove-Item -Path 'HKCU:\Software\Classes\.bc' -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -Path 'HKCU:\Software\Classes\PC3.Bytecode' -Recurse -Force -ErrorAction SilentlyContinue
    Write-Host '  .bc        forgotten'
}

# ---- PATHEXT, only to undo it -------------------------------------------
# An early build of this script added .BC before the paragraph above was
# established.  Removing takes it out again; adding never puts it in.
if ($Remove) {
    $e = [Environment]::GetEnvironmentVariable('PATHEXT', 'User')
    if (-not [string]::IsNullOrEmpty($e)) {
        $ext = @($e -split ';' | Where-Object { $_ -ne '' -and $_.ToUpper() -ne '.BC' })
        $machine = @($env:PATHEXT -split ';' | Where-Object { $_ -ne '' })
        if (($ext -join ';') -ieq ($machine -join ';')) {
            # nothing of the account's own left in it
            [Environment]::SetEnvironmentVariable('PATHEXT', $null, 'User')
        } else {
            [Environment]::SetEnvironmentVariable('PATHEXT', ($ext -join ';'), 'User')
        }
        Write-Host '  PATHEXT    left as the machine has it'
    }
}
