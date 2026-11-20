import '../services/stations_service.dart';
import '../utils/app_strings.dart';

/// One charging session, mirroring `ChargingSession` in evChargerKiosk's
/// `src/lib/types.ts`.
///
/// Sessions are keyed to the charge tags linked to the account, which is why an
/// account with no tag simply has no history yet.
class ChargingSession {
  const ChargingSession({
    required this.transactionId,
    required this.chargePointId,
    required this.connectorId,
    required this.idTag,
    required this.status,
    required this.energyKwh,
    this.stationName,
    this.startTimestamp,
    this.stopTimestamp,
    this.cost,
    this.energyCost,
    this.feeAmount,
    this.feePercent,
    this.lastPowerW,
    this.lastSocPercent,
    this.minutesToFull,
    this.stopReason,
    this.plugError = false,
    this.stationFault,
    this.ebarimt,
    this.ebarimtRequest,
    this.tariffPerKwh,
    this.tariffZoneName,
  });

  final int transactionId;
  final String chargePointId;
  final String? stationName;
  final int connectorId;
  final String idTag;
  final SessionStatus status;
  final DateTime? startTimestamp;
  final DateTime? stopTimestamp;
  final num energyKwh;

  /// Total the driver pays, service fee included.
  final num? cost;

  /// Breakdown of [cost]: energy plus Eplug's service fee. Null on sessions
  /// from before the fee existed.
  final num? energyCost;
  final num? feeAmount;
  final num? feePercent;

  final num? lastPowerW;
  final num? lastSocPercent;

  /// Running sessions only: the backend's estimate of minutes until the
  /// battery is full. Null when the station does not report battery %.
  final int? minutesToFull;
  final String? stopReason;

  /// The station could not confirm the gun was connected to the car and
  /// nothing was charged: the driver should re-plug and start again.
  final bool plugError;

  /// Finished sessions: the station fault that ended (or prevented) the
  /// charge, with ready-to-show text from the server in both languages.
  final StationFault? stationFault;
  final EBarimtData? ebarimt;

  /// The receipt the driver chose when they pressed Charge. The backend
  /// issues it automatically once the session is billed.
  final EbarimtChoice? ebarimtRequest;

  /// Per kWh this session is billed at: while running, the time-of-day zone
  /// in effect now (from the station's zones as they were at the start);
  /// once finished, the blended rate it was billed at.
  final num? tariffPerKwh;

  /// Running sessions: the name of the zone being billed right now, if named.
  final String? tariffZoneName;

  bool get isActive => status == SessionStatus.active;

  /// Where the session happened, preferring the station's name over its id.
  String get displayLocation {
    final String candidate = (stationName != null && stationName!.isNotEmpty)
        ? stationName!
        : chargePointId;
    return StationsService.instance.resolveStationName(candidate);
  }

  /// How long it ran — to now while still charging.
  Duration? get duration {
    if (startTimestamp == null) return null;
    final DateTime end = stopTimestamp ?? DateTime.now();
    final Duration span = end.difference(startTimestamp!);
    return span.isNegative ? Duration.zero : span;
  }

