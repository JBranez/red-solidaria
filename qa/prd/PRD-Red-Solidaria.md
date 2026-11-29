# PRD — Red Solidaria (para pruebas automatizadas con TestSprite)

**Producto.** Aplicación web para una organización de ayuda social: gestiona campañas, donaciones, gastos, hogares beneficiarios,
necesidades, voluntarios, entregas y retroalimentación. Frontend Angular (Bootstrap 5, responsive) · API FastAPI en `/api/v1` ·
SQL Server (todo el acceso a datos mediante procedimientos almacenados `usp_*`). Desplegado con Docker + Caddy (HTTPS) en una VM de Azure.

**Idioma de la interfaz:** español. Los mensajes de validación aparecen bajo el campo.

## 1. Reglas de seguridad para las pruebas (OBLIGATORIAS)
1. Es un entorno real. **No elimines** datos y **no modifiques** datos que no hayas creado tú.
2. Todo dato que crees debe llevar el prefijo **`QA-`** (por ejemplo `QA-Hogar Prueba`, referencia `QA-DON-001`, detalle `QA-entrega-programada`).
3. **No hagas más de 2 intentos de login fallidos seguidos** con una cuenta real: 5 fallos bloquean la cuenta 15 minutos. Para probar el login inválido usa solo el usuario inexistente `qa.noexiste`.
4. **No cambies contraseñas** ni uses «Cambiar contraseña». No crees ni desactives usuarios.
5. No descargues archivos (exportaciones CSV): las descargas nativas no son verificables. La exportación se prueba solo por API (403/200).
6. No uses las credenciales de una cuenta para otro proyecto/rol. Cada proyecto de prueba tiene su cuenta en el entorno.
7. Nunca escribas contraseñas ni tokens en los pasos de prueba: el inicio de sesión lo provee el entorno.

## 2. Roles y permisos (fuente de verdad para las pruebas de acceso)
| Rol (usuario de prueba) | Puede | NO puede |
|---|---|---|
| **ADMIN** (`admin`) | Todo | — |
| **COORDINADOR** (`coordinacion`) | Campañas (leer/escribir/estado), catálogos, donantes y donaciones (solo leer), gastos (leer y **aprobar**), hogares (**solo leer**) y necesidades (leer y escribir), voluntarios, **entregas (registrar y gestionar)**, retroalimentación, panel, reportes (leer) | Usuarios, auditoría, registrar/verificar donaciones, exportar |
| **FINANZAS** (`finanzas`) | Campañas (leer), donantes (leer y escribir), **donaciones (registrar, verificar, exportar)**, **gastos (registrar)**, panel, reportes | Hogares, necesidades, entregas, voluntarios, aprobar gastos |
| **TRABAJO_SOCIAL** (`trabajo.social`) | Hogares, necesidades, voluntarios (leer), entregas (registrar), **retroalimentación incl. confidencial**, panel | Donaciones, gastos, usuarios, auditoría |
| **VOLUNTARIO** (`voluntario`) | Portal «Mi actividad»: **solo las entregas asignadas a él** (puede confirmarlas), enviar retroalimentación | Todo lo demás; no anula entregas |
| **AUDITOR** (`auditoria`) | **Solo lectura** de casi todo, auditoría y usuarios | Cualquier alta/edición/anulación; catálogos |
| **DONANTE** (`donante`) | Portal «Mi actividad» (sus donaciones) | Todo módulo interno |

Si un usuario abre una ruta sin permiso, la SPA muestra **«Acceso denegado»** (ruta `/acceso-denegado`); sin sesión redirige a `/acceso`.

## 3. Rutas del frontend
Públicas: `/acceso` (login), `/transparencia`. Privadas (requieren permiso): `/panel`, `/mi-actividad`, `/campanas`, `/campanas/:id`, `/donantes`, `/donaciones`,
`/gastos`, `/hogares`, `/necesidades` («Cola de atención»), `/entregas`, `/voluntarios`, `/retroalimentacion`, `/catalogos`, `/usuarios`, `/auditoria`.
Cualquier otra ruta muestra «No encontrado».

## 4. Reglas de negocio relevantes
- **Entregas.** Estados: Programada, Entregada, No realizada, Anulada. «Ya entregada» no admite fecha futura; «Programar» exige fecha de hoy en adelante; la fecha debe caer
  dentro del periodo de la campaña. Cantidad entre 1 y 1000. **Anular o marcar «No realizada» exige motivo.**
- **Advertir, no bloquear.** Duplicados de hogares y entregas repetidas piden confirmación; la falta de consentimiento del hogar se advierte pero no impide entregar ayuda.
- **Donaciones.** Se registran como *Pendiente* y las verifica Finanzas (→ *Confirmada*). Monto > 0.
- **Gastos.** Se registran (*Registrado*) y los aprueba Coordinación (→ *Aprobado*).
- **Autorización a nivel de dato.** Un voluntario solo ve y confirma sus entregas; un donante solo ve sus donaciones.
- **Lockout.** 5 intentos de login fallidos bloquean la cuenta 15 minutos (HTTP 423).

## 5. Funcionalidad nueva: API externa de feriados (Nager.Date)
Al **programar** una entrega, el backend consulta la API pública `date.nager.at` (país PE) para saber si la fecha es feriado.
- Interfaz: si la fecha elegida es feriado se muestra un aviso amarillo (`data-testid="aviso-feriado"`) con el nombre del feriado. **No bloquea** el registro.
- API: `GET /api/v1/entregas/verificar-fecha?fecha=AAAA-MM-DD` → `{fecha, es_feriado, nombre, advertencias[], disponible, fuente}`. Requiere el permiso `entregas:registrar`.
  `disponible=false` significa que la API externa no respondió (o la fecha está fuera del rango año-1…año+2) y la operación continúa sin aviso.
- `POST /api/v1/entregas` devuelve además `advertencias[]`.
- Datos de referencia: **2026-12-25 = Navidad (feriado)**; **2026-12-10 = día laborable**.

## 6. API (resumen del contrato)
Base `/api/v1`. Autenticación: `POST /auth/login` → `{access_token, token_type, expires_in, usuario}`; resto con `Authorization: Bearer <token>`.
Los cuerpos de entrada rechazan campos desconocidos (422). Las listas son paginadas: `{items,total,pagina,tamano}` con `tamano` 1–100.
Errores con cuerpo JSON uniforme (`401` sin/!token, `403` sin permiso, `404`, `409`, `422`, `423` cuenta bloqueada, `503` BD no disponible).
La documentación interactiva (`/docs`, `/openapi.json`) está **desactivada en producción** (404); el contrato completo se adjunta como `openapi.yaml`.
Cabeceras de seguridad en todas las respuestas: `X-Content-Type-Options: nosniff`, `X-Frame-Options: DENY`, `Referrer-Policy: no-referrer`; en `/api/*`: `Cache-Control: no-store`.

## 7. Cómo nombrar las pruebas
Cada caso del documento `matriz-casos-de-prueba.md` tiene un ID (por ejemplo `COO-05`). **El título de cada prueba debe comenzar con su ID** (`COO-05 Aviso de feriado al programar`),
de modo que el informe pueda relacionar cada resultado con su caso. No mezcles casos de otros roles en un mismo proyecto.
