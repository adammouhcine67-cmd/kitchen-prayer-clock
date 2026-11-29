# Reliable key combos — run this in EACH account (Adam's and Dad's), normal PowerShell.
# Replaces Windows' shortcut hotkeys (which keep "forgetting" the keys) with a tiny listener
# that starts at sign-in and runs the PC Helper scripts:
#   Ctrl+Alt+Shift+F6  Adam: switch to Dad      | Dad: start Mortal Shell
#   Ctrl+Alt+Shift+F7  sleep the PC (both)
#   Ctrl+Alt+Shift+F8  Adam: Chrome on 2nd monitor
#   Ctrl+Alt+Shift+F9  Adam: Get PC ready        | Dad: switch to Adam
#   Ctrl+Alt+Shift+F10 Adam: Call of Duty
# Phone app extras (both accounts, run instantly):
#   P play/pause   N next   B previous   U volume up   J volume down   M mute
#   Q close the app in front (the game)
#   Y YouTube   O Spotify   K Discord
#   1 sleep in 15 min   3 sleep in 30 min   6 sleep in 60 min   0 cancel the sleep timer
#   V then 3 digits = set the exact volume (V 0 4 5 = 45%)

$dir = Join-Path $env:LOCALAPPDATA 'PCHelper'
New-Item -ItemType Directory -Force -Path $dir | Out-Null
Write-Host ""
Write-Host "=== Reliable keys setup ($env:USERNAME) ===" -ForegroundColor Cyan

