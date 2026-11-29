# QA.Report.psm1 — Informe de pruebas (HTML autocontenido + CSV) a partir de la evidencia descargada de TestSprite.
# Compatible con Windows PowerShell 5.1 y PowerShell 7.

function ConvertTo-Html5 { param($Text) if ($null -eq $Text) { return '' }; return [System.Net.WebUtility]::HtmlEncode([string]$Text) }

function Get-RelPath {
    param([string]$Base, [string]$Full)
    $b = (Resolve-Path -LiteralPath $Base).Path.TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
    $f = (Resolve-Path -LiteralPath $Full).Path
    if ($f.StartsWith($b, [StringComparison]::OrdinalIgnoreCase)) { $f = $f.Substring($b.Length) }
    return ($f -replace '\\', '/')
}

function ConvertTo-DataUri {
    param([string]$Path)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return $null }
    $ext = [IO.Path]::GetExtension($Path).ToLower().TrimStart('.')
    $mime = switch ($ext) { 'jpg' { 'image/jpeg' } 'jpeg' { 'image/jpeg' } 'webp' { 'image/webp' } default { 'image/png' } }
    return ('data:{0};base64,{1}' -f $mime, [Convert]::ToBase64String([IO.File]::ReadAllBytes($Path)))
}

function Read-QAResultDir {
    # Lee result.json + localiza el video y las capturas descargadas por `testsprite result get --out`.
    param([string]$Dir)
    $jf = Join-Path $Dir 'result.json'
    if (-not (Test-Path -LiteralPath $jf)) { return $null }
    $j = Get-Content -LiteralPath $jf -Raw -Encoding UTF8 | ConvertFrom-Json
    $video = Get-ChildItem -LiteralPath $Dir -File -Filter 'video.*' -ErrorAction SilentlyContinue | Select-Object -First 1
    $stepsDir = Join-Path $Dir 'steps'
    $shots = @()
    if (Test-Path -LiteralPath $stepsDir) { $shots = @(Get-ChildItem -LiteralPath $stepsDir -File -Filter '*.png' | Sort-Object Name) }
    # captura del paso fallido: preferir la ruta que result.json indica; si no, la última captura
    $failShot = $null
    $fs = Get-P $j 'failedStep'
    if ($fs) {
        foreach ($pn in 'screenshotSignedUrl', 'screenshot', 'screenshotPath', 'screenshotFile') {
            $v = Get-P $fs $pn
            if ($v -and -not ([string]$v).StartsWith('http')) {
                $cand = Join-Path $Dir ([string]$v)
                if (Test-Path -LiteralPath $cand) { $failShot = $cand; break }
            }
        }
        if (-not $failShot -and $shots.Count) {
            $idx = [string](Get-P $fs 'stepIndex')
            $m = $shots | Where-Object { $_.BaseName -match ('^0*' + [regex]::Escape($idx) + '$') } | Select-Object -First 1
            $failShot = if ($m) { $m.FullName } else { $shots[-1].FullName }
        }
    }
    $lastShot = if ($shots.Count) { $shots[-1].FullName } else { $null }
    return [pscustomobject]@{
        Dir = $Dir; Id = (Get-P $j 'resultId'); Titulo = [string](Get-P $j 'title'); Estado = ([string](Get-P $j 'testStatus')).ToUpper()
        Error = Get-P $j 'error'; Causa = Get-P $j 'cause'; Correccion = Get-P $j 'fix'; Bloqueo = Get-P $j 'blockedReason'
        PasoFallido = Get-P $fs 'description'; Video = $(if ($video) { $video.FullName } else { $null })
        CapturaFallo = $failShot; CapturaFinal = $lastShot; Pasos = @(Get-P $j 'steps').Count
    }
}

