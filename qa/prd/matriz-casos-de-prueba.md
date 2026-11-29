# Matriz de casos de prueba

Generada desde `casos.json`. **67 casos** en 9 proyectos de TestSprite.

## PUB · Visitante (sin sesión) (frontend) — 7 casos

_Páginas públicas, login y protección de rutas privadas._

| ID | Módulo | Caso | Datos de entrada | Resultado esperado |
|---|---|---|---|---|
| PUB-01 | Acceso | La portada sin sesión lleva al formulario de ingreso | Abrir la raíz del sitio (/). | Se redirige a /acceso y se ve el formulario con los campos «Usuario» y «Contraseña» y el botón «Ingresar». |
| PUB-02 | Acceso | Credenciales inválidas no permiten ingresar | Usuario «qa.noexiste» y contraseña «Incorrecta#2026»; pulsar «Ingresar». | Se muestra un mensaje de error y el usuario permanece en /acceso. NO se repite el intento más de 2 veces (evita bloqueos). |
| PUB-03 | Acceso | Campos vacíos muestran validación | Pulsar «Ingresar» sin escribir nada. | Se indican como obligatorios el usuario y la contraseña; no se envía la solicitud. |
| PUB-04 | Transparencia | La página pública de transparencia es accesible sin sesión | Abrir /transparencia. | Carga sin pedir login y muestra el resumen público (campañas y cifras agregadas) sin datos personales. |
| PUB-05 | Seguridad | Una ruta privada sin sesión exige ingresar | Abrir directamente /donaciones, /hogares y /usuarios. | Cada ruta redirige a /acceso; no se muestra ningún dato. |
| PUB-06 | Navegación | Ruta inexistente muestra página de no encontrado | Abrir /ruta-que-no-existe. | Se muestra la página «No encontrado» con enlace para volver. |
| PUB-07 | Responsive | El formulario de ingreso es usable en móvil | Ver /acceso con un ancho de 375 px. | Los campos y el botón son visibles sin desplazamiento horizontal (diseño Bootstrap responsive). |

## ADM · ADMIN (frontend) — 6 casos

_Administrador: todos los módulos, usuarios y roles, auditoría y catálogos._

| ID | Módulo | Caso | Datos de entrada | Resultado esperado |
|---|---|---|---|---|
| ADM-01 | Acceso | El administrador ingresa y ve el Panel | Ingresar con la cuenta del entorno. | Se muestra el Panel con indicadores (KPIs) y el menú lateral. |
| ADM-02 | Menú | El menú del administrador incluye todas las secciones | Revisar el menú. | Figuran Campañas, Donantes, Donaciones, Gastos, Hogares, Cola de atención, Entregas, Voluntarios, Retroalimentación, Catálogos, Usuarios y roles y Auditoría. |
| ADM-03 | Usuarios | Listado de usuarios y matriz de roles | Abrir «Usuarios y roles». | Se listan usuarios con su rol (ADMIN, COORDINADOR, FINANZAS, TRABAJO_SOCIAL, VOLUNTARIO, AUDITOR, DONANTE) y se puede ver la matriz de permisos. |
| ADM-04 | Auditoría | La bitácora registra la actividad | Abrir «Auditoría» y filtrar por entidad o acción. | Se listan eventos (por ejemplo LOGIN) con fecha, usuario, acción y entidad; los filtros reducen la lista. |
| ADM-05 | Catálogos | Acceso a catálogos (categorías, sectores) | Abrir «Catálogos». | Se listan categorías y sectores con su estado activo/inactivo. |
| ADM-06 | Sesión | Cerrar sesión devuelve al ingreso | Pulsar «Salir/Cerrar sesión». | Se vuelve a /acceso y, al retroceder, las páginas privadas ya no muestran datos. |

## COO · COORDINADOR (frontend) — 11 casos

_Campañas, hogares, necesidades, entregas (incluye aviso de feriado), voluntarios._

