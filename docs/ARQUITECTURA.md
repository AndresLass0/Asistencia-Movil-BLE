# Arquitectura — BioAsistencia (proyecto_asistencia)

> Actualizado el 2026-11-01, con las vistas del estudiante y del docente. Esquema de datos en [MODELO_DE_DATOS.md](MODELO_DE_DATOS.md).

## 1. Propósito

App Flutter de registro de asistencia a clase de la Universidad de la Amazonia (UDLA), con vista de **estudiante** y de **docente**.

- **Real:** Firebase Auth (correo `@udla.edu.co` o código) y Cloud Firestore (perfiles, asignaturas, sesiones, asistencias e incidencias).
- **Validación de la asistencia:** sesión abierta por el docente (servidor + reglas). **La proximidad BLE no está implementada.**
- **Docente:** crea asignaturas, carga la lista de estudiantes, abre sesiones con ventana de registro, ve presentes en vivo, finaliza, revisa inasistencias y exporta (PDF y Excel).
- **Fuera de la app:** autorizar docentes (`teachers/{correo}`, consola de Firebase).

## 2. Estructura

```
lib/
├── main.dart                     # Arranque (try/catch de Firebase) y StartupErrorApp
├── firebase_options.dart         # FlutterFire (no editar a mano)
├── core/                         # colores, tema, rutas, validadores, mensajes, fechas
├── models/
│   ├── course.dart               # Course, ClassSchedule, RosterEntry (fila de una lista)
│   ├── enrollment.dart           # Enrollment: matrícula por correo, estados y expectedAt
│   ├── roster_plan.dart          # RosterPlan: importar (reemplaza), invitar, quitar y diferencias
│   ├── course_session.dart       # CourseSession (status + ventana endsAt)
│   ├── attendance_record.dart    # AttendanceRecord (id = sessionId_correo, method)
│   ├── justification.dart        # revisión de inasistencias del docente
│   ├── incident.dart             # incidencias reportadas por estudiantes
│   ├── academic_snapshot.dart    # cálculos del estudiante + todayClassesOf/nextClassOf
│   ├── teacher_snapshot.dart     # cálculos del docente + TeacherState
│   └── user_profile.dart         # UserProfile, UserRole, UserSettings
├── services/
│   ├── user_profile_service.dart # users / codes / teachers (autorización)
│   ├── academic_service.dart     # flujo del estudiante (enrollments → courses + sessions + attendance)
│   ├── attendance_service.dart   # registro del estudiante (con sessionDevices) e incidencias
│   ├── device_key.dart           # huella del celular (canal nativo bioasistencia/device)
│   ├── student_backend.dart      # StudentBackend + FirebaseStudentBackend
│   ├── teacher_backend.dart      # TeacherBackend + FirebaseTeacherBackend
│   ├── email_verification.dart   # EmailVerifier + FirebaseEmailVerifier
│   ├── report_service.dart       # PDF (pdf + printing) y Excel de ambos roles
│   └── spreadsheet.dart          # leer/escribir .xlsx y .csv; parseRoster
├── screens/
│   ├── auth_gate.dart            # AuthGate + RoleGate
│   ├── email_verification_gate.dart # exige el correo verificado (ambos roles)
│   ├── login_screen.dart, register_screen.dart, forgot_password_screen.dart
│   ├── home_screen.dart, course_detail_screen.dart, tabs/, attendance/   # estudiante
│   └── teacher/                  # docente
│       ├── teacher_gate.dart, teacher_home_screen.dart, teacher_ui.dart
│       ├── course_form_screen.dart, active_session_screen.dart, session_summary_screen.dart
│       └── tabs/teacher_{classes,history,reports,profile}_tab.dart
└── widgets/                      # compartidos (§6)
assets/fonts/                     # Roboto (Apache 2.0), incrustada en los PDF
test/                             # logic, academic, screens, student_screens, fake_backend, email_verification, teacher_logic, teacher_screens
test/fakes/                       # FakeStudentBackend y FakeTeacherBackend: datos en memoria, solo para pruebas
firestore.rules                   # reglas (se publican desde la consola)
```

## 3. Arranque y sesión

