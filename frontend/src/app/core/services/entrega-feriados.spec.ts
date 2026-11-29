import { provideHttpClient } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { TestBed } from '@angular/core/testing';
import { describe, expect, it } from 'vitest';
import { FechaEntrega } from '../models/api.models';
import { EntregaService } from './api.services';

function crear() {
  TestBed.configureTestingModule({ providers: [provideHttpClient(), provideHttpClientTesting()] });
  return { api: TestBed.inject(EntregaService), http: TestBed.inject(HttpTestingController) };
}

describe('EntregaService · API externa de feriados', () => {
  it('verificarFecha consulta GET /api/v1/entregas/verificar-fecha con la fecha como único parámetro', () => {
    const { api, http } = crear();
    let resultado: FechaEntrega | undefined;
    api.verificarFecha('2026-12-25').subscribe((r) => (resultado = r));
    const req = http.expectOne((r) => r.url === '/api/v1/entregas/verificar-fecha');
    expect(req.request.method).toBe('GET');
    expect(req.request.params.get('fecha')).toBe('2026-12-25');
    expect(req.request.params.keys()).toEqual(['fecha']); // privacidad: nada más viaja
    req.flush({ fecha: '2026-12-25', es_feriado: true, nombre: 'Navidad', advertencias: ['El 25/12/2026 es feriado (Navidad).'], disponible: true, fuente: 'Nager.Date' });
    expect(resultado?.es_feriado).toBe(true);
    expect(resultado?.nombre).toBe('Navidad');
    http.verify();
  });

  it('registrar devuelve la entrega con sus advertencias (advertir, no bloquear)', () => {
    const { api, http } = crear();
    let advertencias: string[] = [];
    api.registrar({ id_campana: 1 }).subscribe((r) => (advertencias = r.advertencias));
    const req = http.expectOne('/api/v1/entregas');
    expect(req.request.method).toBe('POST');
    req.flush({ id_entrega: 31, advertencias: ['El 25/12/2026 es feriado (Navidad). Considere reprogramar la entrega.'] }, { status: 201, statusText: 'Created' });
    expect(advertencias).toHaveLength(1);
    http.verify();
  });
});
