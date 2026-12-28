# Holds the talk key while a recording stands in for the microphone, and checks what was typed into a
# real text box. Needs a built gooya.exe, vendor/models and an interactive desktop.
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
Set-Location (Join-Path $PSScriptRoot '..')
Add-Type -AssemblyName System.Windows.Forms
Add-Type -Namespace Test -Name Win -MemberDefinition @'
[DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, System.UIntPtr extra);
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(System.IntPtr window);
'@
$env:GOOYA_MODELS = (Resolve-Path '../vendor/models').Path
$gooya = (Resolve-Path 'target/release/gooya.exe').Path
$script:failed = $false

function Wait-Pumping($seconds) {
    $until = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $until) { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 20 }
}

# Right Ctrl, an extended key. 2 lets it go.
function Set-TalkKey($up) { [Test.Win]::keybd_event(0xA3, 0x1D, (1 -bor $(if ($up) { 2 } else { 0 })), [UIntPtr]::Zero) }

function Say($text) { Write-Host "::notice::$text" }
function Fail($text) { Write-Host "::error::$text"; $script:failed = $true }

# Punctuation and capitals differ between the live and the final pass.
function Get-Plain($text) { (($text.ToLower() -replace '[^\p{L}\p{M}\p{N} \u200c]', '') -replace '\s+', ' ').Trim() }

function Test-Dictation($language, $recording, $expected) {
    New-Item -ItemType Directory -Force "$env:APPDATA\Gooya" | Out-Null
    Set-Content -Encoding ascii "$env:APPDATA\Gooya\settings.json" "{`"language`": `"$language`"}"
    $env:GOOYA_AUDIO = (Resolve-Path $recording).Path
    $form = New-Object Windows.Forms.Form -Property @{ Width = 800; Height = 300; TopMost = $true }
    $box = New-Object Windows.Forms.TextBox -Property @{ Multiline = $true; Dock = 'Fill' }
    $form.Controls.Add($box)
    $form.Show()
    $app = Start-Process $gooya -PassThru -RedirectStandardError "$env:TEMP\gooya.log" -RedirectStandardOutput "$env:TEMP\gooya.out"
    Wait-Pumping 3
    [Test.Win]::SetForegroundWindow($form.Handle) | Out-Null
    $form.Activate(); $box.Focus() | Out-Null
    Wait-Pumping 1
    Set-TalkKey $false
    Wait-Pumping (((Get-Item $recording).Length - 44) / 32000 + 2)
    $during = $box.Text
    Set-TalkKey $true
    Wait-Pumping 5
    $typed = $box.Text
    Say "[$language] typed while held: $during"
    Say "[$language] typed in total: $typed"
    Wait-Pumping 2
    if ($box.Text -ne $typed) { Fail "[$language] text kept arriving" }
    # The model writes numbers as words or digits.
    if ((Get-Plain $typed) -notmatch "^$expected$") { Fail "[$language] expected '$expected', got '$(Get-Plain $typed)'" }
    if ($app.HasExited) { Fail "[$language] gooya exited" } else { Stop-Process -Id $app.Id }
    Get-Content "$env:TEMP\gooya.log" -ErrorAction SilentlyContinue | ForEach-Object { Say "log: $_" }
    $form.Close()
}

$full = & $gooya --transcribe tests/en.wav en | Out-String
Say "[en] file: $($full.Trim())"
Test-Dictation 'en' 'tests/en.wav' 'the meeting is tomorrow at 10 please bring the quarterly report and do not forget your laptop'
$install = Start-Process $gooya -ArgumentList '--install', 'fa' -Wait -PassThru -RedirectStandardError "$env:TEMP\install.log" -RedirectStandardOutput "$env:TEMP\install.out"
Say "install fa: exit $($install.ExitCode) $(Get-Content "$env:TEMP\install.out", "$env:TEMP\install.log" -ErrorAction SilentlyContinue)"
Test-Dictation 'fa' 'tests/fa.wav' 'سلام فردا ساعت (ده|۱۰) می‌بینمت'
if ($script:failed) { exit 1 }
Say 'PASS'
