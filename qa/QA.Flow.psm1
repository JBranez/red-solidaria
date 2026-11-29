# QA.Flow.psm1 — Flujo TestSprite: proyectos → entornos por rol → plan del agente → ejecución → evidencias.
# Requiere QA.psm1 importado (Initialize-QA ya ejecutado). Compatible con Windows PowerShell 5.1 y PowerShell 7.

# ───────────────────────────── helpers ─────────────────────────────
function Get-TSItems {
    param($Json)
    if ($null -eq $Json) { return @() }
    if ($Json -is [System.Array]) { return $Json }
    foreach ($n in 'items', 'projects', 'data', 'tests', 'results', 'runs') {
        $v = Get-P $Json $n
        if ($null -ne $v) { return @($v) }
    }
    return @()
}

function Get-TSId {
    param($Obj)
    foreach ($n in 'id', 'projectId', 'testId', 'resultId', 'runId') {
        $v = Get-P $Obj $n
        if ($v) { return [string]$v }
    }
    return $null
}

function New-TempSecretFile {
    param([string]$Text)
    $tmpRoot = if ($env:TEMP) { $env:TEMP } elseif ($env:TMPDIR) { $env:TMPDIR } else { '/tmp' }
    $f = Join-Path $tmpRoot ('qa-' + [guid]::NewGuid().ToString('N') + '.tmp')
    [IO.File]::WriteAllText($f, $Text, (New-Object Text.UTF8Encoding($false)))
    return $f
}

function Remove-TempSecretFile { param([string]$Path) if ($Path -and (Test-Path -LiteralPath $Path)) { Remove-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue } }

function Read-QARegistry {
    $f = Join-Path (Get-QAContext).Estado 'proyectos.json'
    $reg = @{}
    if (Test-Path -LiteralPath $f) {
        $o = Get-Content -LiteralPath $f -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($p in $o.PSObject.Properties) { $reg[$p.Name] = $p.Value }
    }
    return $reg
}

function Save-QARegistry {
    param($Reg)
    Write-Utf8 (Join-Path (Get-QAContext).Estado 'proyectos.json') ($Reg | ConvertTo-Json -Depth 6)
}

function Select-QAProjects {
    param([string[]]$Claves)
    $ps = @((Get-QAContext).Casos.proyectos)
    if ($Claves -and $Claves.Count) { $ps = @($ps | Where-Object { $Claves -contains $_.clave }) }
    return $ps
}

function Get-QABearerToken {
    # JWT de corta vida (60 min) del usuario del proyecto backend; se refresca antes de planear y de ejecutar.
    param([string]$Usuario)
    $ctx = Get-QAContext
    if ($ctx.DryRun -or $ctx.SinRed) { return 'token-simulado' }
    $base = Get-QABaseUrl
    $body = @{ username = $Usuario; password = (Get-QAPassword -Usuario $Usuario) } | ConvertTo-Json -Compress
    $r = Invoke-RestMethod -Uri "$base/api/v1/auth/login" -Method Post -ContentType 'application/json' -Body $body -TimeoutSec 30
    if (-not $r.access_token) { throw "El login de $Usuario no devolvió access_token." }
    return [string]$r.access_token
}

# ───────────────────────────── proyectos y entornos ─────────────────────────────
function Set-QAEnvironment {
    param([string]$ProjectId, $P, [string]$EnvName)
    $base = Get-QABaseUrl
    $tmp = $null
    try {
        if ($P.tipo -eq 'backend') {
            $tmp = New-TempSecretFile (Get-QABearerToken -Usuario $P.usuario)
            $common = @('--url', $base, '--auth', 'bearer', '--credential-file', $tmp)
            $r = Invoke-TS -Args_ (@('project', 'env', 'create', $ProjectId, '--name', $EnvName, '--set-default') + $common)
            if ($r.Code -eq 6) { $r = Invoke-TS -Args_ (@('project', 'env', 'update', $ProjectId, $EnvName) + $common) }
        } else {
            $common = @('--url', $base)
            if ($P.usuario) {
                $tmp = New-TempSecretFile (Get-QAPassword -Usuario $P.usuario)
                $createArgs = $common + @('--sign-in', 'account', '--username', $P.usuario, '--password-file', $tmp)
                $updateArgs = $common + @('--username', $P.usuario, '--password-file', $tmp)
            } else {
                $createArgs = $common + @('--sign-in', 'public'); $updateArgs = $common
            }
            $r = Invoke-TS -Args_ (@('project', 'env', 'create', $ProjectId, '--name', $EnvName, '--set-default') + $createArgs)
            if ($r.Code -eq 6) { $r = Invoke-TS -Args_ (@('project', 'env', 'update', $ProjectId, $EnvName) + $updateArgs) }
        }
        if ($r.Code -ne 0) { throw ("No se pudo configurar el entorno '$EnvName' (código $($r.Code)): " + $r.Err + ' ' + $r.Out) }
    } finally { Remove-TempSecretFile $tmp }
}

