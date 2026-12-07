# =========================
# PowerShell Profile (One Dark + PSReadLine)
# =========================

Import-Module PSReadLine -ErrorAction SilentlyContinue

Set-PSReadLineOption -HistorySearchCursorMovesToEnd `
  -PredictionSource History `
  -PredictionViewStyle InlineView -ErrorAction SilentlyContinue

Set-PSReadLineKeyHandler -Chord Ctrl+LeftArrow -Function HistorySearchBackward -ErrorAction SilentlyContinue
Set-PSReadLineKeyHandler -Chord Ctrl+RightArrow -Function HistorySearchForward -ErrorAction SilentlyContinue

if (Get-Command oh-my-posh -ErrorAction SilentlyContinue) {
  $ompTheme = @(
    (Join-Path $HOME '.config\oh-my-posh\one-dark.omp.json'),
    (Join-Path $HOME 'Settings\one-dark.omp.json')
  ) | Where-Object { Test-Path $_ } | Select-Object -First 1

  if ($ompTheme) {
    oh-my-posh init pwsh --config $ompTheme | Invoke-Expression
  }
}
