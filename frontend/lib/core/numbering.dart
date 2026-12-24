// Van-sale invoice numbers on the device, mirroring backend/src/lib/numbering.js:
// 'V<emp_id>/<yy>/<seq>', yy = the year the financial year starts (FY 2026-27
// -> 26), restarting at 1 every FY (IST, 1 April). The server checks the
// format, the series and the FY, and keeps the number as sent.

/// The FY's start year (two digits) for an IST calendar date.
int fyOf(DateTime istDate) => (istDate.month < 4 ? istDate.year - 1 : istDate.year) % 100;

/// India time now, whatever the phone's time zone.
DateTime nowIst() => DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));

String formatInvoiceNo(String series, int fy, int seq) =>
    '$series/${fy.toString().padLeft(2, '0')}/${seq.toString().padLeft(4, '0')}';

/// This phone's van series: the last number used in [fy].
class VanSeries {
  final String series;
  final int fy;
  final int lastSeq;

  const VanSeries({required this.series, required this.fy, required this.lastSeq});

  /// The next number for a sale on [istDate], and the series after using it.
  /// A new financial year starts again at 1.
  (String, VanSeries) next(DateTime istDate) {
    final f = fyOf(istDate);
    final seq = (f == fy ? lastSeq : 0) + 1;
    return (formatInvoiceNo(series, f, seq), VanSeries(series: series, fy: f, lastSeq: seq));
  }

  /// After a sync: never go below what the server has or what this phone used.
  VanSeries merge(VanSeries server) {
    if (server.fy != fy) return server.fy > fy ? server : this;
    return VanSeries(series: series, fy: fy, lastSeq: server.lastSeq > lastSeq ? server.lastSeq : lastSeq);
  }

  factory VanSeries.fromJson(Map<String, dynamic> j) =>
      VanSeries(series: j['series'] as String, fy: (j['fy'] as num).toInt(), lastSeq: (j['last_seq'] as num).toInt());
  Map<String, dynamic> toJson() => {'series': series, 'fy': fy, 'last_seq': lastSeq};
}
