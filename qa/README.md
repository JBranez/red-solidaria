# Pruebas del sistema con TestSprite

Automatiza las **pruebas funcionales end-to-end (interfaz) y de API** de Red Solidaria contra el despliegue en Azure, con evidencia
(video + captura de cada paso) y un informe de **esperado vs obtenido** con comparación *antes → después* de las correcciones.

```powershell
.\qa\Invoke-QA.ps1            # ronda 1: todo el flujo
```

## Requisitos (una sola vez)
- Windows PowerShell 5.1 o PowerShell 7, **Node.js 20.19+ / 22.13+ / 24+** y `ssh` (ya los usan tus scripts de Azure).
- Una cuenta de TestSprite con su **API key** (https://www.testsprite.com → *Settings → API Keys*). El script la pide **oculta** y no la guarda en el repositorio.
- Tus secretos de despliegue en `%USERPROFILE%\.redsolidaria\JBranez-red-solidaria.env` (los deja `Deploy-RedSolidaria.ps1`). De ahí se leen las claves de las cuentas demo; **nunca se imprimen**.
- El CLI se instala solo: `npm install -g @testsprite/testsprite-cli`.

## Qué hace cada fase
| Fase | Acción |
|---|---|
| `Preflight` | Valida Node y el CLI, autentica en TestSprite, comprueba que la app de Azure responde (si no, inicia la VM) y que las 7 cuentas de rol inician sesión por API. |
| `Preparar` | Respaldo de SQL Server por SSH (`BACKUP DATABASE … CHECKSUM`) y **un proyecto de TestSprite por rol** con su entorno (URL + cuenta). |
| `Planificar` | El agente de TestSprite genera las pruebas desde `prd/PRD-Red-Solidaria.md` y `prd/casos.json` (67 casos con entrada y resultado esperado). |
| `Ejecutar` | Corre cada proyecto en la nube y descarga **video + capturas por paso + causa y corrección propuesta** en `evidencias/ronda-N/`. |
| `Informe` | Genera `evidencias/INFORME_PRUEBAS.html` y `resultados.csv`. |

Todo queda además visible en tu **portal de TestSprite** (proyectos «Red Solidaria - …»).

## Ciclo de corrección de errores (lo que pide la rúbrica)
1. `.\qa\Invoke-QA.ps1` → **ronda 1** (línea base). El informe lista los casos fallidos con su captura, causa y corrección propuesta.
2. Corrige el código (rama → Pull Request → CI en verde → despliegue).
3. `.\qa\Invoke-QA.ps1 -Fase Ejecutar,Informe -Ronda 2` → **ronda 2** (regresión). El informe muestra **ANTES → DESPUÉS** con ambas capturas.

## Opciones útiles
```powershell
.\qa\Invoke-QA.ps1 -Solo COO,API          # solo algunos proyectos (PUB ADM COO FIN TSO VOL DON AUD API)
.\qa\Invoke-QA.ps1 -Fase Informe          # regenerar el informe sin volver a ejecutar
.\qa\Invoke-QA.ps1 -ForzarPlan            # regenerar las pruebas con el agente
.\qa\Invoke-QA.ps1 -OmitirRespaldo        # no respaldar la BD (no recomendado)
.\qa\Invoke-QA.ps1 -DryRun                # simulacro con el --dry-run oficial del CLI (sin red ni créditos)
.\qa\Capture-Screens.ps1                  # capturas de pantalla por rol con Playwright (anexos / prototipos)
.\qa\New-Infografia.ps1                   # regenera la infografía de usuarios (docs\infografia\datos.json → PNG + PDF)
```

## Seguridad de las pruebas (producción real)
Respaldo previo · datos con prefijo `QA-` · sin eliminaciones · máximo 2 logins fallidos (no se bloquean cuentas) · sin cambios de contraseña ·
sin descargas de archivos. Las reglas completas están en el PRD (sección 1) y se las pasa al agente en cada conversación.

## Archivos
```
qa/
  Invoke-QA.ps1  QA.psm1  QA.Flow.psm1  QA.Report.psm1  qa.config.psd1     ← automatización
  Capture-Screens.ps1  playwright/capture.mjs                                  ← capturas por rol
  prd/PRD-Red-Solidaria.md  prd/casos.json                                     ← entrada del agente (fuente de verdad)
  prd/matriz-casos-de-prueba.{md,csv}                                          ← matriz documentada para el informe
  evidencias/   .estado/                                                       ← salidas locales (ignoradas por Git)
docs/openapi.yaml                                                              ← contrato de la API (backend/scripts/export_openapi.py)
```

## Si algo falla
| Síntoma | Qué hacer |
|---|---|
| `testsprite setup falló` | API key incorrecta o sin plan activo. Verifica en el portal. |
| Código 13 en `plan` | El agente no está habilitado en tu cuenta: actívalo en el portal o usa la versión de pago. |
| Código 12 | Sin créditos. |
| «Cuentas no utilizables» | La cuenta demo no existe, cambió de clave o está bloqueada (423, espera 15 min). |
| SSH falla en el respaldo | Tu IP cambió: `scripts\Update-RedSolidaria-AzureSSH.ps1`. |
| El agente quedó esperando | Abre la conversación en el portal, aprueba la tarjeta y repite `-Fase Planificar`. |
| Cualquier error | Mira `qa\evidencias\qa.log` (no contiene secretos) y pásamelo. |
