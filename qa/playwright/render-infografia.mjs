// Genera la infografía de usuarios (PNG 2x + PDF de una sola página) desde docs/infografia/plantilla.html y datos.json.
// Uso: node render-infografia.mjs [--datos ruta.json] [--plantilla ruta.html] [--salida carpeta] [--nombre Infografia_Usuarios_HEART]
import { chromium } from 'playwright';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const aqui = path.dirname(fileURLToPath(import.meta.url));
const arg = (n, def) => { const i = process.argv.indexOf('--' + n); return i > 0 ? process.argv[i + 1] : def; };
const datosPath = path.resolve(arg('datos', path.join(aqui, '../../docs/infografia/datos.json')));
const plantilla = path.resolve(arg('plantilla', path.join(aqui, '../../docs/infografia/plantilla.html')));
const salida = path.resolve(arg('salida', path.join(aqui, '../../docs/infografia')));
const nombre = arg('nombre', 'Infografia_Usuarios_HEART');

const datos = JSON.parse(fs.readFileSync(datosPath, 'utf-8'));
fs.mkdirSync(salida, { recursive: true });
const browser = await chromium.launch({ headless: true, ...(process.env.RS_CHROMIUM_PATH ? { executablePath: process.env.RS_CHROMIUM_PATH, args: ['--no-sandbox'] } : {}) });
try {
  const ctx = await browser.newContext({ viewport: { width: 1240, height: 1000 }, deviceScaleFactor: 2 });
  const page = await ctx.newPage();
  await page.addInitScript((d) => { window.__DATOS__ = d; }, datos);
  await page.goto(pathToFileURL(plantilla).href, { waitUntil: 'load' });
  await page.evaluate(() => document.fonts.ready);
  await page.waitForTimeout(400);
  const alto = await page.evaluate(() => Math.ceil(document.documentElement.scrollHeight));
  const png = path.join(salida, nombre + '.png');
  await page.screenshot({ path: png, fullPage: true });
  const pdf = path.join(salida, nombre + '.pdf');
  await page.pdf({ path: pdf, width: '1240px', height: alto + 2 + 'px', printBackground: true, margin: { top: '0', right: '0', bottom: '0', left: '0' }, pageRanges: '1' });
  console.log(`✔ ${png}\n✔ ${pdf}  (1240 × ${alto} px)`);
} finally { await browser.close(); }
