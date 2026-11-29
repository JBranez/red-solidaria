"""Integración con una API externa: feriados públicos (Nager.Date).

Objetivo de negocio
    Avisar cuando una entrega se programa en un día feriado, para que coordinación pueda reprogramarla
    (los voluntarios y los hogares suelen no estar disponibles). Es una ADVERTENCIA, no un bloqueo: coincide con la
    regla del proyecto «consentimiento y duplicados se advierten, no se bloquean».

Decisiones de diseño (defendibles en la sustentación)
    * Capa propia (`integrations/`): la capa de datos sigue siendo solo `usp_*`; aquí no hay SQL.
    * Privacidad: a la API externa solo viaja el AÑO y el código de PAÍS. Nunca datos de hogares ni de usuarios.
    * Resiliencia: timeout corto, caché en memoria por año, caché de fallos y «stale-if-error».
      Si la API cae, la entrega se programa igual (degradación elegante) y la respuesta lo indica con `disponible=False`.
    * Seguridad: la URL base viene de la configuración (solo HTTPS), no del usuario; no se siguen redirecciones;
      el rango de años consultables está acotado para que nadie pueda forzar llamadas externas arbitrarias.
    * Pruebas: el transporte HTTP es inyectable (`httpx.MockTransport`), de modo que el CI nunca sale a Internet.
"""
from __future__ import annotations

import logging
import threading
import time
from dataclasses import dataclass
from datetime import date
from typing import Callable, Protocol

import httpx

from app.core.config import Settings

log = logging.getLogger("redsolidaria.feriados")

FUENTE = "Nager.Date"
ANIOS_ATRAS = 1      # se aceptan fechas desde el año anterior…
ANIOS_ADELANTE = 2   # …hasta dos años adelante. Fuera de ese rango no se consulta la API externa.


@dataclass(frozen=True)
class Feriado:
    fecha: date
    nombre: str                # nombre local (español)
    nombre_internacional: str  # nombre en inglés


@dataclass(frozen=True)
class ConsultaFecha:
    fecha: date
    es_feriado: bool
    nombre: str | None
    disponible: bool           # False: la API externa no pudo consultarse (la operación continúa igualmente)
    fuente: str = FUENTE

    @property
    def advertencias(self) -> list[str]:
        if self.es_feriado:
            return [f"El {self.fecha:%d/%m/%Y} es feriado ({self.nombre}). Considere reprogramar la entrega."]
        return []


class ProveedorFeriados(Protocol):
    def consultar(self, fecha: date) -> ConsultaFecha: ...


class SinFeriados:
    """Objeto nulo: la integración está deshabilitada por configuración."""

    def consultar(self, fecha: date) -> ConsultaFecha:
        return ConsultaFecha(fecha=fecha, es_feriado=False, nombre=None, disponible=False)


class FeriadosClient:
    """Cliente síncrono de Nager.Date con caché. Seguro para usarse desde varios hilos."""

    def __init__(
        self, *, base_url: str, pais: str, timeout: float = 3.0, cache_segundos: int = 24 * 3600,
        fallo_segundos: int = 60, transport: httpx.BaseTransport | None = None,
        reloj: Callable[[], float] = time.monotonic, hoy: Callable[[], date] = date.today,
    ) -> None:
        self.pais = pais.upper()
        self._cache_segundos, self._fallo_segundos = cache_segundos, fallo_segundos
        self._reloj, self._hoy = reloj, hoy
        self._http = httpx.Client(
            base_url=base_url.rstrip("/") + "/",
            timeout=httpx.Timeout(timeout),
            transport=transport,
            follow_redirects=False,
            headers={"Accept": "application/json", "User-Agent": "RedSolidaria/1.0 (+github.com/JBranez/red-solidaria)"},
        )
        self._cache: dict[int, tuple[float, tuple[Feriado, ...]]] = {}
        self._fallos: dict[int, float] = {}
        self._lock = threading.Lock()

    # ------------------------------------------------------------------ API pública
    def consultar(self, fecha: date) -> ConsultaFecha:
        anio = fecha.year
        hoy = self._hoy().year
        if not (hoy - ANIOS_ATRAS <= anio <= hoy + ANIOS_ADELANTE):
            return ConsultaFecha(fecha=fecha, es_feriado=False, nombre=None, disponible=False)
        feriados = self.feriados_del_anio(anio)
        if feriados is None:
            return ConsultaFecha(fecha=fecha, es_feriado=False, nombre=None, disponible=False)
        for f in feriados:
            if f.fecha == fecha:
                return ConsultaFecha(fecha=fecha, es_feriado=True, nombre=f.nombre, disponible=True)
        return ConsultaFecha(fecha=fecha, es_feriado=False, nombre=None, disponible=True)

    def feriados_del_anio(self, anio: int) -> tuple[Feriado, ...] | None:
        """Lista de feriados del año, o None si la API externa no está disponible y no hay copia en caché."""
        ahora = self._reloj()
        with self._lock:
            vigente = self._cache.get(anio)
            if vigente and vigente[0] > ahora:
                return vigente[1]
            if self._fallos.get(anio, 0.0) > ahora:  # fallo reciente: no se insiste en cada petición
                return vigente[1] if vigente else None
        try:
            respuesta = self._http.get(f"PublicHolidays/{anio}/{self.pais}")
            respuesta.raise_for_status()
            feriados = self._parsear(respuesta.json())
        except (httpx.HTTPError, ValueError, TypeError, KeyError) as exc:  # ValueError incluye JSON inválido
            log.warning("API de feriados no disponible (%s %s): %s", self.pais, anio, exc.__class__.__name__)
            with self._lock:
                self._fallos[anio] = ahora + self._fallo_segundos
                caducada = self._cache.get(anio)
            return caducada[1] if caducada else None  # «stale-if-error»: mejor un dato viejo que ninguno
        with self._lock:
            self._cache[anio] = (ahora + self._cache_segundos, feriados)
            self._fallos.pop(anio, None)
        return feriados

    def close(self) -> None:
        self._http.close()

    # ------------------------------------------------------------------ interno
    @staticmethod
    def _parsear(datos: object) -> tuple[Feriado, ...]:
        if not isinstance(datos, list):
            raise ValueError("Respuesta inesperada de la API de feriados.")
        feriados: list[Feriado] = []
        for x in datos:
            if x.get("global", True) is False:  # feriados regionales: no aplican a todo el país
                continue
            feriados.append(Feriado(fecha=date.fromisoformat(x["date"]), nombre=str(x["localName"]),
                                    nombre_internacional=str(x.get("name", x["localName"]))))
        return tuple(feriados)


# Un único cliente por configuración: así la caché sobrevive entre peticiones.
_CLIENTES: dict[tuple[str, str, float, int], FeriadosClient] = {}
_CLIENTES_LOCK = threading.Lock()


def proveedor_desde_config(settings: Settings) -> ProveedorFeriados:
    if not settings.feriados_habilitado:
        return SinFeriados()
    clave = (settings.feriados_api_url, settings.feriados_pais, settings.feriados_timeout_segundos,
             settings.feriados_cache_horas)
    with _CLIENTES_LOCK:
        cliente = _CLIENTES.get(clave)
        if cliente is None:
            cliente = FeriadosClient(base_url=settings.feriados_api_url, pais=settings.feriados_pais,
                                     timeout=settings.feriados_timeout_segundos,
                                     cache_segundos=settings.feriados_cache_horas * 3600)
            _CLIENTES[clave] = cliente
        return cliente