function Get-QARoundData {
    # → caseId → resultado. La BASE de veredictos es run.json (lo que devolvió `testsprite run`);
    #   result.json (descargado con `result get`) solo ENRIQUECE: causa, corrección, paso fallido, video y capturas.
    param([int]$Ronda)
    $ctx = Get-QAContext
    $root = Join-Path $ctx.Evidencias ('ronda-' + $Ronda)
    $byCase = @{}; $sinId = @(); $res = @()
    if (-not (Test-Path -LiteralPath $root)) { return [pscustomobject]@{ Existe = $false; PorCaso = $byCase; SinId = $sinId; Resumenes = @() } }
    foreach ($pd in Get-ChildItem -LiteralPath $root -Directory) {
        $sumF = Join-Path $pd.FullName 'resumen.json'
        if (Test-Path -LiteralPath $sumF) { $res += (Get-Content -LiteralPath $sumF -Raw -Encoding UTF8 | ConvertFrom-Json) }
        $lista = @()
        $runF = Join-Path $pd.FullName 'run.json'
        if (Test-Path -LiteralPath $runF) {
            $j = ConvertFrom-TSOutput (Get-Content -LiteralPath $runF -Raw -Encoding UTF8)
            $lista = @(Get-P $j 'results' | Where-Object { $null -ne $_ })
        }
        $vistos = @{}
        foreach ($it in $lista) {
            $rid = [string](Get-P $it 'resultId'); if (-not $rid) { continue }
            $vistos[$rid] = $true
            $rd = Join-Path $pd.FullName $rid
            $r = if (Test-Path -LiteralPath $rd) { Read-QAResultDir -Dir $rd } else { $null }
            if (-not $r) { $r = [pscustomobject]@{ Dir = $rd; Id = $rid; Titulo = ''; Estado = ''; Error = $null; Causa = $null; Correccion = $null; Bloqueo = $null; PasoFallido = $null; Video = $null; CapturaFallo = $null; CapturaFinal = $null; Pasos = 0 } }
            if (-not $r.Titulo -or $r.Titulo -eq '?') { $r.Titulo = [string](Get-P $it 'title') }
            if (-not $r.Estado) { $r.Estado = ([string](Get-P $it 'testStatus')).ToUpper() }
            if (-not $r.Error) { $r.Error = Get-P $it 'error' }
            $r | Add-Member -NotePropertyName Proyecto -NotePropertyValue $pd.Name -Force
            $m = [regex]::Match($r.Titulo, '([A-Z]{3}-\d{2})')
            if ($m.Success) { $byCase[$m.Groups[1].Value] = $r } else { $sinId += $r }
        }
        # Resultados descargados que run.json no listaba (p. ej. se rehizo `result get` manualmente)
        foreach ($rdDir in Get-ChildItem -LiteralPath $pd.FullName -Directory) {
            if ($vistos.ContainsKey($rdDir.Name)) { continue }
            $r = Read-QAResultDir -Dir $rdDir.FullName
            if (-not $r) { continue }
            $r | Add-Member -NotePropertyName Proyecto -NotePropertyValue $pd.Name -Force
            $m = [regex]::Match($r.Titulo, '([A-Z]{3}-\d{2})')
            if ($m.Success) { $byCase[$m.Groups[1].Value] = $r } else { $sinId += $r }
        }
    }
    return [pscustomobject]@{ Existe = $true; PorCaso = $byCase; SinId = $sinId; Resumenes = $res }
}

function Get-Badge {
    param($R)
    if (-not $R) { return '<span class="b b-na">sin ejecutar</span>' }
    switch ($R.Estado) {
        'PASSED' { return '<span class="b b-ok">APROBADO</span>' }
        'FAILED' { return '<span class="b b-fail">FALLIDO</span>' }
        'BLOCKED' { return '<span class="b b-blk">BLOQUEADO</span>' }
        default { return ('<span class="b b-na">' + (ConvertTo-Html5 $R.Estado) + '</span>') }
    }
}