| ID | Módulo | Caso | Datos de entrada | Resultado esperado |
|---|---|---|---|---|
| COO-01 | Acceso | Ingreso y Panel de coordinación | Ingresar con la cuenta del entorno. | Se muestra el Panel; el menú incluye Campañas, Donaciones (lectura), Gastos, Hogares, Cola de atención, Entregas, Voluntarios y Retroalimentación. |
| COO-02 | RBAC | No tiene acceso a Usuarios ni Auditoría | Abrir directamente /usuarios y /auditoria. | Se muestra «Acceso denegado» (o redirección) y no se listan datos. |
| COO-03 | Hogares | Listado de hogares con búsqueda | Abrir «Hogares» y buscar por un apellido que aparezca en la lista. | La lista se filtra y muestra solo coincidencias; los datos sensibles siguen la política del rol. |
| COO-04 | Entregas | Programar una entrega válida | En «Entregas» > Registrar: elegir campaña activa, hogar, voluntario; fecha = hoy o posterior dentro del periodo de la campaña; cantidad 3; situación «Programar»; detalle «QA-entrega-programada». | Se confirma «Entrega programada.» y la entrega aparece en la lista con estado Programada. |
| COO-05 | Entregas + API externa | Aviso de feriado al programar (consumo de la API Nager.Date) | En «Entregas» > Registrar: situación «Programar» y fecha 2026-12-25. No es necesario guardar. | Aparece un aviso amarillo (data-testid=aviso-feriado) que indica que el 2026-12-25 es feriado (Navidad) y que se puede registrar igualmente. El botón «Registrar» NO se bloquea. |
| COO-06 | Entregas + API externa | Un día normal no muestra aviso | Igual que COO-05 pero con fecha 2026-12-10. | No aparece el aviso de feriado. |
| COO-07 | Entregas | Validación: entrega ya realizada con fecha futura | Situación «Ya entregada» y fecha de mañana. | Error en el campo fecha: una entrega ya realizada no puede tener fecha futura; no se guarda. |
| COO-08 | Entregas | Validación de cantidad | Cantidad 0 y luego 1001. | Se muestran «Mínimo 1 unidad.» y «Máximo 1000 unidades por entrega.»; no se envía el formulario. |
| COO-09 | Entregas | Anular una entrega exige motivo | Abrir una entrega Programada (la creada en COO-04) y elegir «Anular» sin motivo; luego con motivo «QA-prueba». | Sin motivo se solicita el motivo; con motivo pasa a estado Anulada. |
| COO-10 | Necesidades | La cola de atención muestra necesidades por prioridad | Abrir «Cola de atención». | Se listan necesidades abiertas con urgencia (Crítica/Alta/Media/Baja) y días de espera, ordenadas por prioridad. |
| COO-11 | Campañas | Listado y detalle de campaña | Abrir «Campañas» y entrar al detalle de una. | Se ve el detalle con metas, avance de recaudación y entregas; el avance es coherente (no supera lo registrado). |

## FIN · FINANZAS (frontend) — 6 casos

_Donantes, donaciones y gastos; sin acceso a hogares ni entregas._

| ID | Módulo | Caso | Datos de entrada | Resultado esperado |
|---|---|---|---|---|
| FIN-01 | Acceso | Ingreso y menú de finanzas | Ingresar con la cuenta del entorno. | Menú con Donantes, Donaciones y Gastos; sin Hogares, Entregas ni Voluntarios. |
| FIN-02 | RBAC | No accede a Hogares ni Entregas | Abrir directamente /hogares y /entregas. | «Acceso denegado» (o redirección); sin datos. |
| FIN-03 | Donaciones | Registrar una donación pendiente | En «Donaciones» > Registrar: donante existente, campaña activa, fecha de hoy, monto 10.00, método de pago existente, referencia «QA-DON-001». | La donación se registra con estado Pendiente y aparece en la lista. |
| FIN-04 | Donaciones | Verificar (confirmar) una donación pendiente | Abrir la donación QA-DON-001 y confirmarla. | El estado cambia a Confirmada y deja de contarse como «por verificar». |
| FIN-05 | Donaciones | Validación de monto | Intentar registrar una donación con monto 0 y con monto negativo. | Se rechaza con mensaje de validación; no se crea. |
| FIN-06 | Gastos | Registrar un gasto queda pendiente de aprobación | En «Gastos» > Registrar: concepto «QA-gasto», tipo Otro, monto 5.00. | Se crea con estado Registrado y NO existe la acción «Aprobar» para este rol (solo coordinación aprueba). |

## TSO · TRABAJO_SOCIAL (frontend) — 6 casos

_Hogares, necesidades, retroalimentación confidencial; sin finanzas._