function Initialize-QAProjects {
    [CmdletBinding()]
    param([string[]]$Claves)
    Write-QA 'Creando/recuperando proyectos y entornos (uno por rol) en TestSprite…' 'STEP'
    $reg = Read-QARegistry
    $list = Invoke-TS -Args_ @('project', 'list')
    $existing = Get-TSItems $list.Json
    foreach ($p in (Select-QAProjects $Claves)) {
        $found = $existing | Where-Object { (Get-P $_ 'name') -eq $p.nombre } | Select-Object -First 1
        if ($found) { $id = Get-TSId $found; Write-QA ("{0}: proyecto existente ({1})" -f $p.clave, $id) 'INFO' }
        else {
            $instr = 'Aplicacion real en produccion. Prefijo QA- en todo dato creado. No eliminar datos. Maximo 2 logins fallidos. Rol bajo prueba: ' + $p.rol + '.'
            $c = Invoke-TS -Args_ @('project', 'create', '--type', $p.tipo, '--name', $p.nombre, '--instruction', $instr)
            if ($c.Code -ne 0) { throw ("No se pudo crear el proyecto '$($p.nombre)' (código $($c.Code)): " + $c.Err + ' ' + $c.Out) }
            $id = Get-TSId $c.Json
            if (-not $id) { throw "TestSprite no devolvió el id del proyecto '$($p.nombre)'." }
            Write-QA ("{0}: proyecto creado ({1})" -f $p.clave, $id) 'OK'
        }
        $envName = 'prod-' + $p.clave.ToLower()
        Set-QAEnvironment -ProjectId $id -P $p -EnvName $envName
        Write-QA ("{0}: entorno '{1}' → {2}{3}" -f $p.clave, $envName, (Get-QABaseUrl), $(if ($p.usuario) { " (cuenta $($p.usuario))" } else { ' (sin sesión)' })) 'OK'
        $reg[$p.clave] = [pscustomobject]@{ id = $id; nombre = $p.nombre; tipo = $p.tipo; env = $envName; usuario = $p.usuario }
    }
    Save-QARegistry $reg
    return $reg
}

# ───────────────────────────── prompt por proyecto ─────────────────────────────
function New-QAPromptFile {
    param($P)
    $ctx = Get-QAContext
    $sb = New-Object Text.StringBuilder
    [void]$sb.AppendLine("# Solicitud de pruebas — $($P.nombre)")
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine("Rol bajo prueba: **$($P.rol)** · Tipo: **$($P.tipo)** · Alcance: $($P.alcance)")
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('## Instrucciones')
    [void]$sb.AppendLine('1. Lee el PRD adjunto (sus *reglas de seguridad* son obligatorias) y la lista de casos de abajo.')
    [void]$sb.AppendLine('2. Crea **una prueba por cada caso**. El **título de cada prueba debe comenzar con su ID** (por ejemplo `COO-05 ...`).')
    [void]$sb.AppendLine('3. Usa exactamente los datos de entrada indicados y verifica el resultado esperado de forma concreta (texto visible, estado, URL, código HTTP).')
    [void]$sb.AppendLine('4. Si un caso no puede verificarse con seguridad, crea la prueba más cercana y explica por qué en su descripción.')
    [void]$sb.AppendLine('5. Todo dato creado lleva el prefijo `QA-`. No elimines nada. No escribas contraseñas ni tokens en los pasos.')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('## Casos')
    foreach ($c in ($ctx.Casos.casos | Where-Object { $_.proyecto -eq $P.clave })) {
        [void]$sb.AppendLine('')
        [void]$sb.AppendLine("### $($c.id) · $($c.modulo) — $($c.titulo)")
        [void]$sb.AppendLine("- Precondición: $($c.precondicion)")
        [void]$sb.AppendLine("- Datos de entrada: $($c.entrada)")
        [void]$sb.AppendLine("- Resultado esperado: $($c.esperado)")
        [void]$sb.AppendLine("- Prioridad: $($c.prioridad)")
    }
    $f = Join-Path (Join-Path $ctx.Estado 'prompts') ($P.clave + '.md')
    Write-Utf8 $f $sb.ToString()
    return $f
}

