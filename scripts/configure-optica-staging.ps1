param([switch]$Apply)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$repo = Split-Path -Parent $PSScriptRoot
$project = 'acifbsuxmpdtlhbsvhlj'
$base = "https://$project.supabase.co"
$organization = 'e9e2f0d9-6ee9-437c-bc54-342d2b18b1a4'
$agentId = '10310b93-0785-4b24-80a9-a60031f0e3bd'
$seed = Get-Content -Raw -LiteralPath (Join-Path $repo 'docs/knowledge/shop-optica-staging.json') | ConvertFrom-Json
$instructions = Get-Content -Raw -LiteralPath (Join-Path $repo 'docs/knowledge/shop-optica-staging-instructions.txt')
if ($seed.name -ne 'shop_optica_staging' -or $seed.nodes.Count -ne 12) { throw 'Unexpected knowledge seed' }
try {
  $keys = & (Join-Path $repo 'node_modules/.bin/supabase.cmd') projects api-keys --project-ref $project -o json 2>$null | ConvertFrom-Json
  if ($LASTEXITCODE -ne 0) { throw 'Cannot authorize staging configuration' }
  $service = ($keys | Where-Object name -eq 'service_role').api_key
  if (!$service) { throw 'Staging service credential unavailable' }
  $headers = @{ apikey = $service; Authorization = "Bearer $service" }
  $org = Invoke-RestMethod -Uri "$base/rest/v1/organizations?id=eq.$organization&select=id,name" -Headers $headers
  if ($org.Count -ne 1 -or $org[0].name -ne 'PSDF ChatBot to Chat Center') { throw 'Wrong staging organization' }
  $agents = Invoke-RestMethod -Uri "$base/rest/v1/agents?organization_id=eq.$organization&ai=eq.true&select=id,name,extra,updated_at" -Headers $headers
  $current = @($agents | Where-Object id -eq $agentId)
  if ($current.Count -ne 1 -or $current[0].extra.mode -ne 'active' -or !$current[0].extra.api_key) { throw 'Active test agent/provider missing' }
  if (@($agents | Where-Object { $_.extra.mode -eq 'active' }).Count -ne 1) { throw 'Another AI agent is active; inspect before changing' }
  $current = $current[0]
  if (!$Apply) {
    [pscustomobject]@{ project=$project;organization=$org[0].name;agent=$current.name;nodes=$seed.nodes.Count;version=$seed.version;applied=$false } | ConvertTo-Json
    return
  }
  # Snapshot contains a provider credential: use Windows user-bound encryption.
  $backupDirectory = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'Codex/secure-backups/shop-optica-staging'
  New-Item -ItemType Directory -Path $backupDirectory -Force | Out-Null
  $backup = Join-Path $backupDirectory ('agent-' + [DateTime]::UtcNow.ToString('yyyyMMddTHHmmssfffZ') + '.clixml')
  ($current | ConvertTo-Json -Depth 40 -Compress) | ConvertTo-SecureString -AsPlainText -Force | Export-Clixml -LiteralPath $backup -NoClobber
  $extra = $current.extra | ConvertTo-Json -Depth 40 | ConvertFrom-Json -AsHashtable
  $extra['knowledge_base'] = $seed
  $extra['instructions'] = $instructions
  $tools = @($extra['tools'] | Where-Object name -ne 'business_knowledge')
  $extra['tools'] = @($tools) + @(@{ provider='local';type='function';name='business_knowledge' })
  $body = @{ name='Shop Optica FAQ Assistant (PSDF Staging)';extra=$extra } | ConvertTo-Json -Depth 40 -Compress
  $stamp = if ($current.updated_at -is [DateTime]) { $current.updated_at.ToUniversalTime().ToString('o') } else { [string]$current.updated_at }
  $revision = [Uri]::EscapeDataString($stamp)
  $uri = "$base/rest/v1/agents?id=eq.$agentId&organization_id=eq.$organization&updated_at=eq.$revision&select=id,name"
  $changed = Invoke-RestMethod -Method Patch -Uri $uri -Headers ($headers + @{ Prefer='return=representation' }) -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($body))
  if ($changed.Count -ne 1) { throw 'Configuration changed concurrently; inspect before retrying' }
  $readback = Invoke-RestMethod -Uri "$base/rest/v1/agents?id=eq.$agentId&organization_id=eq.$organization&select=id,name,extra" -Headers $headers
  $saved = $readback[0]
  if ($saved.extra.knowledge_base.version -ne $seed.version -or $saved.extra.instructions -ne $instructions -or $saved.extra.mode -ne $current.extra.mode -or $saved.extra.api_key -ne $current.extra.api_key) { throw 'Configuration verification failed; encrypted backup retained' }
  [pscustomobject]@{ project=$project;organization=$org[0].name;agent=$saved.name;nodes=$saved.extra.knowledge_base.nodes.Count;version=$saved.extra.knowledge_base.version;mode=$saved.extra.mode;tools=@($saved.extra.tools | ForEach-Object name);backup=$backup;applied=$true;messages_sent=0 } | ConvertTo-Json -Depth 8
} finally {
  $service=$null;$keys=$null;$headers=$null;$current=$null;$agents=$null;$saved=$null;$body=$null;$extra=$null
}
