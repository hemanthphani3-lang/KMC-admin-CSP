$ErrorActionPreference = "Stop"

# Scan for actual secret assignments, private keys, or Firebase SDK/API references
$patterns = @(
  "SUPABASE_SERVICE_ROLE_KEY\s*[:=]\s*['""]?[A-Za-z0-9._-]{20,}",
  "BEGIN RSA PRIVATE KEY",
  "BEGIN EC PRIVATE KEY",
  "firebase_core",
  "firebase_auth",
  "firebase_messaging",
  "cloud_firestore",
  "firebase_storage",
  "fcm\.googleapis\.com"
)

$targets = @("apps", "packages")
$hits = @()

foreach ($dir in $targets) {
  if (Test-Path $dir) {
    $files = Get-ChildItem -Path $dir -Recurse -File -Exclude "*.lock", "*.g.dart", "*.example" |
      Where-Object {
        $_.FullName -notmatch "\\node_modules\\" -and
        $_.FullName -notmatch "\\.dart_tool\\" -and
        $_.FullName -notmatch "\\dist\\" -and
        $_.FullName -notmatch "\\build\\"
      }
    foreach ($f in $files) {
      $matches = Select-String -Path $f.FullName -Pattern $patterns -CaseSensitive:$false -ErrorAction SilentlyContinue
      foreach ($m in $matches) {
        $hits += "$($f.FullName):$($m.LineNumber): $($m.Line.Trim())"
      }
    }
  }
}

if ($hits.Count -gt 0) {
  Write-Host "SECURITY SCAN FINDINGS:"
  $hits | ForEach-Object { Write-Host $_ }
  exit 1
} else {
  Write-Host "PASS: Zero service_role secret leaks, private keys, or Firebase SDK references found in apps/ or packages/."
}