# ───────────────────────────── conversación con el agente ─────────────────────────────
function Get-QAAnswerArgs {
    param($Proposal)
    $qs = @(Get-P $Proposal 'questions')
    if ($qs.Count -eq 0 -or $null -eq $qs[0]) { return @('--answer', '1=a') }
    $out = @(); $i = 1
    foreach ($q in $qs) {
        $rec = Get-P $q 'recommended'; if (-not $rec) { $rec = Get-P $q 'default' }
        $out += @('--answer', ("{0}={1}" -f $i, $(if ($rec) { $rec } else { 'a' })))
        $i++
    }
    return $out
}

function Invoke-QAPlan {
    <# Pide al agente del proyecto las pruebas de cada rol, revisa su propuesta y la aplica. Idempotente: si ya hay pruebas, no duplica. #>
    [CmdletBinding()]
    param([string[]]$Claves, [switch]$Forzar)
    $ctx = Get-QAContext
    Write-QA 'Pidiendo al agente de TestSprite que genere las pruebas…' 'STEP'
    $reg = Read-QARegistry
    $resumen = @()
    foreach ($p in (Select-QAProjects $Claves)) {
        $entry = $reg[$p.clave]
        if (-not $entry) { Write-QA ("{0}: proyecto no inicializado (ejecuta la fase Preparar)." -f $p.clave) 'WARN'; continue }
        $id = $entry.id
        $esperados = @($ctx.Casos.casos | Where-Object { $_.proyecto -eq $p.clave }).Count
        $tl = Invoke-TS -Args_ @('test', 'list', '--project', $id)
        $yaHay = @(Get-TSItems $tl.Json).Count
        if ($yaHay -ge $esperados -and -not $Forzar -and -not $ctx.DryRun) {
            Write-QA ("{0}: ya tiene {1} pruebas (≥ {2} casos). Se omite el plan (usa -Forzar para regenerar)." -f $p.clave, $yaHay, $esperados) 'OK'
            $resumen += [pscustomobject]@{ Clave = $p.clave; Pruebas = $yaHay; Casos = $esperados; Estado = 'YA_EXISTIA' }; continue
        }
        if ($p.tipo -eq 'backend') { Set-QAEnvironment -ProjectId $id -P $p -EnvName $entry.env }   # token JWT fresco
        $prompt = New-QAPromptFile $p
        $files = @('--file', (Join-Path $ctx.Prd 'PRD-Red-Solidaria.md'), '--file', $prompt)
        if ($p.tipo -eq 'backend') { $files += @('--file', (Join-Path $ctx.Root 'docs/openapi.yaml')) }
        $req = "Genera las pruebas del archivo adjunto para el rol $($p.rol) de Red Solidaria"
        Write-QA ("{0}: conversación con el agente ({1} casos)… puede tardar varios minutos." -f $p.clave, $esperados) 'INFO'
        $r = Invoke-TS -Args_ (@('plan', $req, '--project', $id, '--timeout', '1500') + $files)
        $estado = 'SIN_RESOLVER'; $guardadas = 0
        for ($it = 1; $it -le 14; $it++) {
            switch ($r.Code) {
                13 { throw 'El agente de TestSprite no está habilitado para esta cuenta (código 13). Actívalo en tu portal o contacta a soporte.' }
                12 { throw 'Sin créditos en TestSprite (código 12).' }
                7 { Write-QA 'El agente sigue trabajando; esperando…' 'INFO'; $r = Invoke-TS -Args_ @('status', '--wait', '--project', $id, '--timeout', '1500'); continue }
            }
            if ($r.Code -eq 1) { $estado = 'AGENTE_DETENIDO'; break }
            $j = $r.Json
            $applied = Get-P $j 'applied.tests'
            if ($applied -and @($applied).Count -gt 0) { $guardadas = @($applied).Count; $estado = 'GUARDADAS'; break }
            $state = [string](Get-P $j 'state'); $kind = [string](Get-P $j 'proposal.kind')
            if ($state -eq 'proposed') {
                $added = @(Get-P $j 'proposal.plan.added').Count
                Write-QA ("{0}: propuesta '{1}' ({2}) — {3} pruebas nuevas." -f $p.clave, $kind, (Get-P $j 'proposal.summary'), $added) 'INFO'
                if ($kind -match 'question') { $r = Invoke-TS -Args_ (@('apply', '--project', $id) + (Get-QAAnswerArgs (Get-P $j 'proposal'))); continue }
                if ($kind -match 'secret') {
                    $pw = Get-QAPassword -Usuario $p.usuario
                    $r = Invoke-TS -Args_ @('apply', '--project', $id, '--secret-stdin') -StdIn $pw; continue
                }
                if ($kind -match 'run') { [void](Invoke-TS -Args_ @('discard', '--project', $id)); $estado = 'GUARDADAS'; break }   # la ejecución la hacemos nosotros (ronda controlada)
                $r = Invoke-TS -Args_ @('apply', '--project', $id, '--env', $entry.env)
                if ($r.Code -ne 0) { Write-QA ("apply devolvió código {0}: {1}" -f $r.Code, ($r.Err + $r.Out)) 'WARN'; if ($r.Code -in 5, 6) { break } }
                continue
            }
            if ($state -eq 'replied') {
                $r = Invoke-TS -Args_ @('reply', 'Continua con la lista de casos del archivo adjunto y propon el plan completo. Usa la cuenta del entorno y no escribas contrasenas.', '--project', $id, '--timeout', '1500'); continue
            }
            if ($state -match 'working|running') { $r = Invoke-TS -Args_ @('status', '--wait', '--project', $id, '--timeout', '1500'); continue }
            break
        }
        # Con éxito de `apply` ya no hace falta la conversación; si dejó una propuesta de ejecución pendiente, se descarta (no toca lo guardado).
        if ($estado -eq 'GUARDADAS') { [void](Invoke-TS -Args_ @('discard', '--project', $id)) }
        $tl = Invoke-TS -Args_ @('test', 'list', '--project', $id)
        $total = @(Get-TSItems $tl.Json).Count
        $lvl = if ($total -ge $esperados) { 'OK' } else { 'WARN' }
        Write-QA ("{0}: {1} pruebas guardadas en TestSprite (casos definidos: {2}) — {3}" -f $p.clave, $total, $esperados, $estado) $lvl
        if ($total -lt $esperados) {
            $url = Get-P $r.Json 'url'
            Write-QA ("{0}: el agente no completó todo. Abre la conversación en el portal y aprueba lo pendiente{1}; luego repite la fase Planificar." -f $p.clave, $(if ($url) { ": $url" } else { '' })) 'WARN'
        }
        $resumen += [pscustomobject]@{ Clave = $p.clave; Pruebas = $total; Casos = $esperados; Estado = $estado }
    }
    return $resumen
}

