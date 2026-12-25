import 'package:flutter_test/flutter_test.dart';
import 'package:stonex_erp/core/format.dart';

void main() {
  test('ishlangan vaqt soat va daqiqada ko‘rinadi', () {
    expect(hoursMinutes(6.2), '6 soat 12 daqiqa');
    expect(hoursMinutes(8), '8 soat');
    expect(hoursMinutes(0.75), '45 daqiqa');
    expect(hoursMinutes(0), '0 soat');
    expect(hoursMinutes(9.583), '9 soat 35 daqiqa');
    expect(hoursMinutes(6.2, short: true), '6 s 12 daq');
  });
}
