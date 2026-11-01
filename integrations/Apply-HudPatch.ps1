<#
.SYNOPSIS
  Applies the FakeFriends Online-count patch to ahigao's Hud.cs without git or patch.

.DESCRIPTION
  Makes the same three edits as Hud.ff.patch (a FakeFriends plugin reference, an
  OnFakeFriendsPresenceChanged handler, and the resident count added in
  CountActivePlayers) by exact text replacement. Needs only Windows PowerShell 5.1 or
  newer. Each edit must match exactly once or nothing is written. A copy of the
  original is saved next to the file as Hud.cs.bak. Running it twice is safe: a file
  that is already patched is left alone.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\Apply-HudPatch.ps1 -Path C:\server\oxide\plugins\Hud.cs
#>
param(
    [Parameter(Mandatory = $true)]
    [string]$Path
)

$ErrorActionPreference = 'Stop'

if (-not (Test-Path -LiteralPath $Path)) { throw "File not found: $Path" }

$bytes = [System.IO.File]::ReadAllBytes($Path)
$hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
$raw = [System.Text.Encoding]::UTF8.GetString($bytes)
if ($hasBom) { $raw = $raw.Substring(1) }
$crlf = $raw.Contains("`r`n")
$src = $raw.Replace("`r`n", "`n")

if ($src.Contains('OnFakeFriendsPresenceChanged')) {
    Write-Host "Already patched, nothing to do: $Path"
    exit 0
}

function Replace-Once {
    param([string]$Old, [string]$New, [string]$Label)
    $old = $Old.Replace("`r`n", "`n")
    $new = $New.Replace("`r`n", "`n")
    $first = $script:src.IndexOf($old, [System.StringComparison]::Ordinal)
    if ($first -lt 0) {
        throw "Hunk '$Label' not found. This Hud.cs differs from the one the patch was written against (3.5.3); redo the three edits by hand from Hud.ff.patch."
    }
    $second = $script:src.IndexOf($old, $first + 1, [System.StringComparison]::Ordinal)
    if ($second -ge 0) { throw "Hunk '$Label' matches more than once; apply by hand from Hud.ff.patch." }
    $script:src = $script:src.Substring(0, $first) + $new + $script:src.Substring($first + $old.Length)
}

# Hunk 1: plugin reference, after the ImageLibrary reference.
Replace-Once -Label 'plugin reference' -Old @'
    [PluginReference("ImageLibrary")]
    private Plugin _imageLibrary;

'@ -New @'
    [PluginReference("ImageLibrary")]
    private Plugin _imageLibrary;

    // FakeFriends (LowPopLabs) integration - see integrations/Hud.ff.patch in the
    // FakeFriends repo. Bot residents never join BasePlayer.activePlayerList, so the
    // Online count asks the plugin how many are up; offline residents are ordinary
    // sleepers and already count in the Sleep number.
    [PluginReference("FakeFriends")]
    private Plugin _fakeFriends;

'@

# Hunk 2: presence hook handler, after OnPlayerSleepEnded.
Replace-Once -Label 'presence hook' -Old @'
    [UsedImplicitly]
    [HookMethod(nameof(OnPlayerSleepEnded))]
    private void OnPlayerSleepEnded(BasePlayer player)
    {
        _hudHandler.HandlePlayersCountChanged();
    }

'@ -New @'
    [UsedImplicitly]
    [HookMethod(nameof(OnPlayerSleepEnded))]
    private void OnPlayerSleepEnded(BasePlayer player)
    {
        _hudHandler.HandlePlayersCountChanged();
    }

    // FakeFriends integration: a resident came online, logged off, died or respawned.
    [UsedImplicitly]
    [HookMethod(nameof(OnFakeFriendsPresenceChanged))]
    private void OnFakeFriendsPresenceChanged(int onlineCount)
    {
        _hudHandler?.HandlePlayersCountChanged();
    }

'@

# Hunk 3: add the resident count to CountActivePlayers.
Replace-Once -Label 'CountActivePlayers' -Old @'
        private int CountActivePlayers()
        {
            if (!_plugin._config.MainSetup.ActivePlayersAppearance.IsAdminsCount)
                return BasePlayer.activePlayerList.Count;

            int activeCount = 0;

            foreach (BasePlayer activePlayer in BasePlayer.activePlayerList)
            {
                if (!activePlayer.IsAdmin)
                    ++activeCount;
            }

            return activeCount;
        }
'@ -New @'
        private int CountActivePlayers()
        {
            // FakeFriends integration: residents that are "online" right now (0 when the
            // plugin is not loaded).
            int botCount = _plugin._fakeFriends?.Call("GetOnlineBotCount") as int? ?? 0;

            if (!_plugin._config.MainSetup.ActivePlayersAppearance.IsAdminsCount)
                return BasePlayer.activePlayerList.Count + botCount;

            int activeCount = 0;

            foreach (BasePlayer activePlayer in BasePlayer.activePlayerList)
            {
                if (!activePlayer.IsAdmin)
                    ++activeCount;
            }

            return activeCount + botCount;
        }
'@

$backup = "$Path.bak"
Copy-Item -LiteralPath $Path -Destination $backup -Force

$out = $src
if ($crlf) { $out = $out.Replace("`n", "`r`n") }
$enc = New-Object System.Text.UTF8Encoding($hasBom)
[System.IO.File]::WriteAllText($Path, $out, $enc)

Write-Host "Patched: $Path"
Write-Host "Original saved as: $backup"
Write-Host "Copy the patched Hud.cs into oxide\plugins; Oxide recompiles it on the spot."