function New-QAReport {
    [CmdletBinding()]
    param([int[]]$Rondas = @(1, 2), [string]$Url)
    $ctx = Get-QAContext
    Write-QA 'Generando el informe de pruebas (HTML + CSV)…' 'STEP'
    $data = @{}
    foreach ($n in $Rondas) { $data[$n] = Get-QARoundData -Ronda $n }
    $rondasOk = @($Rondas | Where-Object { $data[$_].Existe -and ($data[$_].PorCaso.Count -gt 0 -or $data[$_].SinId.Count -gt 0) })
    if ($rondasOk.Count -eq 0) { Write-QA 'No hay evidencia descargada todavía: ejecuta la fase Ejecutar.' 'WARN'; return $null }
    $r1 = $rondasOk[0]; $rN = $rondasOk[-1]
    $casos = @($ctx.Casos.casos); $proyectos = @($ctx.Casos.proyectos)
    $outDir = $ctx.Evidencias
    $fecha = (Get-Date).ToString('dd/MM/yyyy HH:mm')
    if (-not $Url) { try { $Url = Get-QABaseUrl } catch { $Url = '' } }

    # ---------- KPI por ronda ----------
    function Resumir($rd) {
        $t = 0; $ok = 0; $ko = 0
        foreach ($k in $rd.PorCaso.Keys) { $t++; if ($rd.PorCaso[$k].Estado -eq 'PASSED') { $ok++ } else { $ko++ } }
        foreach ($x in $rd.SinId) { $t++; if ($x.Estado -eq 'PASSED') { $ok++ } else { $ko++ } }
        return [pscustomobject]@{ Total = $t; Ok = $ok; Ko = $ko; Pct = $(if ($t) { [math]::Round(100.0 * $ok / $t, 1) } else { 0 }) }
    }

    $sb = New-Object Text.StringBuilder
    $css = @'
:root{--ink:#1d2433;--mut:#5b667a;--line:#dfe4ec;--bg:#f5f7fb;--ok:#0f8a4f;--ko:#c62828;--blk:#b26a00;--acc:#0b5fff}
*{box-sizing:border-box}body{font:14px/1.5 "Segoe UI",system-ui,Arial,sans-serif;color:var(--ink);background:var(--bg);margin:0}
header{background:linear-gradient(120deg,#0b2a6b,#0b5fff);color:#fff;padding:28px 36px}header h1{margin:0 0 4px;font-size:26px}header p{margin:2px 0;opacity:.9}
main{max-width:1180px;margin:0 auto;padding:24px 20px 60px}h2{margin:34px 0 10px;font-size:20px;border-left:5px solid var(--acc);padding-left:10px}h3{margin:22px 0 6px;font-size:16px}
.kpis{display:flex;gap:14px;flex-wrap:wrap}.kpi{flex:1 1 200px;background:#fff;border:1px solid var(--line);border-radius:12px;padding:14px 16px}.kpi b{display:block;font-size:28px}.kpi span{color:var(--mut)}
table{width:100%;border-collapse:collapse;background:#fff;border:1px solid var(--line);border-radius:10px;overflow:hidden;font-size:13px}th,td{padding:8px 10px;border-bottom:1px solid var(--line);vertical-align:top;text-align:left}
th{background:#eef2f9;font-weight:600}tr:last-child td{border-bottom:0}.b{display:inline-block;padding:2px 9px;border-radius:99px;font-size:11.5px;font-weight:700;color:#fff;white-space:nowrap}
.b-ok{background:var(--ok)}.b-fail{background:var(--ko)}.b-blk{background:var(--blk)}.b-na{background:#8a94a6}.small{color:var(--mut);font-size:12px}
.card{background:#fff;border:1px solid var(--line);border-radius:12px;padding:16px;margin:14px 0}.cmp{display:grid;grid-template-columns:1fr 1fr;gap:14px}.cmp figure{margin:0}
.cmp img{width:100%;max-height:540px;object-fit:contain;background:#eef1f6;border:1px solid var(--line);border-radius:8px}.cmp figcaption{font-size:12px;color:var(--mut);margin-top:4px}.bar{height:10px;background:#e6eaf2;border-radius:99px;overflow:hidden}.bar i{display:block;height:100%;background:var(--ok)}
code{background:#eef2f9;padding:1px 5px;border-radius:4px}a{color:var(--acc)}footer{color:var(--mut);font-size:12px;margin-top:40px}
@media print{header{background:#0b2a6b!important;-webkit-print-color-adjust:exact;print-color-adjust:exact}.card,table{break-inside:avoid}}
@media(max-width:760px){.cmp{grid-template-columns:1fr}}
'@
    [void]$sb.AppendLine('<!doctype html><html lang="es"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Informe de pruebas — Red Solidaria</title><style>' + $css + '</style></head><body>')
    [void]$sb.AppendLine('<header><h1>Informe de pruebas del sistema — Red Solidaria</h1>')
    [void]$sb.AppendLine('<p>Pruebas funcionales end-to-end y de API ejecutadas con <b>TestSprite</b> sobre el despliegue en Azure: ' + (ConvertTo-Html5 $Url) + '</p>')
    [void]$sb.AppendLine('<p>Generado el ' + $fecha + ' · ' + $casos.Count + ' casos definidos · ' + $proyectos.Count + ' proyectos (un rol por proyecto)</p></header><main>')

    # ---------- 1. Resumen ----------
    [void]$sb.AppendLine('<h2>1. Resumen de resultados</h2><div class="kpis">')
    foreach ($n in $rondasOk) {
        $s = Resumir $data[$n]
        $titulo = if ($n -eq $r1) { "Ronda $n · línea base" } else { "Ronda $n · tras correcciones" }
        [void]$sb.AppendLine(('<div class="kpi"><span>{0}</span><b>{1}%</b><div class="bar"><i style="width:{1}%"></i></div><span>{2} aprobadas · {3} con fallos · {4} ejecutadas</span></div>' -f (ConvertTo-Html5 $titulo), $s.Pct, $s.Ok, $s.Ko, $s.Total))
    }
    [void]$sb.AppendLine('</div>')
    [void]$sb.AppendLine('<h3>Por proyecto / rol</h3><table><tr><th>Proyecto</th><th>Rol</th><th>Casos</th>' + (($rondasOk | ForEach-Object { "<th>Ronda $_ (aprob./total)</th>" }) -join '') + '<th>Panel de TestSprite</th></tr>')
    foreach ($p in $proyectos) {
        $cs = @($casos | Where-Object { $_.proyecto -eq $p.clave })
        [void]$sb.Append('<tr><td>' + (ConvertTo-Html5 $p.nombre) + '</td><td>' + (ConvertTo-Html5 $p.rol) + '</td><td>' + $cs.Count + '</td>')
        foreach ($n in $rondasOk) {
            $ok = 0; $tot = 0
            foreach ($c in $cs) { $x = $data[$n].PorCaso[$c.id]; if ($x) { $tot++; if ($x.Estado -eq 'PASSED') { $ok++ } } }
            [void]$sb.Append("<td>$ok / $tot</td>")
        }
        $dash = ''
        foreach ($n in $rondasOk) { $sm = $data[$n].Resumenes | Where-Object { $_.clave -eq $p.clave } | Select-Object -First 1; if ($sm -and $sm.dashboardUrl) { $dash = $sm.dashboardUrl } }
        [void]$sb.AppendLine('<td>' + $(if ($dash) { '<a href="' + (ConvertTo-Html5 $dash) + '">abrir ejecución</a>' } else { '<span class="small">—</span>' }) + '</td></tr>')
    }
    [void]$sb.AppendLine('</table>')

    # ---------- 2. Errores detectados y corrección ----------
    [void]$sb.AppendLine('<h2>2. Errores identificados y su corrección</h2>')
    $corregidos = 0; $pendientes = 0; $bloq = 0
    if ($r1 -ne $rN) {
        foreach ($c in $casos) {
            $a = $data[$r1].PorCaso[$c.id]; $b = $data[$rN].PorCaso[$c.id]
            if ($a -and $a.Estado -ne 'PASSED') {
                if ($b -and $b.Estado -eq 'PASSED') { $corregidos++ } else { $pendientes++ }
            }
        }
        [void]$sb.AppendLine("<p>Entre la ronda ${r1} y la ronda ${rN}: <b>$corregidos error(es) corregido(s)</b> y <b>$pendientes</b> aún abierto(s).</p>")
    } else {
        [void]$sb.AppendLine("<p>Solo hay una ronda ejecutada. Tras corregir los fallos listados abajo, ejecuta la <b>ronda 2</b> y este informe mostrará el antes/después.</p>")
    }
    $shown = 0
    foreach ($c in $casos) {
        $a = $data[$r1].PorCaso[$c.id]
        if (-not $a -or $a.Estado -eq 'PASSED') { continue }
        $b = if ($r1 -ne $rN) { $data[$rN].PorCaso[$c.id] } else { $null }
        $shown++
        [void]$sb.AppendLine('<div class="card"><h3>' + (ConvertTo-Html5 $c.id) + ' · ' + (ConvertTo-Html5 $c.titulo) + '</h3>')
        [void]$sb.AppendLine('<p>Ronda ' + $r1 + ': ' + (Get-Badge $a) + $(if ($b) { ' → Ronda ' + $rN + ': ' + (Get-Badge $b) } else { '' }) + '</p>')
        if ($a.Error) { [void]$sb.AppendLine('<p><b>Error observado:</b> <code>' + (ConvertTo-Html5 $a.Error) + '</code></p>') }
        if ($a.PasoFallido) { [void]$sb.AppendLine('<p><b>Paso fallido:</b> ' + (ConvertTo-Html5 $a.PasoFallido) + '</p>') }
        if ($a.Causa) { [void]$sb.AppendLine('<p><b>Causa (análisis de TestSprite):</b> ' + (ConvertTo-Html5 $a.Causa) + '</p>') }
        if ($a.Correccion) { [void]$sb.AppendLine('<p><b>Corrección propuesta:</b> ' + (ConvertTo-Html5 $a.Correccion) + '</p>') }
        if ($a.Bloqueo) { [void]$sb.AppendLine('<p><b>Bloqueo:</b> ' + (ConvertTo-Html5 $a.Bloqueo) + '</p>') }
        $imgA = if ($shown -le 40) { ConvertTo-DataUri $a.CapturaFallo } else { $null }
        $imgB = if ($b -and $shown -le 40) { ConvertTo-DataUri $b.CapturaFinal } else { $null }
        if ($imgA -or $imgB) {
            [void]$sb.AppendLine('<div class="cmp">')
            if ($imgA) { [void]$sb.AppendLine('<figure><img alt="Captura del error" src="' + $imgA + '"><figcaption>ANTES · ronda ' + $r1 + ' — paso fallido</figcaption></figure>') }
            if ($imgB) { [void]$sb.AppendLine('<figure><img alt="Captura corregida" src="' + $imgB + '"><figcaption>DESPUÉS · ronda ' + $rN + ' — estado final</figcaption></figure>') }
            [void]$sb.AppendLine('</div>')
        }
        [void]$sb.AppendLine('</div>')
    }
    if ($shown -eq 0) { [void]$sb.AppendLine('<p class="small">No hubo casos fallidos en la ronda ' + $r1 + '.</p>') }

    # ---------- 3. Matriz de casos con resultados ----------
    [void]$sb.AppendLine('<h2>3. Casos de prueba: entrada, resultado esperado y obtenido</h2>')
    foreach ($p in $proyectos) {
        $cs = @($casos | Where-Object { $_.proyecto -eq $p.clave })
        [void]$sb.AppendLine('<h3>' + (ConvertTo-Html5 $p.nombre) + ' <span class="small">· ' + (ConvertTo-Html5 $p.tipo) + ' · ' + (ConvertTo-Html5 $p.alcance) + '</span></h3>')
        [void]$sb.AppendLine('<table><tr><th>ID</th><th>Caso</th><th>Datos de entrada</th><th>Resultado esperado</th>' + (($rondasOk | ForEach-Object { "<th>R$_</th>" }) -join '') + '<th>Evidencia</th></tr>')
        foreach ($c in $cs) {
            [void]$sb.Append('<tr><td><b>' + (ConvertTo-Html5 $c.id) + '</b></td><td>' + (ConvertTo-Html5 $c.titulo) + '<br><span class="small">' + (ConvertTo-Html5 $c.modulo) + '</span></td><td>' + (ConvertTo-Html5 $c.entrada) + '</td><td>' + (ConvertTo-Html5 $c.esperado) + '</td>')
            foreach ($n in $rondasOk) { [void]$sb.Append('<td>' + (Get-Badge $data[$n].PorCaso[$c.id]) + '</td>') }
            $ev = @()
            foreach ($n in $rondasOk) {
                $x = $data[$n].PorCaso[$c.id]
                if ($x -and $x.Video) { $ev += ('<a href="' + (Get-RelPath $outDir $x.Video) + '">video R' + $n + '</a>') }
                $shot = if ($x) { if ($x.CapturaFallo) { $x.CapturaFallo } else { $x.CapturaFinal } } else { $null }
                if ($shot) { $ev += ('<a href="' + (Get-RelPath $outDir $shot) + '">captura R' + $n + '</a>') }
            }
            [void]$sb.AppendLine('<td>' + ($ev -join '<br>') + '</td></tr>')
        }
        [void]$sb.AppendLine('</table>')
    }
    $extra = @(); foreach ($n in $rondasOk) { $extra += $data[$n].SinId }
    if ($extra.Count) {
        [void]$sb.AppendLine('<h3>Otras pruebas generadas por TestSprite (sin ID de caso)</h3><table><tr><th>Título</th><th>Estado</th><th>Error</th></tr>')
        foreach ($x in $extra) { [void]$sb.AppendLine('<tr><td>' + (ConvertTo-Html5 $x.Titulo) + '</td><td>' + (Get-Badge $x) + '</td><td>' + (ConvertTo-Html5 $x.Error) + '</td></tr>') }
        [void]$sb.AppendLine('</table>')
    }

    # ---------- 4. Metodología ----------
    [void]$sb.AppendLine('<h2>4. Metodología y alcance</h2><div class="card"><ul>')
    foreach ($li in @(
            'Herramienta: TestSprite (agente de pruebas en la nube) operado con su CLI oficial; cada ejecución abre navegadores reales (frontend) o llama a la API (backend) y deja video y captura por paso.',
            'Un proyecto por rol (RBAC): Visitante, Admin, Coordinación, Finanzas, Trabajo social, Voluntario, Donante y Auditor, más un proyecto de API. Cada uno usa un entorno con la cuenta de ese rol.',
            'Casos derivados de la matriz de permisos, las reglas de negocio y la integración con la API externa de feriados (Nager.Date); fuente: qa/prd/casos.json y PRD-Red-Solidaria.md.',
            'Seguridad de la prueba: respaldo previo de la base de datos, datos creados con prefijo QA-, sin eliminaciones, sin bloqueos de cuentas y sin cambios de contraseña.',
            'Evidencia: result.json (veredicto, error, causa y corrección propuesta), video del caso y captura de cada paso (carpeta qa/evidencias).',
            'Ciclo de corrección: ronda 1 (línea base) → corrección en el código mediante rama y Pull Request con CI en verde → despliegue → ronda 2 (regresión) sobre las mismas pruebas.')) {
        [void]$sb.AppendLine('<li>' + (ConvertTo-Html5 $li) + '</li>')
    }
    [void]$sb.AppendLine('</ul></div><footer>Informe generado automáticamente por qa/Invoke-QA.ps1 a partir de los resultados reales de TestSprite. Las capturas de errores se incrustan en este archivo; videos y capturas por paso quedan en la carpeta de evidencias.</footer></main></body></html>')

    $htmlPath = Join-Path $outDir 'INFORME_PRUEBAS.html'
    Write-Utf8 $htmlPath $sb.ToString()

    # ---------- CSV ----------
    $csv = New-Object Text.StringBuilder
    [void]$csv.AppendLine('ID;Proyecto;Rol;Modulo;Caso;Datos de entrada;Resultado esperado;' + (($rondasOk | ForEach-Object { "Ronda $_" }) -join ';') + ';Error;Causa;Correccion propuesta')
    $q = { param($s) '"' + (([string]$s) -replace '"', '""' -replace "[\r\n]+", ' ') + '"' }
    foreach ($c in $casos) {
        $p = $proyectos | Where-Object { $_.clave -eq $c.proyecto } | Select-Object -First 1
        $first = $data[$r1].PorCaso[$c.id]
        $est = ($rondasOk | ForEach-Object { $x = $data[$_].PorCaso[$c.id]; if ($x) { $x.Estado } else { 'SIN_EJECUTAR' } }) -join ';'
        $err = ''; $causa = ''; $fix = ''
        if ($first) { $err = $first.Error; $causa = $first.Causa; $fix = $first.Correccion }
        $cols = @((& $q $c.id), (& $q $p.nombre), (& $q $p.rol), (& $q $c.modulo), (& $q $c.titulo), (& $q $c.entrada), (& $q $c.esperado), $est, (& $q $err), (& $q $causa), (& $q $fix))
        [void]$csv.AppendLine(($cols -join ';'))
    }
    $csvPath = Join-Path $outDir 'resultados.csv'
    [IO.File]::WriteAllText($csvPath, $csv.ToString(), (New-Object Text.UTF8Encoding($true)))
    Write-QA ('Informe: ' + $htmlPath) 'OK'
    Write-QA ('CSV:     ' + $csvPath) 'OK'
    return [pscustomobject]@{ Html = $htmlPath; Csv = $csvPath; Corregidos = $corregidos; Pendientes = $pendientes }
}

Export-ModuleMember -Function New-QAReport, Read-QAResultDir, Get-QARoundData