# ───────────────────────────── ejecución y evidencias ─────────────────────────────
function Invoke-QARun {
    <# Ejecuta la suite de cada proyecto en la nube de TestSprite y descarga video + capturas por paso de cada resultado. #>
    [CmdletBinding()]
    param([int]$Ronda = 1, [string[]]$Claves)
    $ctx = Get-QAContext
    Write-QA ("Ejecutando pruebas — RONDA $Ronda" + $(if ($Ronda -eq 1) { ' (línea base)' } else { ' (tras correcciones)' })) 'STEP'
    $reg = Read-QARegistry
    $rondaDir = Join-Path $ctx.Evidencias ('ronda-' + $Ronda)
    $global = @()
    foreach ($p in (Select-QAProjects $Claves)) {
        $entry = $reg[$p.clave]
        if (-not $entry) { Write-QA ("{0}: proyecto no inicializado." -f $p.clave) 'WARN'; continue }
        $dir = Join-Path $rondaDir $p.clave
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        if ($p.tipo -eq 'backend') { Set-QAEnvironment -ProjectId $entry.id -P $p -EnvName $entry.env }   # renueva el JWT
        Write-QA ("{0}: ejecutando proyecto '{1}' en el entorno {2}…" -f $p.clave, $p.nombre, $entry.env) 'INFO'
        $r = Invoke-TS -Args_ @('run', '--project', $entry.id, '--env', $entry.env, '--wait', '--timeout', '1800')
        $tries = 0
        while ($r.Code -eq 7 -and $tries -lt 3) {
            $tries++; $runId = Get-TSId (@(Get-P $r.Json 'runs')[0])
            if (-not $runId) { break }
            Write-QA 'Tiempo de espera agotado; retomando la espera de la ejecución…' 'WARN'
            $r = Invoke-TS -Args_ @('run', 'wait', $runId, '--timeout', '1800')
        }
        if ($r.Code -eq 12) { throw 'Sin créditos en TestSprite (código 12).' }
        if ($r.Code -eq 3) { throw 'Error de autenticación con TestSprite (código 3): revisa tu API key.' }
        if ($r.Code -eq 6) { Write-QA ("{0}: ya hay una ejecución en curso. Espera a que termine y repite." -f $p.clave) 'WARN'; continue }
        if ($r.Code -notin 0, 1) { Write-QA ("{0}: la ejecución terminó con código {1}: {2}" -f $p.clave, $r.Code, ($r.Err + $r.Out)) 'ERROR'; continue }
        Write-Utf8 (Join-Path $dir 'run.json') $r.Out
        $runs = @(Get-P $r.Json 'runs'); $runId = if ($runs.Count) { Get-TSId $runs[0] } else { $null }
        $results = @(Get-P $r.Json 'results')
        if (($results.Count -eq 0 -or $null -eq $results[0]) -and $runId) {
            $rl = Invoke-TS -Args_ @('result', 'list', '--run', $runId)
            $results = @(Get-TSItems $rl.Json)
        }
        $results = @($results | Where-Object { $null -ne $_ })
        $dash = Get-P $runs[0] 'dashboardUrl'
        $pass = 0; $fail = 0; $other = 0
        foreach ($res in $results) {
            $rid = Get-P $res 'resultId'; if (-not $rid) { continue }
            $st = ([string](Get-P $res 'testStatus')).ToUpper()
            if ($st -eq 'PASSED') { $pass++ } elseif ($st -in 'FAILED', 'BLOCKED') { $fail++ } else { $other++ }
            $rdir = Join-Path $dir $rid
            $g = Invoke-TS -Args_ @('result', 'get', $rid, '--out', $rdir) -NoJson
            if ($g.Code -notin 0, 10) { Write-QA ("   resultado {0}: no se pudo descargar la evidencia (código {1})" -f $rid, $g.Code) 'WARN' }
        }
        $lvl = if ($fail -eq 0 -and $results.Count -gt 0) { 'OK' } else { 'WARN' }
        Write-QA ("{0}: {1} resultados → {2} aprobados · {3} fallidos/bloqueados · {4} otros" -f $p.clave, $results.Count, $pass, $fail, $other) $lvl
        $sum = [pscustomobject]@{ clave = $p.clave; proyecto = $p.nombre; ronda = $Ronda; runId = $runId; dashboardUrl = $dash; total = $results.Count; aprobados = $pass; fallidos = $fail; otros = $other; fecha = (Get-Date).ToString('s') }
        Write-Utf8 (Join-Path $dir 'resumen.json') ($sum | ConvertTo-Json -Depth 4)
        $global += $sum
    }
    Write-Utf8 (Join-Path $rondaDir 'resumen-global.json') ($global | ConvertTo-Json -Depth 4)
    return $global
}

Export-ModuleMember -Function Get-TSItems, Get-TSId, Read-QARegistry, Select-QAProjects, Initialize-QAProjects, Invoke-QAPlan, Invoke-QARun, New-QAPromptFile, Set-QAEnvironment
