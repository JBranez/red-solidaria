# Red Solidaria

Plataforma web para gestionar **donaciones, campañas, hogares beneficiarios, voluntarios y entregas** de ayuda social: de quien dona a quien recibe, con trazabilidad y rendición de cuentas.

> **Datos de ejemplo:** los CSV incluidos son fixtures sintéticos para demostración y pruebas. No publiques exportaciones reales ni capturas con datos personales.

## Lo esencial
- **Base de datos auditada y mejorada** (SQL Server): 18 tablas, 53 procedimientos, 4 vistas. → [AUDITORIA_BD.md](docs/AUDITORIA_BD.md)
- **Backend** FastAPI + pyodbc: solo procedimientos almacenados, cuenta de aplicación con **mínimo privilegio**, JWT revocable, RBAC de 36 permisos.
- **Frontend** Angular 22 (Signals, **Signal Forms**), Bootstrap 5.3.8 con la piel *Zephyr*; gráficos SVG propios.
- **Portal público de transparencia** (solo agregados, sectores pequeños suprimidos) y portales de donante y voluntario.
- **402 + 36 pruebas** documentadas. → [PRUEBAS.md](docs/PRUEBAS.md) (incluye *lo que no se pudo verificar*).
- **GitHub Actions:** workflow de CI para backend, frontend y build en cada Pull Request a `main` (`.github/workflows/ci.yml`).

## Inicio rápido (Windows)
```powershell
Set-ExecutionPolicy -Scope Process Bypass
.\setup.ps1      # .env con secretos aleatorios, dependencias, base de datos y datos
.\run.ps1        # http://localhost:4200  ·  API/docs: http://localhost:8000/docs
```
Usuario `admin`; la contraseña está en `.env` (`SEED_ADMIN_PASSWORD`). Requisitos y solución de problemas: [INSTALACION.md](docs/INSTALACION.md).

## Estructura
```
database/   01…10_*.sql (esquema, índices, vistas, procedimientos, permisos, referencia) · datos/ (fixtures sintéticos CSV) · legacy/ (modelo inicial de referencia; no necesario para ejecutar la versión actual)
backend/    app/{apis,schemas,services,repositories,db,core} · scripts/ (init_db, seed, check_db) · tests/
frontend/   src/app/{core,shared,layout,features}
docs/       AUDITORIA_BD · MODELO_DATOS · ARQUITECTURA · API · DECISIONES · ALCANCE_FUNCIONAL · INSTALACION · PRUEBAS · CREDITOS
setup.ps1 · run.ps1 · database.ps1 · scripts/Publish-RedSolidaria.ps1 · scripts/Merge-RedSolidariaPhase.ps1 · scripts/Deploy-RedSolidaria.ps1 · .github/workflows/ci.yml · .github/workflows/deploy.yml
```

## Despliegue con Docker

La solución incluye `docker-compose.yml`: SQL Server 2022, inicialización automática, FastAPI, Angular/Nginx y Caddy con HTTPS. Para desplegar en un VPS público, sigue [DESPLIEGUE_DOCKER.md](docs/DESPLIEGUE_DOCKER.md) y ejecuta `scripts/Publish-RedSolidaria.ps1`, `scripts/Merge-RedSolidariaPhase.ps1` y `scripts/Deploy-RedSolidaria.ps1` desde PowerShell. No se publica el puerto SQL a Internet.

## Arquitectura y validación
- [Arquitectura](docs/ARQUITECTURA.md): responsabilidades de Angular, FastAPI y SQL Server.
- [Revisión de rúbrica](docs/REVISION_RUBRICA.md): evidencias, brechas y plan de cierre.
- [Despliegue](docs/DESPLIEGUE.md): topología y pasos de publicación.
- [Sustentación](docs/SUSTENTACION.md): respuestas para la defensa técnica.

## Qué mirar primero
1. [docs/AUDITORIA_BD.md](docs/AUDITORIA_BD.md): 17 hallazgos de estructura y 6 de datos, con su corrección.
2. [docs/MODELO_DATOS.md](docs/MODELO_DATOS.md): diagrama, reglas que impone el motor y ciclos de vida.
3. [docs/ALCANCE_FUNCIONAL.md](docs/ALCANCE_FUNCIONAL.md): qué se implementó del análisis funcional, indicadores y matriz de permisos.

## Límites honestos
Los procedimientos SQL se validaron por sintaxis, coherencia y contrato, **pero no se ejecutaron en una instancia de SQL Server** (ver [PRUEBAS.md](docs/PRUEBAS.md)); los scripts `.ps1` no se corrieron en Windows. Inventario/artículos, presupuesto por partidas, notificaciones por correo y MFA están en el *roadmap*, no implementados.


