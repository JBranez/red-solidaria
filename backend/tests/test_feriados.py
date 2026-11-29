"""Integración con la API externa de feriados (Nager.Date).

Ninguna prueba sale a Internet: el transporte HTTP se sustituye por `httpx.MockTransport`.
Cubre: detección, caché, caché de fallos, «stale-if-error», degradación elegante, privacidad (solo año y país),
rango de años, validación de configuración y el comportamiento «advertir, no bloquear» en la API.
"""
from __future__ import annotations

from datetime import date, datetime

import httpx
import pytest

from app.apis.deps import get_feriados
from app.core.config import Settings
from app.integrations import feriados as mod
from app.integrations.feriados import ConsultaFecha, FeriadosClient, SinFeriados

HOY = date(2026, 11, 23)
AHORA = datetime(2026, 11, 14, 10, 0)

FERIADOS_PE_2026 = [
    {"date": "2026-07-28", "localName": "Fiestas Patrias", "name": "Independence Day", "countryCode": "PE", "global": True},
    {"date": "2026-07-29", "localName": "Fiestas Patrias", "name": "Independence Day", "countryCode": "PE", "global": True},
    {"date": "2026-12-25", "localName": "Navidad", "name": "Christmas Day", "countryCode": "PE", "global": True},
    {"date": "2026-08-30", "localName": "Fiesta regional de prueba", "name": "Regional", "countryCode": "PE", "global": False},
]


class Reloj:
    def __init__(self) -> None:
        self.t = 1000.0

    def __call__(self) -> float:
        return self.t


class Servidor:
    """API externa simulada: cuenta las peticiones y permite programar la respuesta."""

    def __init__(self, respuesta=None) -> None:
        self.peticiones: list[httpx.Request] = []
        self.respuesta = respuesta if respuesta is not None else (lambda req: httpx.Response(200, json=FERIADOS_PE_2026))

    def __call__(self, request: httpx.Request) -> httpx.Response:
        self.peticiones.append(request)
        r = self.respuesta
        resultado = r(request) if callable(r) else r
        if isinstance(resultado, BaseException):
            raise resultado
        return resultado


def cliente(servidor: Servidor, reloj: Reloj | None = None, **kw) -> FeriadosClient:
    return FeriadosClient(base_url="https://api.simulada.test/api/v3", pais="pe", transport=httpx.MockTransport(servidor),
                          reloj=reloj or Reloj(), hoy=lambda: HOY, **kw)


# ---------------------------------------------------------------- cliente: lógica
def test_detecta_un_feriado_y_redacta_la_advertencia():
    r = cliente(Servidor()).consultar(date(2026, 12, 25))
    assert (r.es_feriado, r.nombre, r.disponible, r.fuente) == (True, "Navidad", True, "Nager.Date")
    assert r.advertencias == ["El 25/12/2026 es feriado (Navidad). Considere reprogramar la entrega."]


def test_un_dia_normal_no_genera_advertencia():
    r = cliente(Servidor()).consultar(date(2026, 12, 10))
    assert (r.es_feriado, r.disponible, r.advertencias) == (False, True, [])


def test_ignora_feriados_regionales():
    assert cliente(Servidor()).consultar(date(2026, 8, 30)).es_feriado is False


def test_la_cache_evita_llamadas_repetidas_y_cada_anio_se_consulta_una_vez():
    srv = Servidor()
    c = cliente(srv)
    c.consultar(date(2026, 12, 25))
    c.consultar(date(2026, 7, 28))
    c.consultar(date(2026, 1, 5))
    assert len(srv.peticiones) == 1
    c.consultar(date(2027, 1, 1))
    assert len(srv.peticiones) == 2


def test_privacidad_solo_viaja_el_anio_y_el_pais():
    srv = Servidor()
    cliente(srv).consultar(date(2026, 12, 25))
    req = srv.peticiones[0]
    assert req.url.path == "/api/v3/PublicHolidays/2026/PE"
    assert req.url.query == b"" and req.content == b""
    assert "authorization" not in {k.lower() for k in req.headers}
    assert req.method == "GET"