  factory ChargingSession.fromJson(Map<String, dynamic> json) {
    return ChargingSession(
      transactionId: json['transactionId'] is num
          ? (json['transactionId'] as num).toInt()
          : 0,
      chargePointId: (json['chargePointId'] ?? '').toString(),
      stationName: _text(json['stationName']),
      connectorId: json['connectorId'] is num
          ? (json['connectorId'] as num).toInt()
          : 0,
      idTag: (json['idTag'] ?? '').toString(),
      status: _status((json['status'] ?? '').toString()),
      startTimestamp: _date(json['startTimestamp']),
      stopTimestamp: _date(json['stopTimestamp']),
      energyKwh: json['energyKwh'] is num ? json['energyKwh'] as num : 0,
      cost: json['cost'] is num ? json['cost'] as num : null,
      energyCost: json['energyCost'] is num ? json['energyCost'] as num : null,
      feeAmount: json['feeAmount'] is num ? json['feeAmount'] as num : null,
      feePercent: json['feePercent'] is num ? json['feePercent'] as num : null,
      lastPowerW: json['lastPowerW'] is num ? json['lastPowerW'] as num : null,
      lastSocPercent: json['lastSocPercent'] is num
          ? json['lastSocPercent'] as num
          : null,
      minutesToFull: json['minutesToFull'] is num
          ? (json['minutesToFull'] as num).round()
          : null,
      stopReason: _text(json['stopReason']),
      plugError: json['plugError'] == true,
      stationFault: json['stationFault'] is Map<String, dynamic>
          ? StationFault.fromJson(json['stationFault'] as Map<String, dynamic>)
          : null,
      ebarimt: json['ebarimt'] is Map<String, dynamic>
          ? EBarimtData.fromJson(json['ebarimt'] as Map<String, dynamic>)
          : null,
      ebarimtRequest: json['ebarimtRequest'] is Map<String, dynamic>
          ? EbarimtChoice.fromJson(
              json['ebarimtRequest'] as Map<String, dynamic>,
            )
          : null,
      tariffPerKwh: json['tariffPerKwh'] is num
          ? json['tariffPerKwh'] as num
          : null,
      tariffZoneName: _text(json['tariffZoneName']),
    );
  }

  /// This session with its e-Barimt replaced — the rest of the session is
  /// unaffected by requesting a receipt.
  ChargingSession copyWithEbarimt(EBarimtData ebarimt) {
    return ChargingSession(
      transactionId: transactionId,
      chargePointId: chargePointId,
      stationName: stationName,
      connectorId: connectorId,
      idTag: idTag,
      status: status,
      startTimestamp: startTimestamp,
      stopTimestamp: stopTimestamp,
      energyKwh: energyKwh,
      cost: cost,
      energyCost: energyCost,
      feeAmount: feeAmount,
      feePercent: feePercent,
      lastPowerW: lastPowerW,
      lastSocPercent: lastSocPercent,
      minutesToFull: minutesToFull,
      stopReason: stopReason,
      plugError: plugError,
      stationFault: stationFault,
      ebarimt: ebarimt,
      ebarimtRequest: ebarimtRequest,
      tariffPerKwh: tariffPerKwh,
      tariffZoneName: tariffZoneName,
    );
  }

  static SessionStatus _status(String raw) {
    switch (raw.toLowerCase()) {
      case 'active':
        return SessionStatus.active;
      case 'rejected':
        return SessionStatus.rejected;
      case 'refunded':
        return SessionStatus.refunded;
      default:
        return SessionStatus.completed;
    }
  }

  static String? _text(dynamic value) {
    if (value == null) return null;
    final String text = value.toString().trim();
    return text.isEmpty ? null : text;
  }

  static DateTime? _date(dynamic value) {
    final String? text = _text(value);
    return text == null ? null : DateTime.tryParse(text);
  }
}

/// `refunded`: the charge was returned to the wallet (Буцаалт).
enum SessionStatus { active, completed, rejected, refunded }

/// A Mongolian e-Barimt tax receipt for one session, mirroring `EBarimtData`
/// in evChargerKiosk's `src/lib/types.ts`. Requested after the fact from
/// `POST /sessions/:id/ebarimt` — nothing here is generated on the device.
class EBarimtData {
  const EBarimtData({
    required this.type,
    required this.totalAmount,
    required this.totalVAT,
    required this.status,
    this.receiptId,
    this.qrData,
    this.lottery,
    this.merchantTin,
    this.customerTin,
    this.issuedAt,
    this.error,
  });

  final String? receiptId;
  final EBarimtType type;
  final String? qrData;
  final String? lottery;
  final String? merchantTin;
  final String? customerTin;
  final num totalAmount;
  final num totalVAT;
  final EBarimtStatus status;
  final DateTime? issuedAt;
  final String? error;

