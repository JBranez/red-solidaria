// Capturas de pantalla por rol de Red Solidaria para los anexos del informe (prototipos / evidencias).
// Variables: RS_BASE_URL, RS_OUT_DIR, RS_CREDS_JSON = [{clave,usuario,clave_acceso}], RS_CHROMIUM_PATH (opcional, solo pruebas del kit).
// Mejor esfuerzo: un fallo en una pantalla se registra en index.json y se continúa con las demás.
import { chromium } from 'playwright';
import fs from 'node:fs';
import path from 'node:path';

const BASE = (process.env.RS_BASE_URL || '').replace(/\/$/, '');
const OUT = process.env.RS_OUT_DIR || './capturas';
const CREDS = JSON.parse(process.env.RS_CREDS_JSON || '[]');
if (!BASE) { console.error('Falta RS_BASE_URL'); process.exit(2); }

const ROLES = {
  PUB: { etiqueta: 'visitante', rutas: [['/acceso', 'acceso-login'], ['/transparencia', 'transparencia-publica']] },
  ADM: { etiqueta: 'admin', rutas: [['/panel', 'panel'], ['/campanas', 'campanas'], ['/donaciones', 'donaciones'], ['/hogares', 'hogares'], ['/entregas', 'entregas'], ['/usuarios', 'usuarios-y-roles'], ['/auditoria', 'auditoria'], ['/catalogos', 'catalogos']] },
  COO: { etiqueta: 'coordinacion', rutas: [['/panel', 'panel'], ['/campanas', 'campanas'], ['/hogares', 'hogares'], ['/necesidades', 'cola-de-atencion'], ['/entregas', 'entregas'], ['/voluntarios', 'voluntarios'], ['/usuarios', 'acceso-denegado-usuarios']], feriado: true, movil: '/entregas' },
  FIN: { etiqueta: 'finanzas', rutas: [['/panel', 'panel'], ['/donantes', 'donantes'], ['/donaciones', 'donaciones'], ['/gastos', 'gastos'], ['/hogares', 'acceso-denegado-hogares']] },
  TSO: { etiqueta: 'trabajo-social', rutas: [['/panel', 'panel'], ['/hogares', 'hogares'], ['/necesidades', 'cola-de-atencion'], ['/retroalimentacion', 'retroalimentacion'], ['/donaciones', 'acceso-denegado-donaciones']] },
  VOL: { etiqueta: 'voluntario', rutas: [['/mi-actividad', 'mi-actividad'], ['/hogares', 'acceso-denegado-hogares']] },
  DON: { etiqueta: 'donante', rutas: [['/mi-actividad', 'mi-actividad'], ['/donaciones', 'acceso-denegado-donaciones']] },
  AUD: { etiqueta: 'auditor', rutas: [['/panel', 'panel'], ['/auditoria', 'auditoria'], ['/usuarios', 'usuarios-lectura']] },
};

const index = [];
const log = (ok, rol, nombre, extra = '') => { index.push({ rol, nombre, ok, extra }); console.log(`${ok ? ' ✔' : ' ✘'} ${rol}/${nombre} ${extra}`); };
const settle = async (page) => { try { await page.waitForLoadState('networkidle', { timeout: 12000 }); } catch { /* SPA con sondeos */ } await page.waitForTimeout(500); };

async function shot(page, dir, nombre, rol) {
  try { await settle(page); const f = path.join(dir, `${nombre}.png`); await page.screenshot({ path: f }); log(true, rol, nombre); }
  catch (e) { log(false, rol, nombre, String(e.message).split('\n')[0]); }
}

async function login(page, usuario, clave) {
  await page.goto(`${BASE}/acceso`, { waitUntil: 'domcontentloaded' });
  await page.locator('input[autocomplete="username"]').first().fill(usuario);
  await page.locator('input[autocomplete="current-password"]').first().fill(clave);
  await page.getByRole('button', { name: /ingresar/i }).first().click();
  await page.waitForURL((u) => !u.pathname.startsWith('/acceso'), { timeout: 25000 });
  await settle(page);
}

