param(
  [Parameter(Mandatory=$true)][string]$KeyPath,
  [Parameter(Mandatory=$true)][string]$OutputFile
)
$ErrorActionPreference = 'Stop'
if (Test-Path -LiteralPath $OutputFile) { throw 'Refusing to overwrite backup' }
Add-Type -AssemblyName System.Security
$start = [System.Diagnostics.ProcessStartInfo]::new()
$start.FileName = 'ssh.exe'
$start.UseShellExecute = $false
$start.RedirectStandardOutput = $true
$start.RedirectStandardError = $true
$start.Arguments = '-o BatchMode=yes -o ConnectTimeout=8 -o IdentitiesOnly=yes -i "' + $KeyPath + '" ubuntu@92.5.160.129 "sudo -n tar -czf - -C /home/ubuntu/wababase/backups/knowledge-controls-production-20261220 live.dump schema.clone.sql roles.clone.sql catalogue.clone.sql backup-complete.json"'
$process = [System.Diagnostics.Process]::Start($start)
$buffer = [System.IO.MemoryStream]::new()
$process.StandardOutput.BaseStream.CopyTo($buffer)
$errorText = $process.StandardError.ReadToEnd()
$process.WaitForExit()
if ($process.ExitCode -ne 0) { throw ('Backup transfer failed: ' + $errorText) }
$plain = $buffer.ToArray()
if ($plain.Length -lt 1000) { throw 'Incomplete backup transfer' }
$encrypted = [System.Security.Cryptography.ProtectedData]::Protect($plain, $null, [System.Security.Cryptography.DataProtectionScope]::CurrentUser)
[System.IO.File]::WriteAllBytes($OutputFile, $encrypted)
$roundtrip = [System.Security.Cryptography.ProtectedData]::Unprotect([System.IO.File]::ReadAllBytes($OutputFile), $null, [System.Security.Cryptography.DataProtectionScope]::CurrentUser)
$sha = [System.Security.Cryptography.SHA256]::Create()
if ([Convert]::ToBase64String($sha.ComputeHash($plain)) -ne [Convert]::ToBase64String($sha.ComputeHash($roundtrip))) { throw 'Encrypted backup verification failed' }
[Array]::Clear($plain, 0, $plain.Length)
[Array]::Clear($roundtrip, 0, $roundtrip.Length)
$buffer.Dispose()
Write-Output ('Encrypted off-server database backup verified: ' + $OutputFile)
