#!/usr/bin/env python3
"""Autoriza docentes de BioAsistencia (UDLA) desde la consola.

Un docente solo puede usar la vista docente si existe el documento
`teachers/<correo>` con `active: true` en Firestore (lo exigen las reglas).
Este script crea, desactiva y lista esos documentos. Después, el docente se
registra normalmente en la app (rol "Docente") y verifica su correo.

Requisitos (una vez):
    pip install firebase-admin
    Consola de Firebase → Configuración del proyecto → Cuentas de servicio →
    "Generar nueva clave privada". Guarda el .json FUERA del repositorio
    (o en tools/, que está en .gitignore) y NUNCA lo subas a GitHub.

Uso:
    python tools/docentes.py --credenciales clave.json agregar ana.perez@udla.edu.co "Ana Pérez"
    python tools/docentes.py --credenciales clave.json agregar -a lista.csv
    python tools/docentes.py --credenciales clave.json desactivar ana.perez@udla.edu.co
    python tools/docentes.py --credenciales clave.json listar

También se puede usar la variable GOOGLE_APPLICATION_CREDENTIALS en vez de
--credenciales. El CSV de `agregar -a` tiene una fila por docente:
correo,nombre (el nombre es opcional; se admite encabezado).
"""

from __future__ import annotations

import argparse
import csv
import os
import re
import sys

DOMINIO = "udla.edu.co"
CORREO = re.compile(r"^[^@\s]+@" + re.escape(DOMINIO) + r"$")


def conectar(credenciales: str | None):
    try:
        import firebase_admin
        from firebase_admin import credentials, firestore
    except ImportError:
        sys.exit("Falta el paquete: pip install firebase-admin")

    ruta = credenciales or os.environ.get("GOOGLE_APPLICATION_CREDENTIALS")
    if not ruta:
        sys.exit(
            "Indica la clave de la cuenta de servicio con --credenciales "
            "clave.json (o GOOGLE_APPLICATION_CREDENTIALS)."
        )
    if not os.path.isfile(ruta):
        sys.exit(f"No existe el archivo de credenciales: {ruta}")
    firebase_admin.initialize_app(credentials.Certificate(ruta))
    return firestore.client(), firestore


def normalizar(correo: str) -> str:
    correo = correo.strip().lower()
    if not CORREO.match(correo):
        raise ValueError(f"Correo no válido (debe ser @{DOMINIO}): {correo!r}")
    return correo


def leer_csv(ruta: str) -> list[tuple[str, str]]:
    filas = []
    with open(ruta, newline="", encoding="utf-8-sig") as f:
        for fila in csv.reader(f):
            if not fila or not fila[0].strip():
                continue
            if "@" not in fila[0]:  # encabezado
                continue
            nombre = fila[1].strip() if len(fila) > 1 else ""
            filas.append((fila[0], nombre))
    return filas


def agregar(db, firestore, docentes: list[tuple[str, str]]) -> int:
    errores = 0
    lote = db.batch()
    n = 0
    for correo, nombre in docentes:
        try:
            correo = normalizar(correo)
        except ValueError as e:
            print(f"  ✗ {e}")
            errores += 1
            continue
        datos = {"active": True, "updatedAt": firestore.SERVER_TIMESTAMP}
        if nombre:
            datos["name"] = nombre.strip()
        lote.set(db.collection("teachers").document(correo), datos, merge=True)
        print(f"  ✓ {correo}{f' ({nombre})' if nombre else ''}")
        n += 1
        if n % 400 == 0:  # límite de 500 escrituras por lote
            lote.commit()
            lote = db.batch()
    lote.commit()
    print(f"Autorizados: {n}. Con error: {errores}.")
    if n:
        print(
            "Ahora cada docente debe registrarse en la app como \"Docente\" "
            "con ese correo y verificarlo."
        )
    return 1 if errores else 0


def desactivar(db, firestore, correo: str) -> int:
    correo = normalizar(correo)
    ref = db.collection("teachers").document(correo)
    if not ref.get().exists:
        print(f"No está autorizado: {correo}")
        return 1
    ref.set(
        {"active": False, "updatedAt": firestore.SERVER_TIMESTAMP}, merge=True
    )
    print(f"Desactivado: {correo} (ya no podrá usar la vista docente).")
    return 0


def listar(db) -> int:
    docs = sorted(db.collection("teachers").stream(), key=lambda d: d.id)
    if not docs:
        print("No hay docentes autorizados.")
        return 0
    for d in docs:
        datos = d.to_dict() or {}
        estado = "activo" if datos.get("active", True) else "inactivo"
        nombre = datos.get("name", "")
        print(f"  {d.id:<40} {estado:<9} {nombre}")
    print(f"Total: {len(docs)}")
    return 0


def main() -> int:
    p = argparse.ArgumentParser(
        description="Autoriza docentes de BioAsistencia (teachers/<correo>)."
    )
    p.add_argument("--credenciales", help="clave .json de la cuenta de servicio")
    sub = p.add_subparsers(dest="accion", required=True)

    a = sub.add_parser("agregar", help="autoriza uno o varios docentes")
    a.add_argument("correo", nargs="?", help="correo @udla.edu.co")
    a.add_argument("nombre", nargs="?", default="", help="nombre (opcional)")
    a.add_argument("-a", "--archivo", help="CSV con correo,nombre por fila")

    d = sub.add_parser("desactivar", help="quita la autorización a un docente")
    d.add_argument("correo")

    sub.add_parser("listar", help="muestra los docentes autorizados")

    args = p.parse_args()
    if args.accion == "agregar" and not (args.correo or args.archivo):
        p.error("indica un correo o un archivo con -a")

    db, firestore = conectar(args.credenciales)
    if args.accion == "agregar":
        docentes = leer_csv(args.archivo) if args.archivo else []
        if args.correo:
            docentes.append((args.correo, args.nombre))
        return agregar(db, firestore, docentes)
    if args.accion == "desactivar":
        return desactivar(db, firestore, args.correo)
    return listar(db)


if __name__ == "__main__":
    sys.exit(main())