| ID | Módulo | Caso | Datos de entrada | Resultado esperado |
|---|---|---|---|---|
| TSO-01 | Acceso | Ingreso y menú de trabajo social | Ingresar con la cuenta del entorno. | Menú con Hogares, Cola de atención, Entregas, Voluntarios y Retroalimentación; sin Donaciones ni Gastos. |
| TSO-02 | RBAC | No accede a Donaciones ni Gastos | Abrir directamente /donaciones y /gastos. | «Acceso denegado» (o redirección); sin datos. |
| TSO-03 | Hogares | Registrar un hogar beneficiario | «Hogares» > Nuevo: nombre «QA-Hogar Prueba», sector existente, integrantes 4, resto de campos obligatorios con datos ficticios. | El hogar se crea y aparece al buscarlo por «QA-Hogar». |
| TSO-04 | Hogares | Validación de campos obligatorios del hogar | Intentar guardar el formulario de hogar vacío. | Se marcan los campos obligatorios y no se guarda. |
| TSO-05 | Necesidades | Registrar una necesidad para un hogar | Para QA-Hogar Prueba: categoría existente, urgencia Alta, descripción «QA-necesidad». | La necesidad aparece en la cola de atención con urgencia Alta. |
| TSO-06 | Retroalimentación | Ve la retroalimentación, incluida la confidencial | Abrir «Retroalimentación». | Se listan consultas, sugerencias y quejas con su estado y fecha límite. |

## VOL · VOLUNTARIO (frontend) — 6 casos

_Portal del voluntario: solo sus entregas asignadas._

| ID | Módulo | Caso | Datos de entrada | Resultado esperado |
|---|---|---|---|---|
| VOL-01 | Acceso | Ingreso lleva a «Mi actividad» | Ingresar con la cuenta del entorno. | Se muestra el portal «Mi actividad» (no el Panel administrativo). |
| VOL-02 | Entregas | Solo ve sus entregas asignadas | Revisar la lista de entregas del portal. | Todas las entregas listadas muestran como voluntario al usuario actual. |
| VOL-03 | Entregas | Confirma una entrega programada propia | Abrir una entrega Programada asignada y marcarla «Entregada». | El estado pasa a Entregada. |
| VOL-04 | RBAC | No accede a módulos administrativos | Abrir /hogares, /donaciones, /usuarios y /auditoria. | «Acceso denegado» (o redirección) en cada caso; el menú no los muestra. |
| VOL-05 | Entregas | No puede anular entregas | Revisar las acciones disponibles sobre una entrega. | No existe la opción «Anular». |
| VOL-06 | Retroalimentación | Puede enviar retroalimentación | Enviar un mensaje «QA-sugerencia» con calificación 5 si el formulario lo permite. | Se confirma el envío. |

## DON · DONANTE (frontend) — 3 casos

_Portal del donante: solo su actividad._

| ID | Módulo | Caso | Datos de entrada | Resultado esperado |
|---|---|---|---|---|
| DON-01 | Acceso | Ingreso lleva al portal del donante | Ingresar con la cuenta del entorno. | Se muestra «Mi actividad» con sus donaciones. |
| DON-02 | RBAC | No accede a módulos internos | Abrir /donaciones, /hogares y /entregas. | «Acceso denegado» (o redirección); sin datos de otros donantes. |
| DON-03 | Privacidad | Solo ve su propia información | Revisar el contenido de «Mi actividad». | Solo aparecen donaciones del propio donante; no hay datos de hogares beneficiarios. |

## AUD · AUDITOR (frontend) — 4 casos

_Solo lectura: panel, auditoría, usuarios; sin botones de escritura._

| ID | Módulo | Caso | Datos de entrada | Resultado esperado |
|---|---|---|---|---|
| AUD-01 | Acceso | Ingreso y Panel del auditor | Ingresar con la cuenta del entorno. | Se muestra el Panel; el menú incluye Auditoría y Usuarios (lectura). |
| AUD-02 | Auditoría | Consulta la bitácora | Abrir «Auditoría». | Se listan eventos; es de solo lectura. |
| AUD-03 | Solo lectura | No ve botones de escritura | Abrir Donaciones, Hogares y Entregas. | No existen acciones «Registrar/Nuevo/Editar/Anular» para este rol. |
| AUD-04 | RBAC | No accede a Catálogos | Abrir /catalogos. | «Acceso denegado» (o redirección). |

## API · COORDINADOR (backend) — 18 casos