# 1. the listener
@'
$dir = Join-Path $env:LOCALAPPDATA 'PCHelper'
$log = Join-Path $dir 'key-listener.log'
function Log($t) { Add-Content -Path $log -Value ("{0:HH:mm:ss} {1}" -f (Get-Date), $t) }
Set-Content -Path $log -Value "listener started for $env:USERNAME"
trap { Log "ERROR: $($_.Exception.Message)"; continue }
Add-Type -Namespace PCH -Name Keys -MemberDefinition @"
[DllImport("user32.dll", SetLastError=true)] public static extern bool RegisterHotKey(System.IntPtr h, int id, uint mods, uint vk);
[DllImport("user32.dll")] public static extern bool PeekMessage(out MSG m, System.IntPtr h, uint min, uint max, uint remove);
[DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, System.UIntPtr extra);
[DllImport("user32.dll")] public static extern System.IntPtr GetForegroundWindow();
[DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(System.IntPtr h, out uint pid);
public struct MSG { public System.IntPtr hwnd; public uint message; public System.IntPtr wParam; public System.IntPtr lParam; public uint time; public int x; public int y; }
"@
# key -> first script that exists in this account
$map = @{
  0x75 = @('launch-mortal-shell.ps1', 'switch-to-dad.ps1')   # F6
  0x76 = @('sleep-pc.ps1')                                    # F7
  0x77 = @('open-chrome.ps1')                                 # F8
  0x78 = @('get-ready.ps1', 'switch-to-adam.ps1')             # F9
  0x79 = @('launch-cod.ps1')                                  # F10
}
$mods = 0x1 -bor 0x2 -bor 0x4 -bor 0x4000                      # Alt + Ctrl + Shift, no auto-repeat

# ---- phone app extras: these run straight away (no double-press wait) ----
function Tap([byte]$vk, [int]$times) {
  Start-Sleep -Milliseconds 120                               # let Ctrl+Alt+Shift come up first
  for ($i = 0; $i -lt $times; $i++) {
    [PCH.Keys]::keybd_event($vk, 0, 0, [UIntPtr]::Zero); [PCH.Keys]::keybd_event($vk, 0, 2, [UIntPtr]::Zero)
  }
}
function OpenLink($proto, $web) {
  if ($proto -and (Test-Path ("Registry::HKEY_CLASSES_ROOT\" + $proto))) { Start-Process ($proto + ':') } else { Start-Process $web }
}
function CloseFront {
  $h = [PCH.Keys]::GetForegroundWindow(); $procId = 0
  [void][PCH.Keys]::GetWindowThreadProcessId($h, [ref]$procId)
  $p = Get-Process -Id $procId -ErrorAction SilentlyContinue
  $keep = 'explorer', 'powershell', 'pwsh', 'ShellExperienceHost', 'StartMenuExperienceHost', 'SearchHost', 'LockApp', 'Taskmgr'
  if (-not $p -or $keep -contains $p.ProcessName) { Log "close: nothing to close ($($p.ProcessName))"; return }
  Log "close: $($p.ProcessName)"; Stop-Process -Id $procId -Force
}
# exact volume: the phone sends V then three digits, e.g. V 0 4 5 = 45%
Add-Type -TypeDefinition @"
using System; using System.Runtime.InteropServices;
namespace PCHAudio {
[Guid("5CDF2C82-841E-4546-9722-0CF74078229A"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IAudioEndpointVolume {
  int f(); int g(); int h(); int i();
  int SetMasterVolumeLevelScalar(float level, Guid ctx);
  int j();
  int GetMasterVolumeLevelScalar(out float level);
  int k(); int l(); int m(); int n();
  int SetMute([MarshalAs(UnmanagedType.Bool)] bool mute, Guid ctx);
}
[Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IMMDevice { int Activate(ref Guid id, int ctx, IntPtr p, [MarshalAs(UnmanagedType.IUnknown)] out object o); }
[Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IMMDeviceEnumerator { int f(); int GetDefaultAudioEndpoint(int flow, int role, out IMMDevice dev); }
[ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] class MMDeviceEnumerator { }
public static class Vol {
  public static void Set(int percent) {
    var en = (IMMDeviceEnumerator)(new MMDeviceEnumerator());
    IMMDevice dev; Marshal.ThrowExceptionForHR(en.GetDefaultAudioEndpoint(0, 1, out dev));
    Guid iid = typeof(IAudioEndpointVolume).GUID; object o;
    Marshal.ThrowExceptionForHR(dev.Activate(ref iid, 23, IntPtr.Zero, out o));
    var v = (IAudioEndpointVolume)o;
    v.SetMute(false, Guid.Empty);
    v.SetMasterVolumeLevelScalar(Math.Max(0, Math.Min(100, percent)) / 100f, Guid.Empty);
  }
}
}
"@
$volMode = $false; $volDigits = ''; $volAt = [DateTime]::MinValue

$timerFile = Join-Path $dir 'sleep-timer.pid'
function CancelTimer {
  if (Test-Path $timerFile) {
    $old = Get-Content $timerFile -ErrorAction SilentlyContinue
    if ($old) { Stop-Process -Id ([int]$old) -Force -ErrorAction SilentlyContinue }
    Remove-Item $timerFile -Force -ErrorAction SilentlyContinue
  }
}
function StartTimer([int]$min) {
  CancelTimer
  $sleepScript = Join-Path $dir 'sleep-pc.ps1'
  $cmd = "Start-Sleep -Seconds $($min * 60); Remove-Item '$timerFile' -ErrorAction SilentlyContinue; & '$sleepScript'"
  $p = Start-Process powershell.exe -WindowStyle Hidden -PassThru -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -Command `"$cmd`""
  Set-Content -Path $timerFile -Value $p.Id
  Log "sleep timer: $min min"
}
$instant = @{
  0x50 = { Tap 0xB3 1 }                 # P  play / pause
  0x4E = { Tap 0xB0 1 }                 # N  next track
  0x42 = { Tap 0xB1 1 }                 # B  previous track
  0x55 = { Tap 0xAF 5 }                 # U  volume up (+10)
  0x4A = { Tap 0xAE 5 }                 # J  volume down (-10)
  0x4D = { Tap 0xAD 1 }                 # M  mute
  0x51 = { CloseFront }                 # Q  close the app in front
  0x59 = { OpenLink $null 'https://www.youtube.com' }                    # Y
  0x4F = { OpenLink $null 'https://open.spotify.com' }                   # O  (always in the browser)
  0x4B = { OpenLink 'discord' 'https://discord.com/app' }                # K
  0x31 = { StartTimer 15 }              # 1
  0x33 = { StartTimer 30 }              # 3
  0x36 = { StartTimer 60 }              # 6
  0x30 = { CancelTimer; Log "sleep timer cancelled" }   # 0
}

# V (start exact volume) and every digit, so all three volume digits reach the listener
$volKeys = @(0x56) + (0x30..0x39 | Where-Object { -not $instant.ContainsKey($_) })
foreach ($vk in @($map.Keys) + @($instant.Keys) + $volKeys) {
  $ok = [PCH.Keys]::RegisterHotKey([IntPtr]::Zero, [int]$vk, [uint32]$mods, [uint32]$vk)
  Log ("register 0x{0:X2}: {1} (error {2})" -f $vk, $ok, [Runtime.InteropServices.Marshal]::GetLastWin32Error())
}
# DOUBLE press (twice within 1.5 s) = "switch account only" (room page Adam / Dad modes):
#   F6 x2 -> switch to Dad (only from Adam's account)    F9 x2 -> switch to Adam (only from Dad's account)
$double = @{ 0x75 = @('switch-to-dad.ps1'); 0x78 = @('switch-to-adam.ps1') }
function RunFirst($names, $label) {
  foreach ($name in $names) {
    $f = Join-Path $dir $name
    if (Test-Path $f) {
      Start-Process powershell.exe -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$f`""
      Log "$label -> $name"; return
    }
  }
  Log "$label -> nothing to do in this account"
}
$m = New-Object 'PCH.Keys+MSG'
$pendVk = 0; $pendAt = [DateTime]::MinValue
Log "waiting for keys"
while ($true) {
  while ([PCH.Keys]::PeekMessage([ref]$m, [IntPtr]::Zero, 0, 0, 1)) {   # PM_REMOVE
    if ($m.message -eq 0x0312) {                                          # WM_HOTKEY
      $vk = [int]$m.wParam; $now = Get-Date
      # exact volume: V then three digits (digits then don't start the sleep timer)
      if ($vk -eq 0x56) { $volMode = $true; $volDigits = ''; $volAt = $now; continue }
      if ($volMode -and ($now - $volAt).TotalSeconds -gt 8) { $volMode = $false }
      if ($volMode -and $vk -ge 0x30 -and $vk -le 0x39) {
        $volDigits += [string]($vk - 0x30); $volAt = $now
        if ($volDigits.Length -eq 3) {
          $volMode = $false
          try { [PCHAudio.Vol]::Set([int]$volDigits); Log "volume $([int]$volDigits)%" } catch { Log "ERROR volume: $($_.Exception.Message)" }
        }
        continue
      }
      if ($instant.ContainsKey($vk)) {
        Log ("key 0x{0:X2}" -f $vk)
        try { & $instant[$vk] } catch { Log "ERROR: $($_.Exception.Message)" }
        continue
      }
      if ($pendVk -eq $vk -and ($now - $pendAt).TotalMilliseconds -lt 1500) {
        $pendVk = 0
        RunFirst $double[$vk] ("F{0} double" -f ($vk - 0x6F))
      } else {
        if ($pendVk) { RunFirst $map[$pendVk] ("F{0}" -f ($pendVk - 0x6F)) }   # a different key: flush the waiting one
        $pendVk = $vk; $pendAt = $now
      }
    }
  }
  # single press: run it once no second press came within 1.5 s
  if ($pendVk -and ((Get-Date) - $pendAt).TotalMilliseconds -ge 1500) {
    $v = $pendVk; $pendVk = 0
    RunFirst $map[$v] ("F{0}" -f ($v - 0x6F))
  }
  Start-Sleep -Milliseconds 50
}
'@ | Set-Content -Encoding UTF8 (Join-Path $dir 'key-listener.ps1')
Write-Host "[ok] Key listener written" -ForegroundColor Green

# 2. remove the old Windows shortcut hotkeys (they would block the listener)
$old = Join-Path ([Environment]::GetFolderPath('Programs')) 'PC Helper'
if (Test-Path $old) {
    Remove-Item -Recurse -Force $old
    # restart Explorer so it lets go of the old keys (the taskbar blinks for a second)
    Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 3
    if (-not (Get-Process explorer -ErrorAction SilentlyContinue)) { Start-Process explorer.exe }
    Start-Sleep -Seconds 2
    Write-Host "[ok] Old shortcut keys removed" -ForegroundColor Green
}

# 3. start the listener at every sign-in (Startup folder, this account only)
$startup = [Environment]::GetFolderPath('Startup')
$lnk = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path $startup 'PC Helper keys.lnk'))
$lnk.TargetPath = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
$lnk.Arguments = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$(Join-Path $dir 'key-listener.ps1')`""
$lnk.WindowStyle = 7
$lnk.Save()
Write-Host "[ok] Starts automatically when this account signs in" -ForegroundColor Green

# 4. (re)start it now
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
  Where-Object { $_.CommandLine -like '*key-listener.ps1*' -and $_.ProcessId -ne $PID } |
  ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
Start-Process powershell.exe -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$(Join-Path $dir 'key-listener.ps1')`""
Write-Host "[ok] Listener running" -ForegroundColor Green

Write-Host ""
Write-Host "Done! Test: Ctrl+Alt+Shift+P should play/pause your music." -ForegroundColor Cyan
Write-Host ""