async function capturaFeriado(page, dir, rol) {
  try {
    await page.goto(`${BASE}/entregas`, { waitUntil: 'domcontentloaded' }); await settle(page);
    await page.getByRole('button', { name: /registrar entrega|registrar|nueva|nuevo|programar/i }).first().click();
    // El formulario se abre en un diálogo; la tabla también tiene filtros de fecha, por eso se acota el selector.
    const dlg = page.locator('[role="dialog"], .offcanvas.show, .modal.show').first();
    await dlg.waitFor({ timeout: 10000 });
    // El formulario arranca en «Ya entregada»; el aviso de feriado solo aplica al PROGRAMAR una entrega.
    // Se completan campaña, hogar y voluntario para que la captura no muestre errores de «campo obligatorio».
    for (const sel of await dlg.locator('select').all()) {
      const primera = await sel.evaluate((e) => e.options[0]?.text || '');
      if (/seleccione/i.test(primera)) await sel.selectOption({ index: 1 });
    }
    await dlg.locator('input[type="number"]').first().fill('3');
    await dlg.locator('select:has(option[value="Programada"])').first().selectOption('Programada');
    const fecha = dlg.locator('input[type="date"]').first();
    await fecha.waitFor({ timeout: 10000 });
    await fecha.fill('2026-12-25');
    await dlg.locator('[data-testid="aviso-feriado"]').waitFor({ timeout: 10000 });
    await shot(page, dir, 'entregas-aviso-feriado-2026-12-25', rol);
    await fecha.fill('2026-12-10');
    await page.waitForTimeout(1200);
    await shot(page, dir, 'entregas-sin-aviso-2026-12-10', rol);
  } catch (e) { log(false, rol, 'entregas-aviso-feriado', String(e.message).split('\n')[0]); }
}

const launchOpts = { headless: true, ...(process.env.RS_CHROMIUM_PATH ? { executablePath: process.env.RS_CHROMIUM_PATH, args: ['--no-sandbox'] } : {}) };
const browser = await chromium.launch(launchOpts);
try {
  for (const [clave, def] of Object.entries(ROLES)) {
    const cred = CREDS.find((c) => c.clave === clave);
    if (clave !== 'PUB' && !cred) { log(false, def.etiqueta, '(sin credenciales)', 'se omite el rol'); continue; }
    const dir = path.join(OUT, def.etiqueta); fs.mkdirSync(dir, { recursive: true });
    const ctx = await browser.newContext({ viewport: { width: 1366, height: 768 }, locale: 'es-PE' });
    const page = await ctx.newPage();
    try {
      if (clave !== 'PUB') await login(page, cred.usuario, cred.clave_acceso);
      for (const [ruta, nombre] of def.rutas) { try { await page.goto(`${BASE}${ruta}`, { waitUntil: 'domcontentloaded' }); } catch (e) { log(false, def.etiqueta, nombre, String(e.message).split('\n')[0]); continue; } await shot(page, dir, nombre, def.etiqueta); }
      if (def.feriado) await capturaFeriado(page, dir, def.etiqueta);
      if (def.movil) {
        const mctx = await browser.newContext({ viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true, deviceScaleFactor: 2, locale: 'es-PE' });
        const mp = await mctx.newPage();
        try { await login(mp, cred.usuario, cred.clave_acceso); await mp.goto(`${BASE}${def.movil}`, { waitUntil: 'domcontentloaded' }); await shot(mp, dir, 'movil-entregas-390px', def.etiqueta); }
        catch (e) { log(false, def.etiqueta, 'movil', String(e.message).split('\n')[0]); }
        await mctx.close();
      }
    } catch (e) { log(false, def.etiqueta, '(sesión)', String(e.message).split('\n')[0]); }
    await ctx.close();
  }
} finally { await browser.close(); }
fs.mkdirSync(OUT, { recursive: true });
fs.writeFileSync(path.join(OUT, 'index.json'), JSON.stringify({ base: BASE, fecha: new Date().toISOString(), capturas: index }, null, 1));
const ok = index.filter((i) => i.ok).length;
console.log(`\nCapturas: ${ok} correctas, ${index.length - ok} con incidencias → ${path.resolve(OUT)}`);