@pytest.mark.parametrize("respuesta", [
    httpx.Response(500),
    httpx.Response(404),
    httpx.Response(200, content=b"<html>no es json</html>"),
    httpx.Response(200, json={"error": "formato inesperado"}),
    httpx.Response(200, json=[{"sin_fecha": True}]),
    httpx.ConnectTimeout("tiempo agotado"),
    httpx.ConnectError("sin red"),
])
def test_degradacion_elegante_si_la_api_falla_no_se_propaga_ningun_error(respuesta):
    r = cliente(Servidor(respuesta)).consultar(date(2026, 12, 25))
    assert (r.es_feriado, r.disponible, r.advertencias) == (False, False, [])


def test_cache_de_fallos_no_insiste_en_cada_peticion_y_reintenta_despues():
    srv, reloj = Servidor(httpx.Response(503)), Reloj()
    c = cliente(srv, reloj, fallo_segundos=60)
    c.consultar(date(2026, 12, 25)); c.consultar(date(2026, 12, 26)); c.consultar(date(2026, 12, 27))
    assert len(srv.peticiones) == 1           # un solo intento durante la ventana de fallo
    reloj.t += 61
    srv.respuesta = httpx.Response(200, json=FERIADOS_PE_2026)
    assert c.consultar(date(2026, 12, 25)).es_feriado is True   # se recuperó
    assert len(srv.peticiones) == 2


def test_stale_if_error_usa_la_copia_vencida_si_la_api_cae():
    srv, reloj = Servidor(), Reloj()
    c = cliente(srv, reloj, cache_segundos=100, fallo_segundos=10)
    assert c.consultar(date(2026, 12, 25)).es_feriado is True
    reloj.t += 101                              # la caché venció…
    srv.respuesta = httpx.Response(500)         # …y la API está caída
    r = c.consultar(date(2026, 12, 25))
    assert (r.es_feriado, r.nombre) == (True, "Navidad")


def test_fuera_del_rango_de_anios_no_se_llama_a_la_api():
    srv = Servidor()
    r = cliente(srv).consultar(date(2035, 12, 25))
    assert (r.disponible, r.es_feriado) == (False, False)
    assert not srv.peticiones


# ---------------------------------------------------------------- configuración y fábrica
BASE = dict(_env_file=None, jwt_secret_key="s" * 48, db_app_password="pwd", app_env="test")


@pytest.mark.parametrize("cambio", [
    {"feriados_api_url": "http://date.nager.at/api/v3"},   # sin TLS
    {"feriados_pais": "PER"},
    {"feriados_pais": "1A"},
    {"feriados_timeout_segundos": 60},
    {"feriados_cache_horas": 0},
])
def test_la_configuracion_invalida_se_rechaza(cambio):
    with pytest.raises(ValueError):
        Settings(**BASE, **cambio)


def test_integracion_deshabilitada_devuelve_el_objeto_nulo():
    p = mod.proveedor_desde_config(Settings(**BASE, feriados_habilitado=False))
    assert isinstance(p, SinFeriados)
    assert p.consultar(HOY).disponible is False


def test_la_fabrica_reutiliza_un_unico_cliente_para_conservar_la_cache():
    cfg = Settings(**BASE, feriados_habilitado=True, feriados_api_url="https://api.simulada.test/v3")
    a, b = mod.proveedor_desde_config(cfg), mod.proveedor_desde_config(cfg)
    try:
        assert a is b and isinstance(a, FeriadosClient)
    finally:
        a.close()
        mod._CLIENTES.clear()


# ---------------------------------------------------------------- API HTTP: «advertir, no bloquear»
def entrega_row(**kw):
    return {"id_entrega": 31, "fecha": date(2026, 12, 25), "cantidad": 5, "detalle": None, "estado": "Programada",
            "motivo_estado": None, "id_campana": 6, "campana": "Merienda Escolar", "categoria": "Alimentación",
            "id_beneficiario": 3, "hogar": "Quispe, Rosa", "id_sector": 1, "sector": "Villa Norte",
            "integrantes_hogar": 4, "id_voluntario": 4, "voluntario": "Voluntario Demo 04", "id_necesidad": None,
            "creado_en": AHORA, "total_filas": 1, **kw}


def cuerpo(**kw):
    return {"id_campana": 6, "id_beneficiario": 3, "id_voluntario": 4, "fecha": "2026-12-25", "cantidad": 5,
            "estado": "Programada", **kw}


@pytest.fixture
def servidor():
    return Servidor()


@pytest.fixture
def con_feriados(client, servidor):
    """Inyecta un cliente real de feriados cuyo transporte es simulado."""
    c = cliente(servidor)
    client.app.dependency_overrides[get_feriados] = lambda: c
    yield c
    c.close()


