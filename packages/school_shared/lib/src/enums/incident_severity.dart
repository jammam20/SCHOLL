/// How urgent an incident report is, as judged by the driver filing it —
/// a flat tyre on a parked bus and a child hurt on board are both
/// "incidents", but the school triages them very differently. Defaults to
/// [IncidentSeverity.medium] wherever an older report predates the field.
enum IncidentSeverity { low, medium, high }

extension IncidentSeverityX on IncidentSeverity {
  String get value => name;

  static IncidentSeverity? tryParse(Object? value) {
    if (value is! String) return null;
    for (final severity in IncidentSeverity.values) {
      if (severity.name == value) return severity;
    }
    return null;
  }
}