_API REST /api/v1: autenticación, RBAC, validaciones, entregas, API externa de feriados._

| ID | Módulo | Caso | Datos de entrada | Resultado esperado |
|---|---|---|---|---|
| API-01 | Salud | Liveness y readiness | GET /health y GET /health/db (sin token). | 200 con {estado:'ok'}; /health/db devuelve {estado:'ok', base_de_datos:'disponible'}. |
| API-02 | Autenticación | Login con credenciales inexistentes | POST /api/v1/auth/login con {username:'qa.noexiste', password:'Incorrecta#2026'} (una sola vez). | 401 con cuerpo de error uniforme (código y mensaje); sin access_token. |
| API-03 | Autenticación | Login con cuerpo inválido | POST /api/v1/auth/login con un campo desconocido {username:'a', password:'b', extra:1}. | 422: los campos desconocidos se rechazan (extra=forbid). |
| API-04 | Autenticación | Endpoint protegido sin token | GET /api/v1/auth/me y GET /api/v1/entregas sin cabecera Authorization. | 401 en ambos. |
| API-05 | Autenticación | Sesión válida devuelve usuario y permisos | GET /api/v1/auth/me con la credencial del entorno. | 200; rol COORDINADOR; permisos incluye entregas:registrar y no incluye usuarios:leer. |
| API-06 | RBAC | Rol sin permiso recibe 403 | GET /api/v1/usuarios, GET /api/v1/auditoria y POST /api/v1/donaciones (cuerpo mínimo válido). | 403 en los tres (el rol COORDINADOR no tiene esos permisos). |
| API-07 | Validación | Paginación acotada | GET /api/v1/entregas?tamano=101 y ?pagina=0. | 422 en ambos; con tamano=5 devuelve 200 con items<=5, total, pagina y tamano. |
| API-08 | Validación | Filtro desconocido rechazado | GET /api/v1/entregas?filtro_inexistente=1. | 422 (los parámetros desconocidos no se ignoran). |
| API-09 | API externa | Fecha feriado detectada con la API Nager.Date | GET /api/v1/entregas/verificar-fecha?fecha=2026-12-25. | 200; es_feriado=true; nombre='Navidad'; fuente='Nager.Date'; disponible=true; advertencias no vacío. |
| API-10 | API externa | Día normal sin advertencia | GET /api/v1/entregas/verificar-fecha?fecha=2026-12-10. | 200; es_feriado=false; advertencias=[]; disponible=true. |
| API-11 | API externa | Validación de la fecha consultada | GET /api/v1/entregas/verificar-fecha?fecha=no-es-fecha, sin parámetro, y con fecha del año 2099. | 422 para fecha inválida o ausente; 200 con disponible=false para 2099 (fuera del rango permitido, sin llamar a la API externa). |
| API-12 | API externa | La verificación exige token | GET /api/v1/entregas/verificar-fecha?fecha=2026-12-25 sin token. | 401. |
| API-13 | Entregas | Validaciones del alta de entregas | POST /api/v1/entregas con cantidad 0, con cantidad 1001 y con un campo desconocido. | 422 en los tres casos; no se crea ninguna entrega. |
| API-14 | Entregas + API externa | Advertir, no bloquear | Tomar ids válidos de GET /campanas, /beneficiarios y /voluntarios; POST /api/v1/entregas Programada con detalle «QA-api-feriado» y fecha de un feriado dentro del periodo de la campaña si existe. | 201 y la respuesta incluye 'advertencias' (con el nombre del feriado). Si ninguna campaña cubre un feriado, validar que 'advertencias' existe y es una lista. |
| API-15 | Autorización | Exportación CSV restringida | GET /api/v1/entregas/export. | 403 para COORDINADOR (requiere reportes:exportar). |
| API-16 | Seguridad | Cabeceras de seguridad | GET /api/v1/entregas?tamano=1. | Cabeceras X-Content-Type-Options: nosniff, X-Frame-Options: DENY, Referrer-Policy: no-referrer y Cache-Control: no-store. |
| API-17 | Seguridad | La documentación interactiva está apagada en producción | GET /openapi.json y GET /docs. | 404 en ambos. |
| API-18 | Seguridad | Resistencia a inyección SQL en filtros | GET /api/v1/entregas?q=' OR 1=1 -- | Nunca 500; la respuesta es 200 (sin resultados) o 422: el parámetro viaja enlazado al procedimiento almacenado. |
