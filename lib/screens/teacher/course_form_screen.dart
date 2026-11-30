import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/app_colors.dart';
import '../../core/ui_messages.dart';
import '../../core/validators.dart';
import '../../models/course.dart';
import '../../models/enrollment.dart';
import '../../models/roster_plan.dart';
import '../../models/teacher_snapshot.dart';
import '../../services/report_service.dart';
import '../../services/spreadsheet.dart';
import '../../services/teacher_backend.dart';
import '../../widgets/app_card.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/primary_button.dart';
import '../../widgets/section_header.dart';
import '../../widgets/status_chip.dart';
import 'teacher_ui.dart';

/// Crear o editar una asignatura: datos, horario, lista de estudiantes y
/// reglas de registro.
///
/// Lista (docs/MODELO_DE_DATOS.md): importar un archivo **reemplaza** la
/// lista oficial (con vista previa antes de aplicar); agregar a mano envía
/// una invitación que el estudiante acepta o rechaza. Al editar una clase,
/// invitar y reinvitar se envían al momento; lo demás (datos, horario,
/// lista importada, quitar) se guarda con el botón final, que escribe solo
/// las diferencias. Si se sale con cambios sin guardar, se pide confirmar.
///
/// Devuelve `true` con `Navigator.pop` si se guardó.
class CourseFormScreen extends StatefulWidget {
  const CourseFormScreen({
    super.key,
    required this.backend,
    required this.teacherName,
    this.course,
    this.defaultPeriod,
    this.enrollments = const [],
    this.state,
  });

  /// Datos del docente en vivo: si el estudiante acepta, rechaza o abre la
  /// app con el formulario abierto, la lista se actualiza.
  final ValueListenable<TeacherState>? state;

  final TeacherBackend backend;
  final String teacherName;

  /// Lista actual de la asignatura (todas las matrículas) al editar.
  final List<Enrollment> enrollments;

  /// Asignatura a editar (null = crear).
  final Course? course;

  /// Periodo sugerido al crear (p. ej. el actual del docente).
  final String? defaultPeriod;

  @override
  State<CourseFormScreen> createState() => _CourseFormScreenState();
}

class _CourseFormScreenState extends State<CourseFormScreen> {
  late final _name = TextEditingController(text: widget.course?.name);
  late final _code = TextEditingController(text: widget.course?.code);
  late final _group = TextEditingController(text: widget.course?.group ?? '01');
  late final _period = TextEditingController(
    text: widget.course?.period ?? widget.defaultPeriod ?? _suggestedPeriod(),
  );
  late final _room = TextEditingController(text: widget.course?.room);
  late final _building = TextEditingController(text: widget.course?.building);
  late final _maxAbsences = TextEditingController(
    text: widget.course?.maxAbsences?.toString() ?? '',
  );
  final _studentName = TextEditingController();
  final _studentCode = TextEditingController();
  final _studentEmail = TextEditingController();

  late List<ClassSchedule> _schedule = [...?widget.course?.schedule];

  /// Lista guardada en Firestore. Empieza como [CourseFormScreen.enrollments]
  /// y se actualiza con las invitaciones que se envían al momento.
  late List<Enrollment> _base = [...widget.enrollments];

  /// Datos de la clase al abrir el formulario (para avisar al salir).
  late final String _initialFields;

  /// Última lista importada en esta edición y su plan frente a la actual.
  RosterPlan? _plan;
  List<String> _importIssues = const [];

  /// Invitaciones nuevas y correos quitados a mano en esta edición.
  final List<RosterEntry> _invites = [];
  final Set<String> _removed = {};
  late int _minutes =
      widget.course?.registrationMinutes ?? Course.defaultRegistrationMinutes;
  String? _fileName;
  bool _saving = false;

  bool get _isEdit => widget.course != null;

  @override
  void initState() {
    super.initState();
    _initialFields = _fieldsSignature();
    widget.state?.addListener(_onData);
    _refreshRegistrations();
  }

  /// Lo guardado cambió (p. ej. el estudiante aceptó): [_base] refleja
  /// Firestore; los cambios sin guardar de este formulario se conservan
  /// porque [_effective] se calcula encima.
  void _onData() {
    final data = widget.state?.value.data;
    if (!_isEdit || data == null || !mounted) return;
    setState(() => _base = [...data.enrollmentsOf(_courseId)]);
    _refreshRegistrations();
  }

