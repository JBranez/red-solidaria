"""Exporta el contrato OpenAPI desde el código a docs/openapi.yaml (documentación de la API y entrada del proyecto backend de TestSprite).

Uso (desde backend/):  python -m scripts.export_openapi
No necesita base de datos ni .env: crea la aplicación en modo desarrollo con valores ficticios.
"""
from __future__ import annotations

import os
from pathlib import Path

import yaml

# app.main crea una aplicaci\u00f3n global al importarse. Proporciona una clave
# ficticia solo para esta utilidad, sin leer ni crear secretos de producci\u00f3n.
os.environ.setdefault("JWT_SECRET_KEY", "openapi-export-" + "x" * 48)

from app.core.config import Settings
from app.main import create_app

DESTINO = Path(__file__).resolve().parents[2] / "docs" / "openapi.yaml"


def main() -> None:
    cfg = Settings(_env_file=None, jwt_secret_key="x" * 48, db_app_password="x", app_env="development", feriados_habilitado=False)
    spec = create_app(cfg).openapi()
    spec["servers"] = [{"url": "/", "description": "Mismo origen que el frontend (producción)"}]
    DESTINO.write_text(yaml.safe_dump(spec, allow_unicode=True, sort_keys=False), encoding="utf-8")
    ops = sum(1 for p in spec["paths"].values() for m in p if m in ("get", "post", "put", "patch", "delete"))
    print(f"[OK] {DESTINO} - {ops} operaciones")


if __name__ == "__main__":
    main()