`main.dart` → `Firebase.initializeApp` (con `StartupErrorApp` si falla) → `MaterialApp(home: AuthGate)`. `AuthGate` escucha `userChanges()` y es el **único** que alterna Login y la vista principal:
- sin sesión → `LoginScreen` (no hay modo demostración);
- con sesión → `EmailVerificationGate`: si el correo no está verificado muestra "Verifica tu correo" (Ya lo verifiqué, Reenviar correo, Cerrar sesión). "Ya lo verifiqué" recarga el usuario y renueva el token para que las reglas vean `email_verified`;
- verificado → `RoleGate` lee `users/{uid}`: `role == 'teacher'` → `TeacherGate`; si no (o sin perfil) → `HomeScreen`;
  `RoleGate` abre la lectura del perfil **una sola vez por cuenta** (en su estado). `userChanges()` también emite al renovar el token; si cada reconstrucción abriera una lectura nueva, `TeacherGate` se reiniciaría, renovaría el token otra vez y la app quedaría en un bucle en "Verificando tu cuenta docente…" (prueba en `test/role_gate_test.dart`);
- `TeacherGate` comprueba `teachers/{correo}` (y de nuevo el correo verificado) antes de mostrar `TeacherHomeScreen`.

### Roles y permisos
El correo verificado es obligatorio para **ambos roles**: demuestra que quien usa la cuenta es dueño del buzón (Firebase Auth permite crear cuentas con correos ajenos). El registro envía el enlace al crear la cuenta. Si alguien se registró antes con tu correo, "¿Olvidaste tu contraseña?" envía el enlace a tu buzón y recuperas la cuenta.

El rol del perfil **solo decide la vista**. La autorización está en las reglas: `isTeacher()` = correo verificado + `teachers/{correo}` activo (lo administra la institución). El registro como docente se rechaza (y se revierte la cuenta) si el correo no está autorizado. Sin Cloud Functions ni claims personalizados (plan gratuito).

## 4. Flujo de datos

```
Firestore ──AcademicService.watch(uid)──▶ AcademicSnapshot ──▶ HomeScreen
          ──UserProfileService.watch(uid)─▶ UserProfile    ──┘   │ AcademicState + perfil
                                                                ▼
                       Dashboard · Clases · Asistencia · Historial · Perfil · Detalle
```

- `AcademicService.watch(correo)` escucha `enrollments` (`email` == correo); por cada matrícula visible escucha `courses/{id}`; además `sessions` (`courseId` whereIn, en bloques de 30, sin las invitaciones) y `attendance` (`email` == correo). Emite un `AcademicSnapshot` cuando todo tiene datos, y propaga los errores. Marca `isFromCache` para el indicador "En línea / Sin conexión".
- `AcademicSnapshot` es inmutable y sin UI: porcentajes, faltas, clases de hoy, siguiente clase, periodos, sesiones pendientes y asignatura sugerida. Está cubierto por `test/academic_test.dart`.
- `HomeScreen` se suscribe manualmente (no con `StreamBuilder`) para poder detectar sesiones nuevas y lanzar la alerta en vivo. Publica el estado en un `ValueNotifier<AcademicState>`, que también escucha el detalle de asignatura.

## 5. Registro de asistencia

`AttendanceService.registerForCourse`:
1. consulta en el **servidor** (no en caché) la sesión `open` más reciente de la asignatura;
2. si ya existe `attendance/{sessionId}_{correo}`, la devuelve marcada como `alreadyRegistered`;
3. si `sessionDevices/{sessionId}_{huella}` ya existe con otro correo → `deviceInUse` (un celular, un estudiante por sesión);
4. si no, crea en **un solo lote** la asistencia (`registeredAt` del servidor) y `sessionDevices`, y la vuelve a leer;
5. tiempo máximo de 15 s. Los errores se traducen a `AttendanceFailure`: `noOpenSession`, `offline`, `denied`, `deviceInUse`, `unsupportedDevice` (web/escritorio: no hay huella) o `unknown`.

`AttendanceTab` muestra la animación de búsqueda al menos 1,5 s (solo por experiencia de uso; no altera el resultado). Luego abre el comprobante o la pantalla de fallo.

## 5b. Vista del docente

`TeacherHomeScreen` mantiene las suscripciones de `TeacherBackend.watch(uid)`: seis consultas `where('teacherUid', ==, uid)` (`courses`, `sessions`, `enrollments`, `attendance`, `justifications`, `incidents`) combinadas en un `TeacherSnapshot` y publicadas en un `ValueNotifier<TeacherState>` que escuchan las pestañas, la sesión activa y el resumen.

Ciclo de una sesión:
1. **Iniciar:** `startSession(course, minutos)` crea `sessions` con `status: open`, `startsAt` del servidor y `endsAt = ahora + minutos`.
2. **Registro:** los estudiantes registran (`attendance`, `method: session`) mientras `status == open` y antes de `endsAt`. El docente puede añadir excepciones (`method: manual`). El id `{sessionId}_{correo}` evita duplicados.
3. **Cierre automático:** al pasar `endsAt` las reglas rechazan nuevos registros; la sesión cuenta como realizada.
4. **Finalizar:** `closeSession` → `status: closed`, `closedAt` del servidor (no se puede reabrir).
5. **Revisión:** `setAbsenceStatus` guarda `justifications` (justificada o confirmada).