def test_verificar_fecha_devuelve_el_feriado_con_su_fuente(client, autenticar, con_feriados):
    r = client.get("/api/v1/entregas/verificar-fecha?fecha=2026-12-25", headers=autenticar("COORDINADOR"))
    assert r.status_code == 200
    j = r.json()
    assert (j["es_feriado"], j["nombre"], j["disponible"], j["fuente"]) == (True, "Navidad", True, "Nager.Date")
    assert "feriado" in j["advertencias"][0]


def test_verificar_fecha_exige_permiso_y_fecha_valida(client, autenticar, con_feriados):
    assert client.get("/api/v1/entregas/verificar-fecha?fecha=2026-12-25").status_code == 401
    assert client.get("/api/v1/entregas/verificar-fecha?fecha=2026-12-25", headers=autenticar("AUDITOR")).status_code == 403
    assert client.get("/api/v1/entregas/verificar-fecha?fecha=no-es-fecha", headers=autenticar("COORDINADOR")).status_code == 422
    assert client.get("/api/v1/entregas/verificar-fecha", headers=autenticar("COORDINADOR")).status_code == 422


def test_programar_en_feriado_se_registra_y_ademas_advierte(client, fake, autenticar, con_feriados):
    fake.stub("usp_entrega_crear", [{"id_entrega": 31}])
    fake.stub("usp_entrega_listar", [entrega_row()])
    r = client.post("/api/v1/entregas", headers=autenticar("COORDINADOR"), json=cuerpo())
    assert r.status_code == 201                              # NO se bloquea
    assert fake.llamadas("usp_entrega_crear")                # la entrega sí se registró
    assert r.json()["id_entrega"] == 31
    assert r.json()["advertencias"] and "Navidad" in r.json()["advertencias"][0]


def test_si_la_api_externa_esta_caida_la_entrega_se_registra_igual(client, fake, autenticar, servidor, con_feriados):
    servidor.respuesta = httpx.ConnectTimeout("sin respuesta")
    fake.stub("usp_entrega_crear", [{"id_entrega": 31}])
    fake.stub("usp_entrega_listar", [entrega_row()])
    r = client.post("/api/v1/entregas", headers=autenticar("COORDINADOR"), json=cuerpo())
    assert r.status_code == 201 and r.json()["advertencias"] == []


def test_una_entrega_ya_realizada_no_consulta_la_api_externa(client, fake, autenticar, servidor, con_feriados):
    fake.stub("usp_entrega_crear", [{"id_entrega": 31}])
    fake.stub("usp_entrega_listar", [entrega_row(estado="Entregada")])
    r = client.post("/api/v1/entregas", headers=autenticar("COORDINADOR"), json=cuerpo(estado="Entregada"))
    assert r.status_code == 201 and r.json()["advertencias"] == []
    assert not servidor.peticiones


def test_un_fallo_inesperado_del_proveedor_nunca_rompe_el_alta(client, fake, autenticar):
    class Roto:
        def consultar(self, fecha):
            raise RuntimeError("fallo inesperado")

    client.app.dependency_overrides[get_feriados] = lambda: Roto()
    fake.stub("usp_entrega_crear", [{"id_entrega": 31}])
    fake.stub("usp_entrega_listar", [entrega_row()])
    r = client.post("/api/v1/entregas", headers=autenticar("COORDINADOR"), json=cuerpo())
    assert r.status_code == 201 and r.json()["advertencias"] == []


def test_con_la_integracion_deshabilitada_todo_funciona_sin_red(client, fake, autenticar):
    """Configuración por defecto de las pruebas (feriados_habilitado=False): el CI nunca llama a Internet."""
    fake.stub("usp_entrega_crear", [{"id_entrega": 31}])
    fake.stub("usp_entrega_listar", [entrega_row()])
    r = client.post("/api/v1/entregas", headers=autenticar("COORDINADOR"), json=cuerpo())
    assert r.status_code == 201 and r.json()["advertencias"] == []
    j = client.get("/api/v1/entregas/verificar-fecha?fecha=2026-12-25", headers=autenticar("COORDINADOR")).json()
    assert j["disponible"] is False and j["es_feriado"] is False


def test_consultafecha_sin_feriado_no_tiene_advertencias():
    assert ConsultaFecha(fecha=HOY, es_feriado=False, nombre=None, disponible=True).advertencias == []