  factory EBarimtData.fromJson(Map<String, dynamic> json) {
    return EBarimtData(
      receiptId: _text(json['receiptId']),
      type: (json['type']?.toString() ?? '') == 'B2B_RECEIPT'
          ? EBarimtType.b2b
          : EBarimtType.b2c,
      qrData: _text(json['qrData']),
      lottery: _text(json['lottery']),
      merchantTin: _text(json['merchantTin']),
      customerTin: _text(json['customerTin']),
      totalAmount: json['totalAmount'] is num ? json['totalAmount'] as num : 0,
      totalVAT: json['totalVAT'] is num ? json['totalVAT'] as num : 0,
      status: switch (json['status']?.toString()) {
        'SUCCESS' => EBarimtStatus.success,
        'FAILED' => EBarimtStatus.failed,
        _ => EBarimtStatus.pending,
      },
      issuedAt: _date(json['issuedAt']),
      error: _text(json['error']),
    );
  }

  static String? _text(dynamic value) {
    if (value == null) return null;
    final String text = value.toString().trim();
    return text.isEmpty ? null : text;
  }

  static DateTime? _date(dynamic value) {
    final String? text = _text(value);
    return text == null ? null : DateTime.tryParse(text);
  }
}

enum EBarimtType { b2c, b2b }

/// Personal or company e-Barimt, chosen before a charge starts — the same
/// shape as `EbarimtChoice` in the kiosk and `ebarimtRequest` on the backend.
class EbarimtChoice {
  const EbarimtChoice({required this.type, this.customerTin, this.customerName});

  final EBarimtType type;
  final String? customerTin;
  final String? customerName;

  factory EbarimtChoice.fromJson(Map<String, dynamic> json) {
    String? text(dynamic v) {
      final String s = (v ?? '').toString().trim();
      return s.isEmpty ? null : s;
    }

    return EbarimtChoice(
      type: json['type'] == 'B2B_RECEIPT' ? EBarimtType.b2b : EBarimtType.b2c,
      customerTin: text(json['customerTin']),
      customerName: text(json['customerName']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'type': type == EBarimtType.b2b ? 'B2B_RECEIPT' : 'B2C_RECEIPT',
    if (type == EBarimtType.b2b && customerTin != null)
      'customerTin': customerTin,
    if (type == EBarimtType.b2b && customerName != null)
      'customerName': customerName,
  };
}

enum EBarimtStatus { pending, success, failed }

/// Why a charge failed, as the station reported it, e.g. the car's battery
/// temperature being out of range. The backend picks the wording.
class StationFault {
  const StationFault({
    required this.kind,
    required this.code,
    required this.vehicleSide,
    required this.titleMn,
    required this.bodyMn,
    required this.titleEn,
    required this.bodyEn,
  });

  final String kind;

  /// The station's own code, e.g. "BMSBatteryTemperatureFault".
  final String code;
  final bool vehicleSide;
  final String titleMn;
  final String bodyMn;
  final String titleEn;
  final String bodyEn;

  String get title =>
      AppStrings.currentLanguage == AppLanguage.en ? titleEn : titleMn;
  String get body =>
      AppStrings.currentLanguage == AppLanguage.en ? bodyEn : bodyMn;

  factory StationFault.fromJson(Map<String, dynamic> json) {
    Map<String, dynamic> lang(String key) =>
        json[key] is Map<String, dynamic> ? json[key] as Map<String, dynamic> : const <String, dynamic>{};
    final Map<String, dynamic> mn = lang('mn');
    final Map<String, dynamic> en = lang('en');
    return StationFault(
      kind: (json['kind'] ?? '').toString(),
      code: (json['code'] ?? '').toString(),
      vehicleSide: json['vehicleSide'] == true,
      titleMn: (mn['title'] ?? '').toString(),
      bodyMn: (mn['body'] ?? '').toString(),
      titleEn: (en['title'] ?? mn['title'] ?? '').toString(),
      bodyEn: (en['body'] ?? mn['body'] ?? '').toString(),
    );
  }
}