Lista de la asignatura: `CourseFormScreen` recibe las matrículas actuales; importar calcula un `RosterPlan` (vista previa), invitar y quitar cambian la lista en memoria, y al guardar se escriben solo las diferencias (`RosterPlan.diff`) con `applyRosterChanges` (lotes de hasta 450). `createCourse` escribe la asignatura y su lista en el mismo lote (las reglas usan `getAfter`). La campana del docente muestra las sesiones abiertas y los avisos (`TeacherSnapshot.alerts`); "Visto" llama a `markAlertSeen`. El estudiante responde invitaciones (Inicio y campana) y cancela desde el detalle con `StudentBackend.setEnrollmentStatus`.

`StudentBackend` y `TeacherBackend` aíslan Firebase de las pantallas: la implementación real delega en Firestore y la de las pruebas (`test/fakes/`) trabaja en memoria. Las pantallas reciben el backend por parámetro.

## 6. Componentes compartidos

| Widget | Uso |
|---|---|
| `AppBottomNav` | 5 pestañas; botón central = Asistencia (índice 2) |
| `HomeHeader` | Logo, subtítulo, chip de sede (solo si el usuario la registró), campana con sesiones pendientes, avatar |
| `AppTopBar` | Pantallas secundarias (`showAvatar: false` sin sesión) |
| `AppCard`, `PrimaryButton`, `SecondaryButton`, `StatusChip`, `StatusOrb`, `AppLink`, `AppTextField`, `BrandLogo`, `UserAvatar` | Base visual |
| `PercentRing` | Anillo de porcentaje (Inicio, Clases, Historial, Detalle) |
| `SectionHeader` | Títulos de sección con ícono (Perfil) |
| `LoadingView`, `MessageView`, `AcademicErrorView`, `NoCoursesView` | Estados de carga, error y vacío |
| `showIncidentDialog` | Reporte de incidencias (Fallo y Detalle) |
| `TeacherBottomNav` | Barra del docente: Clases · Historial · Reportes · Perfil |
| `GateMessage` | Pantalla de aviso que bloquea el acceso (verificar correo, docente sin autorizar), con "Cerrar sesión" |
| `teacher/teacher_ui.dart` | `runTeacherAction`, `confirmAction`, `StatTile`, `StatRow`, `InitialsAvatar` |

## 7. Navegación

- Estudiante: 0 Inicio · 1 Mis Clases · 2 Asistencia · 3 Historial · 4 Perfil.
- Docente: 0 Clases · 1 Historial · 2 Reportes · 3 Perfil (`TeacherBottomNav`). Sesión activa, resumen y formulario de clase se abren con `push`; al finalizar, el resumen **reemplaza** a la sesión activa; "Consultar historial" vuelve con `pop(true)` y cambia a la pestaña 1.
- La asignatura de Asistencia se **fija al entrar** (explícita desde un botón, o sugerida: primero una sesión pendiente y si no, la clase en horario). Las actualizaciones posteriores no reinician la búsqueda.
- `push`: detalle de asignatura y pantallas de resultado. Las rutas con nombre siguen siendo solo `/register` y `/forgot-password`.

## 8. Dependencias

| Paquete | Versión | Motivo |
|---|---|---|
| `firebase_core` / `firebase_auth` / `cloud_firestore` | 4.15.2 / 6.7.0 / 6.10.2 | Backend |
| `google_fonts` | 6.3.3 | Plus Jakarta Sans |
| `pdf` | 3.13.1 | **Nuevo:** generar el historial en PDF (aparece en el diseño) |
| `printing` | 5.15.1 | Diálogo del sistema para guardar o compartir el PDF |
| `file_picker` | 13.3.1 | **Nuevo (docente):** abrir la lista de estudiantes (.xlsx/.csv) y guardar planillas Excel |
| `archive` / `xml` | 4.6.0 / 7.0.1 | Ya eran dependencias de `pdf`; ahora se declaran directas para leer y escribir .xlsx (el paquete `excel` es incompatible con `pdf`) |
| `cupertino_icons`, `flutter_lints` | — | Plantilla y análisis |

## 9. Identificadores

Nombre visible "BioAsistencia"; `applicationId`/bundle `com.example…` sin cambiar; firma de release con claves de debug (pendiente).
