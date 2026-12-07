# =========================
# PowerShell Profile (One Dark + PSReadLine)
# =========================

Import-Module PSReadLine -ErrorAction SilentlyContinue

Set-PSReadLineOption -HistorySearchCursorMovesToEnd `
  -PredictionSource History `
  -PredictionViewStyle InlineView -ErrorAction SilentlyContinue

Set-PSReadLineKeyHandler -Chord Ctrl+LeftArrow -Function HistorySearchBackward -ErrorAction SilentlyContinue
Set-PSReadLineKeyHandler -Chord Ctrl+RightArrow -Function HistorySearchForward -ErrorAction SilentlyContinue

$ompTheme = Join-Path $HOME '.config\oh-my-posh\one-dark.omp.json'
if ((Get-Command oh-my-posh -ErrorAction SilentlyContinue) -and (Test-Path $ompTheme)) {
  oh-my-posh init pwsh --config $ompTheme | Invoke-Expression
}
