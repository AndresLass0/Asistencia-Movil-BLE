<div align="center">

<img src="assets/logo/logo.png" alt="Logo de BioAsistencia" width="128">

# BioAsistencia

**Registro de asistencia a clase por proximidad Bluetooth**
Universidad de la Amazonia (UDLA) · Florencia, Colombia

![Flutter](https://img.shields.io/badge/Flutter-3.47-02569B?logo=flutter&logoColor=white)
![Dart](https://img.shields.io/badge/Dart-3.13-0175C2?logo=dart&logoColor=white)
![Firebase](https://img.shields.io/badge/Firebase-Auth%20%C2%B7%20Firestore-FFCA28?logo=firebase&logoColor=black)
![Bluetooth LE](https://img.shields.io/badge/Bluetooth-LE-0082FC?logo=bluetooth&logoColor=white)

</div>

---

El docente abre la sesión de la clase y su celular emite una **señal Bluetooth** que cambia cada 30 segundos. Los estudiantes que están en el aula la captan con su celular y registran la asistencia en segundos. El servidor solo acepta el registro si la sesión está abierta y el código de la señal es válido.

## Funciones

| Estudiante | Docente |
|---|---|
| Registra su asistencia con la señal de la clase | Crea sus clases con horario, aula y faltas permitidas |
| Ve sus clases de hoy, la siguiente y su progreso | Carga la lista desde Excel (.xlsx) o CSV, o invita a mano |
| Acepta o rechaza invitaciones a clases | Abre la sesión (5, 10, 15 o 20 min) y emite la señal |
| Recibe alertas si se acerca al límite de faltas | Ve los presentes en vivo y registra excepciones |
| Envía mensajes al docente si algo falla | Justifica inasistencias y revisa el historial |
| Descarga su historial en PDF | Exporta reportes en PDF y Excel |

Ambos roles tienen avisos en la app (campana) y foto de perfil.

Para entender cómo funciona por dentro, lee [**FUNCIONAMIENTO.md**](FUNCIONAMIENTO.md).

## Ejecutar

```bash
flutter pub get
flutter run        # en un celular Android o iOS
flutter analyze    # análisis estático
flutter test       # pruebas
```

> Para registrar asistencia hace falta un **celular real** con Bluetooth. En web y escritorio la app abre, pero no puede emitir ni captar la señal.

## Configuración de Firebase (una sola vez)

1. **Authentication:** habilitar *Correo electrónico/contraseña*.
2. **Firestore Database:** crear la base de datos.
3. **Firestore → Reglas:** publicar las reglas del proyecto. Las reglas no están en el repositorio: pídeselas al equipo.
4. **Autorizar a los docentes** (ver abajo).

## Autorizar docentes

Un docente solo entra a la vista docente si la institución lo autorizó (documento `teachers/<correo>` con `active: true`). Para no hacerlo a mano en la consola existe un script:

```bash
pip install firebase-admin

# Clave: Consola de Firebase → Configuración → Cuentas de servicio → Generar clave privada
python tools/docentes.py --credenciales clave.json agregar ana.perez@udla.edu.co "Ana Pérez"
python tools/docentes.py --credenciales clave.json agregar -a docentes.csv   # varios: correo,nombre
python tools/docentes.py --credenciales clave.json listar
python tools/docentes.py --credenciales clave.json desactivar ana.perez@udla.edu.co
```

Después, el docente se registra en la app como **Docente** con ese correo y lo verifica.

> **Importante:** la clave `.json` da acceso total al proyecto: **nunca la subas a GitHub**. `.gitignore` ya ignora `tools/*.json`.

## Tecnologías

- **Flutter / Dart:** una sola app para Android e iOS.
- **Firebase Authentication:** cuentas con correo `@udla.edu.co` verificado.
- **Cloud Firestore:** datos en tiempo real. Las reglas validan cada registro en el servidor.
- **universal_ble:** emisión y detección de la señal de la clase.
- **pdf / printing:** reportes e historial en PDF.

## Estructura

```
lib/
├── core/       colores, tema, validaciones y mensajes
├── models/     datos y cálculos (porcentajes, faltas, reportes)
├── services/   Firebase, Bluetooth, reportes
├── screens/    pantallas del estudiante y del docente (teacher/)
└── widgets/    componentes compartidos
test/           pruebas con datos y Bluetooth simulados
tools/          scripts de administración (docentes)
assets/logo/    logo de la app (logo.svg es la fuente)
```
