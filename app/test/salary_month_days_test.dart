import 'package:flutter_test/flutter_test.dart';
import 'package:stonex_erp/domain/models.dart';

void main() {
  test('oylik hisobida oydagi kunlar serverdan olinadi', () {
    final item = SalaryReportItem.fromJson({
      'user_id': 7,
      'full_name': 'Ubaydullo',
      'base_salary': 3000000,
      'days_worked': 26,
      'month_days': 31,
      'calculated_salary': 2516129.03,
      'net_salary': 2516129.03,
    });
    expect(item.monthDays, 31);
    expect(item.daysWorked, 26);
    // Eski server month_days yubormasa, ilova o'zi kalendardan oladi
    expect(SalaryReportItem.fromJson({'calculated_salary': 0, 'net_salary': 0})
        .monthDays, 0);
  });
}