## Despliegue Azure for Students

Consulta [docs/DESPLIEGUE_AZURE_FOR_STUDENTS.md](docs/DESPLIEGUE_AZURE_FOR_STUDENTS.md) para el procedimiento completo de PowerShell: iniciar sesión en Azure, obtener los identificadores propios de la suscripción, validar regiones/cuotas, aprovisionar Ubuntu x64, desplegar SQL Server 2022 en Docker y verificar la URL HTTPS.

`SubscriptionId` y `TenantId` son identificadores GUID de tu cuenta, no códigos universales. `scripts/Connect-RedSolidaria-Azure.ps1` selecciona la suscripción habilitada y guarda el registro local. `scripts/Test-RedSolidaria-Azure.ps1` es una comprobación de solo lectura; no crea recursos.

Si `.git/redsolidaria-publish-state.json` falta, `scripts/Repair-RedSolidariaPublishState.ps1` reconstruye el estado de Day1 solo después de comprobar que GitHub tiene PR #1 y #2 fusionadas. No repitas Day1.

## Produccion activa

- URL: https://redsolidaria-jbranez.chilecentral.cloudapp.azure.com
- VM `vm-redsolidaria`, region `chilecentral`, `Standard_B2as_v2` (2 vCPU/8 GiB), Ubuntu 22.04.
- Angular, FastAPI, SQL Server 2022 y Caddy estan activos en Docker Compose. HTTPS validado con TLS publico.
- Verificados desde fuera: frontend 200, `/health/db` 200, login 200 y TCP/1433 cerrado.
- Revisar [PROGRESS.md](../PROGRESS.md), [NEXT_STEPS.md](../NEXT_STEPS.md) y [DESPLIEGUE_AZURE_FOR_STUDENTS.md](DESPLIEGUE_AZURE_FOR_STUDENTS.md) para estado y operacion.

## Conectar desde otra PC a SQL Server por SSMS

En Windows 10/11, abre Windows PowerShell 5.1 y pega este bloque. El bootstrap instala [Azure CLI](https://learn.microsoft.com/en-us/cli/azure/install-azure-cli-windows) y [SSMS 22](https://learn.microsoft.com/en-us/ssms/install/command-line-parameters) desde los paquetes oficiales de Microsoft con `winget`; instala [Windows OpenSSH Client](https://learn.microsoft.com/en-us/windows-server/administration/openssh/openssh_install_firstuse) como capacidad de Windows y solicita UAC solo para esas instalaciones. Despues vuelve a la sesion normal, inicia el acceso de Azure CLI en el navegador y prepara el tunel SSH y SSMS.

```powershell
$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$script = Join-Path $env:TEMP 'Bootstrap-Connect-RedSolidaria-SSMS.ps1'
$url = 'https://raw.githubusercontent.com/JBranez/red-solidaria/main/scripts/Bootstrap-Connect-RedSolidaria-SSMS.ps1'
Invoke-WebRequest -Uri $url -OutFile $script
Unblock-File -LiteralPath $script
& $script
```

Si falta `winget` (App Installer), el bootstrap abre Microsoft Store para instalarlo; luego vuelve a pegar el bloque. Si Windows requiere reinicio para agregar OpenSSH, reinicia y repite. Las instalaciones pueden requerir conexion a Internet y permisos de administrador.

El flujo comprueba el tenant y la suscripcion configurados, registra en Azure unicamente la llave SSH publica de esta PC, limita SSH a la IP publica actual y abre SSMS con servidor, base `RedSolidaria` y usuario `sa` preparados. Fuerza el inicio de sesion interactivo por navegador (o el flujo de codigo de dispositivo si Windows no puede abrirlo) cuando la sesion no exista o pertenezca a otro tenant. La configuracion y sesion de Azure CLI para este conector quedan aisladas en `%LOCALAPPDATA%\\RedSolidaria-Connect\\AzureConfig`. Completa ahi el acceso y MFA. SSMS pedira la contrasena SQL de `sa`: iniciar sesion en Azure no proporciona esa contrasena. No la pegues en PowerShell ni la guardes en el script. Manten abierto el tunel mientras uses SSMS.

La llave privada queda en `$HOME\.ssh\redsolidaria_university`; no la compartas ni la subas al repositorio. La llave publica permanece autorizada en la VM para conexiones futuras desde esa PC. Para soporte manual, ejecuta `scripts/Connect-RedSolidaria-SSMS.ps1` desde una copia local que tenga Azure CLI, Windows OpenSSH Client y SSMS 20 o posterior instalados.