  String _fieldsSignature() => [
    for (final c in [_name, _code, _group, _period, _room, _building])
      c.text.trim(),
    _maxAbsences.text.trim(),
    _minutes,
    for (final s in _schedule) '${s.weekday}-${s.startMinutes}-${s.endMinutes}',
  ].join('|');

  /// Hay cambios que se perderían al salir sin guardar.
  bool get _dirty =>
      _fieldsSignature() != _initialFields ||
      RosterPlan.diff(_base, _effective).isNotEmpty;

  Future<void> _confirmLeave() async {
    final leave = await confirmAction(
      context,
      title: '¿Salir sin guardar?',
      message:
          'Tienes cambios sin guardar en la clase. Si sales ahora, se '
          'perderán.',
      confirmLabel: 'Salir sin guardar',
      destructive: true,
    );
    if (leave && mounted) Navigator.pop(context);
  }

  static String _suggestedPeriod() {
    final now = DateTime.now();
    return '${now.year}-${now.month <= 6 ? 1 : 2}';
  }

  @override
  void dispose() {
    widget.state?.removeListener(_onData);
    for (final c in [
      _name,
      _code,
      _group,
      _period,
      _room,
      _building,
      _maxAbsences,
      _studentName,
      _studentCode,
      _studentEmail,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  // ---------------------------------------------------------------- horario

  Future<void> _addSlot() async {
    final slot = await showDialog<ClassSchedule>(
      context: context,
      builder: (_) => const _SlotDialog(),
    );
    if (slot == null) return;
    setState(() {
      _schedule = [..._schedule, slot]
        ..sort(
          (a, b) => a.weekday != b.weekday
              ? a.weekday - b.weekday
              : a.startMinutes - b.startMinutes,
        );
    });
  }

  // ------------------------------------------------------------ estudiantes

  String get _courseId => widget.course?.id ?? '';

  /// Lista como quedará al guardar (por correo).
  List<Enrollment> get _effective {
    final map = {for (final e in _base) e.email: e};
    for (final c in _plan?.changes ?? const <EnrollmentChange>[]) {
      map[c.target.email] = c.target;
    }
    for (final email in _removed) {
      final e = map[email];
      if (e != null) map[email] = e.copyWith(status: EnrollmentStatus.removed);
    }
    for (final r in _invites) {
      final c = RosterPlan.invite(
        courseId: _courseId,
        current: map.values.toList(),
        entry: r,
      );
      if (c != null) map[c.target.email] = c.target;
    }
    return map.values.toList()..sort((a, b) => a.name.compareTo(b.name));
  }

  List<Enrollment> get _currentList => [
    for (final e in _effective)
      if (e.status.isCurrent) e,
  ];

  Future<void> _import() async {
    final PlatformFile? file;
    try {
      file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: const ['xlsx', 'csv'],
      );
    } catch (_) {
      if (mounted) showAppMessage(context, 'No se pudo abrir el selector.');
      return;
    }
    if (file == null) return;
    try {
      final rows = Spreadsheet.readRows(await file.readAsBytes(), file.name);
      final result = parseRoster(rows);
      if (result.entries.isEmpty) {
        if (!mounted) return;
        showAppMessage(
          context,
          result.issues.isEmpty
              ? 'El archivo no tiene estudiantes.'
              : 'Ninguna fila es válida. ${result.issues.first}.',
        );
        return;
      }
      final plan = RosterPlan.forImport(
        courseId: _courseId,
        current: _base,
        imported: result.entries,
      );
      if (!mounted) return;
      final apply = await showDialog<bool>(
        context: context,
        builder: (_) => _ImportPreview(
          fileName: file!.name,
          rows: result.entries.length + result.issues.length,
          plan: plan,
          issues: result.issues,
          isNewCourse: !_isEdit,
        ),
      );
      if (apply != true || !mounted) return;
      setState(() {
        _plan = plan;
        _importIssues = result.issues;
        _fileName = file!.name;
        // La lista importada manda sobre lo quitado a mano antes.
        _removed.removeWhere((e) => result.entries.any((r) => r.email == e));
      });
    } on FormatException catch (e) {
      if (mounted) showAppMessage(context, e.message);
    }
  }

  Future<void> _downloadTemplate() async {
    final bytes = Spreadsheet.buildXlsx('Estudiantes', const [
      ['Código', 'Nombre', 'Correo', 'Programa'],
    ]);
    try {
      final saved = await ReportService.saveXlsx(
        bytes,
        'plantilla_estudiantes.xlsx',
      );
      if (saved && mounted) showAppMessage(context, 'Plantilla guardada.');
    } catch (_) {
      if (mounted) showAppMessage(context, 'No se pudo guardar la plantilla.');
    }
  }

  Future<void> _addManual() async {
    final name = _studentName.text.trim();
    final code = _studentCode.text.trim();
    final email = _studentEmail.text.trim().toLowerCase();
    String? error;
    if (name.isEmpty) {
      error = 'Escribe el nombre del estudiante.';
    } else if (!isValidCode(code)) {
      error = 'El código debe tener entre 5 y 15 dígitos.';
    } else if (!isInstitutionalEmail(email)) {
      error = 'Escribe su correo @$institutionalDomain.';
    }
    final entry = RosterEntry(code: code, name: name, email: email);
    if (error == null) {
      RosterPlan.invite(
        courseId: _courseId,
        current: _effective,
        entry: entry,
        error: (m) => error = m,
      );
    }
    if (error != null) {
      showAppMessage(context, error!);
      return;
    }
    FocusScope.of(context).unfocus();
    if (!await _invite(entry) || !mounted) return;
    _studentName.clear();
    _studentCode.clear();
    _studentEmail.clear();
  }

  /// Invita a [entry]. Al editar, la invitación se envía en ese momento (el
  /// estudiante la ve en su campana aunque no se pulse "Guardar cambios");
  /// al crear la clase, se envía con ella.
  Future<bool> _invite(RosterEntry entry) async {
    // Si el código ya está registrado en la app, debe ser de esa misma
    // cuenta (evita invitar con un código o un correo equivocados).
    final String? owner;
    try {
      owner = await widget.backend.emailForCode(entry.code);
    } catch (_) {
      if (mounted) {
        showAppMessage(
          context,
          'No se pudo comprobar el código. Revisa tu conexión.',
        );
      }
      return false;
    }
    if (!mounted) return false;
    if (owner != null && owner != entry.email) {
      showAppMessage(
        context,
        'El código ${entry.code} es de otra cuenta. Revisa el código o el '
        'correo del estudiante.',
      );
      return false;
    }
    if (!_isEdit) {
      setState(() {
        _removed.remove(entry.email);
        _invites.add(entry);
      });
      return true;
    }
    final change = RosterPlan.invite(
      courseId: _courseId,
      current: _base,
      entry: entry,
      error: (m) => showAppMessage(context, m),
    );
    if (change == null) return false;
    final ok = await runTeacherAction(
      context,
      () => widget.backend.applyRosterChanges(widget.course!, [change]),
      done: 'Invitación enviada a ${entry.name}.',
    );
    if (!ok || !mounted) return false;
    setState(() {
      _base
        ..removeWhere((e) => e.email == entry.email)
        ..add(change.target);
      _removed.remove(entry.email);
    });
    _refreshRegistrations();
    return true;
  }

  Future<void> _reinvite(Enrollment e) => _invite(
    RosterEntry(code: e.code, name: e.name, email: e.email, program: e.program),
  );

  /// Vuelve a enviar una invitación pendiente (ya guardada).
  Future<void> _renew(Enrollment e) async {
    final ok = await runTeacherAction(
      context,
      () => widget.backend.renewInvitation(e),
      done: 'Invitación reenviada a ${e.name}.',
    );
    if (!ok || !mounted) return;
    setState(() {
      final i = _base.indexWhere((b) => b.email == e.email);
      if (i >= 0) {
        _base[i] = _base[i].copyWith(
          statusAt: DateTime.now(),
          clearStudentSeen: true,
        );
      }
    });
  }

  /// Si cada "por confirmar" ya creó su cuenta (null = aún no se sabe).
  final Map<String, bool> _registered = {};
  final Set<String> _checking = {};

  /// Comprueba en segundo plano quién de "por confirmar" ya se registró.
  void _refreshRegistrations() {
    if (!_isEdit) return;
    for (final e in _base) {
      if (!e.awaitingStudent || e.delivered) continue;
      if (_registered.containsKey(e.email) || !_checking.add(e.email)) {
        continue;
      }
      widget.backend
          .isRegistered(e.email, e.code)
          .then((r) {
            if (mounted) setState(() => _registered[e.email] = r);
          })
          .catchError((Object _) {})
          .whenComplete(() => _checking.remove(e.email));
    }
  }

  /// "Verificar": si ya se registró, se le envía la invitación (aviso en su
  /// app); si no, se informa que todavía no se ha registrado.
  Future<void> _verify(Enrollment e) async {
    final bool registered;
    try {
      registered = await widget.backend.isRegistered(e.email, e.code);
    } catch (_) {
      if (mounted) {
        showAppMessage(context, 'No se pudo comprobar. Revisa tu conexión.');
      }
      return;
    }
    if (!mounted) return;
    setState(() => _registered[e.email] = registered);
    if (!registered) {
      showAppMessage(
        context,
        '${e.name} todavía no se ha registrado en la app.',
      );
    } else if (e.status == EnrollmentStatus.invited) {
      await _renew(e);
    } else {
      showAppMessage(
        context,
        '${e.name} ya se registró: verá la clase y un aviso en su app al '
        'entrar.',
      );
    }
  }

  /// Si [e] ya está guardada así en Firestore (no es un cambio pendiente).
  bool _isSaved(Enrollment e) =>
      _base.any((b) => b.email == e.email && b.status == e.status);

  /// Quitar de la lista, con confirmación. Si ya estaba guardado, sale en
  /// ese momento: deja de ver la asignatura en su app.
  Future<void> _removeFromList(Enrollment e) async {
    final saved = _isEdit && _isSaved(e);
    if (saved) {
      final ok = await confirmAction(
        context,
        title: '¿Quitar a ${e.name}?',
        message:
            'Saldrá de la lista de la clase y la asignatura dejará de '
            'aparecerle en la app. Sus asistencias se conservan y podrás '
            'invitarlo de nuevo desde "Estuvieron en la clase".',
        confirmLabel: 'Quitar',
        destructive: true,
      );
      if (!ok || !mounted) return;
      final before = _base.firstWhere((b) => b.email == e.email);
      final after = before.copyWith(status: EnrollmentStatus.removed);
      final done = await runTeacherAction(
        context,
        () => widget.backend.applyRosterChanges(
          widget.course!,
          RosterPlan.diff([before], [after]),
        ),
        done: '${e.name} salió de la lista.',
      );
      if (!done || !mounted) return;
      setState(() {
        _base[_base.indexOf(before)] = after.copyWith(statusAt: DateTime.now());
        _invites.removeWhere((r) => r.email == e.email);
      });
      return;
    }
    setState(() {
      final invited = _invites.indexWhere((r) => r.email == e.email);
      if (invited >= 0 &&
          !_base.any((o) => o.email == e.email && o.status.isCurrent)) {
        _invites.removeAt(invited);
      } else {
        _invites.removeWhere((r) => r.email == e.email);
        _removed.add(e.email);
      }
    });
  }

  // ---------------------------------------------------------------- guardar

  String? _validate() {
    if (_name.text.trim().isEmpty) return 'Escribe el nombre de la asignatura.';
    if (!RegExp(r'^\d{4}-[12]$').hasMatch(_period.text.trim())) {
      return 'El periodo debe tener el formato AAAA-1 o AAAA-2.';
    }
    final max = _maxAbsences.text.trim();
    if (max.isNotEmpty && (int.tryParse(max) == null || int.parse(max) < 0)) {
      return 'Las faltas permitidas deben ser un número entero.';
    }
    return null;
  }

  Future<void> _save() async {
    if (_saving) return;
    final error = _validate();
    if (error != null) {
      showAppMessage(context, error);
      return;
    }
    setState(() => _saving = true);
    final changes = RosterPlan.diff(_base, _effective);
    final ok = await runTeacherAction(context, () async {
      final max = _maxAbsences.text.trim();
      final course = Course(
        id: _courseId,
        name: _name.text.trim(),
        period: _period.text.trim(),
        group: _group.text.trim(),
        teacherName: widget.teacherName,
        room: _room.text.trim(),
        building: _building.text.trim(),
        code: _code.text.trim(),
        schedule: _schedule,
        maxAbsences: max.isEmpty ? null : int.parse(max),
        registrationMinutes: _minutes,
      );
      if (_isEdit) {
        await widget.backend.updateCourse(course);
        await widget.backend.applyRosterChanges(course, changes);
      } else {
        await widget.backend.createCourse(
          course,
          roster: [for (final c in changes) c.target],
        );
      }
    });
    if (!mounted) return;
    setState(() => _saving = false);
    if (!ok) return;
    final list = _currentList;
    final active = list.where((e) => e.isActive).length;
    final invited = list.length - active;
    showAppMessage(
      context,
      '${_isEdit ? 'Clase actualizada' : 'Clase creada'}: '
      '$active ${active == 1 ? 'matriculado' : 'matriculados'}'
      '${invited > 0 ? ' y $invited ${invited == 1 ? 'invitación enviada' : 'invitaciones enviadas'}' : ''}.',
    );
    Navigator.pop(context, true);
  }

  // -------------------------------------------------------------------- UI

  InputDecoration _decoration(String label, IconData icon, {String? hint}) =>
      InputDecoration(
        labelText: label,
        hintText: hint,
        prefixIcon: Icon(icon, color: AppColors.primary),
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
      );

  /// Faltas por correo; se calcula una vez en cada `build`.
  Map<String, StudentStanding> _standings = const {};

  /// Faltas de cada estudiante en esta asignatura (datos en vivo).
  Map<String, StudentStanding> _computeStandings() {
    final data = widget.state?.value.data;
    final course = widget.course;
    if (data == null || course == null) return const {};
    return {
      for (final s in data.reportForCourse(course).standings)
        s.student.email: s,
    };
  }

  AbsenceLevel _levelOf(Enrollment e) =>
      _standings[e.email]?.level ?? AbsenceLevel.ok;

  /// "Perdió por fallas · 4 de 3" o "Le queda 1 falta · 2 de 3"; null si
  /// no hay margen definido o está al día.
  String? _standingText(Enrollment e) {
    final s = _standings[e.email];
    final max = s?.course.maxAbsences;
    if (s == null || max == null || s.level == AbsenceLevel.ok) return null;
    final count = '${s.absences} de $max faltas';
    if (s.level == AbsenceLevel.lost) return 'Perdió por fallas · $count';
    return s.remaining == 0
        ? 'Sin faltas disponibles · $count'
        : 'Le queda 1 falta · $count';
  }

  /// Fila de "Estuvieron en la clase", con "Invitar" de nuevo. Si aún no se
  /// guardó la salida (lista importada o creando la clase), se puede
  /// deshacer si se quitó a mano.
  Widget _formerTile(Enrollment e) {
    final saved = !_isEdit || _isSaved(e);
    final withdrew = e.status == EnrollmentStatus.withdrawn;
    Widget? action;
    if (withdrew) {
      // Quien canceló no puede volver a la asignatura.
    } else if (saved && _isEdit) {
      action = TextButton(
        onPressed: () => _reinvite(e),
        child: const Text('Invitar'),
      );
    } else if (_removed.contains(e.email)) {
      action = TextButton(
        onPressed: () => setState(() => _removed.remove(e.email)),
        child: const Text('Deshacer'),
      );
    }
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: InitialsAvatar(initials: e.initials),
      title: Text(e.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        !saved
            ? 'Saldrá de la lista al guardar'
            : withdrew
            ? 'Canceló la asignatura · no se puede volver a invitar'
            : e.status.label,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: action,
    );
  }

  /// Fila de "Por confirmar": estado de la invitación y botón rápido.
  Widget _awaitingTile(Enrollment e) {
    final saved = _isEdit && _isSaved(e);
    final invited = e.status == EnrollmentStatus.invited;
    final String detail;
    if (!saved) {
      detail = invited
          ? 'La invitación se enviará al guardar'
          : 'Se agregará al guardar';
    } else if (invited && e.delivered) {
      detail = 'Invitación recibida · sin responder';
    } else {
      final registered = _registered[e.email];
      detail = registered == false
          ? 'No se ha registrado en la app'
          : registered == true
          ? (invited
                ? 'Registrado · aún no abre la invitación'
                : 'Registrado · aún no entra a la app')
          : (invited
                ? 'Invitación enviada · aún no la recibe'
                : 'Aún no entra a la app con su cuenta');
    }
    Widget? action;
    if (saved && invited && (e.delivered || _registered[e.email] == true)) {
      action = TextButton(
        onPressed: () => _renew(e),
        child: const Text('Reinvitar'),
      );
    } else if (saved) {
      // Comprueba si ya se registró: si sí, se le envía la invitación.
      action = TextButton(
        onPressed: () => _verify(e),
        child: const Text('Verificar'),
      );
    }
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: InitialsAvatar(initials: e.initials),
      title: Text(e.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(detail, maxLines: 2, overflow: TextOverflow.ellipsis),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ?action,
          IconButton(
            tooltip: 'Quitar de la lista',
            icon: const Icon(Icons.delete_outline),
            onPressed: () => _removeFromList(e),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    _standings = _computeStandings();
    final list = _currentList;
    final joined = [
      for (final e in list)
        if (_isEdit && _isSaved(e) && e.isJoined) e,
    ];
    final awaiting = [
      for (final e in list)
        if (!joined.contains(e)) e,
    ];
    // Estuvieron en la clase: cancelaron, rechazaron o salieron de la lista.
    final others = [
      for (final e in _effective)
        if (!e.status.isCurrent) e,
    ];
    return PopScope(
      // Se decide al salir: escribir en un campo no redibuja el formulario.
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_saving || !_dirty) {
          Navigator.pop(context);
        } else {
          _confirmLeave();
        }
      },
      child: Scaffold(
        appBar: AppTopBar(title: _isEdit ? 'Editar clase' : 'Crear clase'),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 32),
          children: [
            Text(
              _isEdit ? 'Editar clase' : 'Crear nueva clase',
              style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            const Text(
              'Ingresa los datos del curso y carga la lista de estudiantes '
              'matriculados para que puedan registrar su asistencia.',
              style: TextStyle(color: AppColors.textMuted),
            ),
            const SizedBox(height: 18),
            const SectionHeader(
              icon: Icons.school_outlined,
              title: 'Información académica',
            ),
            AppCard(
              child: Column(
                children: [
                  TextField(
                    controller: _name,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: _decoration(
                      'Nombre de la asignatura *',
                      Icons.menu_book_outlined,
                      hint: 'Ej. Algoritmos y estructuras de datos',
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _code,
                          decoration: _decoration('Código', Icons.tag),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: _group,
                          decoration: _decoration(
                            'Grupo',
                            Icons.groups_outlined,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _period,
                    decoration: _decoration(
                      'Periodo *',
                      Icons.calendar_month_outlined,
                      hint: 'AAAA-1 o AAAA-2',
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _room,
                          decoration: _decoration(
                            'Aula',
                            Icons.meeting_room_outlined,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: _building,
                          decoration: _decoration('Edificio', Icons.domain),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            SectionHeader(
              icon: Icons.schedule,
              title: 'Horario',
              trailing: Text(
                '${_schedule.length} franjas',
                style: const TextStyle(color: AppColors.textMuted),
              ),
            ),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_schedule.isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 8),
                      child: Text(
                        'Sin franjas. El horario permite mostrar la clase del '
                        'día y la siguiente clase.',
                        style: TextStyle(color: AppColors.textMuted),
                      ),
                    ),
                  for (final s in _schedule)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: CircleAvatar(
                        backgroundColor: AppColors.chip,
                        child: Text(
                          s.shortDay,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: AppColors.primary,
                          ),
                        ),
                      ),
                      title: Text(s.longDay),
                      subtitle: Text(
                        '${s.timeRange} · ${minutesLabel(s.durationMinutes)}',
                      ),
                      trailing: IconButton(
                        tooltip: 'Quitar franja',
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () => setState(
                          () => _schedule = [..._schedule]..remove(s),
                        ),
                      ),
                    ),
                  OutlinedButton.icon(
                    onPressed: _addSlot,
                    icon: const Icon(Icons.add_circle_outline),
                    label: const Text('Agregar franja horaria'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            SectionHeader(
              icon: Icons.groups_outlined,
              title: 'Lista de estudiantes',
              trailing: Text(
                '${list.length}',
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  color: AppColors.primary,
                ),
              ),
            ),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Carga la lista oficial de matriculados (.xlsx o .csv) con '
                    'las columnas código, nombre y correo institucional; el '
                    'programa es opcional. La lista cargada reemplaza a la '
                    'anterior: verás los cambios antes de aplicarlos.',
                    style: TextStyle(fontSize: 13, color: AppColors.textMuted),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: _import,
                          icon: const Icon(Icons.upload_file),
                          label: const Text('Cargar lista'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _downloadTemplate,
                          icon: const Icon(Icons.download),
                          label: const Text('Plantilla .xlsx'),
                        ),
                      ),
                    ],
                  ),
                  if (_fileName != null) ...[
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        const Icon(
                          Icons.description_outlined,
                          color: AppColors.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '$_fileName'
                            '${_importIssues.isEmpty ? '' : ' · ${_importIssues.length} filas omitidas'}',
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const Divider(height: 28),
                  const Text(
                    'Invitar a un estudiante',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const Text(
                    'Para alguien que aún no está en la lista oficial. Recibirá '
                    'una invitación en la app y podrá aceptarla o rechazarla.',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: AppColors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _studentName,
                    textCapitalization: TextCapitalization.words,
                    decoration: _decoration(
                      'Nombre completo',
                      Icons.person_outline,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _studentCode,
                    keyboardType: TextInputType.number,
                    decoration: _decoration(
                      'Código estudiantil',
                      Icons.badge_outlined,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _studentEmail,
                    keyboardType: TextInputType.emailAddress,
                    decoration: _decoration(
                      'Correo institucional',
                      Icons.mail_outline,
                      hint: 'usuario@$institutionalDomain',
                    ),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: _addManual,
                    icon: const Icon(Icons.person_add_alt),
                    label: const Text('Invitar a la clase'),
                  ),
                  if (joined.isNotEmpty) ...[
                    const Divider(height: 28),
                    Text(
                      '${joined.length} ${joined.length == 1 ? 'inscrito' : 'inscritos'}',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 4),
                    for (final e in joined)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: InitialsAvatar(
                          initials: e.initials,
                          color: absenceColor(_levelOf(e)),
                          background: absenceSoftColor(_levelOf(e)),
                        ),
                        title: Text(
                          e.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: _levelOf(e) == AbsenceLevel.ok
                              ? null
                              : TextStyle(
                                  color: absenceColor(_levelOf(e)),
                                  fontWeight: FontWeight.w700,
                                ),
                        ),
                        subtitle: Text(
                          _standingText(e) ?? 'Cód. ${e.code} • ${e.email}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: IconButton(
                          tooltip: 'Quitar de la lista',
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () => _removeFromList(e),
                        ),
                      ),
                  ],
                  if (awaiting.isNotEmpty) ...[
                    const Divider(height: 28),
                    Text(
                      'Por confirmar (${awaiting.length})',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const Text(
                      'Todavía no cuentan como inscritos: no han aceptado la '
                      'invitación o aún no entran a la app con su cuenta.',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: AppColors.textMuted,
                      ),
                    ),
                    const SizedBox(height: 4),
                    for (final e in awaiting) _awaitingTile(e),
                  ],
                  if (others.isNotEmpty) ...[
                    const Divider(height: 28),
                    Text(
                      'Estuvieron en la clase (${others.length})',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const Text(
                      'Cancelaron, rechazaron la invitación o salieron de la '
                      'lista. Puedes volver a invitar a quienes rechazaron o '
                      'salieron de la lista; a quien canceló, no.',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: AppColors.textMuted,
                      ),
                    ),
                    const SizedBox(height: 4),
                    for (final e in others) _formerTile(e),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 18),
            const SectionHeader(
              icon: Icons.rule_outlined,
              title: 'Reglas de registro',
            ),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Duración predeterminada del registro',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const Text(
                    'Tiempo que los estudiantes tienen para registrarse al '
                    'iniciar la asistencia. Puedes cambiarlo en cada sesión.',
                    style: TextStyle(fontSize: 13, color: AppColors.textMuted),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final m in Course.registrationOptions)
                        ChoiceChip(
                          label: Text('$m min'),
                          selected: _minutes == m,
                          onSelected: (_) => setState(() => _minutes = m),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _maxAbsences,
                    keyboardType: TextInputType.number,
                    decoration: _decoration(
                      'Faltas permitidas (opcional)',
                      Icons.warning_amber_outlined,
                      hint: 'Ej. 3',
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Si lo defines, la app avisa al estudiante y a ti cuando '
                    'le quede 1 falta o menos.',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: AppColors.textMuted,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 22),
            PrimaryButton(
              label: _isEdit
                  ? 'Guardar cambios'
                  : list.isEmpty
                  ? 'Crear clase sin estudiantes'
                  : 'Crear clase con ${list.length} estudiantes',
              icon: Icons.check_circle_outline,
              iconOnLeft: true,
              isLoading: _saving,
              onPressed: _save,
            ),
          ],
        ),
      ),
    );
  }
}

/// Diálogo para elegir día, hora de inicio y hora de fin.
class _SlotDialog extends StatefulWidget {
  const _SlotDialog();

  @override
  State<_SlotDialog> createState() => _SlotDialogState();
}

class _SlotDialogState extends State<_SlotDialog> {
  int _day = DateTime.now().weekday;
  TimeOfDay _start = const TimeOfDay(hour: 7, minute: 0);
  TimeOfDay _end = const TimeOfDay(hour: 9, minute: 0);

  int _min(TimeOfDay t) => t.hour * 60 + t.minute;

  Future<void> _pick(bool start) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: start ? _start : _end,
    );
    if (picked == null) return;
    setState(() => start ? _start = picked : _end = picked);
  }

  @override
  Widget build(BuildContext context) {
    final valid = _min(_end) > _min(_start);
    return AlertDialog(
      title: const Text('Agregar franja horaria'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (var d = 1; d <= 7; d++)
                  ChoiceChip(
                    label: Text(ClassSchedule.shortDayName(d)),
                    selected: _day == d,
                    onSelected: (_) => setState(() => _day = d),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _pick(true),
                    icon: const Icon(Icons.schedule),
                    label: Text(
                      'Inicio ${ClassSchedule.formatMinutes(_min(_start))}',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _pick(false),
                    icon: const Icon(Icons.schedule),
                    label: Text(
                      'Fin ${ClassSchedule.formatMinutes(_min(_end))}',
                    ),
                  ),
                ),
              ],
            ),
            if (!valid)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text(
                  'La hora de fin debe ser posterior a la de inicio.',
                  style: TextStyle(color: AppColors.required),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: valid
              ? () => Navigator.pop(
                  context,
                  ClassSchedule(
                    weekday: _day,
                    startMinutes: _min(_start),
                    endMinutes: _min(_end),
                  ),
                )
              : null,
          child: const Text('Agregar'),
        ),
      ],
    );
  }
}

/// Vista previa de una lista importada: qué cambiará antes de aplicarla.
/// Devuelve true si el docente confirma.
class _ImportPreview extends StatelessWidget {
  const _ImportPreview({
    required this.fileName,
    required this.rows,
    required this.plan,
    required this.issues,
    required this.isNewCourse,
  });

  final String fileName;
  final int rows;
  final RosterPlan plan;
  final List<String> issues;
  final bool isNewCourse;

  @override
  Widget build(BuildContext context) {
    final added = plan.countOf(RosterChangeKind.added);
    final back = plan.countOf(RosterChangeKind.reactivated);
    final updated = plan.countOf(RosterChangeKind.updated);
    final same = plan.countOf(RosterChangeKind.unchanged);
    final leaving = plan.countOf(RosterChangeKind.removed);
    final choice = plan.countOf(RosterChangeKind.keptChoice);
    Widget line(IconData icon, String text, {Color? color}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: color ?? AppColors.primary),
          const SizedBox(width: 8),
          Expanded(child: Text(text)),
        ],
      ),
    );
    return AlertDialog(
      title: const Text('Revisar la lista'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '$fileName · $rows filas',
              style: const TextStyle(color: AppColors.textMuted),
            ),
            const SizedBox(height: 10),
            if (added > 0)
              line(Icons.person_add_alt, '$added nuevos en la lista'),
            if (back > 0)
              line(Icons.how_to_reg_outlined, '$back vuelven a la lista'),
            if (updated > 0)
              line(Icons.edit_outlined, '$updated con datos actualizados'),
            if (same > 0) line(Icons.check, '$same sin cambios'),
            if (leaving > 0)
              line(
                Icons.person_remove_outlined,
                '$leaving salen de la lista (conservan sus asistencias): '
                '${plan.leaving.take(5).map((e) => e.name).join(', ')}'
                '${leaving > 5 ? '…' : ''}',
                color: AppColors.required,
              ),
            if (choice > 0)
              line(
                Icons.info_outline,
                '$choice cancelaron o rechazaron la asignatura y siguen en '
                'el archivo: se respeta su decisión',
                color: AppColors.hint,
              ),
            if (issues.isNotEmpty) ...[
              const SizedBox(height: 8),
              StatusChip(
                label: '${issues.length} filas omitidas',
                background: AppColors.grayChip,
                foreground: AppColors.hint,
              ),
              const SizedBox(height: 6),
              Text(
                issues.take(20).join('\n') + (issues.length > 20 ? '\n…' : ''),
                style: const TextStyle(
                  fontSize: 12.5,
                  color: AppColors.textMuted,
                ),
              ),
            ],
            const SizedBox(height: 10),
            Text(
              isNewCourse
                  ? 'La lista se guardará al crear la clase.'
                  : 'Los cambios se guardarán al pulsar "Guardar cambios".',
              style: const TextStyle(fontSize: 12.5, color: AppColors.hint),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Aplicar'),
        ),
      ],
    );
  }
}
