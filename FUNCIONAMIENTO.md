# Cómo funciona BioAsistencia

Resumen del comportamiento de la app, para el equipo y para quien llegue nuevo al proyecto.

## 1. Cuentas y acceso

- **Registro:** solo con correo institucional `@udla.edu.co` y un código único (código estudiantil o, para docentes, código o documento). La facultad es obligatoria.
- **Inicio de sesión:** con el correo **o** con el código.
- **Correo verificado:** es obligatorio para entrar, en los dos roles.
- **Docentes:** elegir "Docente" al registrarse no basta. La institución debe autorizar el correo (`teachers/<correo>`, con `tools/docentes.py`). Sin esa autorización, el servidor rechaza todo lo que haga como docente.

## 2. Clases y listas de estudiantes

- **Un grupo es una asignatura**, con un solo docente, su horario, aula, periodo y, si se quiere, un número de **faltas permitidas**.
- **Lista oficial:** el docente carga un Excel (.xlsx) o CSV con código, nombre y correo. Antes de aplicarla ve una vista previa de quién entra, quién cambia y quién sale. Del archivo solo se guardan código, nombre, correo y programa.
- **Invitar a mano:** el estudiante recibe una invitación en la app y la acepta o la rechaza. Si el código ya está registrado, debe ser de esa misma cuenta. Al aceptar, quedan su nombre y código reales.
- **Inscritos y por confirmar:**
  - *Inscrito*: está matriculado y ya entró a la app con su cuenta.
  - *Por confirmar*: tiene la invitación sin aceptar, o viene del Excel y todavía no entra a la app. El botón **Verificar** comprueba si ya se registró y, si es así, le reenvía la invitación.
  - Solo los inscritos aparecen en las sesiones, acumulan faltas y cuentan en los reportes.
- **Quitar a un estudiante:** pide confirmación y la asignatura deja de aparecerle en su app.
- **Cancelar (estudiante):** el docente recibe un aviso. Quien cancela **no puede volver a matricularse** en esa asignatura, y la app se lo advierte antes.

## 3. Sesión de asistencia

1. El docente toca **Iniciar** y elige cuánto dura el registro (5, 10, 15 o 20 minutos).
2. Mientras la pantalla de la sesión está abierta, su celular emite la **señal de la clase** por Bluetooth. El código **cambia cada 30 segundos**, y el docente lo guarda en el servidor antes de emitirlo.
3. El estudiante abre **Asistencia**. Su celular busca la señal y envía el registro con el código captado.
4. El servidor solo acepta el registro si:
   - la sesión está abierta y dentro del tiempo de registro;
   - el estudiante está inscrito en la clase;
   - el código es el vigente o el anterior, y el celular del docente lo renovó hace menos de 90 segundos;
   - ese **celular no registró a otro estudiante** en la misma sesión.
5. Si alguien no logra captar la señal, el docente lo registra como **excepción manual**.
6. El docente **finaliza** la sesión. Una sesión finalizada no se puede reabrir.

Si algo falla, el estudiante ve la causa y un **detalle técnico**. Con **Probar la señal** puede comprobar qué capta su Bluetooth.

> La app no mide la distancia: cualquiera que capte la señal puede registrarse. El código cambiante y la regla de un celular por estudiante limitan el fraude.

## 4. Faltas y porcentajes

- **Falta:** una sesión que terminó, en la que el estudiante debía estar (ya era inscrito) y no se registró.
- **Justificada:** si el docente justifica la inasistencia, deja de contar como falta y el estudiante lo ve al instante. "Falta confirmada" sí cuenta.
- **Faltas permitidas:** solo existen si la clase las define. Los colores son:
  - 🟡 **Amarillo:** le queda 1 falta o ninguna.
  - 🔴 **Rojo:** superó las faltas permitidas (perdió por fallas).
- **Porcentaje:** asistidas ÷ (asistidas + faltas). Las justificadas no entran en la cuenta.

## 5. Avisos (campana)

Los avisos solo llegan **dentro de la app**: las notificaciones push requieren el plan Blaze de Firebase.

- **Estudiante:** sesiones abiertas para registrarse, invitaciones (Aceptar o Rechazar) y "Te inscribieron en…".
- **Docente:** sesiones abiertas, cancelaciones o rechazos de estudiantes y **mensajes** que le envían los estudiantes. Cada aviso tiene el botón "Visto".

## 6. Reportes

- **Docente:** resumen del periodo, asistencia por mes, alerta temprana de estudiantes en riesgo y mensajes recibidos. Exporta en **PDF** y **Excel**, por sesión o del periodo completo.
- **Estudiante:** historial por asignatura y periodo, descargable en PDF.

## 7. Perfil

- Programa, semestre y sede son opcionales. Si faltan, la app muestra "Sin registrar".
- La foto de perfil se recorta y se reduce a 256×256 píxeles antes de guardarse.
- Preferencias de alertas: aviso de sesión en vivo y alerta de riesgo por faltas.

## 8. Datos en Firebase

| Colección | Qué guarda |
|---|---|
| `users` | Perfil de cada usuario (y su foto) |
| `codes` | Código → correo, para iniciar sesión con el código y evitar códigos repetidos |
| `teachers` | Docentes autorizados por la institución |
| `courses` | Asignaturas |
| `enrollments` | Quién está en cada clase y en qué estado (inscrito, invitado, canceló…) |
| `sessions` | Sesiones de asistencia |
| `sessionBeacons` | Código vigente de la señal (solo lo lee el docente) |
| `sessionDevices` | Un celular por estudiante y sesión |
| `attendance` | Asistencias registradas |
| `justifications` | Inasistencias justificadas o confirmadas |
| `incidents` | Mensajes de los estudiantes al docente |

La seguridad depende de las **reglas de Firestore**: el servidor valida cada operación, sin importar lo que muestre la app.
